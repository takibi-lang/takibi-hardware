// riscv-formal wrapper for the takibi RV32I core (takibi issue #1690).
// Hand-written: riscv-formal instantiates a module named rvfi_wrapper with
// its RVFI port macros, which HardCaml cannot produce. It connects the
// HardCaml-generated rv32_rvfi (ip/rv32/bin/rvfi_verilog.ml) to an
// unconstrained memory: every cycle mem_ready, mem_rvalid and mem_rdata
// are free, so fetched instructions, load data and bus stalls are
// arbitrary (bounded only under
// RISCV_FORMAL_FAIRNESS, see below). No interrupts, no snooping (one hart, no Zicsr).
module rvfi_wrapper (
	input clock,
	input reset,
	`RVFI_OUTPUTS
);
	(* keep *) `rvformal_rand_reg        mem_ready;
	(* keep *) `rvformal_rand_reg        mem_rvalid;
	(* keep *) `rvformal_rand_reg [31:0] mem_rdata;

	(* keep *) wire [31:0] mem_addr;
	(* keep *) wire        mem_read;
	(* keep *) wire        mem_write;
	(* keep *) wire [31:0] mem_wdata;
	(* keep *) wire [ 3:0] mem_wmask;

	// Bounded bus latency, only for the liveness and hang checks (takibi
	// #1916; genchecks.py defines RISCV_FORMAL_FAIRNESS for them alone):
	// each of the ready/rvalid inputs below is low for at most
	// FAIR_MAX_WAIT cycles in a row. The other checks keep the fully
	// unconstrained memory, so this narrows nothing they prove.
`ifdef RISCV_FORMAL_FAIRNESS
	localparam FAIR_MAX_WAIT = 2;
	reg [1:0] mem_ready_wait = 0;
	reg [1:0] mem_rvalid_wait = 0;
	always @(posedge clock) begin
		mem_ready_wait <= (reset || mem_ready) ? 2'd0 : mem_ready_wait + 2'd1;
		mem_rvalid_wait <= (reset || mem_rvalid) ? 2'd0 : mem_rvalid_wait + 2'd1;
	end
	always @* begin
		if (!reset && mem_ready_wait == FAIR_MAX_WAIT) assume (mem_ready);
		if (!reset && mem_rvalid_wait == FAIR_MAX_WAIT) assume (mem_rvalid);
	end
`endif

	rv32_rvfi uut (
		.clock       (clock),
		.clear       (reset),
		.mem_rdata   (mem_rdata),
		.mem_ready   (mem_ready),
		.mem_rvalid  (mem_rvalid),
		.irq         (3'b0),
		.seip        (1'b0),
		.ssip_set    (1'b0),
		.mtime       (64'b0),
		.snoop_valid (1'b0),
		.snoop_addr  (32'b0),
		.sc_block    (1'b0),
		.core_mem_addr  (mem_addr),
		.core_mem_read  (mem_read),
		.core_mem_write (mem_write),
		.core_mem_wdata (mem_wdata),
		.core_mem_wmask (mem_wmask),
		.rvfi_valid     (rvfi_valid),
		.rvfi_order     (rvfi_order),
		.rvfi_insn      (rvfi_insn),
		.rvfi_trap      (rvfi_trap),
		.rvfi_halt      (rvfi_halt),
		.rvfi_intr      (rvfi_intr),
		.rvfi_mode      (rvfi_mode),
		.rvfi_ixl       (rvfi_ixl),
		.rvfi_rs1_addr  (rvfi_rs1_addr),
		.rvfi_rs2_addr  (rvfi_rs2_addr),
		.rvfi_rs1_rdata (rvfi_rs1_rdata),
		.rvfi_rs2_rdata (rvfi_rs2_rdata),
		.rvfi_rd_addr   (rvfi_rd_addr),
		.rvfi_rd_wdata  (rvfi_rd_wdata),
		.rvfi_pc_rdata  (rvfi_pc_rdata),
		.rvfi_pc_wdata  (rvfi_pc_wdata),
		.rvfi_mem_addr  (rvfi_mem_addr),
		.rvfi_mem_rmask (rvfi_mem_rmask),
		.rvfi_mem_wmask (rvfi_mem_wmask),
		.rvfi_mem_rdata (rvfi_mem_rdata),
		.rvfi_mem_wdata (rvfi_mem_wdata)
	);
endmodule
