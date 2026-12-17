(* Colorlight i9 v7.2 on the Muse Lab ext board: a 640x480@60 DVI test
   pattern (eight colour bars, Dvi.Colour_bars) on the ext board's HDMI
   connector (GitHub takibi #1640).

   Clocks: the 25 MHz oscillator through the ECP5 PLL makes 125 MHz, the
   only clock in the design: the TMDS bit rate is 250 Mbit/s, sent two
   bits per clock through ODDRX1F (DDR) output registers, and the pixel
   logic runs on a one-in-five enable (Dvi.Dvi_tx), so the pixel clock is
   exactly 25 MHz (59.5 Hz frames).

   Outputs: the ECP5 has no SERDES and the HDMI pins are generic I/Os, so
   each TMDS pair is two LVCMOS33 pins driven in opposite phase, each from
   its own ODDRX1F (the same pseudo-differential scheme as the reference
   demo). HOTPLUG, DDC and CEC are not connected on the ext board: the mode
   is fixed, there is no EDID.

   Pins (colorlight_i9.lpf) come from wuxx/Colorlight-FPGA-Projects at
   5042201f, src/i5/hdmi_test_pattern/ulx3s_v20_segpdi.lpf, block "i5-v6.0
   HDMI" (the i5 and i9 modules share the ext board's SODIMM pinout).

   The LED blinks at about 1 Hz once the PLL has locked; it stays dark
   without lock. The transmitter is held in reset until the PLL lock,
   synchronised, is seen (B-0014: no reliance on power-up state beyond the
   two synchroniser flip-flops, listed in [no_reset]). *)
open! Base
open! Hardcaml
open Signal

let osc_mhz = 25
let clock_mhz = 125
let mode = Dvi.Video_timing.vga_640x480

module I = struct
  type 'a t = { clock : 'a } [@@deriving hardcaml]
end

module O = struct
  type 'a t =
    { gpdi_dp : 'a [@bits 4]
    ; gpdi_dn : 'a [@bits 4]
    ; led_n : 'a
    }
  [@@deriving hardcaml]
end

let no_reset = [ "pll_lock_meta"; "pll_lock_sync" ]

let create scope (i : _ I.t) =
  let clock, locked = Ecp5.Pll.create ~fin_mhz:osc_mhz ~fout_mhz:clock_mhz ~clkin:i.clock in
  let clock = clock -- "bit_clock" in
  let free = Reg_spec.create ~clock () in
  let%hw pll_lock_meta = reg free locked in
  let%hw pll_lock_sync = reg free pll_lock_meta in
  let clear = ~:pll_lock_sync in
  let spec = Reg_spec.create ~clock ~clear () in
  (* 2^26 / 125 MHz = 0.54 s per LED phase. *)
  let%hw blink = reg_fb spec ~width:26 ~f:(fun d -> d +:. 1) in
  let pixel ~x ~y =
    ignore (y : Signal.t);
    Dvi.Colour_bars.create ~h_active:mode.h_active ~x
  in
  let tx = Dvi.Dvi_tx.hierarchical ~mode ~pixel scope { Dvi.Dvi_tx.I.clock; clear; pixel_clock = clock; pixel_clear = clear } in
  let lane polarity k =
    let d b = if polarity then b.:(k) else ~:(b.:(k)) in
    Ecp5.Prims.oddr_named
      ~instance:(Printf.sprintf "tmds_oddr_%s%d" (if polarity then "p" else "n") k)
      ~clock
      ~d0:(d tx.d0)
      ~d1:(d tx.d1)
  in
  { O.gpdi_dp = concat_lsb (List.init 4 ~f:(lane true))
  ; gpdi_dn = concat_lsb (List.init 4 ~f:(lane false))
  ; led_n = ~:(msb blink)
  }
;;

(* MODE=1080p30 (#48): 1920x1080 colour bars through Dvi.Dvi_tx_x2. The
   PLL makes 370 MHz (25 * 74 / 5, VCO 740 MHz) for the ODDRX2F edge
   clock through ECLKSYNCB, CLKDIVF divides it to the 185 MHz serial
   clock, and CLKOS gives the 74 MHz pixel clock from the same VCO: 740
   Mbit/s per lane, 29.9 frames/s (CEA's 74.25 MHz is not a ratio of 25
   MHz the PLL's dividers reach). Each domain has its own lock
   synchroniser; the clock crossing is Dvi_tx_x2's FIFO. *)
let mode_1080p30 = Dvi.Video_timing.cea_1080p30
let eclk_mhz = 370
let pixel_mhz_1080p30 = 74
let no_reset_1080p30 = [ "pll_lock_meta"; "pll_lock_sync"; "pix_lock_meta"; "pix_lock_sync" ]

let create_1080p30 scope (i : _ I.t) =
  let eclk_pll, pixel_clock, locked =
    Ecp5.Pll.create_full
      ~fos_mhz:pixel_mhz_1080p30
      ~fin_mhz:osc_mhz
      ~fout_mhz:eclk_mhz
      ~clkin:i.clock
      ()
  in
  let pixel_clock = Option.value_exn pixel_clock -- "pixel_clock" in
  let eclk = Ecp5.Prims.eclksyncb ~instance:"tmds_eclksync" ~clock:eclk_pll -- "edge_clock" in
  let sclk = Ecp5.Prims.clkdivf ~instance:"tmds_clkdiv" ~eclk -- "serial_clock" in
  let sfree = Reg_spec.create ~clock:sclk () in
  let%hw pll_lock_meta = reg sfree locked in
  let%hw pll_lock_sync = reg sfree pll_lock_meta in
  let pfree = Reg_spec.create ~clock:pixel_clock () in
  let%hw pix_lock_meta = reg pfree locked in
  let%hw pix_lock_sync = reg pfree pix_lock_meta in
  let pixel_clear = ~:pix_lock_sync in
  let pspec = Reg_spec.create ~clock:pixel_clock ~clear:pixel_clear () in
  (* 2^26 / 74 MHz = 0.9 s per LED phase. *)
  let%hw blink = reg_fb pspec ~width:26 ~f:(fun d -> d +:. 1) in
  let pixel ~x ~y =
    ignore (y : Signal.t);
    Dvi.Colour_bars.create ~h_active:mode_1080p30.h_active ~x
  in
  let tx =
    Dvi.Dvi_tx_x2.hierarchical
      ~mode:mode_1080p30
      ~pixel
      scope
      { Dvi.Dvi_tx_x2.I.pixel_clock
      ; pixel_clear
      ; pixel_enable = vdd
      ; sclk
      ; sclk_clear = ~:pll_lock_sync
      }
  in
  let lane polarity k =
    let d b = if polarity then tx.q.:((4 * k) + b) else ~:(tx.q.:((4 * k) + b)) in
    Ecp5.Prims.oddrx2_named
      ~instance:(Printf.sprintf "tmds_oddr_%s%d" (if polarity then "p" else "n") k)
      ~eclk
      ~sclk
      ~d0:(d 0)
      ~d1:(d 1)
      ~d2:(d 2)
      ~d3:(d 3)
  in
  { O.gpdi_dp = concat_lsb (List.init 4 ~f:(lane true))
  ; gpdi_dn = concat_lsb (List.init 4 ~f:(lane false))
  ; led_n = ~:(msb blink)
  }
;;

let circuit ?(mode = `Vga) scope =
  let module C = Circuit.With_interface (I) (O) in
  match mode with
  | `Vga -> C.create_exn ~name:"top" (create scope)
  | `P1080p30 -> C.create_exn ~name:"top" (create_1080p30 scope)
;;
