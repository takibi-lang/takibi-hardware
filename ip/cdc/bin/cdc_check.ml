(* cdc_check.exe NETLIST.json [--io-sync PIN]...: the structural CDC check
   (#46). --io-sync names an input pin (by substring) that is synchronous
   to the clock of the flop that captures it, an interface timed by its
   I/O constraints (SDRAM data). Exit 1 on a crossing outside the approved
   shapes. *)
let () =
  let rec parse_args acc = function
    | "--io-sync" :: p :: rest -> parse_args (p :: acc) rest
    | [] -> List.rev acc
    | a :: _ ->
      Printf.eprintf "cdc_check: unexpected argument %s\n" a;
      exit 2
  in
  match Array.to_list Sys.argv with
  | _ :: json :: rest ->
    let io_sync = parse_args [] rest in
    let r =
      Cdc.Cdc_check.check ~io_sync
        (Cdc.Cdc_check.parse (In_channel.with_open_bin json In_channel.input_all))
    in
    Cdc.Cdc_check.print_report r;
    if r.failures <> []
    then (
      Printf.printf "FAIL cdc-check: %s: %d crossing(s) outside the approved shapes\n" json
        (List.length r.failures);
      exit 1)
    else
      Printf.printf
        "PASS cdc-check: %s: %d sequential inputs, %d synchroniser(s), %d handshake \
         capture(s), %d dual-clock block RAM(s)\n"
        json r.checked_pins (List.length r.syncs) (List.length r.handshakes)
        (List.length r.dual_clock_rams)
  | _ ->
    prerr_endline "usage: cdc_check.exe NETLIST.json [--io-sync PIN]...";
    exit 2
;;
