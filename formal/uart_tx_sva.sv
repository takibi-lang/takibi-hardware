// Check the pin-level timing of one accepted 8N1 transmission.
module uart_tx_sva;
  localparam integer ClocksPerBit = 4;
  bit clock = 0;
  always #1 clock = ~clock;

  bit clear = 1;
  bit data_valid = 0;
  bit [7:0] data = 8'ha5;
  wire tx, ready;
  wire observed_tx = tx | (($test$plusargs("suppress_start") != 0) && !ready);

  uart_tx dut (.clock, .clear, .data_valid, .data, .tx, .ready);

  idle_is_high: assert property (@(posedge clock) disable iff (clear)
    ready |-> observed_tx);

  accepted_frame: assert property (@(posedge clock) disable iff (clear)
    (ready && data_valid) |=> (!ready && !observed_tx)[*ClocksPerBit]
      ##1 (!ready)[*(8 * ClocksPerBit)]
      ##1 (!ready && observed_tx)[*ClocksPerBit]
      ##1 (ready && observed_tx));

  initial begin
    repeat (2) @(negedge clock);
    if (!ready) $fatal(1, "UART did not become ready after reset");
    clear = 0;
    data_valid = 1;
    @(negedge clock);
    data_valid = 0;
    repeat (11 * ClocksPerBit) @(negedge clock);
    $finish;
  end
endmodule
