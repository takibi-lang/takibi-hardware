(* TMDS encoder for one DVI channel (DVI 1.0, section 3.2.3): 8-bit pixel
   data with transition minimisation and DC balance while [de] is high,
   one of four control symbols (c1, c0) otherwise. Bit 0 of [symbol] is
   transmitted first. The reference is Tmds_model.

   The encoder runs in the 5x bit-clock domain with a pixel [enable] (one
   cycle in five), so it is pipelined to meet the bit clock: stage 1
   registers q_m and its disparity, stage 2 the symbol and the running
   disparity. [symbol] follows the inputs by two enabled cycles. *)
open! Base
open! Hardcaml
open Signal

module I = struct
  type 'a t =
    { clock : 'a
    ; clear : 'a
    ; enable : 'a
    ; de : 'a
    ; data : 'a [@bits 8]
    ; c0 : 'a
    ; c1 : 'a
    }
  [@@deriving hardcaml]
end

module O = struct
  type 'a t = { symbol : 'a [@bits 10] } [@@deriving hardcaml]
end

let latency = 2

(* Population count as a [width]-bit unsigned value. *)
let popcount ~width s =
  bits_lsb s |> List.map ~f:(fun b -> uresize b width) |> List.reduce_exn ~f:( +: )
;;

let control_symbols = [ 0b1101010100; 0b0010101011; 0b0101010100; 0b1010101011 ]

let create scope (i : _ I.t) =
  ignore (scope : Scope.t);
  let spec = Reg_spec.create ~clock:i.clock ~clear:i.clear () in
  let reg_e s = reg spec ~enable:i.enable s in
  (* Stage 1: transition minimisation. *)
  let d = i.data in
  let n1d = popcount ~width:4 d in
  let use_xnor = n1d >:. 4 |: (n1d ==:. 4 &: ~:(d.:(0))) in
  (* q_m[k] = q_m[k-1] xor d[k], complemented in XNOR mode. *)
  let qm_low =
    List.fold
      (List.range 1 8)
      ~init:[ d.:(0) ]
      ~f:(fun acc k -> (List.hd_exn acc ^: d.:(k) ^: use_xnor) :: acc)
    |> concat_msb
  in
  (* Disparity of q_m[7:0], n1 - n0 = 2 * n1 - 8, in 5 signed bits. *)
  let disp = sll (popcount ~width:5 qm_low) 1 -:. 8 in
  let%hw s1_qm = reg_e qm_low in
  let%hw s1_qm8 = reg_e ~:use_xnor in
  let%hw s1_disp = reg_e disp in
  let%hw s1_de = reg_e i.de in
  let%hw s1_ctrl =
    reg_e (mux (i.c1 @: i.c0) (List.map control_symbols ~f:(of_int ~width:10)))
  in
  (* Stage 2: DC balance. The running disparity stays within -8..+8
     (DVI 1.0), so 5 signed bits suffice. *)
  let%hw_var cnt = Always.Variable.reg ~enable:i.enable ~width:5 spec in
  let%hw_var symbol = Always.Variable.reg ~enable:i.enable ~width:10 spec in
  let qm = s1_qm
  and qm8 = s1_qm8
  and disp = s1_disp in
  let two b = uresize (b @: gnd) 5 in
  (* Invert when the running disparity and q_m's disparity have the same
     sign (both nonzero). *)
  let same_sign = msb cnt.value ==: msb disp in
  Always.(
    compile
      [ if_
          ~:s1_de
          [ cnt <--. 0; symbol <-- s1_ctrl ]
        @@ elif
             (cnt.value ==:. 0 |: (disp ==:. 0))
             [ symbol <-- (~:qm8 @: qm8 @: mux2 qm8 qm ~:qm)
             ; cnt <-- mux2 qm8 (cnt.value +: disp) (cnt.value -: disp)
             ]
        @@ elif
             same_sign
             [ symbol <-- (vdd @: qm8 @: ~:qm); cnt <-- cnt.value +: two qm8 -: disp ]
             [ symbol <-- (gnd @: qm8 @: qm); cnt <-- cnt.value -: two ~:qm8 +: disp ]
      ]);
  { O.symbol = symbol.value }
;;

let hierarchical ?(instance = "tmds") scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"tmds" ~instance create i
;;
