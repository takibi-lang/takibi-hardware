open! Base
open! Hardcaml
open Stdio
open Dvi
module Tmds_sim = Cyclesim.With_interface (Tmds.I) (Tmds.O)
module Timing_sim = Cyclesim.With_interface (Video_timing.I) (Video_timing.O)
module Tx_sim = Cyclesim.With_interface (Dvi_tx.I) (Dvi_tx.O)

let scope () = Scope.create ~flatten_design:true ()

(* The model against the DVI receiver's decoding: every byte round-trips
   from every running disparity the model reaches, and the running
   disparity stays within -8..+8 (DVI 1.0). *)
let%expect_test "model: decode inverts encode, disparity bounded" =
  let bad = ref 0
  and max_cnt = ref 0
  and state = ref Tmds_model.initial in
  let rng = Random.State.make [| 1640 |] in
  for n = 0 to 200_000 do
    let data = if n < 256 then n else Random.State.int rng 256 in
    let sym, st = Tmds_model.encode !state ~de:true ~data ~c0:false ~c1:false in
    (match Dvi_bench.Bench.decode sym with
     | Data d when d = data -> ()
     | _ -> Int.incr bad);
    max_cnt := Int.max !max_cnt (Int.abs st.cnt);
    state := st
  done;
  printf "mismatches=%d max_abs_cnt=%d\n" !bad !max_cnt;
  [%expect {| mismatches=0 max_abs_cnt=8 |}]
;;

(* Known symbols from zero running disparity, worked by hand from the DVI
   1.0 flow chart: 0x00 -> q_m = 1_00000000 sent as is; 0xff -> XNOR mode,
   q_m = 0_11111111, inverted. *)
let%expect_test "model: known symbols" =
  let show data =
    let sym, st = Tmds_model.encode Tmds_model.initial ~de:true ~data ~c0:false ~c1:false in
    printf "%02x -> %s cnt=%d\n" data (Printf.sprintf "%10s" (Int.Binary.to_string sym)) st.cnt
  in
  show 0x00;
  show 0xff;
  show 0x10;
  [%expect {|
    00 -> 0b100000000 cnt=-8
    ff -> 0b1000000000 cnt=-8
    10 -> 0b111110000 cnt=0
    |}]
;;

(* The Hardcaml encoder against [model] on random data, controls and
   enables, including runs of [de] low that reset the disparity; returns the
   number of mismatching symbols. *)
let compare_encoder ~model =
  let sim = Tmds_sim.create (Tmds.create (scope ())) in
  let i = Cyclesim.inputs sim
  and o = Cyclesim.outputs sim in
  let rng = Random.State.make [| 7 |] in
  let pending = Queue.create ()
  and state = ref Tmds_model.initial
  and checked = ref 0
  and mismatches = ref 0 in
  i.clear := Bits.vdd;
  Cyclesim.cycle sim;
  i.clear := Bits.gnd;
  for n = 0 to 100_000 do
    let enable = Random.State.int rng 3 > 0 in
    let de = n % 1000 < 900 || Random.State.bool rng in
    let data = Random.State.int rng 256
    and c0 = Random.State.bool rng
    and c1 = Random.State.bool rng in
    i.enable := Bits.of_bool enable;
    i.de := Bits.of_bool de;
    i.data := Bits.of_int ~width:8 data;
    i.c0 := Bits.of_bool c0;
    i.c1 := Bits.of_bool c1;
    Cyclesim.cycle sim;
    if enable
    then (
      let sym, st = model !state ~de ~data ~c0 ~c1 in
      state := st;
      Queue.enqueue pending sym;
      (* Keep the last [latency] symbols: after an enabled cycle the output
         is the symbol of the input [latency - 1] enables back. *)
      if Queue.length pending > Tmds.latency
      then ignore (Queue.dequeue_exn pending : int);
      if Queue.length pending = Tmds.latency
      then (
        Int.incr checked;
        if Bits.to_int !(o.symbol) <> Queue.peek_exn pending then Int.incr mismatches))
  done;
  assert (!checked > 50_000);
  !mismatches
;;

let%expect_test "tmds encoder equals the model" =
  printf "mismatches=%d\n" (compare_encoder ~model:Tmds_model.encode);
  [%expect {| mismatches=0 |}]
;;

(* Negative test of the comparison: a model that never resets the running
   disparity on control periods must be told apart. *)
let%expect_test "the comparison rejects a wrong model" =
  let wrong st ~de ~data ~c0 ~c1 =
    let sym, st' = Tmds_model.encode st ~de ~data ~c0 ~c1 in
    sym, if de then st' else st
  in
  printf "rejected=%b\n" (compare_encoder ~model:wrong > 0);
  [%expect {| rejected=true |}]
;;

let mode = Video_timing.vga_640x480

(* 640x480@60 raster from the counters, one pixel per cycle (enable high),
   over two frames: line and frame periods, active area, sync pulse widths
   and positions (front porch after the active area, negative polarity). *)
