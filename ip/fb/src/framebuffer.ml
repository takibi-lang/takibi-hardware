(* CPU-writable framebuffer with DVI scanout (takibi issue #1628, stage 1:
   640x480, 4 bpp indexed, pixels in block RAM).

   Two clock domains:
   - [clock] (the SoC clock): two register-bus targets, the pixel memory
     ([mem_read]/[mem_write], byte offset in [addr], byte mask) and the
     control registers ([reg_read]/[reg_write], 32-bit accesses; a write
     with a partial byte mask is ignored). Read data is registered and
     valid in the cycle after the request, as on Soc.Regbus.
   - [pixel_clock] (5x the pixel clock, Dvi.Dvi_tx's clock): the raster,
     the second read port of the pixel memory, the palette lookup and the
     TMDS lanes.

   Every offset, field and reset value comes from Fb_contract.

   The pixel memory is four byte-wide RAMs (one per byte lane, so byte and
   halfword writes need no read-modify-write); each has one port on
   [clock] that reads or writes and one read port on [pixel_clock].

   CTRL and PALETTE are written into shadow registers on [clock]; each
   write flips [req]. The pixel side synchronises [req] through two flops
   and, at the first cycle of vertical blank, copies the shadow registers
   if [req] differs from its [ack]; so a frame never mixes two palettes.
   The shadow registers have been stable for at least two pixel clocks
   when the copy sees the new [req]. A write that lands in the copy cycle
   itself flips [req] again, so the next blank copies the settled value.
   STATUS crosses the other way: IN_VBLANK through two flops, the frame
   counter as a Gray code through two flops.

   Pixel pipeline (in [pixel_clock] cycles after the raster counters move,
   which happens once every five cycles): cycle 0 issues the word address,
   cycle 1 has the word and registers the nibble, cycle 2 registers the
   palette colour, and Dvi_tx samples the colour in cycle 4. *)
open! Base
open! Hardcaml
open Signal
module C = Fb_contract

module I = struct
  type 'a t =
    { clock : 'a
    ; clear : 'a
    ; mem_read : 'a
    ; mem_write : 'a
    ; reg_read : 'a
    ; reg_write : 'a
    ; addr : 'a [@bits 24]
    ; wdata : 'a [@bits 32]
    ; wmask : 'a [@bits 4]
    ; pixel_clock : 'a
    ; pixel_clear : 'a
    }
  [@@deriving hardcaml]
end

module O = struct
  type 'a t =
    { rdata : 'a [@bits 32]
    ; d0 : 'a [@bits 4]
    ; d1 : 'a [@bits 4]
    ; pixel_enable : 'a
    }
  [@@deriving hardcaml]
end

let mode = Dvi.Video_timing.vga_640x480

let gray_to_binary g =
  let n = width g in
  concat_msb
    (List.init n ~f:(fun k ->
       let i = n - 1 - k in
       reduce ~f:( ^: ) (List.init (n - i) ~f:(fun j -> g.:(i + j)))))
;;

let create ?(geometry = C.stage1) scope (i : _ I.t) =
  let ( -- ) = Scope.naming scope in
  let g = geometry in
  assert (g.format = C.format_indexed4_le);
  assert (g.width = mode.h_active && g.height = mode.v_active);
  let sys = Reg_spec.create ~clock:i.clock ~clear:i.clear () in
  let pix = Reg_spec.create ~clock:i.pixel_clock ~clear:i.pixel_clear () in
  let reg_to spec w v = Reg_spec.override spec ~clear_to:(of_int ~width:w v) in
  (* Pixel memory *)
  let words = C.size g / 4 in
  let word_bits = Int.ceil_log2 words in
  let words_per_line = C.stride g / 4 in
  let cpu_word = i.addr.:[word_bits + 1, 2] in
  let cpu_in_range = cpu_word <:. words in
  (* Pixel side, cycle 0: the word address of (x, y). [x], [y] are set by
     the pixel callback below. *)
  let x = wire 10
  and y = wire 10 in
  let%hw de = x <:. g.width &: (y <:. g.height) in
  let pix_word =
    mux2
      de
      (uresize
         ((uresize y word_bits *: of_int ~width:word_bits words_per_line).:[word_bits - 1, 0]
          +: uresize (srl x 3) word_bits)
         word_bits)
      (zero word_bits)
    -- "pix_word"
  in
  let lanes =
    List.init 4 ~f:(fun k ->
      let q =
        Ram.create
          ~name:(Printf.sprintf "fb_mem_%d" k)
          ~attributes:[ Rtl_attribute.create "no_rw_check" ]
          ~collision_mode:Read_before_write
          ~size:words
          ~write_ports:
            [| { write_clock = i.clock
               ; write_address = cpu_word
               ; write_enable = i.mem_write &: i.wmask.:(k) &: cpu_in_range
               ; write_data = i.wdata.:[(8 * k) + 7, 8 * k]
               }
            |]
          ~read_ports:
            [| { read_clock = i.clock; read_address = cpu_word; read_enable = i.mem_read }
             ; { read_clock = i.pixel_clock; read_address = pix_word; read_enable = vdd }
            |]
          ()
      in
      ( q.(0) -- Printf.sprintf "fb_mem_%d_cpu_q" k
      , q.(1) -- Printf.sprintf "fb_mem_%d_pix_q" k ))
  in
  let mem_rdata = concat_lsb (List.map lanes ~f:fst) in
  (* Control registers, [clock] side *)
  let off = i.addr.:[7, 0] in
  let at o = off ==:. o in
  let full_write = i.reg_write &: (i.wmask ==:. 0xf) in
  let ctrl_write = full_write &: at (C.offset "ctrl") in
  let palette = C.find "palette" in
  let palette_write k = full_write &: at (palette.offset + (4 * k)) in
  let palette_writes = List.init C.palette_entries ~f:palette_write in
  let field_slice reg_name field_name s =
    let f = C.field reg_name field_name in
    s.:[f.lsb + f.width - 1, f.lsb]
  in
  let ctrl_sys = reg sys ~enable:ctrl_write i.wdata.:[1, 0] -- "ctrl_sys" in
  assert ((C.field "ctrl" "enable").lsb = 0 && (C.field "ctrl" "test").lsb = 1);
  let palette_sys =
    List.mapi palette_writes ~f:(fun k we ->
      reg (reg_to sys 24 C.default_palette.(k)) ~enable:we i.wdata.:[23, 0]
      -- Printf.sprintf "palette_sys_%d" k)
  in
  assert (
    (C.field "palette" "blue").lsb = 0
    && (C.field "palette" "green").lsb = 8
    && (C.field "palette" "red").lsb = 16);
  let any_shadow_write = reduce ~f:( |: ) (ctrl_write :: palette_writes) in
  let req = Always.Variable.reg ~width:1 sys in
  ignore (req.value -- "req" : Signal.t);
  Always.(compile [ when_ any_shadow_write [ req <-- ~:(req.value) ] ]);
  (* Pixel side: copy at the start of vertical blank *)
  let%hw in_vblank = y >=:. g.height in
  let%hw in_vblank_d = reg pix in_vblank in
  let%hw vblank_start = in_vblank &: ~:in_vblank_d in
  let%hw req_s1 = reg pix req.value in
  let%hw req_s2 = reg pix req_s1 in
  let ack = Always.Variable.reg ~width:1 pix in
  ignore (ack.value -- "ack" : Signal.t);
  let%hw take = vblank_start &: (req_s2 <>: ack.value) in
  let ctrl_pix = reg pix ~enable:take ctrl_sys -- "ctrl_pix" in
  let palette_pix =
    List.mapi palette_sys ~f:(fun k s ->
      reg (reg_to pix 24 C.default_palette.(k)) ~enable:take s
      -- Printf.sprintf "palette_pix_%d" k)
  in
  Always.(compile [ when_ take [ ack <-- req_s2 ] ]);
  let frame = Always.Variable.reg ~width:16 pix in
  ignore (frame.value -- "frame" : Signal.t);
  Always.(compile [ when_ vblank_start [ frame <-- frame.value +:. 1 ] ]);
  let%hw frame_gray = reg pix (frame.value ^: srl frame.value 1) in
  (* Cycle 1: the word arrived; pick the nibble of x *)
  let%hw sel = reg pix x.:[2, 0] in
  let byte = mux sel.:[2, 1] (List.map lanes ~f:snd) in
  let%hw index = reg pix (mux2 sel.:(0) byte.:[7, 4] byte.:[3, 0]) in
  (* Cycle 2: the palette colour *)
  let%hw colour = reg pix (mux index palette_pix) in
  let bars = Dvi.Colour_bars.create ~h_active:g.width ~x in
  let ctrl_enable = field_slice "ctrl" "enable" ctrl_pix in
  let ctrl_test = field_slice "ctrl" "test" ctrl_pix in
  let rgb_of c = c.:[23, 16], c.:[15, 8], c.:[7, 0] in
  let r, gr, b = rgb_of (mux2 ctrl_enable colour (zero 24)) in
  let pixel ~x:tx ~y:ty =
    x <== tx;
    y <== ty;
    { Dvi.Colour_bars.red = mux2 ctrl_test bars.red r
    ; green = mux2 ctrl_test bars.green gr
    ; blue = mux2 ctrl_test bars.blue b
    }
  in
  (* Dvi_tx.create, not .hierarchical: [pixel] reads this module's
     signals (palette, CTRL, the RAM's pixel port), which a separate dvi_tx
     module would take as extra inputs; their names (clock, clear) clash
     with its own ports (B-0059). *)
  let tx =
    Dvi.Dvi_tx.create
      ~mode
      ~pixel
      scope
      { Dvi.Dvi_tx.I.clock = i.pixel_clock; clear = i.pixel_clear }
  in
  (* STATUS into the [clock] domain *)
  let%hw vblank_s1 = reg sys in_vblank in
  let%hw vblank_s2 = reg sys vblank_s1 in
  let%hw frame_s1 = reg sys frame_gray in
  let%hw frame_s2 = reg sys frame_s1 in
  let status =
    let f = C.field "status" "frame" in
    let v = C.field "status" "in_vblank" in
    assert (v.lsb = 0 && f.lsb = 16 && f.width = 16);
    gray_to_binary frame_s2 @: zero 15 @: vblank_s2
  in
  let constant name = of_int ~width:32 (Option.value_exn (C.reset g name)) in
  let read_value =
    List.fold
      (List.rev C.registers)
      ~init:(zero 32)
      ~f:(fun acc (r : C.register) ->
        match r.name with
        | "ctrl" -> mux2 (at r.offset) (uresize ctrl_sys 32) acc
        | "status" -> mux2 (at r.offset) status acc
        | "palette" ->
          List.foldi palette_sys ~init:acc ~f:(fun k acc s ->
            mux2 (at (r.offset + (4 * k))) (uresize s 32) acc)
        | name -> mux2 (at r.offset) (constant name) acc)
  in
  let reg_rdata = reg sys ~enable:i.reg_read read_value -- "reg_rdata" in
  let%hw read_was_mem =
    reg sys ~enable:(i.mem_read |: i.reg_read) i.mem_read
  in
  { O.rdata = mux2 read_was_mem mem_rdata reg_rdata
  ; d0 = tx.d0
  ; d1 = tx.d1
  ; pixel_enable = tx.pixel_enable
  }
;;

let hierarchical ?geometry scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"framebuffer" (create ?geometry) i
;;
