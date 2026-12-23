# Formal proofs with SymbiYosys (sby) on the Verilog that HardCaml
# generates. Properties live in hand-written SystemVerilog next to the
# .sby files; the generated Verilog is never edited.
#
#   make -C formal        (top level: make formal)
.DELETE_ON_ERROR:
ROOT := $(abspath ..)

all: arbiter negative

build/arbiter.v: $(shell find $(ROOT)/ip/soc/src -name '*.ml')
	@mkdir -p build
	cd $(ROOT) && dune build ./ip/soc/bin/arbiter_verilog.exe
	$(ROOT)/_build/default/ip/soc/bin/arbiter_verilog.exe > $@

arbiter: build/arbiter.v
	sby -f arbiter.sby

# Negative test: the arbiter's rule before B-0048 must fail the proof.
build/arbiter_b0048.v: $(shell find $(ROOT)/ip/soc/src -name '*.ml')
	@mkdir -p build
	cd $(ROOT) && dune build ./ip/soc/bin/arbiter_verilog.exe
	EXPERIMENT=arbiter-b0048 $(ROOT)/_build/default/ip/soc/bin/arbiter_verilog.exe > $@

negative: build/arbiter_b0048.v
	sed 's|build/arbiter.v|build/arbiter_b0048.v|; s|^read_verilog arbiter.v|read_verilog arbiter_b0048.v|' arbiter.sby > build/arbiter_b0048.sby
	@if sby -f build/arbiter_b0048.sby prove > build/negative.log 2>&1; \
	  then echo "FAIL: the B-0048 arbiter passed the proof" >&2; exit 1; \
	  else grep -q 'failed assertion' build/negative.log && echo "OK: the B-0048 arbiter fails the proof"; fi

# riscv-formal on the RV32I core (takibi #1690, stage 1; rv32/run.sh):
# the RV32I instruction checks and reg, pc_fwd, pc_bwd, causal, unique.
# Not in all (and so not in make ci): it takes minutes on many cores.
# rv32-negative plants a bug (SUB computes ADD) that insn_sub must find.
RV32_GEN := $(ROOT)/_build/default/ip/rv32/bin/rvfi_verilog.exe
RV32_SOURCES := $(shell find $(ROOT)/ip/rv32/src $(ROOT)/ip/rv32/bin $(ROOT)/models -name '*.ml' -o -name dune)

build/rv32_rvfi.v build/rv32_rvfi_planted.v: $(RV32_SOURCES)
	@mkdir -p build
	cd $(ROOT) && dune build ./ip/rv32/bin/rvfi_verilog.exe
	$(if $(filter build/rv32_rvfi_planted.v,$@),EXPERIMENT=rvfi-planted-sub) $(RV32_GEN) > $@

build/rv32p_rvfi.v build/rv32p_rvfi_planted.v: $(RV32_SOURCES)
	@mkdir -p build
	cd $(ROOT) && dune build ./ip/rv32/bin/rvfi_verilog.exe
	$(if $(filter build/rv32p_rvfi_planted.v,$@),EXPERIMENT=rvfi-planted-bypass) $(RV32_GEN) pipeline > $@

# Liveness and hang (takibi #1916): checks.cfg lists liveness and hang, so
# rv32 and rv32p run them, under the wrapper's bounded bus latency
# (RISCV_FORMAL_FAIRNESS); the smoke runs them too (seconds each). Their
# negative control plants a hang (EXPERIMENT=rvfi-planted-hang: a LUI never
# leaves Read_rs2, or never leaves EX on the pipeline) that both must find;
# finding it writes long traces (about 2 minutes), so it stays out of the
# smoke and runs in formal-rv32.
build/rv32_rvfi_hang.v: $(RV32_SOURCES)
	@mkdir -p build
	cd $(ROOT) && dune build ./ip/rv32/bin/rvfi_verilog.exe
	EXPERIMENT=rvfi-planted-hang $(RV32_GEN) > $@

build/rv32p_rvfi_hang.v: $(RV32_SOURCES)
	@mkdir -p build
	cd $(ROOT) && dune build ./ip/rv32/bin/rvfi_verilog.exe
	EXPERIMENT=rvfi-planted-hang $(RV32_GEN) pipeline > $@

LIVE_CHECKS := liveness_ch0 hang

