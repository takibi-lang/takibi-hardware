// Asynchronous CDC bench for the framebuffer (#46 slice 3), run by
// ip/fb/sim/cdc_sim.sh over many seeds. Hand-written because it is a
// simulation testbench shell (AGENTS.md); it drives fb_top built with the
// test-only video mode (Framebuffer.test_mode_timing, 64x16) and checks
// the crossings through hierarchical references into the framebuffer.
//
// Each seed (+seed=N) draws:
//   - the SoC clock's phase against the pixel and bit clocks (one PLL:
//     the pixel clock toggles on every fifth bit-clock edge), and a jitter
//     of up to +-0.3 ns on every half period of both;
//   - each domain's reset release time; the reset is released through a
//     two-flop synchroniser per domain (as Soc_top), or raw with
//     +raw_reset (control h); and three pixel-side-only resets mid-run;
//   - random register traffic: a CTRL or PALETTE write in about one SoC
//     cycle in four, so writes land in every cycle of the copy handshake;
//   - the resolution of every synchroniser's first flop: a capture whose
//     source changed within META_WIN of the clock edge resolves each
//     changed bit to its old or new value at random (one cycle late or not).
//
// Every failure prints "FAIL rule=<rule> sig=<signal> seed=<n> t=<ns>":
//   torn-frame    a capture of CTRL/PALETTE whose source changed within
//                 one pixel clock before the capturing edge (an unsafe
//                 sample on hardware: some bits old, some new), or a copy
//                 outside vertical blank
//   stale-copy    the copied CTRL/PALETTE differ from the shadow registers
//                 (with that cycle's write) at the snapshot, or at the end
//                 of a blank from the snapshot that blank requested
//   lost-copy     a frame without a copy
//   gray-counter  a multi-bit synchroniser's source changed more than one
//                 bit at once (outside its domain's reset: STATUS.FRAME
//                 jumps to 0 when the pixel side is reset)
//   reset-window  a reset released within the setup or hold window of its
//                 clock
// and "DONE seed=<n> frames=<f>" at the end.
`timescale 1ns / 1ps
module tb;
    localparam real META_WIN = 2.0, SETUP = 1.0, HOLD = 0.3, PIX_PERIOD = 40.0;
    integer seed = 1, seed0, frames_to_run = 16, frames = 0, k, n_bit = 0, reset_frame;
    reg raw_reset = 0;
    reg clock = 0, pixel_clock = 0, bit_clock = 0;
    reg sys_rst_raw = 1, pix_rst_raw = 1;
    reg mem_read = 0, mem_write = 0, reg_read = 0, reg_write = 0;
    reg [23:0] addr = 0;
    reg [31:0] wdata = 0;
    reg [3:0] wmask = 4'hf;
    wire [31:0] rdata;
    wire [3:0] d0, d1;
    wire pixel_enable;

    // per-domain reset synchronisers (clock to q 0.5 ns)
    reg [1:0] sys_sync = 2'b11, pix_sync = 2'b11, bit_sync = 2'b11;
    always @(posedge clock or posedge sys_rst_raw)
        if (sys_rst_raw) sys_sync <= 2'b11; else sys_sync <= #0.5 {sys_sync[0], 1'b0};
    always @(posedge pixel_clock or posedge pix_rst_raw)
        if (pix_rst_raw) pix_sync <= 2'b11; else pix_sync <= #0.5 {pix_sync[0], 1'b0};
    always @(posedge bit_clock or posedge pix_rst_raw)
        if (pix_rst_raw) bit_sync <= 2'b11; else bit_sync <= #0.5 {bit_sync[0], 1'b0};
    wire clear = raw_reset ? sys_rst_raw : sys_sync[1];
    wire pixel_clear = raw_reset ? pix_rst_raw : pix_sync[1];
    wire bit_clear = raw_reset ? pix_rst_raw : bit_sync[1];

    fb_top dut (
        .clock(clock), .clear(clear), .mem_read(mem_read), .mem_write(mem_write),
        .reg_read(reg_read), .reg_write(reg_write), .addr(addr), .wdata(wdata),
        .wmask(wmask), .pixel_clock(pixel_clock), .pixel_clear(pixel_clear),
        .bit_clock(bit_clock), .bit_clear(bit_clear),
        .rdata(rdata), .d0(d0), .d1(d1), .pixel_enable(pixel_enable));

    task fail(input [8*16-1:0] rule, input [8*24-1:0] sig);
        $display("FAIL rule=%0s sig=%0s seed=%0d t=%0t", rule, sig, seed0, $realtime);
    endtask

    // clocks
    real phase;
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        seed0 = seed;
        if (!$value$plusargs("frames=%d", frames_to_run)) frames_to_run = 16;
        raw_reset = $test$plusargs("raw_reset");
        phase = ($random(seed) & 32'hffff) * 40.0 / 65536.0;
    end
    initial begin
        #(0.001 + phase);
        forever begin
            #(10.0 + ($random(seed) % 300) / 1000.0);
            clock = ~clock;
        end
    end
    initial begin
        forever begin
            #(4.0 + ($random(seed) % 300) / 1000.0);
            bit_clock = ~bit_clock;
            n_bit = n_bit + 1;
            if (n_bit == 5) begin
                n_bit = 0;
                pixel_clock = ~pixel_clock;
            end
        end
    end

    // reset-window: a release within SETUP before or HOLD after an edge
    `define RESET_WINDOW(name, clk, rst) \
        realtime name``_edge = -1000.0, name``_rel = -1000.0; \
        always @(posedge clk) begin \
            name``_edge = $realtime; \
            if ($realtime - name``_rel < SETUP) fail("reset-window", `"name`"); \
        end \
        always @(negedge rst) begin \
            name``_rel = $realtime; \
            if ($realtime - name``_edge < HOLD) fail("reset-window", `"name`"); \
        end
    `RESET_WINDOW(clear, clock, clear)
    `RESET_WINDOW(pixel_clear, pixel_clock, pixel_clear)
    `RESET_WINDOW(bit_clear, bit_clock, bit_clear)

    // Synchroniser first flops: random resolution, and the Gray rule for
    // multi-bit ones. src is the crossing signal, dst the first flop.
    `define META(name, W, clk, dst_clear, src_reset, src, dst, is_gray) \
        reg [W-1:0] name``_old = 0, name``_cur = 0, name``_m; \
        realtime name``_t = -1000.0; \
        always @(src) begin \
            name``_old = name``_cur; name``_cur = src; name``_t = $realtime; \
            if (is_gray && !src_reset && $countones(name``_old ^ name``_cur) > 1 && $realtime > 0) \
                fail("gray-counter", `"name`"); \
        end \
        always @(posedge clk) begin \
            #0.01; \
            if (!dst_clear && $realtime - 0.01 - name``_t < META_WIN) begin \
                name``_m = $random(seed); \
                dst = (name``_old & ~name``_m) | (name``_cur & name``_m); \
            end \
        end
    `META(copy_req, 1, clock, clear, pixel_clear, tb.dut.framebuffer.copy_req, tb.dut.framebuffer.copy_req_s1, 0)
`ifndef NO_ACK_WAIT // that control has no copy_ack synchroniser
    `META(copy_ack, 1, pixel_clock, pixel_clear, clear, tb.dut.framebuffer.copy_ack, tb.dut.framebuffer.copy_ack_s1, 0)
`endif
    `META(vblank, 1, clock, clear, pixel_clear, tb.dut.framebuffer.in_vblank_d, tb.dut.framebuffer.vblank_s1, 0)
    `META(frame, 16, clock, clear, pixel_clear, tb.dut.framebuffer.frame_gray, tb.dut.framebuffer.frame_s1, 1)

    // CTRL (2 bits, top) and the 16 palette entries as one bus each
    wire [16*24+1:0] pix_bus = {tb.dut.framebuffer.ctrl_pix, tb.dut.framebuffer.palette_pix_15, tb.dut.framebuffer.palette_pix_14, tb.dut.framebuffer.palette_pix_13, tb.dut.framebuffer.palette_pix_12, tb.dut.framebuffer.palette_pix_11, tb.dut.framebuffer.palette_pix_10, tb.dut.framebuffer.palette_pix_9, tb.dut.framebuffer.palette_pix_8, tb.dut.framebuffer.palette_pix_7, tb.dut.framebuffer.palette_pix_6, tb.dut.framebuffer.palette_pix_5, tb.dut.framebuffer.palette_pix_4, tb.dut.framebuffer.palette_pix_3, tb.dut.framebuffer.palette_pix_2, tb.dut.framebuffer.palette_pix_1, tb.dut.framebuffer.palette_pix_0};
    wire [16*24+1:0] sys_bus = {tb.dut.framebuffer.ctrl_sys, tb.dut.framebuffer.palette_sys_15, tb.dut.framebuffer.palette_sys_14, tb.dut.framebuffer.palette_sys_13, tb.dut.framebuffer.palette_sys_12, tb.dut.framebuffer.palette_sys_11, tb.dut.framebuffer.palette_sys_10, tb.dut.framebuffer.palette_sys_9, tb.dut.framebuffer.palette_sys_8, tb.dut.framebuffer.palette_sys_7, tb.dut.framebuffer.palette_sys_6, tb.dut.framebuffer.palette_sys_5, tb.dut.framebuffer.palette_sys_4, tb.dut.framebuffer.palette_sys_3, tb.dut.framebuffer.palette_sys_2, tb.dut.framebuffer.palette_sys_1, tb.dut.framebuffer.palette_sys_0};
