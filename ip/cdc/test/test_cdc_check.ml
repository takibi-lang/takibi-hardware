(* The structural CDC check's controls (issue #46): small two-clock designs,
   synthesised with Yosys like the boards, must be accepted when every
   crossing has an approved shape and refused with the right reason
   otherwise. Clock [a] and clock [b] are top-level inputs, so they are
   unrelated domains. The data input [din] is declared synchronous I/O
   (--io-sync) so that only the planted crossings are crossings. *)
open! Base
open! Hardcaml
open Signal

let clk_a = input "clk_a" 1
let clk_b = input "clk_b" 1
let ra = Reg_spec.create ~clock:clk_a ()
let rb = Reg_spec.create ~clock:clk_b ()
let din = input "din" 4

(* A register in domain a that the crossing reads. *)
let source name w = reg ra (uresize din w) -- name

let sync2 ?(between = Fn.id) name s =
  let s1 = reg rb s -- (name ^ "_s1") in
  reg rb (between s1) -- (name ^ "_s2")
;;

let check name outputs =
  let dir = "cdc_controls" in
  ignore (Stdlib.Sys.command ("mkdir -p " ^ dir) : int);
  let circuit =
    Circuit.create_exn ~name (List.mapi outputs ~f:(fun i s -> output (Printf.sprintf "o%d" i) s))
  in
  let v = Printf.sprintf "%s/%s.v" dir name in
  let json = Printf.sprintf "%s/%s.json" dir name in
  Rtl.output ~output_mode:(To_file v) Verilog circuit;
  let cmd = Printf.sprintf "yosys -q -p 'synth_ecp5 -top %s -json %s' %s" name json v in
  if Stdlib.Sys.command cmd <> 0 then failwith cmd;
  let r = Cdc.Cdc_check.check ~io_sync:[ "din" ] (Cdc.Cdc_check.parse (Stdio.In_channel.read_all json)) in
  Stdio.printf "%s: %d synchroniser(s), %d handshake capture(s), %d failure(s)\n" name
    (List.length r.syncs) (List.length r.handshakes) (List.length r.failures);
  List.iter r.failures ~f:(fun f ->
    (* The reason only: register numbering is the synthesiser's. *)
    let reason =
      match String.substr_index f.detail ~pattern:"] (" with
      | Some k -> String.drop_prefix f.detail (k + 2)
      | None -> f.detail
    in
    Stdio.printf "  FAIL %s\n" reason)
;;

let%expect_test "approved shapes pass" =
  check "good_single" [ sync2 "flag" (source "flag" 1) ];
  check "good_gray" [ sync2 "count_gray" (source "count_gray" 4) ];
  (* A bus captured when a synchronised request toggles. *)
  let data = source "data" 4 in
  let req = source "req" 1 in
  let req_s = sync2 "req" req in
  let req_seen = reg rb req_s -- "req_seen" in
  let take = req_s ^: req_seen in
  check "good_handshake" [ reg rb ~enable:take data -- "data_b" ];
  [%expect
    {|
    good_single: 1 synchroniser(s), 0 handshake capture(s), 0 failure(s)
    good_gray: 4 synchroniser(s), 0 handshake capture(s), 0 failure(s)
    good_handshake: 1 synchroniser(s), 4 handshake capture(s), 0 failure(s)
    |}]
;;

let%expect_test "planted crossings are refused" =
  (* An unsynchronised crossing: logic of domain a captured by domain b. *)
  let a = source "a" 2 in
  check "bad_unsync" [ reg rb (a.:(0) &: a.:(1)) -- "bad_b" ];
  (* A combinational path between the two flops. *)
  check "bad_logic_between" [ sync2 ~between:(fun s -> s ^: din.:(3)) "flag" (source "flag" 1) ];
  (* A binary (not Gray) counter through bit-wise synchronisers. *)
  check "bad_binary" [ sync2 "count" (source "count" 4) ];
  (* An asynchronous input pin into logic, as a UART RX without its
     synchroniser. *)
  let rx = input "rx" 1 in
  check "bad_async_pin" [ reg rb (rx &: din.:(0)) -- "rx_b" ];
  (* Handshake rule (review of slice 1): a capture with two bits of
     domain a in its cone, mixed with a synchronised signal, is not a
     handshake capture. *)
  let a2 = source "a2" 2 in
  let q_s = sync2 "q" (source "q" 1) in
  check "bad_handshake_logic" [ reg rb ((a2.:(0) &: a2.:(1)) ^: q_s) -- "mixed_b"; q_s ];
  (* A synchroniser fed from a comparator (B-0061's shape) next to a
     synchronised signal is not a handshake capture either. *)
  let y = source "y" 4 in
  check "bad_comparator_sync" [ sync2 "cmp" ((y >=:. 9) |: q_s); q_s ];
  (* A capture of domain a qualified by a synchroniser of a third domain
     c: the qualifier says nothing about the data. *)
  let clk_c = input "clk_c" 1 in
  let c_flag = reg (Reg_spec.create ~clock:clk_c ()) din.:(0) -- "c_flag" in
  let c_s = sync2 "cflag" c_flag in
  check "bad_unrelated_qualifier" [ reg rb ~enable:c_s (source "w" 1) -- "w_b"; c_s ];
  (* A synchroniser's first flop with a clock enable. *)
  let f = source "f" 1 in
  let f_s1 = reg rb ~enable:din.:(2) f -- "f_s1" in
  check "bad_sync_enable" [ reg rb f_s1 -- "f_s2" ];
  (* The first flop drives two flops. *)
  let g_s1 = reg rb (source "g" 1) -- "g_s1" in
  check "bad_sync_fanout" [ reg rb g_s1 -- "g_s2"; reg rb ~enable:din.:(1) g_s1 -- "g_s2b" ];
  (* The second flop on the other clock edge. *)
  let h_s1 = reg rb (source "h" 1) -- "h_s1" in
  check "bad_sync_edge"
    [ reg (Reg_spec.override rb ~clock_edge:Falling) h_s1 -- "h_s2" ];
  (* --io-sync names whole ports: "din" does not cover "dinx". *)
  let dinx = input "dinx" 1 in
  check "bad_io_prefix" [ reg rb (dinx &: din.:(1)) -- "dinx_b" ];
  (* A reset from domain a on a domain b flop. *)
  let rst = source "rst" 1 in
  check "bad_reset" [ reg (Reg_spec.create ~clock:clk_b ~clear:rst ()) din -- "cleared_b" ];
  [%expect
    {|
    bad_unsync: 0 synchroniser(s), 0 handshake capture(s), 1 failure(s)
      FAIL (logic before the synchroniser's first flop (not a flop output or an input pin))
    bad_logic_between: 0 synchroniser(s), 0 handshake capture(s), 1 failure(s)
      FAIL (logic, an enable, another domain or another clock edge between the synchroniser's two flops)
    bad_binary: 4 synchroniser(s), 0 handshake capture(s), 1 failure(s)
      FAIL multi-bit synchroniser (4 bits) of a register not declared Gray (name must end in _gray)
    bad_async_pin: 0 synchroniser(s), 0 handshake capture(s), 1 failure(s)
      FAIL (logic before the synchroniser's first flop (not a flop output or an input pin))
    bad_handshake_logic: 1 synchroniser(s), 0 handshake capture(s), 1 failure(s)
      FAIL (logic before the synchroniser's first flop (not a flop output or an input pin))
    bad_comparator_sync: 1 synchroniser(s), 0 handshake capture(s), 1 failure(s)
      FAIL (logic before the synchroniser's first flop (not a flop output or an input pin))
    bad_unrelated_qualifier: 1 synchroniser(s), 0 handshake capture(s), 2 failure(s)
      FAIL declared synchronous I/O captured in several domains: clock clk_a, clock clk_c
      FAIL (synchroniser flop has a clock enable)
    bad_sync_enable: 0 synchroniser(s), 0 handshake capture(s), 1 failure(s)
      FAIL (synchroniser flop has a clock enable)
    bad_sync_fanout: 0 synchroniser(s), 0 handshake capture(s), 1 failure(s)
      FAIL (the synchroniser's first flop drives more than one input)
    bad_sync_edge: 0 synchroniser(s), 0 handshake capture(s), 1 failure(s)
      FAIL (logic, an enable, another domain or another clock edge between the synchroniser's two flops)
    bad_io_prefix: 0 synchroniser(s), 0 handshake capture(s), 1 failure(s)
      FAIL (logic before the synchroniser's first flop (not a flop output or an input pin))
    bad_reset: 0 synchroniser(s), 0 handshake capture(s), 5 failure(s)
      FAIL reset from clock clk_a
      FAIL reset from clock clk_a
      FAIL reset from clock clk_a
      FAIL reset from clock clk_a
      FAIL declared synchronous I/O captured in several domains: clock clk_a, clock clk_b
    |}]
;;

(* Distributed RAM written on clock a and read asynchronously by a clock-b
   address (the framebuffer's palette): a dual-clock memory, its data in
   domain b. An address mixing both domains is a crossing. *)
let lutram ~addr =
  let addr_a = source "wad" 4 in
  (multiport_memory
     16
     ~write_ports:
       [| { write_clock = clk_a; write_address = addr_a; write_enable = vdd; write_data = source "wd" 4 }
       |]
     ~read_addresses:[| addr |]).(0)
;;

let%expect_test "distributed RAM read in another domain" =
  (* a clock-b counter: din is captured in domain a only *)
  let addr_b = reg_fb rb ~width:4 ~f:(fun x -> x +:. 1) -- "rad_b" in
  check "good_lutram" [ reg rb (lutram ~addr:addr_b) -- "q_b" ];
  check "bad_lutram_mixed_address" [ reg rb (lutram ~addr:(addr_b ^: source "rad_a" 4)) -- "q_b" ];
  [%expect {|
    good_lutram: 0 synchroniser(s), 0 handshake capture(s), 0 failure(s)
    bad_lutram_mixed_address: 0 synchroniser(s), 0 handshake capture(s), 4 failure(s)
      FAIL (logic before the synchroniser's first flop (not a flop output or an input pin))
      FAIL (logic before the synchroniser's first flop (not a flop output or an input pin))
      FAIL (logic before the synchroniser's first flop (not a flop output or an input pin))
      FAIL (logic before the synchroniser's first flop (not a flop output or an input pin))
    |}]
;;