# Machine CSR checks (takibi #1917): csrw for mstatus, mtvec, mscratch,
# mepc, mcause and csr_ill for five accesses that must trap. The pipeline
# lists them in formal/rv32p/checks.cfg; the multi-cycle core runs them on
# its Zicsr configuration (rvfi_verilog.exe zicsr, formal/rv32z), since
# formal/rv32 checks the core without Zicsr. The pipeline's are in the
# smoke (about 5 s); rv32z (about 20 s alone) runs in formal-rv32, since
# adding it pushed the smoke past 5 minutes. Their negative control plants two Zicsr bugs
# (EXPERIMENT=rvfi-planted-csr: CSRRC sets, a read-only CSR write does not
# trap) that every csrw check and csr_ill_c00, csr_ill_f11 must find; on
# the multi-cycle core that takes about 4 minutes, so the controls run in
# formal-rv32.
build/rv32z_rvfi.v build/rv32z_rvfi_csr.v: $(RV32_SOURCES)
	@mkdir -p build
	cd $(ROOT) && dune build ./ip/rv32/bin/rvfi_verilog.exe
	$(if $(filter build/rv32z_rvfi_csr.v,$@),EXPERIMENT=rvfi-planted-csr) $(RV32_GEN) zicsr > $@

build/rv32p_rvfi_csr.v: $(RV32_SOURCES)
	@mkdir -p build
	cd $(ROOT) && dune build ./ip/rv32/bin/rvfi_verilog.exe
	EXPERIMENT=rvfi-planted-csr $(RV32_GEN) pipeline > $@

CSR_RED_CHECKS := csrw_mstatus_ch0 csrw_mtvec_ch0 csrw_mscratch_ch0 csrw_mepc_ch0 \
  csrw_mcause_ch0 csrw_mcycle_ch0 csrw_minstret_ch0 csr_ill_c00_ch0 csr_ill_f11_ch0

define csr_negative
	@if RVFI_CORE_DIR=$(CURDIR)/$(1) rv32/run.sh build/$(1)_rvfi_csr.v build/$(1)_csr $(CSR_RED_CHECKS); \
	  then echo "FAIL: the planted CSR bugs passed csrw or csr_ill on $(1)" >&2; exit 1; fi
	@for c in $(CSR_RED_CHECKS); do \
	  grep -q 'Assert failed' build/$(1)_csr/cores/takibi_rv32/checks/$$c.log \
	  || { cat build/$(1)_csr/cores/takibi_rv32/checks/$$c.log; exit 1; }; done
	@echo "OK: csrw and csr_ill fail on the planted CSR bugs ($(1))"
endef

# Interrupts (takibi #1983): both wrappers leave irq free; an interrupt
# entry is no RVFI record and the handler's first retire has intr = 1.
# formal/rv32z and formal/rv32p run cover (an intr retire is reachable,
# so the interrupt path is not vacuous); rv32z also runs liveness, hang,
# pc_fwd and pc_bwd at depths past the three CSR writes that enable an
# interrupt. The negative control plants an interrupt bug
# (EXPERIMENT=rvfi-planted-intr: an interrupt entry leaves mstatus.MIE
# set, so a held line re-enters the handler without a retire) that
# liveness must find on both cores.
build/rv32z_rvfi_intr.v: $(RV32_SOURCES)
	@mkdir -p build
	cd $(ROOT) && dune build ./ip/rv32/bin/rvfi_verilog.exe
	EXPERIMENT=rvfi-planted-intr $(RV32_GEN) zicsr > $@

build/rv32p_rvfi_intr.v: $(RV32_SOURCES)
	@mkdir -p build
	cd $(ROOT) && dune build ./ip/rv32/bin/rvfi_verilog.exe
	EXPERIMENT=rvfi-planted-intr $(RV32_GEN) pipeline > $@

define intr_negative
	@if RVFI_CORE_DIR=$(CURDIR)/$(1) rv32/run.sh build/$(1)_rvfi_intr.v build/$(1)_intr liveness_ch0; \
	  then echo "FAIL: the planted interrupt bug passed liveness on $(1)" >&2; exit 1; \
	  elif grep -q 'Assert failed' build/$(1)_intr/cores/takibi_rv32/checks/liveness_ch0.log; \
	  then echo "OK: liveness fails on the planted interrupt bug ($(1))"; \
	  else cat build/$(1)_intr/cores/takibi_rv32/checks/liveness_ch0.log; exit 1; fi
endef

rv32z-intr-negative: build/rv32z_rvfi_intr.v
	$(call intr_negative,rv32z)

rv32p-intr-negative: build/rv32p_rvfi_intr.v
	$(call intr_negative,rv32p)

rv32z: build/rv32z_rvfi.v
	RVFI_CORE_DIR=$(CURDIR)/rv32z rv32/run.sh build/rv32z_rvfi.v build/rv32z

rv32z-csr-negative: build/rv32z_rvfi_csr.v
	$(call csr_negative,rv32z)

