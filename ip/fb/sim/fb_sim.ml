(* S2 of the framebuffer (takibi #1628) with the real clock ratio, in
   Icarus Verilog (tb_fb.v):

     fb_sim.exe verilog       the framebuffer as module fb_top
     fb_sim.exe check TRACE   decode tb_fb.v's trace (d0 d1 pixel_enable per
                              pixel clock) with Dvi_bench and compare frame
                              0 (black) and frame 1 (the image) with
                              Fb_model, then the same trace against the
                              flipped nibble order, which must fail *)
open! Base
open! Hardcaml
open Stdio
module C = Fb.Fb_contract

let verilog () =
  let module Circ = Circuit.With_interface (Fb.Framebuffer.I) (Fb.Framebuffer.O) in
  let scope = Scope.create ~flatten_design:false () in
  let circuit = Circ.create_exn ~name:"fb_top" (Fb.Framebuffer.hierarchical ~pixel_domain:`Clock scope) in
  Rtl.output ~database:(Scope.circuit_database scope) ~output_mode:(To_channel stdout) Verilog circuit
;;

let g = C.stage1

(* The contents tb_fb.v writes. *)
let model () =
  let m = Fb.Fb_model.create g in
  for k = 0 to 15 do
    m.palette.(k) <- ((k * 0x1f3d5b) + 0x0a0b0c) land 0xffffff
  done;
  for w = 0 to (C.size g / 4) - 1 do
    let v = (w * 2654435761) land 0xffffffff in
    for b = 0 to 3 do
      Bytes.set m.mem ((4 * w) + b) (Char.of_int_exn ((v lsr (8 * b)) land 0xff))
    done
  done;
  m
;;

let check trace =
  let lines = Array.of_list (In_channel.read_lines trace) in
  let d0 = ref (Bits.zero 4)
  and d1 = ref (Bits.zero 4)
  and pe = ref Bits.gnd
  and clear = ref Bits.gnd in
  let idx = ref (-1) in
  let load () =
    match String.split lines.(!idx) ~on:' ' with
    | [ a; b; c ] ->
      d0 := Bits.of_int ~width:4 (Int.of_string ("0x" ^ a));
      d1 := Bits.of_int ~width:4 (Int.of_string ("0x" ^ b));
      pe := Bits.of_bool (String.equal c "1")
    | _ -> failwith "bad trace line"
  in
  (* capture_ports cycles once for its clear pulse: the first line is the
     state after that *)
  let cycle () =
    Int.incr idx;
    load ()
  in
  let lanes =
    Array.map
      (Dvi_bench.Bench.capture_ports
         ~clear
         ~d0
         ~d1
         ~pixel_enable:pe
         ~cycle
         ~cycles:(Array.length lines - 1))
      ~f:Array.of_list
  in
  let mode = Fb.Framebuffer.mode in
  let ht = Dvi.Video_timing.h_total mode
  and vt = Dvi.Video_timing.v_total mode in
  let m = model () in
  (* With separate pixel and bit clocks the first load's place relative
     to the raster depends on the clocks' phase at reset: take the symbol
     offset (a constant near Dvi_tx.latency + pixel_latency, reported)
     that decodes best *)
  let compare_at ~offset ~nibble_order =
    let errors = Array.create ~len:2 0
    and pixels = Array.create ~len:2 0 in
    for j = offset to Array.length lanes.(0) - 1 do
      let p = j - offset in
      let x = p % ht
      and y = p / ht % vt
      and f = p / (ht * vt) in
      if f < 2 && x < g.width && y < g.height
      then (
        m.enable <- f = 1;
        pixels.(f) <- pixels.(f) + 1;
        let want = Fb.Fb_model.pixel ~nibble_order g m ~x ~y in
        let got =
          match Array.map [| 2; 1; 0 |] ~f:(fun k -> Dvi_bench.Bench.decode lanes.(k).(j)) with
          | [| Data r; Data gr; Data b |] -> Some ((r lsl 16) lor (gr lsl 8) lor b)
          | _ -> None
        in
        if not (Option.equal Int.equal got (Some want)) then errors.(f) <- errors.(f) + 1)
    done;
    errors, pixels
  in
  let errs o =
    let e, _ = compare_at ~offset:o ~nibble_order:`Low_first in
    e.(0) + e.(1)
  in
  let offset =
    Option.value_exn
      (List.min_elt (List.range 0 12) ~compare:(fun a b -> Int.compare (errs a) (errs b)))
  in
  let compare = compare_at ~offset in
  printf "symbol offset %d (Dvi_tx.latency + pixel_latency = %d)\n" offset
    (Dvi.Dvi_tx.latency + Fb.Framebuffer.pixel_latency);
  let e, p = compare ~nibble_order:`Low_first in
  let wrong, _ = compare ~nibble_order:`High_first in
  printf
    "frame 0: %d pixels, %d errors; frame 1: %d pixels, %d errors; flipped nibble order: %d errors\n"
    p.(0)
    e.(0)
    p.(1)
    e.(1)
    wrong.(1);
  if p.(1) <> g.width * g.height || e.(0) + e.(1) <> 0 || wrong.(1) = 0
  then (
    print_endline "FAIL fb S2";
    Stdlib.exit 1);
  print_endline "PASS fb S2"
;;

let () =
  match Sys.get_argv () with
  | [| _; "verilog" |] -> verilog ()
  | [| _; "check"; trace |] -> check trace
  | _ ->
    eprintf "usage: fb_sim.exe verilog | check TRACE\n";
    Stdlib.exit 2
;;
