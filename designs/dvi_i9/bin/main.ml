(* Prints the Verilog of the i9 DVI test-pattern top (module [top]), or
   the system clock in MHz with [clock-mhz]. *)
open! Hardcaml

let () =
  match Sys.argv with
  | [| _; "clock-mhz" |] -> Stdio.printf "%d\n" Dvi_i9.clock_mhz
  | _ ->
    let scope = Scope.create ~flatten_design:false () in
    Rtl.print ~database:(Scope.circuit_database scope) Verilog (Dvi_i9.circuit scope)
;;
