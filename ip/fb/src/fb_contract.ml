(* The framebuffer's software contract (takibi issue #1628): the single
   source of the region bases, register offsets, field bit ranges, reset
   values and format codes. The RTL (Framebuffer) decodes its registers and
   slices its fields from these values, and [to_tkb] prints them as the
   Takibi source file that takibi checks in and regenerates (maintainer
   decision D60 Q2 (b)).

   The register map does not depend on the resolution or on where the
   pixels live (D60 Q1, staged): WIDTH, HEIGHT, STRIDE, FORMAT, BASE and
   SIZE are read-only registers a driver reads at run time. [stage1] is the
   one geometry built now (640x480, 4 bpp indexed, pixels in block RAM); a
   later SDRAM variant changes [geometry] values and BASE's access, not the
   offsets. *)
open! Base

let version = 1

(* "TFB" and the contract version in the low byte. *)
let id = 0x5446_4200 lor version

(* Physical regions in the SoC (Soc_top's decoder). *)
let mem_base = 0x3000_0000
let regs_base = 0x3100_0000
let regs_bytes = 0x100

(* The decoder's window for the pixel memory: everything below the
   registers. A driver maps this much and keeps to SIZE inside it. *)
let mem_window_bytes = regs_base - mem_base

(* Pixel formats (FORMAT register). *)
let format_indexed4_le = 1

(* Reserved for a later SDRAM variant; no RTL produces it yet. *)
let format_rgb565 = 2

type access =
  | Ro
  | Rw

type field =
  { field : string
  ; lsb : int
  ; width : int
  }

type register =
  { name : string
  ; offset : int
  ; count : int (* > 1: an array of 32-bit words *)
  ; access : access
  ; fields : field list
  ; doc : string
  }

let reg ?(count = 1) ?(fields = []) name offset access doc =
  { name; offset; count; access; fields; doc }
;;

let palette_entries = 16

let registers =
  [ reg "id" 0x00 Ro "TFB magic and contract version (low byte)"
  ; reg
      "ctrl"
      0x04
      Rw
      "output control; applied by the pixel side at the next vertical blank"
      ~fields:
        [ { field = "enable"; lsb = 0; width = 1 }; { field = "test"; lsb = 1; width = 1 } ]
  ; reg "format" 0x08 Ro "pixel format code (FB_FORMAT_*)"
  ; reg "width" 0x0C Ro "visible pixels per line"
  ; reg "height" 0x10 Ro "visible lines"
  ; reg "stride" 0x14 Ro "bytes per line in the pixel memory"
  ; reg "base" 0x18 Ro "physical address of the pixel memory"
  ; reg "size" 0x1C Ro "bytes of pixel memory"
  ; reg
      "status"
      0x20
      Ro
      "raster status, sampled from the pixel clock domain"
      ~fields:
        [ { field = "in_vblank"; lsb = 0; width = 1 }
        ; { field = "frame"; lsb = 16; width = 16 }
        ]
  ; reg
      "palette"
      0x40
      Rw
      ~count:palette_entries
      "RGB888 palette; applied at the next vertical blank"
      ~fields:
        [ { field = "blue"; lsb = 0; width = 8 }
        ; { field = "green"; lsb = 8; width = 8 }
        ; { field = "red"; lsb = 16; width = 8 }
        ]
  ]
;;

let find name = List.find_exn registers ~f:(fun r -> String.equal r.name name)
let offset name = (find name).offset

let field reg_name field_name =
  List.find_exn (find reg_name).fields ~f:(fun f -> String.equal f.field field_name)
;;

type geometry =
  { width : int
  ; height : int
  ; bits_per_pixel : int
  ; format : int
  }

let stage1 = { width = 640; height = 480; bits_per_pixel = 4; format = format_indexed4_le }
let stride g = g.width * g.bits_per_pixel / 8
let size g = stride g * g.height

(* The 16 VGA text-mode colours, palette entry k's reset value. *)
let default_palette =
  [| 0x000000
   ; 0x0000AA
   ; 0x00AA00
   ; 0x00AAAA
   ; 0xAA0000
   ; 0xAA00AA
   ; 0xAA5500
   ; 0xAAAAAA
   ; 0x555555
   ; 0x5555FF
   ; 0x55FF55
   ; 0x55FFFF
   ; 0xFF5555
   ; 0xFF55FF
   ; 0xFFFF55
   ; 0xFFFFFF
  |]
;;

(* Reset value of a single-word register in geometry [g]; None for
   registers whose value is live (status). *)
let reset g name =
  match name with
  | "id" -> Some id
  | "ctrl" -> Some 0
  | "format" -> Some g.format
  | "width" -> Some g.width
  | "height" -> Some g.height
  | "stride" -> Some (stride g)
  | "base" -> Some mem_base
  | "size" -> Some (size g)
  | _ -> None
;;

(* Pixel (x, y) of an INDEXED4_LE framebuffer: the byte at y * stride + x / 2,
   bits 3..0 for even x, 7..4 for odd x. *)
let indexed4_byte_offset g ~x ~y = (y * stride g) + (x / 2)
let indexed4_nibble_lsb ~x = 4 * (x land 1)

(* Consistency of the contract itself: offsets word-aligned, inside the
   register window and not overlapping; fields inside 32 bits and not
   overlapping; the stage-1 memory fits the 16 MiB region below
   [regs_base]. Raises on the first violation. *)
let check () =
  let words =
    List.concat_map registers ~f:(fun r ->
      if r.offset % 4 <> 0 then Printf.failwithf "%s: offset not word-aligned" r.name ();
      if r.offset + (4 * r.count) > regs_bytes
      then Printf.failwithf "%s: outside the register window" r.name ();
      let bits = ref 0 in
      List.iter r.fields ~f:(fun f ->
        if f.lsb < 0 || f.width < 1 || f.lsb + f.width > 32
        then Printf.failwithf "%s.%s: outside 32 bits" r.name f.field ();
        let m = ((1 lsl f.width) - 1) lsl f.lsb in
        if !bits land m <> 0 then Printf.failwithf "%s.%s: overlaps" r.name f.field ();
        bits := !bits lor m);
      List.init r.count ~f:(fun k -> r.offset + (4 * k)))
  in
  (match List.find_a_dup words ~compare:Int.compare with
   | Some o -> Printf.failwithf "register offset 0x%x used twice" o ()
   | None -> ());
  if size stage1 > regs_base - mem_base then failwith "pixel memory overlaps the registers";
  if stage1.format = format_indexed4_le && palette_entries <> 1 lsl stage1.bits_per_pixel
  then failwith "palette size does not match bits per pixel"
;;

(* The contract as a Takibi source file. Only ASCII; every number in hex
   or decimal as Takibi accepts it. *)
let to_tkb () =
  check ();
  let b = Buffer.create 4096 in
  let p fmt = Printf.bprintf b fmt in
  let upper = String.uppercase in
  p "// GENERATED by takibi-hardware ip/fb/bin/contract.exe tkb from\n";
  p "// ip/fb/src/fb_contract.ml (takibi issue #1628). Do not edit: bump\n";
  p "// hardware.lock and regenerate (make fb-contract-update).\n";
  p "//\n";
  p "// The framebuffer register map is independent of the resolution and of\n";
  p "// the memory the pixels live in: a driver reads FORMAT, WIDTH, HEIGHT,\n";
  p "// STRIDE, BASE and SIZE at run time. The FB_STAGE1_* constants describe\n";
  p "// the one geometry the hardware builds now, for tests and checks.\n\n";
  p "io struct FbRegs {\n";
  List.iter registers ~f:(fun r ->
    if r.count = 1
    then p "    %s: u32 at 0x%02x;\n" r.name r.offset
    else p "    %s: [u32; %d] at 0x%02x;\n" r.name r.count r.offset);
  p "}\n\n";
  p "// The pixel memory window; SIZE bytes of it hold pixels.\n";
  p "io struct FbMem {\n    bytes: [u8; %d] at 0x00;\n}\n\n" mem_window_bytes;
  p "const FB_CONTRACT_VERSION: u32 = %d;\n" version;
  p "const FB_ID: u32 = 0x%08x;\n" id;
  p "const FB_MEM_BASE: usize = 0x%08x;\n" mem_base;
  p "const FB_MEM_WINDOW_BYTES: usize = 0x%x;\n" mem_window_bytes;
  p "const FB_REGS_BASE: usize = 0x%08x;\n" regs_base;
  p "const FB_REGS_BYTES: usize = 0x%x;\n" regs_bytes;
  p "const FB_FORMAT_INDEXED4_LE: u32 = %d;\n" format_indexed4_le;
  p "const FB_FORMAT_RGB565: u32 = %d;\n" format_rgb565;
  p "const FB_PALETTE_ENTRIES: usize = %d;\n" palette_entries;
  List.iter registers ~f:(fun r ->
    List.iter r.fields ~f:(fun f ->
      let n = Printf.sprintf "FB_%s_%s" (upper r.name) (upper f.field) in
      p "const %s_SHIFT: u32 = %d;\n" n f.lsb;
      p "const %s_MASK: u32 = 0x%x;\n" n (((1 lsl f.width) - 1) lsl f.lsb)));
  let g = stage1 in
  p "const FB_STAGE1_WIDTH: u32 = %d;\n" g.width;
  p "const FB_STAGE1_HEIGHT: u32 = %d;\n" g.height;
  p "const FB_STAGE1_STRIDE: u32 = %d;\n" (stride g);
  p "const FB_STAGE1_SIZE: u32 = %d;\n" (size g);
  p "const FB_STAGE1_FORMAT: u32 = %d;\n" g.format;
  Buffer.contents b
;;