`ifdef LIVE_SHADOW // that control has no snapshot registers
    wire [16*24+1:0] src_bus = sys_bus;
`else
    wire [16*24+1:0] snap_bus = {tb.dut.framebuffer.ctrl_snap, tb.dut.framebuffer.palette_snap_15, tb.dut.framebuffer.palette_snap_14, tb.dut.framebuffer.palette_snap_13, tb.dut.framebuffer.palette_snap_12, tb.dut.framebuffer.palette_snap_11, tb.dut.framebuffer.palette_snap_10, tb.dut.framebuffer.palette_snap_9, tb.dut.framebuffer.palette_snap_8, tb.dut.framebuffer.palette_snap_7, tb.dut.framebuffer.palette_snap_6, tb.dut.framebuffer.palette_snap_5, tb.dut.framebuffer.palette_snap_4, tb.dut.framebuffer.palette_snap_3, tb.dut.framebuffer.palette_snap_2, tb.dut.framebuffer.palette_snap_1, tb.dut.framebuffer.palette_snap_0};
    wire [16*24+1:0] src_bus = snap_bus;
`endif
    realtime src_t = -1000.0;
    always @(src_bus) src_t = $realtime;

    // the shadow registers as the bus wrote them, and the snapshot they
    // give in a cycle with [snap]
    reg [16*24+1:0] shadow, expected;
    reg have_expected = 0, snap_now, take_now, in_blank, wr_now;
    reg [23:0] wr_addr;
    reg [31:0] wr_data;
    initial begin
        @(negedge clear);
        #1 shadow = sys_bus;
    end
    always @(posedge clock) if (!clear) begin
`ifdef SNAP_ALWAYS // that control's snap is a constant
        snap_now = 1;