rv32p-csr-negative: build/rv32p_rvfi_csr.v
	$(call csr_negative,rv32p)

define hang_negative
	@if RVFI_CORE_DIR=$(CURDIR)/$(1) rv32/run.sh build/$(1)_rvfi_hang.v build/$(1)_hang $(LIVE_CHECKS); \
	  then echo "FAIL: the planted hang passed liveness or hang on $(1)" >&2; exit 1; fi
	@for c in $(LIVE_CHECKS); do \
	  grep -q 'Assert failed' build/$(1)_hang/cores/takibi_rv32/checks/$$c.log \
	  || { cat build/$(1)_hang/cores/takibi_rv32/checks/$$c.log; exit 1; }; done
	@echo "OK: liveness and hang fail on the planted hang ($(1))"
endef

rv32-hang-negative: build/rv32_rvfi_hang.v
	$(call hang_negative,rv32)

rv32p-hang-negative: build/rv32p_rvfi_hang.v
	$(call hang_negative,rv32p)

# Where rv32 and rv32p work; smoke-matrix lists them in a directory of its own.
MATRIX_DIR ?= build

# The pipelined core (takibi #1915): the same runner with formal/rv32p's
# checks.cfg and wrapper; the planted control drops EX's rs2 forwarding.
rv32p: build/rv32p_rvfi.v
	RVFI_CORE_DIR=$(CURDIR)/rv32p rv32/run.sh build/rv32p_rvfi.v $(MATRIX_DIR)/rv32p

rv32p-negative: build/rv32p_rvfi_planted.v
	@if RVFI_CORE_DIR=$(CURDIR)/rv32p rv32/run.sh build/rv32p_rvfi_planted.v build/rv32p_planted reg_ch0; \
	  then echo "FAIL: the planted bypass bug passed reg" >&2; exit 1; \
	  elif grep -q 'Assert failed' build/rv32p_planted/cores/takibi_rv32/checks/reg_ch0.log; \
	  then echo "OK: reg fails on the planted bypass bug"; \
	  else cat build/rv32p_planted/cores/takibi_rv32/checks/reg_ch0.log; exit 1; fi

# The smoke runs the pipeline's liveness_ch0 with four registers cut free
# (#79, rv32p/liveness_ch0.cut.ys; RVFI_CUTS). Its controls: the planted hang
# and the planted interrupt bug must fail it with the cut too, and with
# mcycle or ex_a renamed, or still there but no longer a register, the check
# must stop in Yosys and not pass with nothing cut (no solver runs then).
CUT_REGS := mcycle ex_a
build/rv32p_rvfi_renamed_%.v: build/rv32p_rvfi.v
	sed 's/\b$*\b/$*_r/g' $< > $@
	@! cmp -s $< $@

build/rv32p_rvfi_alias_%.v: build/rv32p_rvfi.v
	sed 's/^\( *\)reg \(\[[0-9]*:0\]\) $*;/\1reg \2 $*_r; wire \2 $* = $*_r;/; s/^\( *\)$* <= /\1$*_r <= /' $< > $@
	@grep -q 'wire .* $* = $*_r;' $@ && ! grep -qw '$* <=' $@

rv32p-cut-negative: $(foreach r,$(CUT_REGS),build/rv32p_rvfi_renamed_$(r).v build/rv32p_rvfi_alias_$(r).v) build/rv32p_rvfi_hang.v build/rv32p_rvfi_intr.v
	@for r in $(CUT_REGS); do for v in renamed alias; do \
	  if RVFI_CUTS=1 RVFI_CORE_DIR=$(CURDIR)/rv32p rv32/run.sh build/rv32p_rvfi_$${v}_$$r.v build/rv32p_cut_$${v}_$$r liveness_ch0; \
	  then echo "FAIL: the cut liveness_ch0 passed with $$r $$v" >&2; exit 1; fi; \
	  log=build/rv32p_cut_$${v}_$$r/cores/takibi_rv32/checks/liveness_ch0.log; \
	  grep -q "selection contains 0 elements instead of the asserted 1: w:wrapper.uut.$$r" $$log \
	  || { cat $$log; exit 1; }; \
	  echo "OK: the liveness cut refuses $$r $$v"; done; done
	@for v in hang intr; do \
	  if RVFI_CUTS=1 RVFI_CORE_DIR=$(CURDIR)/rv32p rv32/run.sh build/rv32p_rvfi_$$v.v build/rv32p_cut_$$v liveness_ch0; \
	  then echo "FAIL: the planted $$v bug passed the cut liveness_ch0" >&2; exit 1; fi; \
	  log=build/rv32p_cut_$$v/cores/takibi_rv32/checks/liveness_ch0.log; \
	  grep -q 'Assert failed' $$log || { cat $$log; exit 1; }; \
	  echo "OK: the cut liveness_ch0 fails on the planted $$v bug"; done

