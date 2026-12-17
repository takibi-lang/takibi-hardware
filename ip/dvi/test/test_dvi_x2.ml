(* Dvi_tx_x2 (#48) through a DVI receiver's eyes, in Cyclesim: both
   domains on the simulator's one clock, the pixel side enabled two
   cycles in five (the hardware's 2:5 clock ratio), at each of the five
   phases of that pattern. The four-bit lane outputs are reassembled into
   bit streams, aligned on the clock lane's 0000011111, and decoded; every
   pixel and sync level must match the raster and the colour bars, the
   FIFO must never run dry, and red and blue swapped must fail. The
   asynchronous case (independent clock phases and synchroniser
   resolution) is the Icarus bench, sim/. *)
open! Base
open! Hardcaml
open Stdio
open Dvi
module Sim = Cyclesim.With_interface (Dvi_tx_x2.I) (Dvi_tx_x2.O)

let tiny =
  { Video_timing.h_active = 16
  ; h_front = 2
  ; h_sync = 3
  ; h_back = 3
  ; v_active = 4
  ; v_front = 1
  ; v_sync = 2
  ; v_back = 1
  ; hsync_positive = true
  ; vsync_positive = false
  }
;;

let enable_pattern = [| true; false; true; false; false |]

let run ?(swap_red_blue = false) mode ~frames ~phase =
  let ht = Video_timing.h_total mode
  and vt = Video_timing.v_total mode in
  let pixel ~x ~y =
    ignore (y : Signal.t);
    let c = Colour_bars.create ~h_active:mode.h_active ~x in
    if swap_red_blue then { c with red = c.blue; blue = c.red } else c
  in
  let scope = Scope.create ~flatten_design:true () in
  let sim = Sim.create (Dvi_tx_x2.create ~mode ~pixel scope) in
  let i = Cyclesim.inputs sim
  and o = Cyclesim.outputs sim in
  i.pixel_clear := Bits.vdd;
  i.sclk_clear := Bits.vdd;
  Cyclesim.cycle sim;
  i.pixel_clear := Bits.gnd;
  i.sclk_clear := Bits.gnd;
  let lanes = Array.init 4 ~f:(fun _ -> Queue.create ()) in
  let underflow = ref false in
  let cycles = (5 * ht * vt * frames / 2) + 200 in
  for c = 0 to cycles - 1 do
    i.pixel_enable := Bits.of_bool enable_pattern.((c + phase) % 5);
    Cyclesim.cycle sim;
    let q = Bits.to_int !(o.q) in
    for k = 0 to 3 do
      for b = 0 to 3 do
        Queue.enqueue lanes.(k) ((q lsr ((4 * k) + b)) land 1)
      done
    done;
    if Bits.to_bool !(o.underflow) then underflow := true
  done;
  let bits = Array.map lanes ~f:Queue.to_array in
  let n = Array.length bits.(0) in
  let word k at = List.fold (List.range 0 10) ~init:0 ~f:(fun acc b -> acc lor (bits.(k).(at + b) lsl b)) in
  (* the first bit of a clock-lane word *)
  let start =
    List.find_exn (List.range 0 (n - 10)) ~f:(fun at ->
      word 3 at = Dvi_tx.clock_symbol && word 3 (at + 10) = Dvi_tx.clock_symbol)
  in
  let symbols = (n - start) / 10 in
  let get k j = Dvi_bench.Bench.decode (word k (start + (10 * j))) in
  let clock_ok = List.for_all (List.range 0 symbols) ~f:(fun j -> word 3 (start + (10 * j)) = Dvi_tx.clock_symbol) in
  let expect p =
    let x = p % ht
    and y = p / ht % vt in
    let active = x < mode.h_active && y < mode.v_active in
    let in_pulse v lo len = v >= lo && v < lo + len in
    let hs = Bool.equal (in_pulse x (mode.h_active + mode.h_front) mode.h_sync) mode.hsync_positive
    and vs = Bool.equal (in_pulse y (mode.v_active + mode.v_front) mode.v_sync) mode.vsync_positive in
    active, x, hs, vs
  in
  let ok_at j p =
    let active, x, hs, vs = expect p in
    if active
    then (
      let r, g, b = Colour_bars.bar_colour (x / (mode.h_active / 8)) in
      let v f = if f then 255 else 0 in
      match get 2 j, get 1 j, get 0 j with
      | Data r', Data g', Data b' -> r' = v r && g' = v g && b' = v b
      | _ -> false)
    else (
      match get 0 j, get 1 j, get 2 j with
      | ( Control { c0; c1 }
        , Control { c0 = false; c1 = false }
        , Control { c0 = false; c1 = false } ) -> Bool.equal c0 hs && Bool.equal c1 vs
      | _ -> false)
  in
  (* the first decoded symbol that is a pixel: the first whose following
     whole frame matches; then every symbol from there must match *)
  let first =
    List.find (List.range 0 (Int.min symbols (ht * vt))) ~f:(fun j0 ->
      List.for_all (List.range 0 (ht * vt)) ~f:(fun d -> j0 + d >= symbols || ok_at (j0 + d) d))
  in
  let errors, pixels =
    match first with
    | None -> -1, 0
    | Some j0 ->
      List.fold (List.range j0 symbols) ~init:(0, 0) ~f:(fun (e, px) j ->
        let p = j - j0 in
        let active, _, _, _ = expect p in
        (if ok_at j p then e else e + 1), if active then px + 1 else px)
  in
  printf "phase %d: symbols=%d clock_lane_ok=%b pixels=%d errors=%d underflow=%b\n" phase symbols
    clock_ok pixels errors !underflow
;;

let%expect_test "dvi_tx_x2 end to end, tiny mode, every phase of the 2:5 enable" =
  for phase = 0 to 4 do
    run tiny ~frames:3 ~phase
  done;
  [%expect {|
    phase 0: symbols=647 clock_lane_ok=true pixels=240 errors=0 underflow=false
    phase 1: symbols=646 clock_lane_ok=true pixels=240 errors=0 underflow=false
    phase 2: symbols=647 clock_lane_ok=true pixels=240 errors=0 underflow=false
    phase 3: symbols=646 clock_lane_ok=true pixels=240 errors=0 underflow=false
    phase 4: symbols=647 clock_lane_ok=true pixels=240 errors=0 underflow=false
    |}]
;;

let%expect_test "dvi_tx_x2 end to end, 1080p30, one frame" =
  run Video_timing.cea_1080p30 ~frames:1 ~phase:0;
  [%expect {| phase 0: symbols=2475071 clock_lane_ok=true pixels=2073668 errors=0 underflow=false |}]
;;

let%expect_test "dvi_tx_x2: red and blue swapped must fail" =
  run ~swap_red_blue:true tiny ~frames:3 ~phase:0;
  [%expect {| phase 0: symbols=647 clock_lane_ok=true pixels=0 errors=-1 underflow=false |}]
;;
