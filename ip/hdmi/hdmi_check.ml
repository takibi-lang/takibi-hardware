(* hdmi_check.exe bars FRAME.ppm (#47): the i9's HDMI picture, captured by
   scripts/hdmi_capture.sh (a UVC dongle, YUYV 640x480, as binary PPM),
   against Dvi.Colour_bars' eight bars.

   Each bar's colour is the per-channel median of a strip in its middle
   (20 pixels in from each edge, rows 40..439); a channel must be at
   least [high] where the bar has it at full scale and at most [low]
   where it has none: the capture subsamples chroma (YUYV) and scales
   levels, so exact values are not expected. Each boundary between bars
   must lie within [edge_slack] pixels of k * 80 on the middle row. The
   same frame is then checked against the bars rotated by one, which must
   fail (the check can fail). Exit 1 on a failure. *)
open! Base
open Stdio

let width = 640
let height = 480
let bars = 8
let bar_w = width / bars
let high = 160
let low = 96
let edge_slack = 6

(* Binary PPM (P6, maxval 255): (width, height, rgb bytes) *)
let read_ppm file =
  let s = In_channel.read_all file in
  let pos = ref 0 in
  let rec skip () =
    if !pos < String.length s then (
      match s.[!pos] with
      | ' ' | '\n' | '\r' | '\t' ->
        Int.incr pos;
        skip ()
      | '#' ->
        while !pos < String.length s && not (Char.equal s.[!pos] '\n') do
          Int.incr pos
        done;
        skip ()
      | _ -> ())
  in
  let token () =
    skip ();
    let start = !pos in
    while !pos < String.length s && not (Char.is_whitespace s.[!pos]) do
      Int.incr pos
    done;
    String.sub s ~pos:start ~len:(!pos - start)
  in
  if not (String.equal (token ()) "P6") then failwith (file ^ ": not a binary PPM");
  let w = Int.of_string (token ()) in
  let h = Int.of_string (token ()) in
  if Int.of_string (token ()) <> 255 then failwith (file ^ ": maxval is not 255");
  Int.incr pos;
  if String.length s - !pos < w * h * 3 then failwith (file ^ ": short pixel data");
  w, h, String.sub s ~pos:!pos ~len:(w * h * 3)
;;

let channel px ~x ~y c = Char.to_int px.[(((y * width) + x) * 3) + c]

let median l =
  let a = List.sort l ~compare:Int.compare |> Array.of_list in
  a.(Array.length a / 2)
;;

(* full-scale flags of bar [k] in the order [order] (bar k shows colour
   [order k]) *)
let flags order k =
  let r, g, b = Dvi.Colour_bars.bar_colour (order k) in
  [| r; g; b |]
;;

let matches px order =
  let errors = ref [] in
  let err fmt = Printf.ksprintf (fun e -> errors := e :: !errors) fmt in
  for k = 0 to bars - 1 do
    let f = flags order k in
    let m =
      Array.init 3 ~f:(fun c ->
        median
          (List.concat_map (List.range ~stride:8 40 440) ~f:(fun y ->
             List.map (List.range ((k * bar_w) + 20) (((k + 1) * bar_w) - 20)) ~f:(fun x ->
               channel px ~x ~y c))))
    in
    Array.iteri m ~f:(fun c v ->
      if f.(c) && v < high then err "bar %d channel %d: %d, want >= %d" k c v high;
      if (not f.(c)) && v > low then err "bar %d channel %d: %d, want <= %d" k c v low);
    if k > 0
    then (
      (* the first column of the middle row that has bar k's colour *)
      let is_bar x =
        Array.for_all (Array.init 3 ~f:Fn.id) ~f:(fun c ->
          let v = channel px ~x ~y:(height / 2) c in
          if f.(c) then v >= high else v <= low)
      in
      let edge = k * bar_w in
      match
        List.find (List.range (edge - edge_slack) (edge + edge_slack + 1)) ~f:is_bar
      with
      | Some _ -> ()
      | None -> err "bar %d does not start within %d pixels of x=%d" k edge_slack edge)
  done;
  List.rev !errors
;;

let bars_check file =
  let w, h, px = read_ppm file in
  if w <> width || h <> height then failwith (Printf.sprintf "%s: %dx%d, want 640x480" file w h);
  let errors = matches px Fn.id in
  let rotated = matches px (fun k -> (k + 1) % bars) in
  List.iter errors ~f:(printf "  %s\n");
  printf "bars: %d error(s); rotated bars (must fail): %d error(s)\n" (List.length errors)
    (List.length rotated);
  if not (List.is_empty errors) || List.is_empty rotated
  then (
    print_endline "FAIL hdmi-check bars";
    Stdlib.exit 1);
  print_endline "PASS hdmi-check bars"
;;

let () =
  match Sys.get_argv () with
  | [| _; "bars"; file |] -> bars_check file
  | _ ->
    eprintf "usage: hdmi_check.exe bars FRAME.ppm\n";
    Stdlib.exit 2
;;
