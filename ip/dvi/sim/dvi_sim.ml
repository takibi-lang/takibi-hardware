(* dvi_sim.exe verilog [--mutation NAME]: Dvi.Dvi_tx_x2 in a small video
   mode as the Verilog module [dvi_x2_top], for the asynchronous Icarus
   bench tb_dvi_x2.v (#48); dvi_sim.exe mutations lists the planted
   faults. *)
open! Base
open! Hardcaml

let tiny =
  { Dvi.Video_timing.h_active = 16
  ; h_front = 2
  ; h_sync = 3
  ; h_back = 3
  ; v_active = 4
  ; v_front = 1
  ; v_sync = 2
  ; v_back = 1
  ; hsync_positive = true
  ; vsync_positive = false
  }
;;

let verilog mutation =
  let module C = Circuit.With_interface (Dvi.Dvi_tx_x2.I) (Dvi.Dvi_tx_x2.O) in
  let scope = Scope.create ~flatten_design:true () in
  let pixel ~x ~y =
    ignore (y : Signal.t);
    Dvi.Colour_bars.create ~h_active:tiny.h_active ~x
  in
  let circuit =
    C.create_exn ~name:"dvi_x2_top" (Dvi.Dvi_tx_x2.create ?mutation ~mode:tiny ~pixel scope)
  in
  Rtl.print ~database:(Scope.circuit_database scope) Verilog circuit
;;

let () =
  let find n =
    match
      List.find Dvi.Dvi_tx_x2.Mutation.all ~f:(fun m ->
        String.equal (Dvi.Dvi_tx_x2.Mutation.name m) n)
    with
    | Some m -> m
    | None -> Printf.failwithf "dvi_sim: no mutation %s" n ()
  in
  match Sys.get_argv () with
  | [| _; "verilog" |] -> verilog None
  | [| _; "verilog"; "--mutation"; n |] -> verilog (Some (find n))
  | [| _; "mutations" |] ->
    List.iter Dvi.Dvi_tx_x2.Mutation.all ~f:(fun m ->
      Stdio.print_endline (Dvi.Dvi_tx_x2.Mutation.name m))
  | _ ->
    Stdio.eprintf "usage: dvi_sim.exe (verilog [--mutation NAME] | mutations)\n";
    Stdlib.exit 2
;;
