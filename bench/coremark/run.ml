(* CoreMark on the i9 MCU (issue #75): simulate an image, and check a report.

     run.exe sim perf|valid IMAGE    run the image (built by build.sh with few
                                     iterations) on the pipelined i9 MCU in
                                     Cyclesim, in lockstep with the golden
                                     model, then check its report. For CPI
                                     only: too short for a score, and says so.
     run.exe board perf|valid LOG WALL
                                     check a UART capture from the board: a
                                     reportable run (at least 10 s, every CRC
                                     right, "Correct operation validated")
                                     whose time agrees with WALL, the host's
                                     seconds for it (scripts/uart_capture.sh):
                                     a wrong clock or a wrapped counter fails.

   Both exit 1 on a wrong or missing CRC. The expected CRCs are CoreMark's
   published ones for 2000 bytes (core_main.c's tables), checked here again
   so that a report cut short or a silent benchmark cannot pass. *)
open! Base
open Stdio
module Sim = Hardcaml.Cyclesim.With_interface (Mcu.I) (Mcu.O)
module Bench = Mcu_bench.Bench

let fail fmt = Printf.ksprintf (fun s -> eprintf "FAIL coremark: %s\n" s; Stdlib.exit 1) fmt

let expected_crcs = function
  | `Perf -> [ "seedcrc", "0xe9f5"; "[0]crclist", "0xe714"; "[0]crcmatrix", "0x1fd7"; "[0]crcstate", "0x8e3a" ]
  | `Valid -> [ "seedcrc", "0x18f2"; "[0]crclist", "0xe3c1"; "[0]crcmatrix", "0x0747"; "[0]crcstate", "0x8d84" ]
;;

(* "name    : value" lines of CoreMark's report *)
let field lines name =
  match
    List.filter_map lines ~f:(fun l ->
      match String.lsplit2 l ~on:':' with
      | Some (k, v) when String.equal (String.strip k) name -> Some (String.strip v)
      | _ -> None)
  with
  | [ v ] -> v
  | l -> fail "%d %S lines in the report, expected 1" (List.length l) name
;;

let too_short = "ERROR! Must execute for at least 10 secs for a valid result!"

let check ?wall kind text =
  let reportable = Option.is_some wall in
  (* The board's first line follows a NUL: the UART line is low while the
     FPGA is reconfigured (B-0075). *)
  let text = String.lstrip text ~drop:(Char.equal '\000') in
  let lines = String.split_lines text |> List.map ~f:String.strip in
  let has l = List.mem lines l ~equal:String.equal in
  if not (has "coremark: done") then fail "the run did not finish";
  List.iter (expected_crcs kind) ~f:(fun (name, want) ->
    let got = field lines name in
    if not (String.equal got want) then fail "%s is %s, expected %s" name got want);
  List.iter lines ~f:(fun l ->
    if String.is_substring l ~substring:"ERROR!" && (reportable || not (String.equal l too_short))
    then fail "%s" l);
  if reportable
     && not
          (has "Correct operation validated. See README.md for run and reporting rules."
           && not (has "Errors detected"))
  then fail "CoreMark did not validate the run";
  let scan fmt f =
    match
      List.find_map lines ~f:(fun l ->
        try Some (Stdlib.Scanf.sscanf l fmt f) with
        | _ -> None)
    with
    | Some r -> r
    | None -> fail "a port layer line is missing"
  in
  let mhz, iterations = scan "coremark: start clock_mhz=%d iterations=%d" (fun a b -> a, b) in
  let cycles, instret = scan "coremark: cycles=%d instret=%d" (fun a b -> a, b) in
  if Int.of_string (field lines "Iterations") <> iterations then fail "iteration counts differ";
  if Int.of_string (field lines "Total ticks") <> cycles then fail "tick counts differ";
  let f = Float.of_int in
  let secs = f cycles /. (f mhz *. 1e6) in
  let per_mhz = f iterations *. 1e6 /. f cycles in
  printf
    "%s: iterations=%d cycles=%d instret=%d CPI=%.3f cycles/iteration=%.0f CRCs ok\n"
    (match kind with `Perf -> "performance run" | `Valid -> "validation run")
    iterations cycles instret (f cycles /. f instret) (f cycles /. f iterations);
  match wall with
  | None -> print_endline "simulation, for CPI comparison only: not a reportable CoreMark score"
  | Some wall ->
    if Float.( < ) secs 10. then fail "%.3f s is below 10 s" secs;
    if Float.( > ) (Float.abs (wall -. secs)) (0.02 *. secs)
    then fail "the board counted %.3f s, the host %.2f s" secs wall;
    printf
      "time=%.3f s at %d MHz (host clock %.2f s), crcfinal=%s\n"
      secs mhz wall (field lines "[0]crcfinal");
    (match kind with
     | `Valid -> ()
     | `Perf -> printf "CoreMark %.3f, CoreMark/MHz %.4f\n" (per_mhz *. f mhz) per_mhz)
;;

let simulate image =
  let sim = Sim.create (Bench.create Bench.i9 (Hardcaml.Scope.create ~flatten_design:true ())) in
  let r =
    Bench.run Bench.i9 sim ~image:(Bench.firmware image) ~input:"" ~cycles:20_000_000 ()
  in
  Option.iter r.mismatch ~f:(fun m -> print_string r.output; fail "%s" m);
  if Option.is_none r.trap then fail "no end within %d cycles" r.cycles;
  r.output
;;

let () =
  let kind = function
    | "perf" -> `Perf
    | "valid" -> `Valid
    | k -> fail "perf or valid, not %s" k
  in
  match Sys.get_argv () with
  | [| _; "sim"; k; image |] ->
    let text = simulate image in
    print_string (String.filter text ~f:(fun c -> not (Char.equal c '\r')));
    check (kind k) ("\000" ^ text) (* as a board capture starts *)
  | [| _; "board"; k; log; wall |] ->
    check ~wall:(Float.of_string wall) (kind k) (In_channel.read_all log)
  | _ -> fail "usage: run.exe sim perf|valid IMAGE | run.exe board perf|valid LOG WALL"
;;
