(* Test pattern: eight vertical colour bars of equal width across the
   active line, in the usual order white, yellow, cyan, green, magenta,
   red, blue, black (left to right), each channel either 0 or 255. *)
open! Base
open! Hardcaml
open Signal

type rgb =
  { red : Signal.t
  ; green : Signal.t
  ; blue : Signal.t
  }

(* Bar [k] (0 = leftmost) as (red, green, blue) full-scale flags: the
   bar index bits complemented, red <- bit 1, green <- bit 2, blue <- bit 0. *)
let bar_colour k = (k land 2 = 0, k land 4 = 0, k land 1 = 0)

let create ~h_active ~x =
  let bar_width = h_active / 8 in
  (* Bar index from comparisons (x < k * bar_width), no divider. *)
  let index =
    List.range 1 8
    |> List.map ~f:(fun k -> uresize (x >=:. k * bar_width) 3)
    |> List.reduce_exn ~f:( +: )
  in
  let channel f =
    mux index (List.init 8 ~f:(fun k -> if f (bar_colour k) then ones 8 else zero 8))
  in
  { red = channel (fun (r, _, _) -> r)
  ; green = channel (fun (_, g, _) -> g)
  ; blue = channel (fun (_, _, b) -> b)
  }
;;
