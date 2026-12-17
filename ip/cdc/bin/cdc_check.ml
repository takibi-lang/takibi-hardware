(* cdc_check.exe NETLIST.json [--io-sync PIN]... [--related PIN,PIN]... [--allow-test-build]
   [--pnr-report REPORT.json]: the
   structural CDC check (#46). --io-sync names a top input port (its exact name, any bit)
   that is synchronous to the clock of the flop that captures it, an
   interface timed by its I/O constraints (SDRAM data). Exit 1 on a
   crossing outside the approved shapes. --related declares two top clock
   input pins to come from one PLL in phase (a block checked without its
   PLL). Exit 1 also on a test build (the
   framebuffer's test video mode or a planted CDC fault, marked by a kept
   flop named cdc_test_build) unless --allow-test-build (cdc-sim's
   controls). --pnr-report adds slice 2 (Cdc.Pnr_timing): nextpnr's --report
   of the routed netlist must show every clock crossing as a cross-domain
   path within the shorter clock period, and no other. *)
let () =
  let allow_test_build = ref false in
  let related = ref [] in
  let pnr_report = ref None in
  let rec parse_args acc = function
    | "--io-sync" :: p :: rest -> parse_args (p :: acc) rest
    | "--related" :: pair :: rest ->
      (match String.split_on_char ',' pair with
       | [ a; b ] -> related := (a, b) :: !related
       | _ ->
         Printf.eprintf "cdc_check: --related takes PIN,PIN\n";
         exit 2);
      parse_args acc rest
    | "--pnr-report" :: f :: rest ->
      pnr_report := Some f;
      parse_args acc rest
    | "--allow-test-build" :: rest ->
      allow_test_build := true;
      parse_args acc rest
    | [] -> List.rev acc
    | a :: _ ->
      Printf.eprintf "cdc_check: unexpected argument %s\n" a;
      exit 2
  in
  match Array.to_list Sys.argv with
  | _ :: json :: rest ->
    let io_sync = parse_args [] rest in
    let text = In_channel.with_open_bin json In_channel.input_all in
    if Cdc.Cdc_check.is_test_build text && not !allow_test_build
    then (
      Printf.printf
        "FAIL cdc-check: %s: a test build (cdc_test_build: the framebuffer's test video \
         mode or a planted CDC fault) must not be synthesised for a design\n"
        json;
      exit 1);
    let nl = Cdc.Cdc_check.parse text in
    let r = Cdc.Cdc_check.check ~io_sync ~related_pins:!related nl in
    Cdc.Cdc_check.print_report r;
    if r.failures <> []
    then (
      Printf.printf "FAIL cdc-check: %s: %d crossing(s) outside the approved shapes\n" json
        (List.length r.failures);
      exit 1)
    else
      Printf.printf
        "PASS cdc-check: %s: %d sequential inputs, %d synchroniser(s), %d handshake \
         capture(s), %d dual-clock RAM(s)\n"
        json r.checked_pins (List.length r.syncs) (List.length r.handshakes)
        (List.length r.dual_clock_rams);
    Option.iter (fun f ->
      let t = Cdc.Pnr_timing.check nl r (In_channel.with_open_bin f In_channel.input_all) in
      Cdc.Pnr_timing.print_result t;
      if t.failures <> []
      then (
        Printf.printf "FAIL cdc-timing: %s: %d finding(s)\n" f (List.length t.failures);
        exit 1)
      else Printf.printf "PASS cdc-timing: %s: %d clock crossing(s) within their bound\n" f
          (List.length t.pairs))
      !pnr_report
  | _ ->
    prerr_endline "usage: cdc_check.exe NETLIST.json [--io-sync PIN]... [--related PIN,PIN]... [--allow-test-build] [--pnr-report REPORT.json]";
    exit 2
;;
