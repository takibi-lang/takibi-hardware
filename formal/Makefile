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

# The pipelined core (takibi #1915): the same runner with formal/rv32p's
# checks.cfg and wrapper; the planted control drops EX's rs2 forwarding.
rv32p: build/rv32p_rvfi.v
	RVFI_CORE_DIR=$(CURDIR)/rv32p rv32/run.sh build/rv32p_rvfi.v build/rv32p

rv32p-negative: build/rv32p_rvfi_planted.v
	@if RVFI_CORE_DIR=$(CURDIR)/rv32p rv32/run.sh build/rv32p_rvfi_planted.v build/rv32p_planted reg_ch0; \
	  then echo "FAIL: the planted bypass bug passed reg" >&2; exit 1; \
	  elif grep -q 'Assert failed' build/rv32p_planted/cores/takibi_rv32/checks/reg_ch0.log; \
	  then echo "OK: reg fails on the planted bypass bug"; \
	  else cat build/rv32p_planted/cores/takibi_rv32/checks/reg_ch0.log; exit 1; fi

rv32: build/rv32_rvfi.v
	rv32/run.sh build/rv32_rvfi.v build/rv32

rv32-negative: build/rv32_rvfi_planted.v
	@if rv32/run.sh build/rv32_rvfi_planted.v build/rv32_planted insn_sub_ch0; \
	  then echo "FAIL: the planted SUB bug passed insn_sub" >&2; exit 1; \
	  elif grep -q 'Assert failed' build/rv32_planted/cores/takibi_rv32/checks/insn_sub_ch0.log; \
	  then echo "OK: insn_sub fails on the planted SUB bug"; \
	  else cat build/rv32_planted/cores/takibi_rv32/checks/insn_sub_ch0.log; exit 1; fi

clean:
	rm -rf build arbiter_*/

.PHONY: all arbiter negative clean rv32 rv32-negative rv32p rv32p-negative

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
