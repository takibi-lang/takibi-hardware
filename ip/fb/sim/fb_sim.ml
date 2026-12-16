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

let verilog ?(test_mode = false) ?mutation () =
  let module Circ = Circuit.With_interface (Fb.Framebuffer.I) (Fb.Framebuffer.O) in
  let scope = Scope.create ~flatten_design:false () in
  let circuit = Circ.create_exn ~name:"fb_top" (Fb.Framebuffer.hierarchical ~test_mode ?mutation ~pixel_domain:`Clock scope) in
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

(* cdc-tally BUILD SEEDS: the verdict of cdc_sim.sh (#46 slice 3). The
   baseline must finish every seed with no failure and pass the structural
   check of its own crossings; each control must fail for the rule it
   names: a simulated control in at least one seed with that rule (its
   other rules are listed; under 8 of the seeds it is marked WEAK), a
   structural one with a cdc_check failure naming the signal (the
   baseline has none). *)
type expect =
  | Sim of string (* the rule in tb_cdc.v's FAIL lines *)
  | Struct of string (* a substring of a new cdc_check failure *)

let controls =
  [ "a", "req_one_stage", Struct "copy_req"
  ; "b", "binary_frame", Sim "gray-counter"
  ; "c", "vblank_one_ff", Struct "vblank"
  ; "d", "vblank_from_comparator", Struct "vblank"
  ; "e", "no_ack_wait", Sim "stale-copy"
  ; "f", "snap_misses_write", Sim "stale-copy"
  ; "g", "write_through_always", Sim "torn-frame"
  ; "h", "raw_reset", Sim "reset-window"
  ; "i", "raw_copy_ack", Struct "copy_ack"
  ; "j", "live_shadow", Sim "torn-frame"
  ; "k", "no_write_through", Sim "stale-copy"
  ]
;;

let weak_below = 8

(* per seed: finished, and the rules of its FAIL lines *)
let sim_logs build name seeds =
  List.init seeds ~f:(fun k ->
    let file = Printf.sprintf "%s/sim/%s/log/%d.txt" build name (k + 1) in
    let lines = if Stdlib.Sys.file_exists file then In_channel.read_lines file else [] in
    let done_ = List.exists lines ~f:(String.is_prefix ~prefix:"DONE ") in
    let rules =
      List.filter_map lines ~f:(fun l ->
        match String.chop_prefix l ~prefix:"FAIL rule=" with
        | Some rest -> Some (List.hd_exn (String.split rest ~on:' '))
        | None -> None)
      |> List.dedup_and_sort ~compare:String.compare
    in
    done_, rules)
;;

let struct_failures build name =
  let lines = In_channel.read_lines (Printf.sprintf "%s/struct/%s/report.txt" build name) in
  let rec after = function
    | [] -> []
    | l :: rest when String.is_prefix l ~prefix:"FAIL: " -> rest
    | _ :: rest -> after rest
  in
  List.filter (after lines) ~f:(String.is_prefix ~prefix:"  ")
;;

let cdc_tally build seeds =
  let ok = ref true in
  let bad fmt = Printf.ksprintf (fun s -> ok := false; print_endline s) fmt in
  let base = sim_logs build "baseline" seeds in
  let unfinished = List.count base ~f:(fun (d, _) -> not d) in
  let failing = List.count base ~f:(fun (_, r) -> not (List.is_empty r)) in
  printf "baseline: %d seeds, %d unfinished, %d with failures\n" seeds unfinished failing;
  if unfinished + failing > 0 then bad "FAIL cdc-sim: the baseline is not clean";
  let base_struct = struct_failures build "baseline" in
  if not (List.is_empty base_struct)
  then bad "FAIL cdc-sim: the baseline fails the structural check (%d)" (List.length base_struct);
  (* B-0064: the memories must be there, each read in the pixel domain;
     a test build that loses one (as the test mode once lost the pixel
     memory) would pass the other checks with less to check *)
  let report = In_channel.read_lines (build ^ "/struct/baseline/report.txt") in
  List.iter [ "palette_ram"; "fb_mem" ] ~f:(fun m ->
    let n =
      List.count report ~f:(fun l ->
        String.is_substring l ~substring:m
        && String.is_substring l ~substring:"read asynchronously in clock pixel_clock")
    in
    printf "baseline dual-clock RAM cells %s: %d\n" m n;
    if n = 0 then bad "FAIL cdc-sim: the baseline has no dual-clock %s read in the pixel domain" m);
  printf "%-2s %-24s %-14s %s\n" "" "control" "rule" "caught";
  List.iter controls ~f:(fun (letter, name, expect) ->
    match expect with
    | Sim rule ->
      let logs = sim_logs build name seeds in
      let caught = List.count logs ~f:(fun (_, r) -> List.mem r rule ~equal:String.equal) in
      let others =
        List.concat_map logs ~f:snd
        |> List.filter ~f:(fun r -> not (String.equal r rule))
        |> List.sort_and_group ~compare:String.compare
        |> List.map ~f:(fun g -> Printf.sprintf "%s %d" (List.hd_exn g) (List.length g))
      in
      printf "%-2s %-24s %-14s %d/%d%s%s\n" letter name rule caught seeds
        (if caught > 0 && caught < weak_below then " WEAK" else "")
        (if List.is_empty others then "" else "; other rules: " ^ String.concat ~sep:", " others);
      if caught = 0
      then
        bad "FAIL cdc-sim: control %s (%s) %s" letter name
          (if List.is_empty others then "was not caught" else "failed only for the wrong reason")
    | Struct signal ->
      let fresh =
        struct_failures build name
      in
      let named = List.filter fresh ~f:(String.is_substring ~substring:signal) in
      printf "%-2s %-24s %-14s %s\n" letter name ("cdc_check:" ^ signal)
        (match named with
         | l :: _ -> "caught:" ^ l
         | [] -> Printf.sprintf "not caught (%d other new failures)" (List.length fresh));
      if List.is_empty named then bad "FAIL cdc-sim: control %s (%s) not caught structurally" letter name);
  if not !ok then Stdlib.exit 1;
  printf "PASS cdc-sim: %d seeds clean, %d controls caught\n" seeds (List.length controls)
;;

let () =
  match Sys.get_argv () with
  | [| _; "verilog" |] -> verilog ()
  | [| _; "verilog"; "--test-mode" |] -> verilog ~test_mode:true ()
  | [| _; "verilog"; "--test-mode"; "--mutation"; m |] ->
    (match Fb.Framebuffer.Mutation.of_name m with
     | Some mutation -> verilog ~test_mode:true ~mutation ()
     | None ->
       eprintf "fb_sim: unknown mutation %s\n" m;
       Stdlib.exit 2)
  | [| _; "cdc-tally"; build; seeds |] -> cdc_tally build (Int.of_string seeds)
  | [| _; "mutations" |] ->
    List.iter Fb.Framebuffer.Mutation.all ~f:(fun m -> print_endline (Fb.Framebuffer.Mutation.name m))
  | [| _; "check"; trace |] -> check trace
  | _ ->
    eprintf "usage: fb_sim.exe verilog [--test-mode [--mutation M]] | mutations | check TRACE | cdc-tally BUILD SEEDS\n";
    Stdlib.exit 2
;;
