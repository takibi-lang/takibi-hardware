open! Hardcaml

let () =
  let clocks_per_bit = int_of_string Sys.argv.(1) in
  let module C = Circuit.With_interface (Uart.Uart_tx.I) (Uart.Uart_tx.O) in
  let scope = Scope.create ~flatten_design:true () in
  Rtl.print
    Verilog
    (C.create_exn ~name:"uart_tx" (Uart.Uart_tx.create ~clocks_per_bit scope))
;;
