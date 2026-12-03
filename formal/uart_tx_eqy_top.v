// Start both implementations with one synchronous reset edge. Subsequent
// resets, payloads and requests are unconstrained.
module uart_tx_eqy_top (
    input clock,
    input clear,
    input data_valid,
    input [7:0] data,
    output tx,
    output ready
);
    reg started = 1'b0;
    always @(posedge clock)
        started <= 1'b1;

    uart_tx dut (
        .clock(clock), .clear(clear | ~started), .data_valid(data_valid),
        .data(data), .tx(tx), .ready(ready)
    );
endmodule
