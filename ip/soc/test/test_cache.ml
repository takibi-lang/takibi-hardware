(* The cache (issue #7, L8) in front of the SDRAM controller and the SDRAM
   model: random reads and writes (full and partial) with locality, so
   there are hits, misses, conflict evictions and writes to cached and
   uncached lines, checked against a reference memory. A small cache
   (1 KiB) makes conflicts frequent. *)
open! Base
open! Hardcaml
open Stdio
module Ctrl = Sdram.Sdram_ctrl

module Io = struct
  type 'a t =
    { clock : 'a
    ; clear : 'a
    ; read : 'a
    ; write : 'a
    ; addr : 'a [@bits 23]
    ; wdata : 'a [@bits 32]
    ; wmask : 'a [@bits 4]
    ; dq_in : 'a [@bits 32]
    }
  [@@deriving hardcaml]
end

module Out = struct
  type 'a t =
    { cache : 'a Soc.Cache.O.t [@rtlprefix "c_"]
    ; sdram : 'a Ctrl.O.t [@rtlprefix "s_"]
    }
  [@@deriving hardcaml]
end

module Sim = Cyclesim.With_interface (Io) (Out)

let config = Ctrl.Config.create ~clock_mhz:50 ()
let cache_bytes = 1024
let line_bytes = 32

let create (x : _ Io.t) =
  let scope = Scope.create ~flatten_design:true () in
  let c_o = Soc.Cache.O.Of_signal.wires () in
  let sdram =
    Ctrl.create
      config
      scope
      { Ctrl.I.clock = x.clock
      ; clear = x.clear
      ; read = c_o.mem_read
      ; write = c_o.mem_write
      ; burst = c_o.mem_burst
      ; addr = c_o.mem_addr
      ; wdata = c_o.mem_wdata
      ; wmask = c_o.mem_wmask
      ; dq_in = x.dq_in
      }
  in
  let cache =
    Soc.Cache.create
      ~size:cache_bytes
      scope
      { Soc.Cache.I.clock = x.clock
      ; clear = x.clear
      ; read = x.read
      ; write = x.write
      ; addr = x.addr
      ; wdata = x.wdata
      ; wmask = x.wmask
      ; mem_ready = sdram.ready
      ; mem_word_valid = sdram.word_valid
      ; mem_word_index = sdram.word_index
      ; mem_rdata = sdram.rdata
      ; mem_rvalid = sdram.rvalid
      }
  in
  Soc.Cache.O.Of_signal.assign c_o cache;
  { Out.cache; sdram }
;;

let%expect_test "cache + SDRAM controller + SDRAM model, random traffic" =
  let sim = Sim.create create in
  let i = Cyclesim.inputs sim in
  let o = Cyclesim.outputs ~clock_edge:Before sim
  and pins = Cyclesim.outputs sim in
  let model = Sdram_bench.Sdram_model.create ~clock_mhz:50 ~cas_latency:2 ~read_latency:3 () in
  let rng = Random.State.make [| 5 |] in
  let reference = Hashtbl.create (module Int) in
  let errors = ref 0 in
  (* Model tags independently of the RTL. Reads allocate and writes do not. *)
  let tags = Array.create ~len:(cache_bytes / line_bytes) None in
  let previously_read = Hash_set.create (module Int) in
  let writes = Array.create ~len:4 0 in
  let conflict_rereads = ref 0 in
  let expected_hits = ref 0 in
  i.clear := Bits.vdd;
  Cyclesim.cycle sim;
  i.clear := Bits.gnd;
  let cycle f =
    let dq =
      Sdram_bench.Sdram_model.step
        model
        ~cmd:(Bits.to_int !(pins.sdram.cmd))
        ~a:(Bits.to_int !(pins.sdram.a))
        ~ba:(Bits.to_int !(pins.sdram.ba))
        ~dq_out:(Bits.to_int !(pins.sdram.dq_out))
        ~dq_oe:(Bits.to_bool !(pins.sdram.dq_oe))
    in
    i.dq_in := Bits.of_int ~width:32 (Option.value dq ~default:0);
    Cyclesim.cycle_check sim;
    Cyclesim.cycle_before_clock_edge sim;
    let r = f () in
    Cyclesim.cycle_at_clock_edge sim;
    Cyclesim.cycle_after_clock_edge sim;
    r
  in
  let rec until f = if not (cycle f) then until f in
  (* a few hot regions (4 KiB apart: they conflict in a 1 KiB cache) *)
  let addr () =
    let region = [| 0x0; 0x1000; 0x2000; 0x40000 |].(Random.State.int rng 4) in
    region + (4 * Random.State.int rng 64)
  in
  let operations = 5000 in
  let access ~write ~wdata ~wmask a =
    let line = a / line_bytes in
    let index = line % Array.length tags in
    let hit = Option.value_map tags.(index) ~default:false ~f:(Int.equal line) in
    if write
    then (
      let mask_bin = if wmask = 0xf then 0 else 2 in
      let bin = mask_bin + (if hit then 0 else 1) in
      writes.(bin) <- writes.(bin) + 1)
    else (
      if hit then Int.incr expected_hits;
      if (not hit) && Hash_set.mem previously_read line then Int.incr conflict_rereads;
      Hash_set.add previously_read line;
      tags.(index) <- Some line);
    i.read := Bits.of_bool (not write);
    i.write := Bits.of_bool write;
    i.addr := Bits.of_int ~width:23 a;
    i.wdata := Bits.of_int ~width:32 wdata;
    i.wmask := Bits.of_int ~width:4 wmask;
    until (fun () -> Bits.to_bool !(o.cache.ready));
    i.read := Bits.gnd;
    i.write := Bits.gnd;
    let old = Hashtbl.find reference a |> Option.value ~default:0 in
    if write
    then
      Hashtbl.set
        reference
        ~key:a
        ~data:
          (List.fold (List.range 0 4) ~init:0 ~f:(fun acc k ->
             acc lor ((if wmask land (1 lsl k) <> 0 then wdata else old) land (0xff lsl (8 * k)))))
    else (
      let got = ref 0 in
      until (fun () ->
        got := Bits.to_int !(o.cache.rdata);
        Bits.to_bool !(o.cache.rvalid));
      if !got <> old
      then (
        Int.incr errors;
        if !errors <= 3 then printf "read 0x%06x: got %08x expected %08x\n" a !got old))
  in
  for _ = 1 to operations do
    let a = addr () in
    let write = Random.State.int rng 3 = 0 in
    let wdata = Random.State.bits rng in
    let wmask = if Random.State.bool rng then 0xf else 1 + Random.State.int rng 15 in
    access ~write ~wdata ~wmask a
  done;
  let hits = Bits.to_int !(o.cache.hits)
  and misses = Bits.to_int !(o.cache.misses) in
  printf
    "%d operations, %d errors, %d hits, %d misses, SDRAM violations: %d\n"
    operations
    !errors
    hits
    misses
    (List.length model.violations);
  assert (hits = !expected_hits && hits + misses + Array.sum (module Int) writes ~f:Fn.id = operations);
  printf
    "writes (hit/miss): full %d/%d, partial %d/%d\n"
    writes.(0)
    writes.(1)
    writes.(2)
    writes.(3);
  printf "conflict rereads: %d\n" !conflict_rereads;
  (* Directed (D71): a write hit, then at once a read of the same word, so
     the read meets the registered write port's late write. *)
  let errors_before = !errors in
  for k = 0 to 199 do
    let a = 0x3000 + (4 * (k % 8)) in
    access ~write:false ~wdata:0 ~wmask:0 a;
    access ~write:true ~wdata:(Random.State.bits rng) ~wmask:(1 + (k % 15)) a;
    access ~write:false ~wdata:0 ~wmask:0 a
  done;
  printf "write-then-read: 200 rounds, %d errors\n" (!errors - errors_before);
  [%expect {|
    5000 operations, 0 errors, 773 hits, 2561 misses, SDRAM violations: 0
    writes (hit/miss): full 230/654, partial 201/581
    conflict rereads: 2529
    write-then-read: 200 rounds, 0 errors
    |}]
;;
