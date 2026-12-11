(* Testbench for Dvi_tx taking a Cyclesim.t, so the same bench can run on
   Verilator: it records the DDR output bits of the four TMDS lanes,
   reassembles the 10-bit symbols (bit 0 first, two bits per clock) and
   decodes them as a DVI receiver would. *)
open! Base
open! Hardcaml

type symbol =
  | Control of
      { c0 : bool
      ; c1 : bool
      }
  | Data of int
  | Bad of int

(* A DVI receiver's decoding of one 10-bit symbol (DVI 1.0, 3.3.3). *)
let decode s =
  match s with
  | 0b1101010100 -> Control { c0 = false; c1 = false }
  | 0b0010101011 -> Control { c0 = true; c1 = false }
  | 0b0101010100 -> Control { c0 = false; c1 = true }
  | 0b1010101011 -> Control { c0 = true; c1 = true }
  | _ ->
    let low = if s land 0x200 <> 0 then lnot s land 0xff else s land 0xff in
    let xor_mode = s land 0x100 <> 0 in
    let d = ref (low land 1) in
    for k = 1 to 7 do
      let b = ((low lsr k) lxor (low lsr (k - 1))) land 1 in
      let b = if xor_mode then b else 1 - b in
      d := !d lor (b lsl k)
    done;
    if s lsr 10 <> 0 then Bad s else Data !d
;;

(* Runs [cycles] clocks (pulsing [clear] first) and returns, per lane, the symbols aligned on the
   pixel enable: a symbol is the ten bits sent in the five cycles after a
   cycle with [pixel_enable] high. The first symbol is the shift
   registers' first load. *)
let capture_ports ~(clear : Bits.t ref) ~(d0 : Bits.t ref) ~(d1 : Bits.t ref)
      ~(pixel_enable : Bits.t ref) ~cycle ~cycles =
  let o_d0 = d0
  and o_d1 = d1
  and o_pixel_enable = pixel_enable in
  let lanes = Array.init 4 ~f:(fun _ -> Queue.create ()) in
  let acc = Array.create ~len:4 0
  and nbits = ref (-1) in
  clear := Bits.vdd;
  cycle ();
  clear := Bits.gnd;
  for _ = 1 to cycles do
    (* Outputs before the edge: two bits of the symbol in the shift
       registers; with [pixel_enable] high the edge loads the next one. *)
    if !nbits >= 0
    then (
      let d0 = Bits.to_int !o_d0
      and d1 = Bits.to_int !o_d1 in
      for k = 0 to 3 do
        let b0 = (d0 lsr k) land 1
        and b1 = (d1 lsr k) land 1 in
        acc.(k) <- acc.(k) lor (b0 lsl !nbits) lor (b1 lsl (!nbits + 1))
      done;
      nbits := !nbits + 2;
      if !nbits = 10
      then (
        Array.iteri lanes ~f:(fun k q -> Queue.enqueue q acc.(k));
        Array.fill acc ~pos:0 ~len:4 0));
    if Bits.to_bool !o_pixel_enable
    then (
      (* A load must come exactly every ten bits. *)
      if !nbits > 0 && !nbits <> 10 then failwith "Dvi_bench: symbol boundary out of step";
      nbits := 0);
    cycle ()
  done;
  Array.map lanes ~f:Queue.to_list
;;

(* [capture_ports] on a Dvi_tx simulation. Other designs that embed
   Dvi_tx (ip/fb) pass their own ports and cycle function. *)
let capture (sim : (_ Dvi.Dvi_tx.I.t, _ Dvi.Dvi_tx.O.t) Cyclesim.t) ~cycles =
  let i = Cyclesim.inputs sim
  and o = Cyclesim.outputs sim in
  capture_ports
    ~clear:i.clear
    ~d0:o.d0
    ~d1:o.d1
    ~pixel_enable:o.pixel_enable
    ~cycle:(fun () -> Cyclesim.cycle sim)
    ~cycles
;;
