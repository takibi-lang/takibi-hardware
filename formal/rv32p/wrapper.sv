// riscv-formal wrapper for the pipelined takibi RV32 core (takibi issue
// #1915). Hand-written: riscv-formal instantiates a module named
// rvfi_wrapper with its RVFI port macros, which HardCaml cannot produce.
// It connects the HardCaml-generated rv32_rvfi (ip/rv32/bin/rvfi_verilog.ml
// pipeline) to two unconstrained memory ports: every cycle the ready,
// rvalid and read data of the instruction and of the data port are free,
// so fetched instructions, load data and stalls are arbitrary. The
// interrupt lines (irq) are free every cycle too (takibi #1983).
module rvfi_wrapper (
	input clock,
	input reset,
	`RVFI_OUTPUTS
);
	(* keep *) `rvformal_rand_reg        mem_ready;
	(* keep *) `rvformal_rand_reg        mem_rvalid;
	(* keep *) `rvformal_rand_reg [31:0] mem_rdata;
	(* keep *) `rvformal_rand_reg        imem_ready;
	(* keep *) `rvformal_rand_reg        imem_rvalid;
	(* keep *) `rvformal_rand_reg [31:0] imem_rdata;
	(* keep *) `rvformal_rand_reg [ 2:0] irq;

	(* keep *) wire [31:0] mem_addr;
	(* keep *) wire        mem_read;
	(* keep *) wire        mem_write;
	(* keep *) wire [31:0] mem_wdata;
	(* keep *) wire [ 3:0] mem_wmask;
	(* keep *) wire [31:0] imem_addr;
	(* keep *) wire        imem_read;

	// Bounded bus latency, only for the liveness and hang checks (takibi
	// #1916; genchecks.py defines RISCV_FORMAL_FAIRNESS for them alone):
	// each of the ready/rvalid inputs below is low for at most
	// FAIR_MAX_WAIT cycles in a row. The other checks keep the fully
	// unconstrained memory, so this narrows nothing they prove.
`ifdef RISCV_FORMAL_FAIRNESS
	localparam FAIR_MAX_WAIT = 2;
	reg [1:0] mem_ready_wait = 0;
	reg [1:0] mem_rvalid_wait = 0;
	reg [1:0] imem_ready_wait = 0;
	reg [1:0] imem_rvalid_wait = 0;
	always @(posedge clock) begin
		mem_ready_wait <= (reset || mem_ready) ? 2'd0 : mem_ready_wait + 2'd1;
		mem_rvalid_wait <= (reset || mem_rvalid) ? 2'd0 : mem_rvalid_wait + 2'd1;
		imem_ready_wait <= (reset || imem_ready) ? 2'd0 : imem_ready_wait + 2'd1;
		imem_rvalid_wait <= (reset || imem_rvalid) ? 2'd0 : imem_rvalid_wait + 2'd1;
	end
	always @* begin
		if (!reset && mem_ready_wait == FAIR_MAX_WAIT) assume (mem_ready);
		if (!reset && mem_rvalid_wait == FAIR_MAX_WAIT) assume (mem_rvalid);
		if (!reset && imem_ready_wait == FAIR_MAX_WAIT) assume (imem_ready);
		if (!reset && imem_rvalid_wait == FAIR_MAX_WAIT) assume (imem_rvalid);
	end
`endif

	rv32_rvfi uut (
		.clock          (clock),
		.clear          (reset),
		.mem_rdata      (mem_rdata),
		.mem_ready      (mem_ready),
		.mem_rvalid     (mem_rvalid),
		.imem_rdata     (imem_rdata),
		.imem_ready     (imem_ready),
		.imem_rvalid    (imem_rvalid),
		.irq            (irq),
		.core_mem_addr  (mem_addr),
		.core_mem_read  (mem_read),
		.core_mem_write (mem_write),
		.core_mem_wdata (mem_wdata),
		.core_mem_wmask (mem_wmask),
		.imem_addr      (imem_addr),
		.imem_read      (imem_read),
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
		// the RVFI CSR fields (takibi #1917), for the CSRs checks.cfg lists
`ifdef RISCV_FORMAL_CSR_MSTATUS
		.rvfi_csr_mstatus_rmask  (rvfi_csr_mstatus_rmask),
		.rvfi_csr_mstatus_wmask  (rvfi_csr_mstatus_wmask),
		.rvfi_csr_mstatus_rdata  (rvfi_csr_mstatus_rdata),
		.rvfi_csr_mstatus_wdata  (rvfi_csr_mstatus_wdata),
`endif
`ifdef RISCV_FORMAL_CSR_MTVEC
		.rvfi_csr_mtvec_rmask    (rvfi_csr_mtvec_rmask),
		.rvfi_csr_mtvec_wmask    (rvfi_csr_mtvec_wmask),
		.rvfi_csr_mtvec_rdata    (rvfi_csr_mtvec_rdata),
		.rvfi_csr_mtvec_wdata    (rvfi_csr_mtvec_wdata),
`endif
`ifdef RISCV_FORMAL_CSR_MSCRATCH
		.rvfi_csr_mscratch_rmask (rvfi_csr_mscratch_rmask),
		.rvfi_csr_mscratch_wmask (rvfi_csr_mscratch_wmask),
		.rvfi_csr_mscratch_rdata (rvfi_csr_mscratch_rdata),
		.rvfi_csr_mscratch_wdata (rvfi_csr_mscratch_wdata),
`endif
`ifdef RISCV_FORMAL_CSR_MEPC
		.rvfi_csr_mepc_rmask     (rvfi_csr_mepc_rmask),
		.rvfi_csr_mepc_wmask     (rvfi_csr_mepc_wmask),
		.rvfi_csr_mepc_rdata     (rvfi_csr_mepc_rdata),
		.rvfi_csr_mepc_wdata     (rvfi_csr_mepc_wdata),
`endif
`ifdef RISCV_FORMAL_CSR_MCAUSE
		.rvfi_csr_mcause_rmask   (rvfi_csr_mcause_rmask),
		.rvfi_csr_mcause_wmask   (rvfi_csr_mcause_wmask),
		.rvfi_csr_mcause_rdata   (rvfi_csr_mcause_rdata),
		.rvfi_csr_mcause_wdata   (rvfi_csr_mcause_wdata),
`endif
`ifdef RISCV_FORMAL_CSR_MCYCLE
		.rvfi_csr_mcycle_rmask   (rvfi_csr_mcycle_rmask),
		.rvfi_csr_mcycle_wmask   (rvfi_csr_mcycle_wmask),
		.rvfi_csr_mcycle_rdata   (rvfi_csr_mcycle_rdata),
		.rvfi_csr_mcycle_wdata   (rvfi_csr_mcycle_wdata),
`endif
`ifdef RISCV_FORMAL_CSR_MINSTRET
		.rvfi_csr_minstret_rmask (rvfi_csr_minstret_rmask),
		.rvfi_csr_minstret_wmask (rvfi_csr_minstret_wmask),
		.rvfi_csr_minstret_rdata (rvfi_csr_minstret_rdata),
		.rvfi_csr_minstret_wdata (rvfi_csr_minstret_wdata),
`endif
		.rvfi_mem_wdata (rvfi_mem_wdata)
	);
endmodule