# The smoke subset (takibi #1947, in make ci through formal-rv32-smoke):
# the cheap pc_bwd, causal, unique, liveness and hang and the instruction checks, without
# reg and pc_fwd (minutes each on the pipeline). Of instructions that share
# their logic it keeps one or two (#79): on the pipeline div of the four
# divisions, mul of the four multiplications, and lb and lw of the loads; on
# the multi-cycle core addi of the immediate forms (the register forms all
# stay), beq and blt of the branches, and no load or store (75-115 s each).
# A bug in one of the others alone is found by the full matrix, which gates
# takibi's hardware_publish.sh (takibi #1919); smoke-matrix requires that the
# matrix runs every check left out here.
SMOKE_CHECKS := pc_bwd_ch0 causal_ch0 unique_ch0 liveness_ch0 hang
# rv32p's checks.cfg also has the CSR checks (takibi #1917) and the
# interrupt cover (takibi #1983, seconds); rv32 has neither
RV32_SMOKE_INSNS := insn_add_ch0 insn_addi_ch0 insn_and_ch0 insn_auipc_ch0 \
  insn_beq_ch0 insn_blt_ch0 insn_jal_ch0 insn_jalr_ch0 insn_lui_ch0 \
  insn_or_ch0 insn_sll_ch0 insn_slt_ch0 insn_sltu_ch0 insn_sra_ch0 \
  insn_srl_ch0 insn_sub_ch0 insn_xor_ch0

# Run as make -j3 rv32-rv32p-smoke rv32-negative rv32p-negative
# (formal-rv32-smoke): both cores' subsets share one pool of SMOKE_JOBS
# solver slots (rv32/pool.sh, takibi #1984), the pipeline's first (its
# checks are the longer ones), next to the two single-check controls:
# SMOKE_JOBS + 2 solvers at a time. rv32-smoke and rv32p-smoke still run
# one core alone. rv32z-smoke is not in it (takibi #1917: 5-minute budget).
SMOKE_JOBS ?= 10
SMOKE_JOBS_RV32 ?= 6
SMOKE_JOBS_RV32P ?= 5
SMOKE_JOBS_RV32Z ?= 2
RV32P_SMOKE_CHECKS := $(SMOKE_CHECKS) 'insn_*' 'csr*' cover \
  -insn_divu_ch0 -insn_rem_ch0 -insn_remu_ch0 \
  -insn_mulh_ch0 -insn_mulhsu_ch0 -insn_mulhu_ch0 \
  -insn_lbu_ch0 -insn_lh_ch0 -insn_lhu_ch0

smoke-pool: build/rv32_rvfi.v build/rv32p_rvfi.v
	rm -f build/smoke.pool
	RVFI_POOL=$(CURDIR)/build/smoke.pool RVFI_CUTS=1 RVFI_CORE_DIR=$(CURDIR)/rv32p rv32/run.sh build/rv32p_rvfi.v build/rv32p_smoke $(RV32P_SMOKE_CHECKS)
	RVFI_POOL=$(CURDIR)/build/smoke.pool rv32/run.sh build/rv32_rvfi.v build/rv32_smoke $(SMOKE_CHECKS) $(RV32_SMOKE_INSNS)

rv32-rv32p-smoke: smoke-pool
	rv32/pool.sh $(SMOKE_JOBS) build/smoke.pool

# The full matrix runs every check the smoke leaves out (rv32/matrix_check.sh;
# no solver, a few seconds, before the smoke in formal-rv32-smoke). Its
# control takes one of them out of the matrix's rv32p recipe.
smoke-matrix: build/rv32_rvfi.v build/rv32p_rvfi.v
	rv32/matrix_check.sh
	@sed 's|^\(.*rv32/run.sh build/rv32p_rvfi.v $$(MATRIX_DIR)/rv32p\)$$|\1 -insn_rem_ch0|' Makefile > build/matrix_planted.mk; \
	  if cmp -s Makefile build/matrix_planted.mk; then echo "FAIL: the matrix control planted nothing" >&2; exit 1; fi
	@if rv32/matrix_check.sh build/matrix_planted.mk > build/matrix_planted.log 2>&1; \
	  then echo "FAIL: the matrix check passed without insn_rem_ch0 of rv32p" >&2; exit 1; \
	  elif grep -qx 'FAIL: formal-rv32 does not run these checks of rv32p: insn_rem_ch0' build/matrix_planted.log; \
	  then echo "OK: the matrix check fails when the matrix drops insn_rem_ch0 of rv32p"; \
	  else cat build/matrix_planted.log; exit 1; fi

