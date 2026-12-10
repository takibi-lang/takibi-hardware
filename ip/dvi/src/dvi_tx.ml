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
   registered before the encoders. *)
open! Base
open! Hardcaml
open Signal

module I = struct
  type 'a t =
    { clock : 'a
    ; clear : 'a
    }
  [@@deriving hardcaml]
end

module O = struct
  type 'a t =
    { d0 : 'a [@bits 4]
    ; d1 : 'a [@bits 4]
    ; pixel_enable : 'a
    }
  [@@deriving hardcaml]
end

let clock_symbol = 0b0000011111

(* Pixel enables from the raster counters to the symbols reaching the
   shift registers: the pixel register, then the encoder. *)
let latency = 1 + Tmds.latency

let create ~mode ~pixel scope (i : _ I.t) =
  let spec = Reg_spec.create ~clock:i.clock ~clear:i.clear () in
  let%hw_var phase = Always.Variable.reg ~width:3 spec in
  let%hw pixel_enable = phase.value ==:. 4 in
  Always.(compile [ if_ pixel_enable [ phase <--. 0 ] [ phase <-- phase.value +:. 1 ] ]);
  let t =
    Video_timing.hierarchical
      mode
      scope
      { Video_timing.I.clock = i.clock; clear = i.clear; enable = pixel_enable }
  in
  let (rgb : Colour_bars.rgb) = pixel ~x:t.x ~y:t.y in
  let reg_e s = reg spec ~enable:pixel_enable s in
  let%hw px_de = reg_e t.de in
  let%hw px_hsync = reg_e t.hsync in
  let%hw px_vsync = reg_e t.vsync in
  let%hw px_red = reg_e rgb.red in
  let%hw px_green = reg_e rgb.green in
  let%hw px_blue = reg_e rgb.blue in
  let encode instance data ~c0 ~c1 =
    (Tmds.hierarchical
       ~instance
       scope
       { Tmds.I.clock = i.clock
       ; clear = i.clear
       ; enable = pixel_enable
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
  }
;;

let hierarchical ~mode ~pixel scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"dvi_tx" (create ~mode ~pixel) i
;;
