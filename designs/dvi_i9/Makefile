# 640x480@60 DVI test pattern on the Colorlight i9 ext board's HDMI port
# (takibi #1640). One clock (125 MHz from the PLL), no block RAM.
#
#   make            build/top.bit, then the S3 resource checks
#   make names      naming discipline on the generated Verilog
#   make test       the Cyclesim tests (ip/dvi: TMDS against the model,
#                   640x480 timing, end-to-end decode of the DDR lanes)
#   make prog       load build/top.bit into the FPGA (SRAM only)
.DELETE_ON_ERROR:
ROOT      := $(abspath ../..)
BUILD     ?= build
EXE       := $(ROOT)/_build/default/designs/dvi_i9/bin/main.exe
LPF       := colorlight_i9.lpf
CLOCK_MHZ := 125
EXPECT_BRAM := 0
# 425 TRELLIS_COMB with the pinned toolchain on 2026-12-10 (HISTORY.md).
MAX_LC    := 600

all: $(BUILD)/top.bit resources

$(EXE): $(shell find src bin $(ROOT)/ip/dvi/src $(ROOT)/ip/ecp5/src -name '*.ml' -o -name dune)
	cd $(ROOT) && dune build ./designs/dvi_i9/bin/main.exe

$(BUILD)/top.v: $(EXE)
	@mkdir -p $(BUILD)
	@$(ROOT)/scripts/versions.sh > $(BUILD)/versions.txt
	$(EXE) > $@

$(BUILD)/top.json: $(BUILD)/top.v
	yosys -q -l $(BUILD)/yosys.log -p 'synth_ecp5 -top top -json $@' $<

# nextpnr checks every path against the 125 MHz clock (the pixel logic's
# one-in-five enable is not a multicycle constraint, so it meets 125 MHz too).
PNR = nextpnr-ecp5 -q --45k --package CABGA381 --speed 6 --freq $(CLOCK_MHZ) --lpf $(LPF)

$(BUILD)/top.config: $(BUILD)/top.json $(LPF)
	$(ROOT)/scripts/pnr_seeds.sh $(BUILD) --textcfg $@ $(PNR)
	@grep -m1 'TRELLIS_COMB:' $(BUILD)/nextpnr.log
	@grep 'Max frequency' $(BUILD)/nextpnr.log | tail -1

# fmax-seed SEED=n: place and route the synthesised design again with
# nextpnr seed n into $(BUILD)/seed<n>/ (takibi#1692: one seed's fmax is
# not a measurement; `make fmax-seeds` at the top runs several).
fmax-seed:
	@test -f $(BUILD)/top.json || { echo "fmax-seed: no $(BUILD)/top.json; run make all first" >&2; exit 1; }
	@test -n "$(SEED)" || { echo "fmax-seed: set SEED" >&2; exit 1; }
	@mkdir -p $(BUILD)/seed$(SEED)
	$(PNR) --timing-allow-fail --seed $(SEED) -l $(BUILD)/seed$(SEED)/nextpnr.log --json $(BUILD)/top.json --textcfg $(BUILD)/seed$(SEED)/top.config

$(BUILD)/top.bit: $(BUILD)/top.config
	ecppack --compress $< $@

resources: $(BUILD)/top.config
	@$(ROOT)/scripts/check_resources.sh $(BUILD)/nextpnr.log $(EXPECT_BRAM) $(MAX_LC)

names: $(BUILD)/top.v
	$(ROOT)/scripts/check_names.sh $<

test:
	cd $(ROOT) && dune test ./ip/dvi ./designs/dvi_i9

verilate:
	@echo "designs/dvi_i9: no verilator stage (ip/dvi is checked in Cyclesim)"

prog: all names
	openFPGALoader -b colorlight-i9 $(BUILD)/top.bit

# hdmi-check (#47): load the bars into SRAM, capture the HDMI output with
# the attached UVC dongle (scripts/hdmi_capture.sh) and check the eight
# bars (ip/hdmi). Needs the board: the caller holds the fpga-i9 lease
# (Takibi's `scripts/fpga_i9.sh hdmi-dvi`) and sets FPGA_I9_LEASE_HELD=1.
hdmi-check: all
	@test "$(FPGA_I9_LEASE_HELD)" = 1 || { echo "FAIL hdmi-check: hold the fpga-i9 lease and set FPGA_I9_LEASE_HELD=1" >&2; exit 1; }
	cd $(ROOT) && dune build ./ip/hdmi/hdmi_check.exe
	openFPGALoader -b colorlight-i9 $(BUILD)/top.bit
	$(ROOT)/scripts/hdmi_capture.sh $(BUILD)/hdmi.ppm
	$(ROOT)/_build/default/ip/hdmi/hdmi_check.exe bars $(BUILD)/hdmi.ppm

clean:
	rm -rf $(BUILD)

.PHONY: all fmax-seed resources names test verilate prog hdmi-check clean

include $(ROOT)/mk/cdc.mk
