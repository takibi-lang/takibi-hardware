// riscv-formal wrapper for the pipelined takibi RV32 core (takibi issue
// #1915). Hand-written: riscv-formal instantiates a module named
// rvfi_wrapper with its RVFI port macros, which HardCaml cannot produce.
// It connects the HardCaml-generated rv32_rvfi (ip/rv32/bin/rvfi_verilog.ml
// pipeline) to two unconstrained memory ports: every cycle the ready,
// rvalid and read data of the instruction and of the data port are free,
// so fetched instructions, load data and stalls are arbitrary. No
// interrupts.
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

	(* keep *) wire [31:0] mem_addr;
	(* keep *) wire        mem_read;
	(* keep *) wire        mem_write;
	(* keep *) wire [31:0] mem_wdata;
	(* keep *) wire [ 3:0] mem_wmask;
	(* keep *) wire [31:0] imem_addr;
	(* keep *) wire        imem_read;

	rv32_rvfi uut (
		.clock          (clock),
		.clear          (reset),
		.mem_rdata      (mem_rdata),
		.mem_ready      (mem_ready),
		.mem_rvalid     (mem_rvalid),
		.imem_rdata     (imem_rdata),
		.imem_ready     (imem_ready),
		.imem_rvalid    (imem_rvalid),
		.irq            (3'b0),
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
		.rvfi_mem_wdata (rvfi_mem_wdata)
	);
endmodule
