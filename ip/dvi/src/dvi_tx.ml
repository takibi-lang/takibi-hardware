(* DVI transmitter in a single clock domain: [clock] is the bit clock
   divided by two (5x the pixel clock; 125 MHz for 640x480@60 at 25 MHz),
   because each output carries two bits per clock through an ECP5 ODDRX1F
   (DDR) register: [d0] in the first half of the clock period, [d1] in the
   second. A phase counter makes the pixel enable, one cycle in five; the
   raster timing, the pixel source and the three TMDS encoders advance on
   it, and the four 10-bit shift registers load on it. Channel 0 is blue
   (carrying hsync and vsync as c0, c1), 1 green, 2 red, 3 the TMDS clock
   (0000011111, so the pixel clock needs no other output and stays aligned
   with the data words). Bit 0 of each symbol goes out first.

   [pixel] maps the raster position to (red, green, blue); its result is
   registered before the encoders. It may take [pixel_latency] pixel
   periods (registers enabled by [pixel_tick]): the raster's de and sync
   are delayed to match.

   [pixel_domain] (takibi #1628, B-0060):
   - [`Enable]: everything on [clock]; the raster, the pixel source and
     the encoders advance on the one-in-five enable ([pixel_tick] =
     [pixel_enable]). [pixel_clock] and [pixel_clear] are not used.
   - [`Clock]: the raster, the pixel source and the encoders run on
     [pixel_clock] (one fifth of [clock], from the same PLL so the edges
     are related) with [pixel_tick] high; only the phase counter and the
     shift registers run on [clock], loading the encoders' symbols every
     fifth cycle. Every pixel-side path then has a whole pixel period. *)
open! Base
open! Hardcaml
open Signal

module I = struct
  type 'a t =
    { clock : 'a
    ; clear : 'a
    ; pixel_clock : 'a
    ; pixel_clear : 'a
    }
  [@@deriving hardcaml]
end

module O = struct
  type 'a t =
    { d0 : 'a [@bits 4]
    ; d1 : 'a [@bits 4]
    ; pixel_enable : 'a
    ; pixel_tick : 'a (* the pixel side's enable *)
    }
  [@@deriving hardcaml]
end

let clock_symbol = 0b0000011111

(* Pixel enables from the raster counters to the symbols reaching the
   shift registers: the pixel register, then the encoder. *)
let latency = 1 + Tmds.latency

let create ?(pixel_latency = 0) ?(pixel_domain = `Enable) ~mode ~pixel scope (i : _ I.t) =
  let spec = Reg_spec.create ~clock:i.clock ~clear:i.clear () in
  let%hw_var phase = Always.Variable.reg ~width:3 spec in
  let%hw pixel_enable = phase.value ==:. 4 in
  Always.(compile [ if_ pixel_enable [ phase <--. 0 ] [ phase <-- phase.value +:. 1 ] ]);
  let pclock, pclear, tick =
    match pixel_domain with
    | `Enable -> i.clock, i.clear, pixel_enable
    | `Clock -> i.pixel_clock, i.pixel_clear, vdd
  in
  let pspec = Reg_spec.create ~clock:pclock ~clear:pclear () in
  let t =
    Video_timing.hierarchical
      mode
      scope
      { Video_timing.I.clock = pclock; clear = pclear; enable = tick }
  in
  let (rgb : Colour_bars.rgb) = pixel ~x:t.x ~y:t.y in
  let reg_e s = reg pspec ~enable:tick s in
  let delayed name s =
    List.fold (List.range 0 pixel_latency) ~init:s ~f:(fun s k ->
      reg_e s -- Printf.sprintf "%s_d%d" name (k + 1))
  in
  let%hw px_de = reg_e (delayed "de" t.de) in
  let%hw px_hsync = reg_e (delayed "hsync" t.hsync) in
  let%hw px_vsync = reg_e (delayed "vsync" t.vsync) in
  let%hw px_red = reg_e rgb.red in
  let%hw px_green = reg_e rgb.green in
  let%hw px_blue = reg_e rgb.blue in
  let encode instance data ~c0 ~c1 =
    (Tmds.hierarchical
       ~instance
       scope
       { Tmds.I.clock = pclock
       ; clear = pclear
       ; enable = tick
       ; de = px_de
       ; data
       ; c0
       ; c1
       })
      .symbol
  in
  let symbols =
    [ encode "tmds_blue" px_blue ~c0:px_hsync ~c1:px_vsync
    ; encode "tmds_green" px_green ~c0:gnd ~c1:gnd
    ; encode "tmds_red" px_red ~c0:gnd ~c1:gnd
    ; of_int ~width:10 clock_symbol
    ]
  in
  let shifters =
    List.mapi symbols ~f:(fun k symbol ->
      let r = wire 10 in
      let q = reg spec (mux2 pixel_enable symbol (srl r 2)) in
      r <== q;
      q -- Printf.sprintf "shift_%d" k)
  in
  { O.d0 = concat_lsb (List.map shifters ~f:(fun s -> s.:(0)))
  ; d1 = concat_lsb (List.map shifters ~f:(fun s -> s.:(1)))
  ; pixel_enable
  ; pixel_tick = tick
  }
;;

let hierarchical ?pixel_latency ?pixel_domain ~mode ~pixel scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"dvi_tx" (create ?pixel_latency ?pixel_domain ~mode ~pixel) i
;;
