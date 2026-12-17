// Asynchronous bench of Dvi.Dvi_tx_x2's clock crossing (#48), on
// dvi_sim.exe's small-mode module dvi_x2_top. Per seed (+seed=N):
//   - the pixel clock (13.5 ns) and the serial clock (5.4 ns) at their
//     2:5 ratio with a random phase between them, and up to +-0.1 ns of
//     jitter on every edge (not accumulating: one PLL);
//   - the PLL lock rising at a random time, each domain's clear released
//     through its own two-flop lock synchroniser, at the second or (the
//     first flop resolving late) third edge of its clock after it;
//   - random resolution of the Gray write pointer's first synchroniser
//     flop: a bit that changed within META_WIN before a serial clock edge
//     is taken as old or new at random.
// Scoreboard: every three-symbol word the pixel side writes into the FIFO
// must come out of the serial lanes, in order, unchanged, with the clock
// lane's 0000011111 in step (rules "data", "clock-lane"); the FIFO must
// never run dry ("underflow") and must keep going ("stalled"); the write
// pointer must change one bit at a time ("gray-counter").
`timescale 1ns/1ps
module tb;
    localparam real META_WIN = 0.3;
    localparam integer WORDS = 1500;
    integer seed = 1, seed0 = 1, metas = 0, failures = 0, words = 0, wr = 0, rd = 0, nbits = 0;
    reg pixel_clock = 0, sclk = 0, pixel_clear = 1, sclk_clear = 1;
    wire [15:0] q;
    wire underflow;
    reg [29:0] expected [0:65535];
    reg [9:0] acc [0:3];
    reg started = 0;
    reg [3:0] g_old, g_cur;
    realtime g_t = -1000.0;
    reg [3:0] m;
    integer k;

    dvi_x2_top dut (.pixel_clock(pixel_clock), .pixel_clear(pixel_clear), .pixel_enable(1'b1),
                    .sclk(sclk), .sclk_clear(sclk_clear), .q(q), .underflow(underflow));

    task fail(input [8*16-1:0] rule);
        begin
            if (failures < 5) $display("FAIL %0s at %0t", rule, $realtime);
            failures = failures + 1;
        end
    endtask

    function real jitter(input integer dummy);
        jitter = (($random(seed) % 100) / 1000.0);
    endfunction

    // clocks: edge n of each at its nominal time plus its own jitter
    real phase;
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        seed0 = seed;
        phase = ($random(seed) & 32'hffff) * 13.5 / 65536.0;
        fork
            begin : pclk
                integer n; real t;
                for (n = 1; n < 1000000; n = n + 1) begin
                    t = 20.0 + phase + n * 6.75 + jitter(0);
                    #(t - $realtime) pixel_clock = ~pixel_clock;
                end
            end
            begin : sclk_gen
                integer n; real t;
                for (n = 1; n < 3000000; n = n + 1) begin
                    t = 20.0 + n * 2.7 + jitter(0);
                    #(t - $realtime) sclk = ~sclk;
                end
            end
            begin
                #(50.0 + ($random(seed) & 32'hffff) * 300.0 / 65536.0);
                fork
                    begin
                        repeat (2 + ($random(seed) & 1)) @(posedge pixel_clock);
                        #0.2 pixel_clear = 0;
                    end
                    begin
                        repeat (2 + ($random(seed) & 1)) @(posedge sclk);
                        #0.2 sclk_clear = 0;
                    end
                join
            end
        join_none
    end

    // the words written into the FIFO, in order
    always @(posedge pixel_clock)
        if (!pixel_clear) begin
            expected[wr] = dut.fifo_wdata;
            wr = wr + 1;
        end

    // gray-counter, and the synchroniser's random resolution
    initial begin g_old = 0; g_cur = 0; end
    always @(dut.wptr_gray) begin
        g_old = g_cur; g_cur = dut.wptr_gray; g_t = $realtime;
        if ($countones(g_old ^ g_cur) > 1 && !pixel_clear) fail("gray-counter");
    end
    always @(posedge sclk) begin
        #0.01;
        if (!sclk_clear && $realtime - 0.01 - g_t < META_WIN) begin
            m = $random(seed);
            metas = metas + 1;
            dut.wptr_gray_meta = (g_old & ~m) | (g_cur & m);
        end
    end

    // the serial side: four bits per lane per clock, bit 0 first
    always @(posedge sclk) begin
        if (!sclk_clear) begin
            if (underflow) fail("underflow");
            for (k = 0; k < 4; k = k + 1) begin
                if (!started && q[12 + k]) begin
                    started = 1;
                    nbits = 0;
                end
                if (started) begin
                    acc[0][nbits] = q[k];
                    acc[1][nbits] = q[4 + k];
                    acc[2][nbits] = q[8 + k];
                    acc[3][nbits] = q[12 + k];
                    nbits = nbits + 1;
                    if (nbits == 10) begin
                        nbits = 0;
                        if (acc[3] != 10'b0000011111) fail("clock-lane");
                        if (rd >= wr || {acc[2], acc[1], acc[0]} != expected[rd]) fail("data");
                        rd = rd + 1;
                        words = words + 1;
                    end
                end
            end
        end
    end

    initial begin
        #(2.7 * 2 * 5 * WORDS / 2 + 2000.0);
        if (words < WORDS * 9 / 10) fail("stalled");
        if (failures == 0) $display("PASS seed %0d: %0d words, %0d synchroniser samples near an edge", seed0, words, metas);
        else $display("FAIL seed %0d: %0d failure(s), %0d words", seed0, failures, words);
        $finish;
    end
endmodule
