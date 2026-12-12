// S2 testbench shell for the generated framebuffer (takibi #1628): the
// clocks at their real rates (SoC 50 MHz, pixel 25 MHz, TMDS bit clock
// 125 MHz with edges aligned to the pixel clock's, as from one PLL), which a
// Cyclesim bench cannot express (it has one clock). Hand-written because
// it is a simulation testbench shell, the case AGENTS.md allows; the
// checking is in OCaml (check.ml), from the trace this shell writes.
//
// The bus writes a deterministic palette (k * 0x1f3d5b + 0x0a0b0c), CTRL =
// ENABLE and every pixel word (w * 2654435761, low 32 bits) while the
// pixel side is in reset, then releases it and records, on every bit
// clock, d0, d1 and pixel_enable for two frames plus a margin.
`timescale 1ns / 1ps
module tb;
    reg clock = 0, clear = 1, pixel_clock = 0, pixel_clear = 1;
    reg bit_clock = 0, bit_clear = 1;
    reg mem_read = 0, mem_write = 0, reg_read = 0, reg_write = 0;
    reg [23:0] addr = 0;
    reg [31:0] wdata = 0;
    reg [3:0] wmask = 4'hf;
    wire [31:0] rdata;
    wire [3:0] d0, d1;
    wire pixel_enable;
    integer f, k, w, n;
    reg [63:0] h;

    always #10 clock = ~clock;      // 50 MHz
    always #20 pixel_clock = ~pixel_clock; // 25 MHz
    always #4 bit_clock = ~bit_clock;      // 125 MHz

    fb_top dut (
        .clock(clock), .clear(clear), .mem_read(mem_read), .mem_write(mem_write),
        .reg_read(reg_read), .reg_write(reg_write), .addr(addr), .wdata(wdata),
        .wmask(wmask), .pixel_clock(pixel_clock), .pixel_clear(pixel_clear),
        .bit_clock(bit_clock), .bit_clear(bit_clear),
        .rdata(rdata), .d0(d0), .d1(d1), .pixel_enable(pixel_enable));

    task bus_write(input is_reg, input [23:0] a, input [31:0] d);
        begin
            @(negedge clock);
            reg_write = is_reg; mem_write = !is_reg; addr = a; wdata = d;
            @(negedge clock);
            reg_write = 0; mem_write = 0;
        end
    endtask

    initial begin
        f = $fopen(`TRACE, "w");
        repeat (3) @(negedge clock);
        clear = 0;
        for (k = 0; k < 16; k = k + 1)
            bus_write(1, 24'h40 + 4 * k, (k * 32'h1f3d5b + 32'h0a0b0c) & 32'hffffff);
        bus_write(1, 24'h04, 32'h1);
        for (w = 0; w < 38400; w = w + 1) begin
            h = w * 64'd2654435761;
            bus_write(0, 4 * w, h[31:0]);
        end
        @(negedge pixel_clock);
        pixel_clear = 0;
        bit_clear = 0;
        // the outputs after the last reset edge come first, as in
        // Dvi_bench.capture_ports
        $fwrite(f, "%h %h %h\n", d0, d1, pixel_enable);
        // two frames of 800 x 525 pixels, 5 clocks each, and a margin
        for (n = 0; n < 2 * 800 * 525 * 5 + 100; n = n + 1) begin
            @(negedge bit_clock);
            $fwrite(f, "%h %h %h\n", d0, d1, pixel_enable);
        end
        $fclose(f);
        $finish;
    end
endmodule
