(* Timing of the clock crossings on the routed design (issue #46, slice 2).

   What nextpnr-ecp5 0.11 can constrain: each clock's period (from --freq,
   the LPF FREQUENCY of a pin and the periods it derives through a PLL).
   It does not relate two outputs of one PLL (soc_i9 FB=1: the pixel ->
   bit clock path is reported as a cross-domain path), and its SDC reader
   takes only create_clock and set_false_path, which it ignores ("does not
   do anything (yet)", the binary's own message). Every path between two
   clocks is therefore an unconstrained "cross-domain path": nextpnr
   neither optimises it nor fails on it, and its report (--report) keeps
   the worst path of each launch -> capture pair.

   This check reads that report next to the structural check's clock pairs
   (Cdc_check.report.clock_pairs) and turns it into a constraint:

   - Every cross-domain path between two clocks in the report must be a
     pair the structural check found; one it does not know was ignored by
     both (FAIL).
   - Every pair the structural check found must be reported as a
     cross-domain path between two nextpnr clocks with a period: a pair
     without one is not bounded, and a pair nextpnr does not report was
     timed some other way or dropped (FAIL).
   - The worst path of every pair must fit the shorter of the two clock
     periods. For a related pair (one PLL, same phase setting, integer
     ratio) this is the setup check nextpnr does not make: every edge of
     the slower clock is an edge of the faster one, so the next capture
     edge comes one faster period after the launch. For an unrelated pair
     (a synchroniser or a handshake capture) it is the usual
     datapath-only maximum delay: it keeps the skew between the bits of a
     Gray-coded register below one source period and lets a handshake's
     data settle long before its synchronised qualifier arrives.

   Not included: the skew between the two clock networks (the report's
   path starts at the launching flop's clock pin) and hold on related
   pairs; paths to and from I/O ('<async>'), which need I/O timing that
   nextpnr-ecp5 does not take, are listed only. *)
open! Base

type pair =
  { launch : string
  ; capture : string
  ; related : bool
  ; delay_ns : float
  ; budget_ns : float
  }

type result =
  { pairs : pair list
  ; io_paths : (string * string * float) list
  ; failures : string list
  }

let field k = function
  | `Object kv -> List.Assoc.find kv ~equal:String.equal k
  | _ -> None
;;

let num = function
  | `Number s -> Float.of_string s
  | _ -> 0.
;;

let str = function
  | `String s -> s
  | _ -> ""
;;

(* nextpnr's name of a clock net -> the netlist's: it prefixes a promoted
   global ("$glbnet$board._33") and renames a pin's input buffer output
   ("clk$TRELLIS_IO_IN", a clock straight from a pin). *)
let netlist_name net =
  String.chop_prefix_if_exists net ~prefix:"$glbnet$"
  |> String.chop_suffix_if_exists ~suffix:"$TRELLIS_IO_IN"
;;

(* "posedge $glbnet$board._33" -> "board._33"; "<async>" -> None. *)
let clock_of_endpoint s =
  match String.lsplit2 s ~on:' ' with
  | Some (_, net) -> Some (netlist_name net)
  | None -> None
;;

let check (nl : Cdc_check.netlist) (r : Cdc_check.report) report_text =
  let failures = ref [] in
  let fail fmt = Printf.ksprintf (fun s -> failures := s :: !failures) fmt in
  (* Net name (any alias, as Cdc_check.parse labels it) -> bit. *)
  let bit_of_name = Hashtbl.create (module String) in
  Hashtbl.iteri nl.names ~f:(fun ~key ~data ->
    List.iter data ~f:(fun l ->
      Hashtbl.set bit_of_name ~key:(String.chop_prefix_if_exists l ~prefix:"~") ~data:key));
  let json = Jsonaf.of_string report_text in
  (* nextpnr clock -> (bit, period in ns). *)
  let clocks = Hashtbl.create (module String) in
  (match field "fmax" json with
   | Some (`Object kv) ->
     List.iter kv ~f:(fun (name, v) ->
       let net = netlist_name name in
       match Hashtbl.find bit_of_name net, Option.map (field "constraint" v) ~f:num with
       | Some b, Some mhz when Float.(mhz > 0.) -> Hashtbl.set clocks ~key:net ~data:(b, 1000. /. mhz)
       | None, _ -> fail "nextpnr clock %s is not a net of the netlist" net
       | Some _, _ -> fail "nextpnr clock %s has no period" net)
   | _ -> fail "the nextpnr report has no fmax section");
  let by_bit = Hashtbl.create (module Int) in
  Hashtbl.iteri clocks ~f:(fun ~key ~data:(b, p) -> Hashtbl.set by_bit ~key:b ~data:(key, p));
  let cdc = Hashtbl.Poly.of_alist_exn r.clock_pairs in
  let seen = Hashtbl.Poly.create () in
  let pairs = ref [] in
  let io_paths = ref [] in
  (match field "critical_paths" json with
   | Some (`Array l) ->
     List.iter l ~f:(fun p ->
       let from = Option.value_map (field "from" p) ~default:"" ~f:str in
       let to_ = Option.value_map (field "to" p) ~default:"" ~f:str in
       let delay =
         match field "path" p with
         | Some (`Array steps) ->
           List.sum (module Float) steps ~f:(fun s -> Option.value_map (field "delay" s) ~default:0. ~f:num)
         | _ -> 0.
       in
       match clock_of_endpoint from, clock_of_endpoint to_ with
       | Some a, Some b when String.equal a b -> () (* one clock: timed by nextpnr *)
       | Some a, Some b ->
         (match Hashtbl.find clocks a, Hashtbl.find clocks b with
          | Some (la, pa), Some (lb, pb) ->
            Hashtbl.set seen ~key:(la, lb) ~data:();
            (match Hashtbl.find cdc (la, lb) with
             | None ->
               fail "cross-domain path %s -> %s (%.2f ns) is not a crossing the structural check found" a b
                 delay
             | Some related ->
               let budget = Float.min pa pb in
               pairs
               := { launch = Cdc_check.bit_name nl la
                  ; capture = Cdc_check.bit_name nl lb
                  ; related
                  ; delay_ns = delay
                  ; budget_ns = budget
                  }
                  :: !pairs;
               if Float.(delay > budget)
               then
                 fail "%s path %s -> %s: %.2f ns exceeds %.2f ns"
                   (if related then "related-clock" else "crossing")
                   a b delay budget)
          | _ -> fail "cross-domain path %s -> %s between clocks without a period" a b)
       | _ -> io_paths := (from, to_, delay) :: !io_paths)
   | _ -> fail "the nextpnr report has no critical_paths section");
  List.iter r.clock_pairs ~f:(fun ((l, c), _) ->
    let name b = Cdc_check.bit_name nl b in
    match Hashtbl.find by_bit l, Hashtbl.find by_bit c with
    | Some _, Some _ ->
      if not (Hashtbl.mem seen (l, c))
      then fail "crossing %s -> %s has no cross-domain path in the nextpnr report" (name l) (name c)
    | _ -> fail "crossing %s -> %s: a clock without a nextpnr period" (name l) (name c));
  { pairs = List.rev !pairs; io_paths = List.rev !io_paths; failures = List.rev !failures }
;;

let print_result r =
  Stdio.printf "clock crossings on the routed design: %d\n" (List.length r.pairs);
  List.iter r.pairs ~f:(fun p ->
    Stdio.printf "  %s -> %s (%s): %.2f ns of %.2f ns\n" p.launch p.capture
      (if p.related then "related" else "synchronised")
      p.delay_ns p.budget_ns);
  Stdio.printf "I/O paths (listed, not bounded): %d\n" (List.length r.io_paths);
  List.iter r.io_paths ~f:(fun (a, b, d) -> Stdio.printf "  %s -> %s: %.2f ns\n" a b d);
  Stdio.printf "FAIL: %d\n" (List.length r.failures);
  List.iter r.failures ~f:(fun f -> Stdio.printf "  %s\n" f)
;;
