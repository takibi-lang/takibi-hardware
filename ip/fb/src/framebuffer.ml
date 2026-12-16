(* CPU-writable framebuffer with DVI scanout (takibi issue #1628, stage 1:
   640x480, 4 bpp indexed, pixels in block RAM).

   Two clock domains:
   - [clock] (the SoC clock): two register-bus targets, the pixel memory
     ([mem_read]/[mem_write], byte offset in [addr], byte mask) and the
     control registers ([reg_read]/[reg_write], 32-bit accesses; a write
     with a partial byte mask is ignored). Register read data is valid in
     the cycle after the request, as on Soc.Regbus; pixel memory read data
     a cycle later (B-0060; Soc_top waits for it as for the boot ROM).
   - [pixel_clock] (25 MHz) with [bit_clock] (125 MHz, the TMDS shift
     registers), as Dvi.Dvi_tx's [`Clock] pixel domain: the raster, the
     second read port of the pixel memory, the palette lookup and the
     encoders, one pixel per clock (B-0060). With [`Enable] (Cyclesim,
     which has one clock) the pixel side instead advances one bit clock in
     five, and [pixel_clock] must be the same clock as [bit_clock].

   Every offset, field and reset value comes from Fb_contract.

   The pixel memory is 2048-word byte-wide RAMs (one per byte lane and
   block, so byte and halfword writes need no read-modify-write); each has one port on
   [clock] that reads or writes and one read port on [pixel_clock].

   CTRL and PALETTE are written into shadow registers on [clock]. At the
   first cycle of vertical blank the pixel side toggles [copy_req]; [clock]
   synchronises it through two flops, snapshots the shadow registers and
   toggles [copy_ack]; the pixel side synchronises that through two flops
   and copies the snapshot, a few pixel clocks into blank. The snapshot is
   held until the next frame's request, so the copy never sees a write in
   flight and a frame never mixes two palettes. A write after the
   snapshot is shown from the frame after next.
   STATUS crosses the other way: IN_VBLANK through two flops, the frame
   counter as a Gray code through two flops.

   Pixel pipeline: [pixel_latency] pixel periods from the raster position
   to the colour (see the pixel side below); Dvi_tx delays de and the
   syncs to match. *)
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
    ; bit_clock : 'a (* 5x pixel_clock, from the same PLL *)
    ; bit_clear : 'a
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

let pixel_latency = 4

(* Test-only builds for the asynchronous CDC bench (#46 slice 3, ip/fb/sim
   cdc-sim): a small video mode, so that many seeds run in little time,
   and planted CDC faults, each of which the bench must catch. A design
   built with either carries a kept flop named [cdc_test_build], and
   cdc-check refuses a netlist that has it. *)
module Mutation = struct
  type t =
    | Req_one_stage (* copy_req through one flop *)
    | Binary_frame (* the frame counter crosses in binary *)
    | Vblank_one_ff (* IN_VBLANK through one flop *)
    | Vblank_from_comparator (* the synchroniser fed from the comparator (B-0061) *)
    | No_ack_wait (* the pixel side takes CTRL without waiting for copy_ack *)
    | Snap_misses_write (* the copy leaves out a write to the entry it copies *)
    | Write_through_always (* palette writes reach the palette RAM outside a copy *)
    | No_write_through (* writes to entries already copied are not written through *)
    | Raw_copy_ack (* copy_ack used on the pixel side without synchroniser *)
    | Live_shadow (* the pixel side reads the live shadow registers (B-0063) *)
  [@@deriving enumerate, sexp_of]

  let name t = String.lowercase (Sexp.to_string (sexp_of_t t))
  let of_name n = List.find all ~f:(fun t -> String.equal (name t) n)
end

let test_mode_timing =
  { Dvi.Video_timing.h_active = 64
  ; h_front = 4
  ; h_sync = 8
  ; h_back = 4
  ; v_active = 16
  ; v_front = 2
  ; v_sync = 2
  ; v_back = 4
  ; hsync_positive = false
  ; vsync_positive = false
  }
;;

let create
  ?(test_mode = false)
  ?mutation
  ?geometry
  ?(pixel_domain = `Enable)
  scope
  (i : _ I.t)
  =
  let ( -- ) = Scope.naming scope in
  let mode = if test_mode then test_mode_timing else mode in
  let g =
    match geometry with
    | Some g -> g
    | None -> { C.stage1 with width = mode.h_active; height = mode.v_active }
  in
  let is (m : Mutation.t) = Option.equal Poly.equal mutation (Some m) in
  assert (g.format = C.format_indexed4_le);
  assert (g.width = mode.h_active && g.height = mode.v_active);
  let sys = Reg_spec.create ~clock:i.clock ~clear:i.clear () in
  (* the marker must reach an output to survive; in a test build it gates
     register reads (allowed from the second cycle after reset). A real
     build has no trace of it. *)
  let gate_reg_read =
    if test_mode || Option.is_some mutation
    then (
      let m = reg sys vdd -- "cdc_test_build" in
      let m = Signal.add_attribute m (Rtl_attribute.create "keep") in
      fun r -> r &: m)
    else Fn.id
  in
  let pix = Reg_spec.create ~clock:i.pixel_clock ~clear:i.pixel_clear () in
  (* The pixel side's enable: Dvi_tx's [pixel_tick] (every pixel clock
     with [`Clock], one bit clock in five with [`Enable]) *)
  let tick = wire 1 in
  let preg ?(enable = vdd) ?spec s = reg (Option.value spec ~default:pix) ~enable:(tick &: enable) s in
  let reg_to spec w v = Reg_spec.override spec ~clear_to:(of_int ~width:w v) in
  (* Pixel memory *)
  let words = C.size g / 4 in
  let word_bits = Int.ceil_log2 words in
  let words_per_line = C.stride g / 4 in
  let cpu_word = i.addr.:[word_bits + 1, 2] in
  (* every word in range when [words] is a power of two (the test mode) *)
  let cpu_in_range = if words = 1 lsl word_bits then vdd else cpu_word <:. words in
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
    -- "pix_word_c"
  in
  (* registered: the multiply-add would otherwise reach the block RAMs'
     address pins in the same cycle (B-0060) *)
  let%hw pix_word = preg pix_word in
  (* B-0060: one 2048-word block RAM per byte lane and block, so that
     every block's pixel-port output is registered next to it and the
     19-way block mux gets a cycle of its own on both clocks. *)
  (* 11 for stage1; smaller in the test mode, which has fewer words *)
  let block_bits = Int.min 11 (word_bits - 1) in
  let blocks = (words + (1 lsl block_bits) - 1) lsr block_bits in
  let cpu_block = cpu_word.:[word_bits - 1, block_bits]
  and cpu_off = cpu_word.:[block_bits - 1, 0]
  and pix_block = pix_word.:[word_bits - 1, block_bits]
  and pix_off = pix_word.:[block_bits - 1, 0] in
  let block_rams =
    List.init blocks ~f:(fun b ->
      let size = Int.min (1 lsl block_bits) (words - (b lsl block_bits)) in
      let lanes =
        List.init 4 ~f:(fun k ->
          let q =
            Ram.create
              ~name:(Printf.sprintf "fb_mem_b%d_%d" b k)
              ~attributes:[ Rtl_attribute.create "no_rw_check" ]
              ~collision_mode:Read_before_write
              ~size
              ~write_ports:
                [| { write_clock = i.clock
                   ; write_address = cpu_off
                   ; write_enable =
                       i.mem_write &: i.wmask.:(k) &: cpu_in_range &: (cpu_block ==:. b)
                   ; write_data = i.wdata.:[(8 * k) + 7, 8 * k]
                   }
                |]
              ~read_ports:
                [| { read_clock = i.clock; read_address = cpu_off; read_enable = i.mem_read }
                 ; { read_clock = i.pixel_clock; read_address = pix_off; read_enable = tick }
                |]
              ()
          in
          q.(0), q.(1))
      in
      ( concat_lsb (List.map lanes ~f:fst) -- Printf.sprintf "fb_mem_b%d_cpu_q" b
      , preg (concat_lsb (List.map lanes ~f:snd)) -- Printf.sprintf "fb_mem_b%d_pix_q" b ))
  in
  (* [clock] side: the block mux registered; read data two cycles after
     the request *)
  let%hw cpu_block_d = reg sys ~enable:i.mem_read cpu_block in
  let%hw mem_rdata = reg sys (mux cpu_block_d (List.map block_rams ~f:fst)) in
  (* pixel side, in pixel periods after (x, y): 1 the word address, 2 the
     block RAMs' words, 3 each block's word registered, 4 the block mux
     registered; then the nibble's palette colour goes into Dvi_tx's pixel
     registers ([pixel_latency] = 4) *)
  let%hw pix_block_d1 = preg pix_block in
  let%hw pix_block_d2 = preg pix_block_d1 in
  let%hw pix_word_q = preg (mux pix_block_d2 (List.map block_rams ~f:snd)) in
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
  (* The copy (B-0062, B-0063, #46): at the first cycle of vertical blank
     the pixel side toggles [copy_req]. [clock] sees it through two flops
     and copies the shadow palette, one entry a cycle, into [palette_ram]:
     16 words of distributed RAM, written on [clock] and read
     asynchronously by the pixel side's colour index. A palette write to an
     entry already copied is written through instead (the copy waits that
     cycle); a write to the entry being copied is copied with it. So when
     the copy ends the RAM equals the shadow registers at that cycle, and
     [copy_ack] toggles (CTRL is taken into [ctrl_snap] then). The RAM
     changes only during the copy, which ends a few dozen cycles into the
     blank, long before the next active line; cdc-sim checks that it never
     changes in active video. The pixel side takes [ctrl_snap] once
     [copy_ack] arrives through two flops. *)
  let copy_req_back = wire 1 in
  let%hw copy_req_s1 = reg sys copy_req_back in
  let%hw copy_req_s2 = if is Req_one_stage then copy_req_s1 else reg sys copy_req_s1 in
  let copy_ack = Always.Variable.reg ~width:1 sys in
  ignore (copy_ack.value -- "copy_ack" : Signal.t);
  let copying = Always.Variable.reg ~width:1 sys in
  ignore (copying.value -- "copying" : Signal.t);
  let idx = Always.Variable.reg ~width:4 sys in
  ignore (idx.value -- "copy_idx" : Signal.t);
  let%hw copy_start = (copy_req_s2 <>: copy_ack.value) &: ~:(copying.value) in
  let any_palette_write = reduce ~f:( |: ) palette_writes in
  assert (palette.offset land 0x3f = 0 && C.palette_entries = 16);
  let write_idx = off.:[5, 2] in
  let%hw write_through =
    any_palette_write
    &:
    if is Write_through_always
    then vdd
    else if is No_write_through
    then gnd
    else copying.value &: (write_idx <: idx.value)
  in
  let%hw copy_step = copying.value &: ~:write_through in
  let copy_data =
    let s = mux idx.value palette_sys in
    if is Snap_misses_write
    then s
    else mux2 (any_palette_write &: (write_idx ==: idx.value)) i.wdata.:[23, 0] s
  in
  let%hw copy_done = copy_step &: (idx.value ==:. 15) in
  let palette_ram =
    multiport_memory
      ~name:"palette_ram"
      16
      ~write_ports:
        [| { write_clock = i.clock
           ; write_address = mux2 write_through write_idx idx.value
           ; write_enable = write_through |: copy_step
           ; write_data = mux2 write_through i.wdata.:[23, 0] copy_data
           }
        |]
  in
  Always.(
    compile
      [ when_ copy_start [ copying <--. 1; idx <--. 0 ]
      ; when_ copy_step [ idx <-- idx.value +:. 1 ]
      ; when_ copy_done [ copying <--. 0; copy_ack <-- copy_req_s2 ]
      ]);
  let ctrl_snap =
    reg sys ~enable:copy_done
      (if is Snap_misses_write then ctrl_sys else mux2 ctrl_write i.wdata.:[1, 0] ctrl_sys)
    -- "ctrl_snap"
  in
  (* Pixel side *)
  let%hw in_vblank = y >=:. g.height in
  let%hw in_vblank_d = preg in_vblank in
  let%hw vblank_start = in_vblank &: ~:in_vblank_d in
  let copy_req = Always.Variable.reg ~width:1 pix in
  ignore (copy_req.value -- "copy_req" : Signal.t);
  Always.(compile [ when_ (tick &: vblank_start) [ copy_req <-- ~:(copy_req.value) ] ]);
  copy_req_back <== copy_req.value;
  let%hw copy_ack_s1 = preg copy_ack.value in
  let%hw copy_ack_s2 = if is Raw_copy_ack then copy_ack.value else preg copy_ack_s1 in
  let copied = Always.Variable.reg ~width:1 pix in
  ignore (copied.value -- "copied" : Signal.t);
  (* A take needs [copy_ack] to answer this side's own request: after a
     pixel-side reset ([copy_req], [copied] back to 0) a stale [copy_ack]
     of 1 starts no take while the SoC side is still copying. *)
  let%hw take =
    if is No_ack_wait
    then preg vblank_start
    else (copy_ack_s2 ==: copy_req.value) &: (copy_ack_s2 <>: copied.value)
  in
  let ctrl_pix = preg ~enable:take (if is Live_shadow then ctrl_sys else ctrl_snap) -- "ctrl_pix" in
  Always.(compile [ when_ (tick &: take) [ copied <-- copy_ack_s2 ] ]);
  let frame = Always.Variable.reg ~width:16 pix in
  ignore (frame.value -- "frame" : Signal.t);
  Always.(compile [ when_ (tick &: vblank_start) [ frame <-- frame.value +:. 1 ] ]);
  let%hw frame_gray =
    preg (if is Binary_frame then frame.value else frame.value ^: srl frame.value 1)
  in
  let x4 =
    List.fold (List.range 0 pixel_latency) ~init:x ~f:(fun s k ->
      preg s -- Printf.sprintf "x_d%d" (k + 1))
  in
  let byte = mux x4.:[2, 1] (split_lsb ~part_width:8 pix_word_q) in
  let index = mux2 x4.:(0) byte.:[7, 4] byte.:[3, 0] in
  let colour =
    if is Live_shadow
    then mux index palette_sys
    else (palette_ram ~read_addresses:[| index |]).(0) -- "palette_colour"
  in
  let bars = Dvi.Colour_bars.create ~h_active:g.width ~x:x4 in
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
      ~pixel_latency
      ~pixel_domain
      ~mode
      ~pixel
      scope
      { Dvi.Dvi_tx.I.clock = i.bit_clock
      ; clear = i.bit_clear
      ; pixel_clock = i.pixel_clock
      ; pixel_clear = i.pixel_clear
      }
  in
  tick <== tx.pixel_tick;
  (* STATUS into the [clock] domain. The synchroniser takes the registered
     [in_vblank_d], not [in_vblank]: that is a comparator on the line
     counter, which can glitch while several counter bits change, and a
     glitch caught by the first flop is a false vblank (#46, found by
     cdc-check). *)
  let%hw vblank_s1 = reg sys (if is Vblank_from_comparator then in_vblank else in_vblank_d) in
  let%hw vblank_s2 = if is Vblank_one_ff then vblank_s1 else reg sys vblank_s1 in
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
  let reg_rdata = reg sys ~enable:(gate_reg_read i.reg_read) read_value -- "reg_rdata" in
  let%hw mem_read_d = reg sys i.mem_read in
  let%hw read_was_mem = reg sys ~enable:(mem_read_d |: i.reg_read) mem_read_d in
  { O.rdata = mux2 read_was_mem mem_rdata reg_rdata
  ; d0 = tx.d0
  ; d1 = tx.d1
  ; pixel_enable = tx.pixel_enable
  }
;;

let hierarchical ?test_mode ?mutation ?geometry ?pixel_domain scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"framebuffer" (create ?test_mode ?mutation ?geometry ?pixel_domain) i
;;