let%expect_test "640x480@60 timing" =
  let sim = Timing_sim.create (Video_timing.create mode (scope ())) in
  let i = Cyclesim.inputs sim
  and o = Cyclesim.outputs sim in
  i.clear := Bits.vdd;
  Cyclesim.cycle sim;
  i.clear := Bits.gnd;
  i.enable := Bits.vdd;
  let ht = Video_timing.h_total mode
  and vt = Video_timing.v_total mode in
  let de_count = ref 0
  and hs_starts = ref []
  and hs_low = ref 0
  and vs_low_lines = ref 0
  and vs_starts = ref []
  and prev_hs = ref true
  and prev_vs = ref true
  and errors = ref 0 in
  for n = 0 to (2 * ht * vt) - 1 do
    let x = Bits.to_int !(o.x)
    and y = Bits.to_int !(o.y) in
    if x <> n % ht || y <> n / ht % vt then Int.incr errors;
    let de = Bits.to_bool !(o.de)
    and hs = Bits.to_bool !(o.hsync)
    and vs = Bits.to_bool !(o.vsync) in
    if de then Int.incr de_count;
    if not (Bool.equal de (x < 640 && y < 480)) then Int.incr errors;
    if not hs then Int.incr hs_low;
    if (not hs) && !prev_hs then hs_starts := x :: !hs_starts;
    if (not vs) && !prev_vs then vs_starts := (x, y) :: !vs_starts;
    if (not vs) && x = 0 then Int.incr vs_low_lines;
    prev_hs := hs;
    prev_vs := vs;
    Cyclesim.cycle sim
  done;
  printf
    "total=%dx%d errors=%d de_per_frame=%d\nhsync low/line=%d starts at x=%s\nvsync low lines/frame=%d starts at %s\n"
    ht
    vt
    !errors
    (!de_count / 2)
    (!hs_low / (2 * vt))
    (List.dedup_and_sort !hs_starts ~compare:Int.compare
     |> List.map ~f:Int.to_string
     |> String.concat ~sep:",")
    (!vs_low_lines / 2)
    (List.map !vs_starts ~f:(fun (x, y) -> Printf.sprintf "(%d,%d)" x y)
     |> String.concat ~sep:" ");
  [%expect {|
    total=800x525 errors=0 de_per_frame=307200
    hsync low/line=96 starts at x=656
    vsync low lines/frame=2 starts at (0,490) (0,490)
    |}]
;;

(* A small mode for the end-to-end test, so a few frames take few cycles. *)
let tiny =
  { Video_timing.h_active = 16
  ; h_front = 2
  ; h_sync = 3
  ; h_back = 3
  ; v_active = 4
  ; v_front = 1
  ; v_sync = 2
  ; v_back = 1
  ; hsync_positive = false
  ; vsync_positive = false
  }
;;

(* The whole transmitter through a DVI receiver's eyes: deserialise the DDR
   lanes, check that the clock lane always carries 0000011111 in step with
   the words, decode the data lanes and compare every pixel and sync level
   with the raster the mode and the colour bars define, over frames of the
   tiny mode and one frame of 640x480. *)
let end_to_end ?(swap_red_blue = false) mode ~frames =
  let ht = Video_timing.h_total mode
  and vt = Video_timing.v_total mode in
  let pixel ~x ~y =
    ignore (y : Signal.t);
    let c = Colour_bars.create ~h_active:mode.h_active ~x in
    if swap_red_blue then { c with red = c.blue; blue = c.red } else c
  in
  let sim = Tx_sim.create (Dvi_tx.create ~mode ~pixel (scope ())) in
  let lanes =
    Array.map (Dvi_bench.Bench.capture sim ~cycles:(5 * ht * vt * frames)) ~f:Array.of_list
  in
  let n = Array.length lanes.(0) in
  let get k j = lanes.(k).(j) in
  let clock_ok =
    Array.for_all lanes.(3) ~f:(fun s -> s = Dvi.Dvi_tx.clock_symbol)
  in
  (* Symbol j carries the pixel enabled j - latency + 1 enables after reset
     (the counters start at 0,0 and first advance on the first enable). *)
  let first = Dvi_tx.latency in
  let errors = ref 0
  and pixels = ref 0 in
  for j = first to n - 1 do
    let p = j - first in
    let x = p % ht
    and y = p / ht % vt in
    let active = x < mode.h_active && y < mode.v_active in
    let in_pulse v lo len = v >= lo && v < lo + len in
    let hs = not (in_pulse x (mode.h_active + mode.h_front) mode.h_sync)
    and vs = not (in_pulse y (mode.v_active + mode.v_front) mode.v_sync) in
    let blue = Dvi_bench.Bench.decode (get 0 j)
    and green = Dvi_bench.Bench.decode (get 1 j)
    and red = Dvi_bench.Bench.decode (get 2 j) in
    let ok =
      if active
      then (
        Int.incr pixels;
        let r, g, b = Colour_bars.bar_colour (x / (mode.h_active / 8)) in
        let v f = if f then 255 else 0 in
        match red, green, blue with
        | Data r', Data g', Data b' -> r' = v r && g' = v g && b' = v b
        | _ -> false)
      else (
        match blue, green, red with
        | ( Control { c0; c1 }
          , Control { c0 = false; c1 = false }
          , Control { c0 = false; c1 = false } ) -> Bool.equal c0 hs && Bool.equal c1 vs
        | _ -> false)
    in
    if not ok then Int.incr errors
  done;
  printf
    "symbols=%d clock_lane_ok=%b active_pixels=%d errors=%d\n"
    n
    clock_ok
    !pixels
    !errors
;;

let%expect_test "dvi_tx end to end, tiny mode" =
  end_to_end tiny ~frames:3;
  [%expect {| symbols=575 clock_lane_ok=true active_pixels=192 errors=0 |}]
;;

let%expect_test "dvi_tx end to end, 640x480" =
  end_to_end mode ~frames:1;
  [%expect {| symbols=419999 clock_lane_ok=true active_pixels=307200 errors=0 |}]
;;

(* Negative test of the end-to-end check: red and blue swapped at the
   source must show up as pixel errors (the controls still decode). *)
let%expect_test "end to end rejects swapped colours" =
  end_to_end ~swap_red_blue:true tiny ~frames:1;
  [%expect {| symbols=191 clock_lane_ok=true active_pixels=64 errors=32 |}]
;;
