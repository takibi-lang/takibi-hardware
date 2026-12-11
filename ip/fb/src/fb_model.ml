(* Reference model of what the framebuffer shows (#1628): the pixel at
   (x, y) of an INDEXED4_LE image as (red, green, blue), from the pixel
   memory's bytes, the palette and CTRL, as Fb_contract defines them.
   [nibble_order] exists for the negative test: [`High_first] is the
   wrong order (even x in bits 7..4), which the scanout test must reject. *)
open! Base

type t =
  { mem : Bytes.t
  ; palette : int array (* RGB888 *)
  ; mutable enable : bool
  ; mutable test : bool
  }

let create (g : Fb_contract.geometry) =
  { mem = Bytes.make (Fb_contract.size g) '\000'
  ; palette = Array.copy Fb_contract.default_palette
  ; enable = false
  ; test = false
  }
;;

let index ?(nibble_order = `Low_first) g t ~x ~y =
  let byte = Char.to_int (Bytes.get t.mem (Fb_contract.indexed4_byte_offset g ~x ~y)) in
  let lsb =
    match nibble_order with
    | `Low_first -> Fb_contract.indexed4_nibble_lsb ~x
    | `High_first -> 4 - Fb_contract.indexed4_nibble_lsb ~x
  in
  (byte lsr lsb) land 0xf
;;

(* Colour bars of Dvi.Colour_bars as RGB888. *)
let bar (g : Fb_contract.geometry) ~x =
  let r, gr, b = Dvi.Colour_bars.bar_colour (x / (g.width / 8)) in
  let c f = if f then 0xff else 0 in
  (c r lsl 16) lor (c gr lsl 8) lor c b
;;

let pixel ?nibble_order g t ~x ~y =
  if t.test
  then bar g ~x
  else if t.enable
  then t.palette.(index ?nibble_order g t ~x ~y)
  else 0
;;
