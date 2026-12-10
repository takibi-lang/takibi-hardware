(* Reference model of the DVI 1.0 TMDS encoder (DVI 1.0 specification,
   section 3.2.3, figure 3-5), written as directly from the flow chart as
   possible: the running disparity [cnt] is a plain integer. The Hardcaml
   encoder (Tmds) is tested against it. *)
open! Base

type state = { cnt : int }

let initial = { cnt = 0 }
let ones x n = List.count (List.range 0 n) ~f:(fun i -> (x lsr i) land 1 = 1)
let bit x i = (x lsr i) land 1

(* The 10-bit control symbols for (c1, c0), transmitted LSB first. *)
let control ~c0 ~c1 =
  match c1, c0 with
  | false, false -> 0b1101010100
  | false, true -> 0b0010101011
  | true, false -> 0b0101010100
  | true, true -> 0b1010101011
;;

(* Returns the 10-bit symbol (bit 0 is sent first) and the next state. *)
let encode state ~de ~data ~c0 ~c1 =
  if not de
  then control ~c0 ~c1, { cnt = 0 }
  else (
    let n1d = ones data 8 in
    let use_xnor = n1d > 4 || (n1d = 4 && bit data 0 = 0) in
    let qm = ref (bit data 0) in
    for i = 1 to 7 do
      let prev = bit !qm (i - 1) in
      let b = if use_xnor then 1 - (prev lxor bit data i) else prev lxor bit data i in
      qm := !qm lor (b lsl i)
    done;
    let qm = !qm lor (if use_xnor then 0 else 1 lsl 8) in
    let n1 = ones qm 8 in
    let n0 = 8 - n1 in
    let qm8 = bit qm 8 in
    let low = qm land 0xff in
    let inv = lnot low land 0xff in
    if state.cnt = 0 || n1 = n0
    then (
      let sym = ((1 - qm8) lsl 9) lor (qm8 lsl 8) lor if qm8 = 1 then low else inv in
      let cnt = if qm8 = 0 then state.cnt + (n0 - n1) else state.cnt + (n1 - n0) in
      sym, { cnt })
    else if (state.cnt > 0 && n1 > n0) || (state.cnt < 0 && n0 > n1)
    then (
      let sym = (1 lsl 9) lor (qm8 lsl 8) lor inv in
      sym, { cnt = state.cnt + (2 * qm8) + (n0 - n1) })
    else (
      let sym = (qm8 lsl 8) lor low in
      sym, { cnt = state.cnt - (2 * (1 - qm8)) + (n1 - n0) }))
;;
