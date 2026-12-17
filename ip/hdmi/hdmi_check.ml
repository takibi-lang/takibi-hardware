(* hdmi_check.exe bars FRAME.ppm (#47): the i9's HDMI picture, captured by
   scripts/hdmi_capture.sh (a UVC dongle, YUYV, as binary PPM), against
   Dvi.Colour_bars' eight bars, at the frame's own size (640x480, or
   1920x1080 for #48's 1080p30).

   Each bar's colour is the per-channel median of a strip in its middle
   (a quarter of a bar in from each edge, the middle five sixths of the
   rows); a channel must be at
   least [high] where the bar has it at full scale and at most [low]
   where it has none: the capture subsamples chroma (YUYV) and scales
   levels, so exact values are not expected. Each boundary between bars
   must lie within [edge_slack] pixels of k * width / 8 on the middle row (scaled
   from 640). The
   same frame is then checked against the bars rotated by one, which must
   fail (the check can fail). Exit 1 on a failure. *)
open! Base
open Stdio

(* the [bands] check's frame; [bars] takes the frame's size *)
let width = 640
let height = 480
let bars = 8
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

let channel ?(w = width) px ~x ~y c = Char.to_int px.[(((y * w) + x) * 3) + c]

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

let matches ~w ~h px order =
  let bar_w = w / bars in
  let inset = bar_w / 4 in
  let slack = edge_slack * w / 640 in
  let channel = channel ~w in
  let errors = ref [] in
  let err fmt = Printf.ksprintf (fun e -> errors := e :: !errors) fmt in
  for k = 0 to bars - 1 do
    let f = flags order k in
    let m =
      Array.init 3 ~f:(fun c ->
        median
          (List.concat_map (List.range ~stride:8 (h / 12) (h - (h / 12))) ~f:(fun y ->
             List.map (List.range ((k * bar_w) + inset) (((k + 1) * bar_w) - inset)) ~f:(fun x ->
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
          let v = channel px ~x ~y:(h / 2) c in
          if f.(c) then v >= high else v <= low)
      in
      let edge = k * bar_w in
      match
        List.find (List.range (edge - slack) (edge + slack + 1)) ~f:is_bar
      with
      | Some _ -> ()
      | None -> err "bar %d does not start within %d pixels of x=%d" k slack edge)
  done;
  List.rev !errors
;;

let bars_check file =
  let w, h, px = read_ppm file in
  if w % bars <> 0 || w < 320 || h < 240
  then failwith (Printf.sprintf "%s: %dx%d is not a bars frame" file w h);
  printf "bars: %dx%d frame\n" w h;
  let errors = matches ~w ~h px Fn.id in
  let rotated = matches ~w ~h px (fun k -> (k + 1) % bars) in
  List.iter errors ~f:(printf "  %s\n");
  printf "bars: %d error(s); rotated bars (must fail): %d error(s)\n" (List.length errors)
    (List.length rotated);
  if not (List.is_empty errors) || List.is_empty rotated
  then (
    print_endline "FAIL hdmi-check bars";
    Stdlib.exit 1);
  print_endline "PASS hdmi-check bars"
;;

(* hdmi_check.exe bands FRAME.ppm: soc_i9 FB=1 showing the picture the
   Takibi riscv32 fb harness kernel draws: 8-line bands, band b in
   palette colour b land 15, with entries 1 and 15 set to 0xFFFFFF and
   0x3366CC and the rest Fb_contract.default_palette.

   Band b's colour is the per-channel median of its two middle rows
   (8b+3, 8b+4), taken separately in a left, a middle and a right strip
   (so a horizontally cropped or shifted picture fails too). The capture
   stretches levels (0xAA reads about 200..255, 0x55 about 20..70), so each
   median is compared with every expected colour through [capture_level]
   and must be nearest to its own, within [band_tolerance]. The same
   frame is then checked against the bands shifted by one colour, which
   must fail. *)
let band_h = 8
let band_tolerance = 90

let band_palette =
  Array.mapi Fb.Fb_contract.default_palette ~f:(fun i c ->
    match i with
    | 1 -> 0xFFFFFF
    | 15 -> 0x3366CC
    | _ -> c)
;;

(* an expected 8-bit level as the dongle reports it, roughly *)
let capture_level v = Int.clamp_exn (((v * 224) / 100) - 150) ~min:0 ~max:255

let expected_rgb i =
  let c = band_palette.(i land 15) in
  [| (c lsr 16) land 0xFF; (c lsr 8) land 0xFF; c land 0xFF |]
  |> Array.map ~f:capture_level
;;

let distance a b =
  Array.fold (Array.init 3 ~f:Fn.id) ~init:0 ~f:(fun acc c ->
    acc + ((a.(c) - b.(c)) * (a.(c) - b.(c))))
  |> Float.of_int
  |> Float.sqrt
  |> Float.iround_nearest_exn
;;

let strips = [ "left", 8, 88; "middle", 280, 360; "right", 552, 632 ]

let bands_match px ~shift =
  let errors = ref [] in
  let err fmt = Printf.ksprintf (fun e -> errors := e :: !errors) fmt in
  for b = 0 to (height / band_h) - 1 do
    List.iter strips ~f:(fun (name, x0, x1) ->
      let m =
        Array.init 3 ~f:(fun c ->
          median
            (List.concat_map [ (b * band_h) + 3; (b * band_h) + 4 ] ~f:(fun y ->
               List.map (List.range x0 x1) ~f:(fun x -> channel px ~x ~y c))))
      in
      let want = (b + shift) land 15 in
      let d = distance m (expected_rgb want) in
      let nearest =
        List.min_elt (List.range 0 16) ~compare:(fun i j ->
          Int.compare (distance m (expected_rgb i)) (distance m (expected_rgb j)))
        |> Option.value_exn
      in
      if d > band_tolerance || (nearest <> want && distance m (expected_rgb nearest) < d)
      then
        err "band %d %s: (%d,%d,%d) is %d from colour %d (nearest %d)" b name m.(0) m.(1)
          m.(2) d want nearest)
  done;
  List.rev !errors
;;

let bands_check file =
  let w, h, px = read_ppm file in
  if w <> width || h <> height then failwith (Printf.sprintf "%s: %dx%d, want 640x480" file w h);
  let errors = bands_match px ~shift:0 in
  let shifted = bands_match px ~shift:1 in
  List.iter errors ~f:(printf "  %s\n");
  printf "bands: %d error(s); bands shifted by one colour (must fail): %d error(s)\n"
    (List.length errors) (List.length shifted);
  if not (List.is_empty errors) || List.is_empty shifted
  then (
    print_endline "FAIL hdmi-check bands";
    Stdlib.exit 1);
  print_endline "PASS hdmi-check bands"
;;

let () =
  match Sys.get_argv () with
  | [| _; "bars"; file |] -> bars_check file
  | [| _; "bands"; file |] -> bands_check file
  | _ ->
    eprintf "usage: hdmi_check.exe (bars | bands) FRAME.ppm\n";
    Stdlib.exit 2
;;
