(* Raster timing for a fixed video mode: pixel counters [x] (0 .. h_total
   - 1) and [y], and the active-video flag [de] and sync levels derived
   from them, all for the same pixel. The counters advance on cycles
   with [enable] (the pixel clock enable in the bit-clock domain). Sync pulses are
   given as the level on the wire: [hsync]/[vsync] equal the mode's
   polarity bit during the pulse (negative for 640x480@60, so the line is
   low during the pulse). *)
open! Base
open! Hardcaml
open Signal

type mode =
  { h_active : int
  ; h_front : int
  ; h_sync : int
  ; h_back : int
  ; v_active : int
  ; v_front : int
  ; v_sync : int
  ; v_back : int
  ; hsync_positive : bool
  ; vsync_positive : bool
  }

(* VESA/CEA 640x480@60 (DMT 0x04): 800 x 525 at 25.175 MHz; at 25 MHz the
   frame rate is 59.5 Hz, which monitors accept. *)
let vga_640x480 =
  { h_active = 640
  ; h_front = 16
  ; h_sync = 96
  ; h_back = 48
  ; v_active = 480
  ; v_front = 10
  ; v_sync = 2
  ; v_back = 33
  ; hsync_positive = false
  ; vsync_positive = false
  }
;;

let h_total m = m.h_active + m.h_front + m.h_sync + m.h_back
let v_total m = m.v_active + m.v_front + m.v_sync + m.v_back

module I = struct
  type 'a t =
    { clock : 'a
    ; clear : 'a
    ; enable : 'a
    }
  [@@deriving hardcaml]
end

module O = struct
  type 'a t =
    { x : 'a [@bits 10]
    ; y : 'a [@bits 10]
    ; de : 'a
    ; hsync : 'a
    ; vsync : 'a
    }
  [@@deriving hardcaml]
end

let create mode scope (i : _ I.t) =
  ignore (scope : Scope.t);
  let spec = Reg_spec.create ~clock:i.clock ~clear:i.clear () in
  let ht = h_total mode
  and vt = v_total mode in
  assert (ht <= 1024 && vt <= 1024);
  let%hw_var x = Always.Variable.reg ~enable:i.enable ~width:10 spec in
  let%hw_var y = Always.Variable.reg ~enable:i.enable ~width:10 spec in
  let%hw line_end = x.value ==:. ht - 1 in
  Always.(
    compile
      [ x <-- x.value +:. 1
      ; when_
          line_end
          [ x <--. 0; y <-- mux2 (y.value ==:. vt - 1) (zero 10) (y.value +:. 1) ]
      ]);
  let in_range v lo len = v >=:. lo &: (v <:. lo + len) in
  let pulse v ~lo ~len ~positive =
    let p = in_range v lo len in
    if positive then p else ~:p
  in
  let%hw de = x.value <:. mode.h_active &: (y.value <:. mode.v_active) in
  let%hw hsync =
    pulse
      x.value
      ~lo:(mode.h_active + mode.h_front)
      ~len:mode.h_sync
      ~positive:mode.hsync_positive
  in
  let%hw vsync =
    pulse
      y.value
      ~lo:(mode.v_active + mode.v_front)
      ~len:mode.v_sync
      ~positive:mode.vsync_positive
  in
  { O.x = x.value; y = y.value; de; hsync; vsync }
;;

let hierarchical mode scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"video_timing" (create mode) i
;;
