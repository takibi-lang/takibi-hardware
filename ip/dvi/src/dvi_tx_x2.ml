(* DVI transmitter for modes too fast for Dvi_tx's one-bit-clock design
   (#48, 1080p30): ten bits per pixel through ECP5 ODDRX2F registers, four
   bits per serial clock [sclk], so [sclk] is 2.5 times the pixel clock
   (185 MHz for a 74 MHz pixel clock; the ODDRX2F edge clock is twice
   that, 370 MHz, 740 Mbit/s per lane).

   Two clock domains:
   - [pixel_clock]: the raster (Video_timing.Wide), the pixel source and
     the three TMDS encoders, one pixel per [pixel_enable] (vdd in
     hardware; the Cyclesim test runs both sides on one clock with the
     enable high two cycles in five). Each pixel's three symbols are
     written into a 16-entry asynchronous FIFO (distributed RAM).
   - [sclk]: the FIFO's read side and a 10:4 gearbox per lane. The
     write pointer crosses as a Gray code ([wptr_gray]) through a two-flop
     synchroniser; the RAM is read by the [sclk]-domain read pointer only
     (cdc_check's dual-clock distributed-RAM rule), and an entry is read
     at least two [sclk] cycles after its pointer increment is seen, so
     its data has settled. The two clocks come from one PLL at exactly
     2:5, so the FIFO's level only wanders by the phase between them: the
     read side waits for [prime] entries, then reads two words every five
     cycles. Running dry after that sets [underflow] (sticky) and
     re-primes; it is a design error, which the tests check never
     happens. No full flag: the writer never laps a reader that has
     started, given the locked rates and 16 - [prime] entries of slack.
     The read side starts at entry 0, so the two clears must be released
     within a few cycles of each other (fewer than 16 pixels apart): in
     a design both come from the one PLL lock, each through its domain's
     two-flop synchroniser.

   [q] carries lane k's next four bits in bits 4k .. 4k+3, the first one
   sent in bit 4k (ODDRX2F D0). Lane 0 is blue (with hsync and vsync), 1
   green, 2 red, 3 the TMDS clock (0000011111 per pixel, in step with the
   data words). *)
open! Base
open! Hardcaml
open Signal

module I = struct
  type 'a t =
    { pixel_clock : 'a
    ; pixel_clear : 'a
    ; pixel_enable : 'a
    ; sclk : 'a
    ; sclk_clear : 'a
    }
  [@@deriving hardcaml]
end

module O = struct
  type 'a t =
    { q : 'a [@bits 16]
    ; underflow : 'a
    }
  [@@deriving hardcaml]
end

(* Planted faults for the asynchronous bench's controls (sim/): never in a
   design. [Binary_pointer] crosses the write pointer in binary under its
   Gray name; [No_sync] reads it in [sclk] without the synchroniser;
   [Stale_head] registers the head entry twice, so a load two cycles
   after the previous one takes the old entry again. *)
module Mutation = struct
  type t =
    | Binary_pointer
    | No_sync
    | Stale_head
  [@@deriving sexp_of, enumerate]

  let name = function
    | Binary_pointer -> "binary_pointer"
    | No_sync -> "no_sync"
    | Stale_head -> "stale_head"
  ;;
end

let depth_bits = 4
let prime = 8
let to_gray b = b ^: srl b 1

let of_gray g =
  let w = width g in
  List.init w ~f:(fun k ->
    (* bit k is the xor of the Gray bits k and above *)
    List.range k w |> List.map ~f:(fun j -> g.:(j)) |> List.reduce_exn ~f:( ^: ))
  |> concat_lsb
;;

let create ?mutation ~mode ~pixel scope (i : _ I.t) =
  let is m = Option.equal Poly.equal mutation (Some m) in
  (* pixel side *)
  let pspec = Reg_spec.create ~clock:i.pixel_clock ~clear:i.pixel_clear () in
  let tick = i.pixel_enable in
  let t =
    Video_timing.Wide.hierarchical
      mode
      scope
      { Video_timing.Wide.I.clock = i.pixel_clock; clear = i.pixel_clear; enable = tick }
  in
  let (rgb : Colour_bars.rgb) = pixel ~x:t.x ~y:t.y in
  let reg_e s = reg pspec ~enable:tick s in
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
       { Tmds.I.clock = i.pixel_clock
       ; clear = i.pixel_clear
       ; enable = tick
       ; de = px_de
       ; data
       ; c0
       ; c1
       })
      .symbol
  in
  let%hw fifo_wdata =
    concat_lsb
      [ encode "tmds_blue" px_blue ~c0:px_hsync ~c1:px_vsync
      ; encode "tmds_green" px_green ~c0:gnd ~c1:gnd
      ; encode "tmds_red" px_red ~c0:gnd ~c1:gnd
      ]
  in
  let%hw wptr = reg_fb pspec ~enable:tick ~width:depth_bits ~f:(fun p -> p +:. 1) in
  let%hw wptr_gray =
    reg pspec ~enable:tick (if is Mutation.Binary_pointer then wptr +:. 1 else to_gray (wptr +:. 1))
  in
  (* sclk side *)
  let sspec = Reg_spec.create ~clock:i.sclk ~clear:i.sclk_clear () in
  let%hw wptr_gray_meta = reg sspec wptr_gray in
  let%hw wptr_gray_sync = reg sspec wptr_gray_meta in
  let%hw wptr_sync =
    if is Mutation.Binary_pointer
    then wptr_gray_sync
    else if is Mutation.No_sync
    then of_gray wptr_gray
    else of_gray wptr_gray_sync
  in
  let rptr = wire depth_bits in
  let%hw level = wptr_sync -: rptr in
  let fifo =
    (multiport_memory
       ~name:"fifo_ram"
       (1 lsl depth_bits)
       ~write_ports:
         [| { Write_port.write_clock = i.pixel_clock
            ; write_address = wptr
            ; write_enable = tick
            ; write_data = fifo_wdata
            }
         |]
       ~read_addresses:[| rptr |]).(0)
    -- "fifo_rdata"
  in
  (* The head entry, registered off the RAM's asynchronous read for
     timing: loads are never on consecutive cycles (the fill goes 0, 6, 2,
     8, 4, 0, ...), so after a load's pointer step the next head is in
     this register before the next load. An entry counted in [level] was
     written at least one [sclk] cycle before this register samples it
     (its pointer then still had to pass the synchroniser). *)
  let%hw fifo_head =
    if is Mutation.Stale_head then reg sspec (reg sspec fifo) else reg sspec fifo
  in
  let%hw_var primed = Always.Variable.reg ~width:1 sspec in
  let%hw_var underflow = Always.Variable.reg ~width:1 sspec in
  let%hw_var rptr_r = Always.Variable.reg ~width:depth_bits sspec in
  let%hw_var fill = Always.Variable.reg ~width:4 sspec in
  rptr <== rptr_r.value;
  let%hw need = primed.value &: (fill.value <:. 4) in
  let%hw empty = level ==:. 0 in
  let%hw load = need &: ~:empty in
  let words =
    List.init 3 ~f:(fun k -> fifo_head.:[(10 * k) + 9, 10 * k])
    @ [ of_int ~width:10 Dvi_tx.clock_symbol ]
  in
  let bufs =
    List.init 4 ~f:(fun k ->
      let b = Always.Variable.reg ~width:14 sspec in
      ignore (b.value -- Printf.sprintf "gear_%d" k : Signal.t);
      b)
  in
  let nexts =
    List.map2_exn bufs words ~f:(fun b w ->
      let shifted =
        mux fill.value.:[1, 0] (List.init 4 ~f:(fun s -> sll (uresize w 14) s))
      in
      mux2 load (b.value |: shifted) b.value)
  in
  let%hw q_r =
    reg sspec (concat_lsb (List.map nexts ~f:(fun n -> mux2 primed.value n.:[3, 0] (zero 4))))
  in
  Always.(
    compile
      [ if_
          (~:(primed.value))
          [ fill <--. 0
          ; proc (List.map bufs ~f:(fun b -> b <--. 0))
          ; when_ (level >=:. prime) [ primed <--. 1 ]
          ]
          [ when_ (need &: empty) [ underflow <--. 1; primed <--. 0 ]
          ; when_
              ~:(need &: empty)
              [ fill <-- mux2 load (fill.value +:. 6) (fill.value -:. 4)
              ; proc (List.map2_exn bufs nexts ~f:(fun b n -> b <-- srl n 4))
              ]
          ]
      ; when_ load [ rptr_r <-- rptr_r.value +:. 1 ]
      ]);
  { O.q = q_r; underflow = underflow.value }
;;

let hierarchical ~mode ~pixel scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"dvi_tx_x2" (create ~mode ~pixel) i
;;
