(* Controls for the place-and-route timing check of the clock crossings
   (issue #46, slice 2, Cdc.Pnr_timing). One two-clock design, a flag of
   clock a synchronised into clock b, is synthesised with Yosys; the
   first control places and routes it with nextpnr-ecp5 and checks the real
   report (so the report format the check relies on is the toolchain's).
   The others give the check hand-written reports, each planting one way a
   crossing can escape: too slow, unknown to the structural check, or
   missing from the report. *)
open! Base
open! Hardcaml
open Signal

let dir = "pnr_controls"

let synth () =
  let clk_a = input "clk_a" 1 in
  let clk_b = input "clk_b" 1 in
  let din = input "din" 1 in
  (* A toggle, so that clock a has a path of its own and nextpnr reports
     its period. *)
  let flag = reg_fb (Reg_spec.create ~clock:clk_a ()) ~width:1 ~f:(fun d -> d ^: din) -- "flag" in
  let rb = Reg_spec.create ~clock:clk_b () in
  let s1 = reg rb flag -- "flag_s1" in
  let s2 = reg rb s1 -- "flag_s2" in
  ignore (Stdlib.Sys.command ("mkdir -p " ^ dir) : int);
  let circuit = Circuit.create_exn ~name:"pnr_sync" [ output "o" s2 ] in
  let v = dir ^ "/pnr_sync.v" and json = dir ^ "/pnr_sync.json" in
  Rtl.output ~output_mode:(To_file v) Verilog circuit;
  let cmd = Printf.sprintf "yosys -q -p 'synth_ecp5 -top pnr_sync -json %s' %s" json v in
  if Stdlib.Sys.command cmd <> 0 then failwith cmd;
  Cdc.Cdc_check.parse (Stdio.In_channel.read_all json)
;;

let nl = lazy (synth ())

let run ?(related_pins = []) report =
  let nl = Lazy.force nl in
  let r = Cdc.Cdc_check.check ~io_sync:[ "din" ] ~related_pins nl in
  let t = Cdc.Pnr_timing.check nl r report in
  List.iter t.pairs ~f:(fun p ->
    Stdio.printf "%s -> %s %s, bound %.1f ns\n" p.launch p.capture
      (if p.related then "related" else "synchronised")
      p.budget_ns);
  List.iter t.failures ~f:(fun f -> Stdio.printf "FAIL %s\n" f);
  if List.is_empty t.failures then Stdio.print_endline "PASS"
;;

(* A report as nextpnr writes it: clocks with their constraint in MHz, and
   critical paths whose steps carry delays. *)
let report ?(fmax = [ "clk_a", 100.; "clk_b", 50. ]) paths =
  let clocks =
    List.map fmax ~f:(fun (c, mhz) ->
      Printf.sprintf {|"$glbnet$%s": {"achieved": 300.0, "constraint": %g}|} c mhz)
  in
  let paths =
    List.map paths ~f:(fun (a, b, delay) ->
      Printf.sprintf
        {|{"from": "posedge $glbnet$%s", "to": "posedge $glbnet$%s", "path": [{"delay": %g, "type": "clk-to-q"}, {"delay": 0.5, "type": "routing"}]}|}
        a b delay)
  in
  Printf.sprintf {|{"fmax": {%s}, "critical_paths": [%s], "utilization": {}}|}
    (String.concat ~sep:", " clocks) (String.concat ~sep:", " paths)
;;

let%expect_test "the real nextpnr report of a synchronised crossing passes" =
  ignore (Lazy.force nl : Cdc.Cdc_check.netlist);
  let cmd =
    Printf.sprintf
      "nextpnr-ecp5 -q --45k --package CABGA381 --speed 6 --freq 100 --lpf-allow-unconstrained \
       --json %s/pnr_sync.json --report %s/report.json -l %s/nextpnr.log --textcfg %s/out.config \
       2>/dev/null"
      dir dir dir dir
  in
  if Stdlib.Sys.command cmd <> 0 then failwith cmd;
  run (Stdio.In_channel.read_all (dir ^ "/report.json"));
  [%expect {|
    clk_a -> clk_b synchronised, bound 10.0 ns
    PASS
    |}]
;;

let%expect_test "planted reports are refused" =
  (* Within the shorter period (10 ns at 100 MHz). *)
  run (report [ "clk_a", "clk_b", 2.0 ]);
  (* Too slow for it. *)
  run (report [ "clk_a", "clk_b", 10.0 ]);
  (* A related pair gets the same bound: the setup check nextpnr leaves out. *)
  run ~related_pins:[ "clk_a", "clk_b" ] (report [ "clk_a", "clk_b", 10.0 ]);
  (* A path the structural check does not know (b -> a). *)
  run (report [ "clk_a", "clk_b", 2.0; "clk_b", "clk_a", 2.0 ]);
  (* The crossing missing from the report. *)
  run (report []);
  (* A clock without a period: its crossing has no bound. *)
  run (report ~fmax:[ "clk_a", 100. ] [ "clk_a", "clk_b", 2.0 ]);
  [%expect
    {|
    clk_a -> clk_b synchronised, bound 10.0 ns
    PASS
    clk_a -> clk_b synchronised, bound 10.0 ns
    FAIL crossing path clk_a -> clk_b: 10.50 ns exceeds 10.00 ns
    clk_a -> clk_b related, bound 10.0 ns
    FAIL related-clock path clk_a -> clk_b: 10.50 ns exceeds 10.00 ns
    clk_a -> clk_b synchronised, bound 10.0 ns
    FAIL cross-domain path clk_b -> clk_a (2.50 ns) is not a crossing the structural check found
    FAIL crossing clk_a -> clk_b has no cross-domain path in the nextpnr report
    FAIL cross-domain path clk_a -> clk_b between clocks without a period
    FAIL crossing clk_a -> clk_b: a clock without a nextpnr period
    |}]
;;