`else
        snap_now = tb.dut.framebuffer.snap;
`endif
        wr_now = reg_write; wr_addr = addr; wr_data = wdata;
        if (wr_now && wr_addr[7:0] == 8'h04) shadow[16*24+1:16*24] = wr_data[1:0];
        for (k = 0; k < 16; k = k + 1)
            if (wr_now && wr_addr[7:0] == 8'h40 + 4 * k) shadow[24*k +: 24] = wr_data[23:0];
        if (snap_now) begin expected = shadow; have_expected = 1; end
    end

    // captures on the pixel side
    integer copies = 0, after_reset = 0;
    reg [16*24+1:0] pix_before;
    always @(posedge pixel_clock) if (!pixel_clear) begin
        take_now = tb.dut.framebuffer.take;
        in_blank = tb.dut.framebuffer.in_vblank_d;
        pix_before = pix_bus;
        #0.02;
        if (take_now && $realtime - 0.02 - src_t < PIX_PERIOD) fail("torn-frame", "palette_pix");
        if (pix_bus !== pix_before) begin
            copies = copies + 1;
            if (!in_blank) fail("torn-frame", "copy_outside_blank");
            if (have_expected && after_reset > 1 && pix_bus !== expected) fail("stale-copy", "palette_pix");
        end
        if (in_blank && tb.dut.framebuffer.in_vblank_d === 1'b0 && have_expected && after_reset > 1
            && pix_bus !== expected)
            fail("stale-copy", "end_of_blank");
        if (tb.dut.framebuffer.vblank_start === 1'b1 && !in_blank) begin
            // a new blank: the previous frame must have had its copy
            if (after_reset > 2 && copies == 0) fail("lost-copy", "palette_pix");
            copies = 0;
            after_reset = after_reset + 1;
            frames = frames + 1;
        end
    end

    // register traffic, driven between SoC clock edges
    integer r;
    initial begin
        @(negedge clear);
        forever begin
            @(negedge clock);
            reg_write = 0;
            r = $random(seed) & 32'h7fffffff;
            if (r % 4 == 0) begin
                reg_write = 1;
                addr = (r % 68 < 4) ? 24'h04 : 24'h40 + 4 * ((r / 4) % 16);
                wdata = $random(seed);
            end
        end
    end

    // resets: each domain released at its own time; the pixel side reset
    // again in the middle of the run
    initial begin
        reset_frame = 3 + (($random(seed) & 32'hff) % 3);
        fork
            begin #(50.0 + ($random(seed) & 32'hffff) * 300.0 / 65536.0); sys_rst_raw = 0; end
            begin #(50.0 + ($random(seed) & 32'hffff) * 300.0 / 65536.0); pix_rst_raw = 0; end
        join
        repeat (3) begin
            wait (frames == reset_frame);
            #(($random(seed) & 32'hffff) * 20000.0 / 65536.0);
            pix_rst_raw = 1;
            #(100.0 + ($random(seed) & 32'hffff) * 400.0 / 65536.0);
            pix_rst_raw = 0;
            after_reset = 0;
            reset_frame = frames + 3;
        end
        wait (frames >= frames_to_run);
        $display("DONE seed=%0d frames=%0d", seed0, frames);
        $finish;
    end
endmodule
