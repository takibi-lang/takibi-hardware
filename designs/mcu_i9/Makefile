.DELETE_ON_ERROR:
PROJECT := designs/mcu_i9
# 32 DP16KD = 64 KiB RAM (the register file uses distributed RAM).
EXPECT_BRAM := 32
# 1419-1571 TRELLIS_COMB with the cloud/CI toolchain on 2026-10-28, 1631
# with the start-up hold and LED logic of #16 (varies
# with packing; other Yosys/nextpnr releases differ further, B-0015).
# 2026-10-29, pinned toolchain: 1438 without Zicsr, 2516 with Zicsr,
# interrupts and the timer (#3), MMIO CYCLE/INSTRET dropped (the CSRs
# replace them); 2766 with the second register-file copy (#4); 2874 with
# the fetch overlap (#4); 3981 with M and A (#5: multiplier adders,
# divider, AMO unit; 4 MULT18X18D). The
# LFE5U-45F has 43,848 LUTs.
# 2026-12-22: 5276 with writable mcycle/minstret (takibi #1982; 4879 before);
# 4525 after takibi #2001 registered the pipeline's decoded bits.
# Raise deliberately and note why in HISTORY.md.
MAX_LC := 5400
FIRMWARE := sw/dhrystone_rv32i.bin
# The board simulation runs the 50-run image (the 500-run one takes minutes).
BOARD_SIM_FIRMWARE := sw/dhrystone_sim.bin
# The post-synthesis board stage runs the interrupt test (sw/irq).
NETLIST_SIM_FIRMWARE := sw/irq_rv32i.bin
include ../../mk/ecp5.mk
# As designs/soc_i9: the placer weighs timing three times more. 10-seed Fmax
# of the 50 MHz MCU, median (min-max): 56.83 (51.36-60.28) MHz without,
# 59.40 (52.14-60.57) MHz with it (takibi #2001, BUGS.md B-0077).
PNR += --placer-heap-timingweight 30

# CoreMark (#75, bench/coremark): the same placed and routed design as
# top.bit (Dhrystone) with another program in block RAM, so CoreMark and
# Dhrystone run on identical logic.
#   make coremark         build the two CoreMark bitstreams
#   make coremark-check   run Dhrystone, then CoreMark with the performance
#                         and the validation seeds on the board, and check
#                         the reports. The caller holds the fpga-i9 lease
#                         and sets FPGA_I9_LEASE_HELD=1.
# 1400 iterations are about 12.6 s at 50 MHz; the rules need at least 10 s and
# the 32-bit tick count wraps after 86 s: raise it with the clock.
COREMARK_ITERATIONS ?= 1400
COREMARK := $(ROOT)/bench/coremark
COREMARK_RUN := $(ROOT)/_build/default/bench/coremark/run.exe
I9_TTY ?= $(firstword $(wildcard /dev-host/serial/by-id/usb-ARM_DAPLink*-if01) /dev-host/ttyACM0)

$(BUILD)/coremark_%/firmware_b0.hex: $(EXE) $(SWSRCS) $(wildcard $(COREMARK)/*.*) $(COREMARK)/SHA256SUMS Makefile
	@mkdir -p $(@D)
	$(COREMARK)/build.sh $(@D)/coremark.bin $* $(COREMARK_ITERATIONS) $(CLOCK_MHZ)
	$(EXE) hex $(@D)/coremark.bin $(@D)

$(BUILD)/coremark_%.config: $(BUILD)/placeholder.config $(BUILD)/coremark_%/firmware_b0.hex
	$(call swap_firmware,$(BUILD)/coremark_$*)

$(BUILD)/coremark_%.bit: $(BUILD)/coremark_%.config
	ecppack --compress $< $@

coremark: all $(BUILD)/coremark_perf.bit $(BUILD)/coremark_valid.bit

CAPTURE = $(ROOT)/scripts/uart_capture.sh $(I9_TTY)
LOAD := openFPGALoader -b colorlight-i9
coremark-check: coremark
	@test "$(FPGA_I9_LEASE_HELD)" = 1 || { echo "FAIL coremark-check: hold the fpga-i9 lease and set FPGA_I9_LEASE_HELD=1" >&2; exit 1; }
	cd $(ROOT) && dune build ./bench/coremark/run.exe
	@sha256sum $(BUILD)/top.bit $(BUILD)/coremark_perf.bit $(BUILD)/coremark_valid.bit
	$(CAPTURE) $(BUILD)/dhrystone.uart.log 90 'dhrystone: runs' 'dhrystone: DMIPS/MHz=[0-9.]+' -- $(LOAD) $(BUILD)/top.bit
	@grep -a 'dhrystone:' $(BUILD)/dhrystone.uart.log
	@for k in perf valid; do \
	  wall=$$($(CAPTURE) $(BUILD)/coremark_$$k.uart.log 90 'coremark: start' 'Total ticks' -- \
	    $(LOAD) $(BUILD)/coremark_$$k.bit) || exit 1; \
	  $(COREMARK_RUN) board $$k $(BUILD)/coremark_$$k.uart.log $$wall || exit 1; \
	done

.PHONY: coremark coremark-check
.SECONDARY: $(foreach k,perf valid,$(BUILD)/coremark_$(k)/firmware_b0.hex $(BUILD)/coremark_$(k).config)
