(* Other ECP5 primitives used by the board tops, instantiated so they
   appear in the Verilog for Yosys. (USRMCLK has no outputs, so a HardCaml
   circuit would drop it; it lives in designs/soc_i9/rtl/top.v.) *)
open! Base
open! Hardcaml
open Signal

(* ODDRX1F: [d0] in the first half of the [clock] period, [d1] in the
   second; d0 = 0, d1 = 1 gives the clock inverted, from an I/O register.
   [oddr_named] names the cell, for designs with one per output pin. *)
let oddr_named ~instance ~clock ~d0 ~d1 =
  let outputs =
    Instantiation.create
      ()
      ~name:"ODDRX1F"
      ~instance
      ~inputs:[ "SCLK", clock; "RST", gnd; "D0", d0; "D1", d1 ]
      ~outputs:[ "Q", 1 ]
  in
  Map.find_exn outputs "Q"
;;

let oddr ~clock ~d0 ~d1 = oddr_named ~instance:"sdram_clock_oddr" ~clock ~d0 ~d1

(* ODDRX2F (#48): four bits per [sclk] period, [d0] first, serialised on
   the edge clock [eclk] (twice [sclk], from ECLKSYNCB, with [sclk] its
   CLKDIVF /2). [instance] names the cell. *)
let oddrx2_named ~instance ~eclk ~sclk ~d0 ~d1 ~d2 ~d3 =
  let outputs =
    Instantiation.create
      ()
      ~name:"ODDRX2F"
      ~instance
      ~inputs:
        [ "ECLK", eclk; "SCLK", sclk; "RST", gnd; "D0", d0; "D1", d1; "D2", d2; "D3", d3 ]
      ~outputs:[ "Q", 1 ]
  in
  Map.find_exn outputs "Q"
;;

(* ECLKSYNCB: the edge-clock buffer a PLL output must pass through to
   reach ODDRX2F's ECLK. *)
let eclksyncb ~instance ~clock =
  let outputs =
    Instantiation.create
      ()
      ~name:"ECLKSYNCB"
      ~instance
      ~inputs:[ "ECLKI", clock; "STOP", gnd ]
      ~outputs:[ "ECLKO", 1 ]
  in
  Map.find_exn outputs "ECLKO"
;;

(* CLKDIVF: the edge clock divided by two, the SCLK of the ODDRX2Fs it
   feeds (phase-aligned to the edge clock by the primitive). *)
let clkdivf ~instance ~eclk =
  let outputs =
    Instantiation.create
      ()
      ~name:"CLKDIVF"
      ~instance
      ~parameters:
        [ Parameter.create ~name:"DIV" ~value:(String "2.0")
        ; Parameter.create ~name:"GSR" ~value:(String "DISABLED")
        ]
      ~inputs:[ "CLKI", eclk; "RST", gnd; "ALIGNWD", gnd ]
      ~outputs:[ "CDIVX", 1 ]
  in
  Map.find_exn outputs "CDIVX"
;;
