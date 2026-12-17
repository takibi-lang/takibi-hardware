(* Prints the Verilog of the i9 DVI test-pattern top (module [top]), or
   the system clock in MHz with [clock-mhz]; [1080p30] selects #48's mode. *)
open! Hardcaml

let () =
  match Sys.argv with
  | [| _; "clock-mhz" |] -> Stdio.printf "%d\n" Dvi_i9.clock_mhz
  | [| _; "clock-mhz"; "1080p30" |] -> Stdio.printf "%d\n" (Dvi_i9.eclk_mhz / 2)
  | [| _ |] | [| _; "640x480" |] | [| _; "1080p30" |] ->
    let mode = if Array.length Sys.argv = 2 && String.equal Sys.argv.(1) "1080p30" then `P1080p30 else `Vga in
    let scope = Scope.create ~flatten_design:false () in
    Rtl.print ~database:(Scope.circuit_database scope) Verilog (Dvi_i9.circuit ~mode scope)
  | _ ->
    Stdio.eprintf "usage: main.exe [640x480 | 1080p30 | clock-mhz [1080p30]]\n";
    Stdlib.exit 2
;;