rv32-smoke: build/rv32_rvfi.v
	JOBS=$(SMOKE_JOBS_RV32) rv32/run.sh build/rv32_rvfi.v build/rv32_smoke $(SMOKE_CHECKS) $(RV32_SMOKE_INSNS)

rv32p-smoke: build/rv32p_rvfi.v
	JOBS=$(SMOKE_JOBS_RV32P) RVFI_CUTS=1 RVFI_CORE_DIR=$(CURDIR)/rv32p rv32/run.sh build/rv32p_rvfi.v build/rv32p_smoke $(RV32P_SMOKE_CHECKS)

rv32z-smoke: build/rv32z_rvfi.v
	JOBS=$(SMOKE_JOBS_RV32Z) RVFI_CORE_DIR=$(CURDIR)/rv32z rv32/run.sh build/rv32z_rvfi.v build/rv32z_smoke

rv32: build/rv32_rvfi.v
	rv32/run.sh build/rv32_rvfi.v $(MATRIX_DIR)/rv32

rv32-negative: build/rv32_rvfi_planted.v
	@if rv32/run.sh build/rv32_rvfi_planted.v build/rv32_planted insn_sub_ch0; \
	  then echo "FAIL: the planted SUB bug passed insn_sub" >&2; exit 1; \
	  elif grep -q 'Assert failed' build/rv32_planted/cores/takibi_rv32/checks/insn_sub_ch0.log; \
	  then echo "OK: insn_sub fails on the planted SUB bug"; \
	  else cat build/rv32_planted/cores/takibi_rv32/checks/insn_sub_ch0.log; exit 1; fi

clean:
	rm -rf build arbiter_*/

.PHONY: all arbiter negative clean rv32 rv32-negative rv32p rv32p-negative rv32p-cut-negative rv32-smoke rv32p-smoke rv32-rv32p-smoke smoke-pool smoke-matrix rv32-hang-negative rv32p-hang-negative rv32z rv32z-smoke rv32z-csr-negative rv32p-csr-negative rv32z-intr-negative rv32p-intr-negative

# Small RTL-to-generic-Yosys-netlist equivalence and Verilator SVA pilots.
.PHONY: eqy-uart sva-uart

UART_GEN := $(ROOT)/_build/default/formal/uart_tx_verilog.exe
UART_SOURCES := uart_tx_verilog.ml dune $(ROOT)/ip/uart/src/uart_tx.ml

build/uart_tx.v build/uart_tx_different_baud.v: $(UART_SOURCES)
	@mkdir -p build
	cd $(ROOT) && dune build ./formal/uart_tx_verilog.exe
	$(UART_GEN) $(if $(filter build/uart_tx.v,$@),4,5) > $@

build/uart_tx_synth.v: build/uart_tx.v
	yosys -Qq -p 'read_verilog $<; synth -top uart_tx; write_verilog -noattr $@'

eqy-uart: build/uart_tx_synth.v build/uart_tx_different_baud.v
	eqy -f -d build/uart_tx_eqy uart_tx.eqy
	sed 's|build/uart_tx_synth.v|build/uart_tx_different_baud.v|' uart_tx.eqy > build/uart_tx_negative.eqy
	@rc=0; eqy -f -d build/uart_tx_eqy_negative build/uart_tx_negative.eqy > build/uart_tx_eqy_negative.log 2>&1 || rc=$$?; \
	  if [ "$$rc" -eq 2 ] && grep -q 'partitions not equivalent' build/uart_tx_eqy_negative.log; then \
	    echo "OK: EQY detected the UART baud change"; \
	  else cat build/uart_tx_eqy_negative.log; exit 1; fi

build/uart_tx_sva/Vuart_tx_sva: uart_tx_sva.sv build/uart_tx.v
	verilator --binary --timing --assert --top-module uart_tx_sva --Mdir build/uart_tx_sva $^

sva-uart: build/uart_tx_sva/Vuart_tx_sva
	$<
	@ulimit -c 0; if $< +suppress_start > build/uart_tx_sva_negative.log 2>&1; \
	  then echo "FAIL: the suppressed start bit passed"; exit 1; \
	  elif grep -q 'accepted_frame' build/uart_tx_sva_negative.log; then \
	    echo "OK: the UART frame assertion detected the suppressed start bit"; \
	  else cat build/uart_tx_sva_negative.log; exit 1; fi
