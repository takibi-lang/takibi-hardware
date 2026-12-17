(* Structural clock-domain-crossing check over a Yosys ECP5 netlist
   (issue #46, slice 1).

   Every flip-flop, block RAM port and DDR output register belongs to the
   clock net on its clock pin (an ODDRX2F to its SCLK; ECLKSYNCB and
   CLKDIVF outputs are clock nets of their own, not related to the PLL's,
   #48). Asynchronous sources are their own domains:
   each input pin (TRELLIS_IO O), the PLL lock, and the JTAG port's outputs
   other than JTCK (which are in the JTCK domain). The cone of every
   sequential input pin is walked back through combinational cells to
   sequential outputs; a pin whose cone holds another domain is a crossing,
   and a crossing passes only in one of these shapes:

   - [Sync]: the first flop of a two-flop synchroniser. Its data input is
     the other domain's flop output or asynchronous source itself (no logic
     in between but a one-input LUT that is a buffer or an inverter), it
     has no clock enable, and its output drives exactly one thing, the
     data input of a second flop in its own domain, on the same clock edge,
     that has no clock enable either. Several first flops fed from bits of
     one register in one clock domain form a multi-bit synchroniser, which
     passes only when that register is declared Gray-coded by its name
     ending in [_gray] (the randomized simulation of slice 3 checks the
     property itself; a name cannot). The source register must have a
     designer-given name, or its bits could not be grouped.
   - [Handshake]: a flop's data input whose cone holds exactly one bit of
     another clock domain, a plain flop output there (one bit of a data
     bus), with a synchronised qualifier: on its clock enable, which holds
     nothing of the other domain, or, when Yosys folded the hold
     multiplexer into the data input, in that cone (Fb.Framebuffer's
     shadow copy on [req]/[ack]). The checker sees that the synchronised
     signal gates the capture, not that the source holds still while it
     does; that is the protocol's argument, written beside it in the RTL.

   Listed, not crossings: outputs of one PLL whose dividers divide each
   other (an integer frequency ratio: synchronous paths, which nextpnr
   leaves untimed; Pnr_timing bounds them on the routed design, make
   cdc-timing), and input pins declared
   synchronous I/O by their whole port name (--io-sync; each such pin must
   be captured in one domain only).

   Anything else fails: an unsynchronised crossing, logic, fan-out or a
   clock-edge change between the two flops of a synchroniser, a
   synchroniser flop with an enable, a multi-bit synchroniser of a
   register not declared Gray, an asynchronous source captured by anything
   but a synchroniser, a reset (LSR) from another domain, and a
   combinational loop. Block RAMs with ports on two clocks, and
   distributed RAMs (TRELLIS_DPR16X4) written on one clock and read by
   addresses of exactly one other (dual-clock memories) are listed: each
   port's pins are checked in its own domain, a distributed RAM's read
   data belongs to its reading domain,
   and the memory array is the crossing (tearing, the framebuffer's case;
   an asynchronous FIFO's storage would also pass here, its pointers not).

   Not checked: reconvergence, two separately synchronised signals of one
   source domain combined in the destination (each arrives in its own
   cycle); a register's encoding (only its name); how a handshake
   qualifier, a synchroniser of the data's own source domain, combines
   into the clock enable (only that it reaches it).

   Cell types the checker does not know make it fail rather than guess. *)
open! Base

type domain =
  | Clock of int (* the clock net's bit *)
  | Async of string (* an input pin, the PLL lock, the JTAG port *)
[@@deriving compare, sexp_of, equal]

module Domain = struct
  module T = struct
    type t = domain [@@deriving compare, sexp_of]
  end

  include T
  include Comparator.Make (T)
end

type bit =
  | Net of int
  | Const

type cell =
  { name : string
  ; kind : string
  ; params : (string * string) list
  ; dirs : (string * string) list
  ; conns : (string * bit list) list
  }

type netlist =
  { cells : cell array
  ; names : (int, string list) Hashtbl.t (* bit -> netnames *)
  ; inputs : (int, string) Hashtbl.t (* top input port bit -> port name *)
  }

let fail fmt = Printf.ksprintf failwith fmt

let parse text =
  let field k = function
    | `Object kv -> List.Assoc.find kv ~equal:String.equal k
    | _ -> None
  in
  let obj = function `Object kv -> kv | _ -> [] in
  let str = function `String s -> s | `Number s -> s | _ -> "" in
  let bits v =
    match v with
    | `Array l ->
      List.map l ~f:(function
        | `Number n -> Net (Int.of_string n)
        | _ -> Const)
    | _ -> []
  in
  let json = Jsonaf.of_string text in
  let modules = Option.value_exn (field "modules" json) in
  let top =
    List.find_map (obj modules) ~f:(fun (_, m) ->
      match field "attributes" m with
      | Some a when Option.is_some (field "top" a) -> Some m
      | _ -> None)
    |> function
    | Some m -> m
    | None -> fail "cdc_check: no top module in the netlist"
  in
  let cells =
    List.map (obj (Option.value_exn (field "cells" top))) ~f:(fun (name, c) ->
      let get k = Option.value (field k c) ~default:(`Object []) in
      { name
      ; kind = str (Option.value_exn (field "type" c))
      ; params = List.map (obj (get "parameters")) ~f:(fun (k, v) -> k, String.strip (str v))
      ; dirs = List.map (obj (get "port_directions")) ~f:(fun (k, v) -> k, str v)
      ; conns = List.map (obj (get "connections")) ~f:(fun (k, v) -> k, bits v)
      })
    |> Array.of_list
  in
  let names = Hashtbl.create (module Int) in
  List.iter (obj (Option.value_exn (field "netnames" top))) ~f:(fun (name, n) ->
    let hidden =
      match field "hide_name" n with
      | Some (`Number "1") -> true
      | _ -> false
    in
    match field "bits" n with
    | Some (`Array l) ->
      List.iteri l ~f:(fun i b ->
        match b with
        | `Number s ->
          let label =
            if List.length l = 1 then name else Printf.sprintf "%s[%d]" name i
          in
          let label = if hidden then "~" ^ label else label in
          Hashtbl.add_multi names ~key:(Int.of_string s) ~data:label
        | _ -> ())
    | _ -> ());
  let inputs = Hashtbl.create (module Int) in
  List.iter (obj (Option.value (field "ports" top) ~default:(`Object []))) ~f:(fun (name, p) ->
    match field "direction" p, field "bits" p with
    | Some (`String ("input" | "inout")), Some (`Array l) ->
      List.iteri l ~f:(fun i b ->
        match b with
        | `Number s ->
          let label = if List.length l = 1 then name else Printf.sprintf "%s[%d]" name i in
          Hashtbl.set inputs ~key:(Int.of_string s) ~data:label
        | _ -> ())
    | _ -> ());
  { cells; names; inputs }
;;

(* The most readable name of a bit: a visible one if there is any. *)
let bit_name nl b =
  match Hashtbl.find nl.names b with
  | None | Some [] -> Printf.sprintf "bit %d" b
  | Some l ->
    (* Prefer a visible name that a designer gave (see [anonymous]). *)
    let given s =
      let leaf =
        let b = match String.rsplit2 s ~on:'[' with Some (b, _) -> b | None -> s in
        match String.rsplit2 b ~on:'.' with
        | Some (_, l) -> l
        | None -> b
      in
      not
        (String.is_prefix s ~prefix:"~"
         || String.is_prefix leaf ~prefix:"$"
         || (String.is_prefix leaf ~prefix:"_"
             && String.for_all (String.drop_prefix leaf 1) ~f:Char.is_digit))
    in
    let l =
      match List.filter l ~f:given with
      | [] -> l
      | g -> g
    in
    (match List.filter l ~f:(fun s -> not (String.is_prefix s ~prefix:"~")) with
     | [] -> List.hd_exn l
     | v -> List.min_elt v ~compare:(fun a b -> Int.compare (String.length a) (String.length b))
            |> Option.value_exn)
;;

(* A register's name without its bit index. *)
let base_name s =
  match String.rsplit2 s ~on:'[' with
  | Some (b, _) -> b
  | None -> s
;;

let param c k = List.Assoc.find c.params ~equal:String.equal k
let conn c k = List.Assoc.find c.conns ~equal:String.equal k |> Option.value ~default:[]

let conn1 c k =
  match conn c k with
  | [ b ] -> Some b
  | _ -> None
;;

(* How each cell type is read. *)
type role =
  | Comb (* every input drives every output *)
  | Seq of (string -> string option) (* input pin -> its clock pin; outputs per clock pin below *)
  | Ignore

let dp16kd_clock pin =
  (* Port A: ADA*, DIA*, CEA, OCEA, WEA, CSA*, RSTA, DOA*; likewise B. *)
  let n = String.length pin in
  let ends_port p =
    (String.is_prefix pin ~prefix:("AD" ^ p)
     || String.is_prefix pin ~prefix:("DI" ^ p)
     || String.is_prefix pin ~prefix:("DO" ^ p)
     || String.is_prefix pin ~prefix:("CS" ^ p)
     || List.mem [ "CE" ^ p; "OCE" ^ p; "WE" ^ p; "RST" ^ p ] pin ~equal:String.equal)
    && n > 0
  in
  if ends_port "A" then Some "CLKA" else if ends_port "B" then Some "CLKB" else None
;;

let role c =
  match c.kind with
  | "LUT4" | "PFUMX" | "L6MUX21" | "CCU2C" -> Comb
  | "MULT18X18D" ->
    (* Combinational only with every register bypassed. *)
    if List.for_all c.params ~f:(fun (k, v) ->
         (not (String.is_prefix k ~prefix:"REG_")) || String.equal v "NONE")
    then Comb
    else fail "cdc_check: %s: a registered MULT18X18D is not modelled" c.name
  | "TRELLIS_FF" -> Seq (fun p -> if String.equal p "CLK" then None else Some "CLK")
  | "ODDRX1F" -> Seq (fun p -> if String.equal p "SCLK" then None else Some "SCLK")
  | "ODDRX2F" ->
    (* D0..D3 are captured on SCLK; ECLK only serialises them (#48). *)
    Seq (fun p ->
      if String.equal p "SCLK" || String.equal p "ECLK" then None else Some "SCLK")
  | "DP16KD" -> Seq dp16kd_clock
  | "TRELLIS_DPR16X4" ->
    (* Writes on WCK; the read port is asynchronous (RAD -> DO), handled
       as a special case in [driver_domains]. *)
    Seq (fun p ->
      if List.mem [ "DI"; "WAD"; "WRE" ] p ~equal:String.equal then Some "WCK" else None)
  | "TRELLIS_IO" | "EHXPLLL" | "JTAGG" | "USRMCLK" | "$scopeinfo" -> Ignore
  | "ECLKSYNCB" | "CLKDIVF" ->
    (* Clock buffer and divider (#48): their outputs are clock nets, each
       its own domain; a CLKDIVF output is not treated as related to the
       PLL outputs, so crossings to it need a synchroniser or a dual-clock
       RAM. *)
    Ignore
  | k -> fail "cdc_check: cell type %s is not known to the checker" k
;;

type driver =
  { cell : int
  ; pin : string
  }

type t =
  { nl : netlist
  ; drivers : (int, driver) Hashtbl.t
  ; sinks : (int, driver list) Hashtbl.t
  ; memo : (int, Set.M(Domain).t) Hashtbl.t
  ; in_progress : int Hash_set.t (* combinational loop detection *)
  }

let create nl =
  let drivers = Hashtbl.create (module Int) in
  let sinks = Hashtbl.create (module Int) in
  Array.iteri nl.cells ~f:(fun i c ->
    List.iter c.conns ~f:(fun (pin, bits) ->
      let dir = List.Assoc.find c.dirs ~equal:String.equal pin in
      List.iteri bits ~f:(fun k b ->
        match b, dir with
        | Net n, Some "output" ->
          let pin = if List.length bits = 1 then pin else Printf.sprintf "%s[%d]" pin k in
          Hashtbl.set drivers ~key:n ~data:{ cell = i; pin }
        | Net n, Some "input" ->
          let pin = if List.length bits = 1 then pin else Printf.sprintf "%s[%d]" pin k in
          Hashtbl.add_multi sinks ~key:n ~data:{ cell = i; pin }
        | _ -> ())));
  { nl; drivers; sinks; memo = Hashtbl.create (module Int); in_progress = Hash_set.create (module Int) }
;;

let pin_base p = base_name p

(* The clock domain of a sequential output, or of an asynchronous source. *)
let output_domain t (d : driver) =
  let c = t.nl.cells.(d.cell) in
  let p = pin_base d.pin in
  match c.kind with
  | "TRELLIS_IO" ->
    (* Named after the pad's top-level port. *)
    let pad =
      match conn1 c "B" with
      | Some (Net n) ->
        (match Hashtbl.find t.nl.inputs n with
         | Some port -> port
         | None -> bit_name t.nl n)
      | _ -> c.name
    in
    Some (Async ("pin " ^ pad))
  | "EHXPLLL" -> if String.equal p "LOCK" then Some (Async (c.name ^ " LOCK")) else None
  | "JTAGG" ->
    if String.equal p "JTCK" then None
    else (
      match conn1 c "JTCK" with
      | Some (Net n) -> Some (Clock n)
      | _ -> Some (Async (c.name ^ " " ^ p)))
  | _ ->
    (match role c with
     | Seq clk_of ->
       let clk =
         match c.kind with
         | "TRELLIS_FF" | "ODDRX1F" | "ODDRX2F" -> clk_of "Q"
         | "DP16KD" -> dp16kd_clock p
         | _ -> None
       in
       (match clk with
        | Some k ->
          (match conn1 c k with
           | Some (Net n) -> Some (Clock n)
           | _ -> None)
        | None -> None)
     | _ -> None)
;;

let comb_inputs c =
  List.filter_map c.conns ~f:(fun (pin, bits) ->
    match List.Assoc.find c.dirs ~equal:String.equal pin with
    | Some "input" -> Some bits
    | _ -> None)
  |> List.concat
;;

let dpr_write_domain c =
  match conn1 c "WCK" with
  | Some (Net n) -> Set.singleton (module Domain) (Clock n)
  | _ -> Set.empty (module Domain)
;;

(* A distributed RAM written on one clock and read (asynchronously) by
   addresses of exactly one other clock domain. *)
let dual_clock_dpr w r =
  Set.length w = 1 && Set.length r = 1 && not (Set.equal w r)
  && (match Set.min_elt r with Some (Clock _) -> true | _ -> false)
;;

(* The domains a bit depends on, through combinational logic. *)
let rec bit_domains t b =
  match Hashtbl.find t.memo b with
  | Some s -> s
  | None ->
    if Hash_set.mem t.in_progress b
    then fail "cdc_check: combinational loop through %s" (bit_name t.nl b);
    Hash_set.add t.in_progress b;
    let s =
      match Hashtbl.find t.drivers b with
      | None ->
        (match Hashtbl.find t.nl.inputs b with
         | Some port -> Set.singleton (module Domain) (Async ("pin " ^ port))
         | None -> Set.empty (module Domain))
      | Some d ->
        let c = t.nl.cells.(d.cell) in
        (match output_domain t d with
         | Some dom ->
           let s = Set.singleton (module Domain) dom in
           if String.equal c.kind "TRELLIS_DPR16X4"
           then bits_domains t (conn c "RAD") |> Set.union s
           else s
         | None ->
           (match c.kind with
            | "TRELLIS_DPR16X4" ->
              let w = dpr_write_domain c in
              let r = bits_domains t (conn c "RAD") in
              (* read in another domain than it is written: a dual-clock
                 memory, its data in the reading domain (the array is the
                 crossing, as for DP16KD) *)
              if dual_clock_dpr w r then r else Set.union w r
            | _ ->
              (match role c with
               | Comb -> bits_domains t (comb_inputs c)
               | _ -> Set.empty (module Domain))))
    in
    Hash_set.remove t.in_progress b;
    Hashtbl.set t.memo ~key:b ~data:s;
    s

and bits_domains t bits =
  List.fold bits ~init:(Set.empty (module Domain)) ~f:(fun acc b ->
    match b with
    | Net n -> Set.union acc (bit_domains t n)
    | Const -> acc)
;;

(* Whether a bit's cone reaches one of [targets] (sequential outputs),
   through combinational logic only. *)
let reaches t b ~targets =
  let seen = Hash_set.create (module Int) in
  let rec go b =
    if Hash_set.mem seen b then false
    else (
      Hash_set.add seen b;
      if Hash_set.mem targets b then true
      else
        match Hashtbl.find t.drivers b with
        | None -> false
        | Some d ->
          let c = t.nl.cells.(d.cell) in
          (match role c with
           | Comb ->
             List.exists (comb_inputs c) ~f:(function Net n -> go n | Const -> false)
           | _ -> false))
  in
  go b
;;

(* The foreign-domain sequential outputs and sources in a pin's cone. *)
let foreign_source_bits t bits ~foreign =
  let seen = Hash_set.create (module Int) in
  let out = ref [] in
  let rec go b =
    if not (Hash_set.mem seen b)
    then (
      Hash_set.add seen b;
      match Hashtbl.find t.drivers b with
      | None -> if Hashtbl.mem t.nl.inputs b then out := b :: !out
      | Some d ->
        (match output_domain t d with
         | Some dom -> if Set.mem foreign dom then out := b :: !out
         | None ->
           let c = t.nl.cells.(d.cell) in
           (match role c with
            | Comb -> List.iter (comb_inputs c) ~f:(function Net n -> go n | Const -> ())
            | _ -> ())))
  in
  List.iter bits ~f:(function Net n -> go n | Const -> ());
  !out
;;

(* The foreign-domain registers and sources in a pin's cone, by name. *)
let foreign_sources t bits ~foreign =
  let seen = Hash_set.create (module Int) in
  let out = ref [] in
  let rec go b =
    if not (Hash_set.mem seen b)
    then (
      Hash_set.add seen b;
      match Hashtbl.find t.drivers b with
      | None -> ()
      | Some d ->
        (match output_domain t d with
         | Some dom -> if Set.mem foreign dom then out := bit_name t.nl b :: !out
         | None ->
           let c = t.nl.cells.(d.cell) in
           (match role c with
            | Comb -> List.iter (comb_inputs c) ~f:(function Net n -> go n | Const -> ())
            | _ -> ())))
  in
  List.iter bits ~f:(function Net n -> go n | Const -> ());
  List.dedup_and_sort !out ~compare:String.compare
;;

let domain_name t = function
  | Clock n -> "clock " ^ bit_name t.nl n
  | Async s -> "async " ^ s
;;

type finding =
  { sink : string (* register (cell output) name and pin *)
  ; detail : string
  }

type report =
  { syncs : finding list
  ; handshakes : finding list
  ; dual_clock_rams : string list
  ; failures : finding list
  ; domains : (string * int) list (* clock domain -> sequential inputs *)
  ; related : (string * int) list
  ; clock_pairs : ((int * int) * bool) list
    (* (launch clock bit, capture clock bit), related: every pair of
       distinct clock domains with a path between them, for the
       place-and-route timing check (Pnr_timing, slice 2) *)
  ; synchronous_io : (string * int) list
  ; checked_pins : int
  }

let ff_no_enable c =
  match conn1 c "CE" with
  | None | Some Const -> true
  | Some (Net _) -> (match param c "CEMUX" with Some "1" -> true | _ -> false)
;;

let q_net c = match conn1 c "Q" with Some (Net n) -> Some n | _ -> None

(* LUT4 INIT, bit i the output for inputs (D C B A) = i: a buffer or an
   inverter of input k whatever the other inputs are. *)
let lut_is_buffer_or_inverter c k =
  match param c "INIT" with
  | None -> false
  | Some init ->
    let bits = String.filter init ~f:(fun ch -> Char.equal ch '0' || Char.equal ch '1') in
    if String.length bits <> 16
    then false
    else (
      let out i = Char.equal bits.[15 - i] '1' in
      let input i = (i lsr k) land 1 = 1 in
      List.for_all (List.init 16 ~f:Fn.id) ~f:(fun i -> Bool.equal (out i) (input i))
      || List.for_all (List.init 16 ~f:Fn.id) ~f:(fun i -> Bool.equal (out i) (not (input i))))
;;
(* A Yosys-generated or HardCaml-numbered name (every flop must be named,
   AGENTS.md, so a source register named like this is a naming gap). *)
let anonymous name =
  let leaf =
    match String.rsplit2 (base_name name) ~on:'.' with
    | Some (_, l) -> l
    | None -> base_name name
  in
  String.is_prefix name ~prefix:"~"
  || String.is_prefix leaf ~prefix:"$"
  || (String.is_prefix leaf ~prefix:"_" && String.for_all (String.drop_prefix leaf 1) ~f:Char.is_digit)
;;

let reg_name t c = match q_net c with Some n -> bit_name t.nl n | None -> c.name

(* Clocks from one PLL are related: their paths are synchronous paths, so
   they are listed, not treated as crossings. nextpnr-ecp5 0.11 does not
   time them (it relates no two PLL outputs and reports the path as an
   unconstrained cross-domain path); Pnr_timing (slice 2, make
   cdc-timing) bounds them on the routed design instead. *)
let pll_of t = function
  | Clock n ->
    (match Hashtbl.find t.drivers n with
     | Some d when String.equal t.nl.cells.(d.cell).kind "EHXPLLL" -> Some d.cell
     | _ -> None)
  | Async _ -> None
;;

(* Two outputs of one PLL with the same phase setting whose frequencies
   are in an integer ratio (the output dividers divide each other): every edge of the slower clock
   coincides with an edge of the faster one, so their paths are ordinary
   synchronous paths for place and route to time. Any other pair of
   outputs (a fractional ratio) is a crossing like unrelated clocks. *)
let pll_divider t = function
  | Clock n ->
    (match Hashtbl.find t.drivers n with
     | Some d ->
       Option.bind (param t.nl.cells.(d.cell) (base_name d.pin ^ "_DIV")) ~f:(fun v ->
         (* Yosys writes integer parameters as 32 binary digits. *)
         if String.length v = 32 && String.for_all v ~f:(fun c -> Char.equal c '0' || Char.equal c '1')
         then Int.of_string_opt ("0b" ^ v)
         else Int.of_string_opt v)
     | None -> None)
  | Async _ -> None
;;

(* An output's phase setting in VCO cycles (CPHASE) and eighths (FPHASE).
   Two outputs with the same setting start in phase, whatever the
   convention for an absolute zero. *)
let pll_phase t = function
  | Clock n ->
    (match Hashtbl.find t.drivers n with
     | Some d ->
       let c = t.nl.cells.(d.cell) in
       let num k =
         Option.bind (param c (base_name d.pin ^ k)) ~f:(fun v ->
           if String.length v = 32 && String.for_all v ~f:(fun ch -> Char.equal ch '0' || Char.equal ch '1')
           then Int.of_string_opt ("0b" ^ v)
           else Int.of_string_opt v)
       in
       (match num "_CPHASE" with
        | Some cphase -> Some (cphase, Option.value (num "_FPHASE") ~default:0)
        | None -> None)
     | None -> None)
  | Async _ -> None
;;

let related t a b =
  match pll_of t a, pll_of t b with
  | Some x, Some y
    when x = y
         && (match pll_phase t a, pll_phase t b with
             | Some p, Some q -> Poly.equal p q
             | _ -> false) ->
    (match pll_divider t a, pll_divider t b with
     | Some p, Some q when p > 0 && q > 0 -> p % q = 0 || q % p = 0
     | _ -> false)
  | _ -> false
;;

(* Input pins declared synchronous to the clock of the flop that captures
   them (an interface timed by its I/O constraints, e.g. SDRAM data). *)
let io_synchronous ~io_sync = function
  | Async s ->
    String.is_prefix s ~prefix:"pin "
    && List.mem io_sync (base_name (String.drop_prefix s 4)) ~equal:String.equal
  | Clock _ -> false
;;

(* [related_pins]: pairs of top input clock pins declared to come from one
   PLL in phase (a block checked on its own, without the PLL: cdc-sim's
   controls on the framebuffer). *)
let check ?(io_sync = []) ?(related_pins = []) nl =
  let t = create nl in
  let pin_of = function
    | Clock n -> Option.map (Hashtbl.find t.nl.inputs n) ~f:base_name
    | Async _ -> None
  in
  let declared a b =
    match pin_of a, pin_of b with
    | Some x, Some y ->
      List.exists related_pins ~f:(fun (p, q) ->
        (String.equal p x && String.equal q y) || (String.equal p y && String.equal q x))
    | _ -> false
  in
  let related_paths = Hashtbl.create (module String) in
  let clock_pairs = Hashtbl.Poly.create () in
  let sync_io = Hashtbl.create (module String) in
  let per_domain = Hashtbl.create (module String) in
  let io_domains = Hashtbl.create (module String) in
  let cells = nl.cells in
  let syncs = ref [] in
  let handshakes = ref [] in
  let failures = ref [] in
  let checked = ref 0 in
  (* Synchroniser outputs -> the domain they come from. *)
  let sync_outputs = Hashtbl.create (module Int) in
  (* Multi-bit synchroniser groups: (source register, source domain) -> first flops. *)
  let groups = Hashtbl.create (module String) in
  let own_domain c clk_pin =
    match conn1 c clk_pin with
    | Some (Net n) -> Some (Clock n)
    | _ -> None
  in
  (* Pass 1: synchronisers, so that pass 2 can recognise their outputs. *)
  let crossing_pins = ref [] in
  Array.iteri cells ~f:(fun i c ->
    match role c with
    | Seq clk_of ->
      List.iter c.conns ~f:(fun (pin, bits) ->
        match List.Assoc.find c.dirs ~equal:String.equal pin, clk_of pin with
        | Some "input", Some clk_pin ->
          (match own_domain c clk_pin with
           | None -> ()
           | Some own ->
             Int.incr checked;
             Hashtbl.update per_domain (domain_name t own) ~f:(fun n -> Option.value n ~default:0 + 1);
             let doms = bits_domains t bits in
             (match own with
              | Clock c ->
                Set.iter (Set.remove doms own) ~f:(function
                  | Clock l -> Hashtbl.set clock_pairs ~key:(l, c) ~data:(related t own (Clock l) || declared own (Clock l))
                  | Async _ -> ())
              | Async _ -> ());
             let foreign =
               Set.filter (Set.remove doms own) ~f:(fun d ->
                 if related t own d || declared own d
                 then (
                   Hashtbl.update related_paths (domain_name t d ^ " -> " ^ domain_name t own)
                     ~f:(fun n -> Option.value n ~default:0 + 1);
                   false)
                 else if io_synchronous ~io_sync d
                 then (
                   Hashtbl.add_multi io_domains ~key:(domain_name t d) ~data:(domain_name t own);
                   Hashtbl.update sync_io (domain_name t d ^ " -> " ^ domain_name t own)
                     ~f:(fun n -> Option.value n ~default:0 + 1);
                   false)
                 else true)
             in
             if not (Set.is_empty foreign) then crossing_pins := (i, pin, bits, own, foreign) :: !crossing_pins)
        | _ -> ())
    | _ -> ());
  let first_stage i pin bits own foreign =
    (* A synchroniser's first flop, or the reason it is not one. *)
    let c = cells.(i) in
    let second_stage src =
      if not (ff_no_enable c) then Error "synchroniser flop has a clock enable"
      else (
        match q_net c with
        | None -> Error "no output"
        | Some q ->
          (match Hashtbl.find t.sinks q with
           | Some [ s ] ->
             let c2 = cells.(s.cell) in
             if String.equal c2.kind "TRELLIS_FF"
                && String.equal s.pin "DI"
                && Option.equal equal_domain (own_domain c2 "CLK") (Some own)
                && ff_no_enable c2
                && Option.equal String.equal (param c "CLKMUX") (param c2 "CLKMUX")
             then Ok (s.cell, src, Set.choose_exn foreign)
             else Error "logic, an enable, another domain or another clock edge between the synchroniser's two flops"
           | Some _ -> Error "the synchroniser's first flop drives more than one input"
           | None -> Error "the synchroniser's first flop drives nothing"))
    in
    if not (String.equal c.kind "TRELLIS_FF" && String.equal pin "DI") then Error "not a flop's data input"
    else
      match bits with
      | [ Net src ] when Hashtbl.mem t.nl.inputs src && not (Hashtbl.mem t.drivers src) -> second_stage src
      | [ Net src ] ->
        (* A one-input LUT (an inverter or buffer) in front of the first
           flop cannot glitch, so the source is the bit behind it. *)
        let src =
          match Hashtbl.find t.drivers src with
          | Some d when String.equal t.nl.cells.(d.cell).kind "LUT4" ->
            let l = t.nl.cells.(d.cell) in
            let nets =
              List.filter_map [ 0, "A"; 1, "B"; 2, "C"; 3, "D" ] ~f:(fun (k, pin) ->
                match conn1 l pin with
                | Some (Net n) -> Some (k, n)
                | _ -> None)
            in
            (match nets with
             | [ (k, n) ] when lut_is_buffer_or_inverter l k -> n
             | _ -> src)
          | _ -> src
        in
        (match Hashtbl.find t.drivers src with
         | None when Hashtbl.mem t.nl.inputs src -> second_stage src
         | Some d when Option.is_some (output_domain t d) -> second_stage src
         | _ -> Error "logic before the synchroniser's first flop (not a flop output or an input pin)")
      | _ -> Error "not a single bit"
  in
  let rest = ref [] in
  List.iter (List.rev !crossing_pins) ~f:(fun (i, pin, bits, own, foreign) ->
    let c = cells.(i) in
    let sink = Printf.sprintf "%s (%s)" (reg_name t c) pin in
    if String.equal pin "LSR"
    then
      failures := { sink; detail = "reset from " ^ String.concat ~sep:", " (List.map (Set.to_list foreign) ~f:(domain_name t)) } :: !failures
    else
      match first_stage i pin bits own foreign with
      | Ok (second, src, dom) ->
        (match q_net cells.(second) with
         | Some q -> Hashtbl.set sync_outputs ~key:q ~data:dom
         | None -> ());
        let src_name = bit_name nl src in
        (match dom with
         | Clock _ ->
           if anonymous src_name
           then
             failures :=
               { sink
               ; detail =
                   "synchroniser of an unnamed register: its other bits, if any, cannot be grouped"
               }
               :: !failures;
           let key = base_name src_name ^ "|" ^ domain_name t dom in
           Hashtbl.add_multi groups ~key ~data:sink
         | Async _ -> ());
        syncs := { sink; detail = Printf.sprintf "from %s (%s) to %s" src_name (domain_name t dom) (reg_name t cells.(second)) } :: !syncs
      | Error why -> rest := (i, pin, bits, own, foreign, sink, why) :: !rest);
  Hashtbl.iteri groups ~f:(fun ~key ~data ->
    if List.length data > 1
    then (
      let reg = List.hd_exn (String.split key ~on:'|') in
      if not (String.is_suffix reg ~suffix:"_gray")
      then
        failures :=
          { sink = reg
          ; detail =
              Printf.sprintf "multi-bit synchroniser (%d bits) of a register not declared Gray (name must end in _gray)"
                (List.length data)
          }
          :: !failures));
  Hashtbl.iteri io_domains ~f:(fun ~key ~data ->
    match List.dedup_and_sort data ~compare:String.compare with
    | [ _ ] -> ()
    | l ->
      failures :=
        { sink = key
        ; detail = "declared synchronous I/O captured in several domains: " ^ String.concat ~sep:", " l
        }
        :: !failures);
  (* Pass 2: captures qualified by a synchronised handshake. *)
  List.iter (List.rev !rest) ~f:(fun (i, _pin, bits, own, foreign, sink, why) ->
    let c = cells.(i) in
    (* A handshake capture: a flop's data input whose cone holds exactly
       one bit of another domain, a plain flop output there; and the
       synchronised qualifier on its clock enable (with nothing of the
       other domain in it), or, when the hold multiplexer was folded into
       the data input, in that cone. *)
    let qualified =
      String.equal c.kind "TRELLIS_FF"
      && String.equal _pin "DI"
      &&
      match foreign_source_bits t bits ~foreign with
      | [ b ] ->
        (match Hashtbl.find t.drivers b with
         | Some d when String.equal cells.(d.cell).kind "TRELLIS_FF" ->
           (match output_domain t d with
            | Some (Clock _ as data_domain) ->
              (* Only synchronisers of the data's own domain qualify. *)
              let targets = Hash_set.create (module Int) in
              Hashtbl.iteri sync_outputs ~f:(fun ~key ~data ->
                if equal_domain data data_domain then Hash_set.add targets key);
              if ff_no_enable c
              then List.exists bits ~f:(function Net n -> reaches t n ~targets | Const -> false)
              else (
                let ce = conn c "CE" in
                Set.is_empty (Set.inter (bits_domains t ce) foreign)
                && List.exists ce ~f:(function Net n -> reaches t n ~targets | Const -> false))
            | _ -> false)
         | _ -> false)
      | _ -> false
    in
    let from = String.concat ~sep:", " (List.map (Set.to_list foreign) ~f:(domain_name t)) in
    if qualified
    then handshakes := { sink; detail = "captures from " ^ from } :: !handshakes
    else (
      let srcs =
        foreign_sources t bits ~foreign |> List.take_while ~f:(fun _ -> true) |> fun l -> List.take l 4
      in
      failures :=
        { sink
        ; detail =
            Printf.sprintf "unsynchronised crossing into %s from %s [%s] (%s)" (domain_name t own) from
              (String.concat ~sep:" " srcs) why
        }
        :: !failures));
  let dual =
    Array.to_list cells
    |> List.filter_map ~f:(fun c ->
      if String.equal c.kind "DP16KD"
      then (
        match conn1 c "CLKA", conn1 c "CLKB" with
        | Some (Net a), Some (Net b) when a <> b ->
          Some (Printf.sprintf "%s: %s / %s" c.name (bit_name nl a) (bit_name nl b))
        | _ -> None)
      else if String.equal c.kind "TRELLIS_DPR16X4"
              && dual_clock_dpr (dpr_write_domain c) (bits_domains t (conn c "RAD"))
      then (
        match conn1 c "WCK" with
        | Some (Net w) ->
          let r = bits_domains t (conn c "RAD") |> Set.to_list |> List.map ~f:(domain_name t) in
          Some
            (Printf.sprintf "%s: written on %s, read asynchronously in %s" c.name (bit_name nl w)
               (String.concat ~sep:", " r))
        | _ -> None)
      else None)
  in
  { syncs = List.rev !syncs
  ; handshakes = List.rev !handshakes
  ; dual_clock_rams = dual
  ; failures = List.rev !failures
  ; domains = Hashtbl.to_alist per_domain |> List.sort ~compare:Poly.compare
  ; related = Hashtbl.to_alist related_paths |> List.sort ~compare:Poly.compare
  ; clock_pairs = Hashtbl.to_alist clock_pairs |> List.sort ~compare:Poly.compare
  ; synchronous_io = Hashtbl.to_alist sync_io |> List.sort ~compare:Poly.compare
  ; checked_pins = !checked
  }
;;

(* A netlist with the test-build marker flop (Fb.Framebuffer's test video
   mode or a planted CDC fault): any net or cell name containing it. *)
let is_test_build json_text = String.is_substring json_text ~substring:"cdc_test_build"

let print_report r =
  let section title l =
    Stdio.printf "%s: %d\n" title (List.length l);
    List.iter l ~f:(fun f -> Stdio.printf "  %s: %s\n" f.sink f.detail)
  in
  Stdio.printf "clock domains: %d\n" (List.length r.domains);
  List.iter r.domains ~f:(fun (k, n) -> Stdio.printf "  %s: %d sequential inputs\n" k n);
  section "synchronisers" r.syncs;
  section "handshake captures" r.handshakes;
  Stdio.printf "related-clock paths (one PLL; bounded by the place-and-route check, cdc-timing): %d\n" (List.length r.related);
  List.iter r.related ~f:(fun (k, n) -> Stdio.printf "  %s: %d inputs\n" k n);
  Stdio.printf "synchronous I/O (declared): %d\n" (List.length r.synchronous_io);
  List.iter r.synchronous_io ~f:(fun (k, n) -> Stdio.printf "  %s: %d inputs\n" k n);
  Stdio.printf "dual-clock RAMs: %d\n" (List.length r.dual_clock_rams);
  List.iter r.dual_clock_rams ~f:(fun d -> Stdio.printf "  %s\n" d);
  section "FAIL" r.failures
;;
