# Colorlight i9 Linux SoC (issue #21, L10).
#
#   make            synthesise, place and route, check resources: build/top.bit
#   make prog       load the bitstream into the FPGA (SRAM) over the DAPLink
#   HARTS=2 make BOOT=sw/linux/boot_smp/boot.bin BUILD=build-smp LINUX=../../build/linux-smp
#                   the two-core SoC (#9) and its images
#   make flash      write build/flash.bin into the SPI flash: the bitstream at 0,
#                   the device tree and the kernel (with the REPL as initramfs)
#                   at Soc_map's offsets; the board then boots Linux on
#                   power-up (needs the images: make -C sw/linux images)
#
# The top level is rtl/top.v (BB and USRMCLK) around the generated soc_board.
.DELETE_ON_ERROR:
ROOT     := $(abspath ../..)
BUILD    ?= build
EXE      := $(ROOT)/_build/default/designs/soc_i9/bin/main.exe
# The boot ROM image (a dune target): the Linux boot stub, or a bring-up
# test, e.g. make BOOT=sw/soc_test/memtest.bin BUILD=build-memtest prog
BOOT     ?= sw/linux/boot/boot.bin
BOOT_BIN := $(ROOT)/_build/default/$(BOOT)
LINUX    ?= $(ROOT)/build/linux
FLASH_IMAGE ?= $(BUILD)/flash.bin
HWSRCS   := $(shell find src bin rtl $(ROOT)/ip $(ROOT)/models -name '*.ml' -o -name dune -o -name '*.v' 2>/dev/null)
LPF      := colorlight_i9.lpf
# FB=1: the framebuffer (takibi #1628): its HDMI pins and `define FB in
# rtl/top.v; use another BUILD directory, e.g. FB=1 make BUILD=build-fb
FB_LPF   := $(if $(filter 1,$(FB)),--lpf colorlight_i9_fb.lpf)
FB_DEFINE := $(if $(filter 1,$(FB)),-DFB)
CLOCK_MHZ = $$($(EXE) clock-mhz)
# --placer-heap-timingweight 30 (default 10; takibi#1692): the placer
# weighs timing three times more. 10-seed medians of the 50 MHz core clock,
# FB=1, OSS CAD Suite 2026-10-28: 54.81 MHz without, 55.54 MHz with it
# (HISTORY.md, 2026-12-20).
PNR      = nextpnr-ecp5 -q --45k --package CABGA381 --speed 6 --freq $(CLOCK_MHZ) --lpf $(LPF) $(FB_LPF) --placer-heap-timingweight 30
# Raise deliberately and note why in HISTORY.md.
# 14358 with two cores (HARTS=2, #9).
# FB=1 (takibi #1628): 10511 measured on 2026-12-12 with one core.
# HARTS=2 FB=1 (#60): 16881 measured on 2026-12-17 (#58).
MAX_LC   := $(if $(filter 2,$(HARTS)),$(if $(filter 1,$(FB)),19000,16000),$(if $(filter 1,$(FB)),12000,9000))
# The boot ROM (Yosys infers a DP16KD for it), the cache: 16 for data and
# 1 for the tags.
# FB=1 adds 76 for the pixel memory (4 byte lanes x 19).
# The second hart shares the cache, so HARTS=2 adds none (94 measured with
# HARTS=2 FB=1 on 2026-12-17, #58).
EXPECT_BRAM := $(if $(filter 1,$(FB)),94,18)
FLASH_DTB := 0x200000
FLASH_KERNEL := 0x210000
FLASH_BYTES := 0x800000

all: $(BUILD)/top.bit resources

$(EXE) $(BOOT_BIN): $(HWSRCS) $(shell find $(ROOT)/sw/linux/boot $(ROOT)/sw/soc_test -type f)
	cd $(ROOT) && dune build ./designs/soc_i9/bin/main.exe ./$(BOOT)

$(BUILD)/soc_board.v: $(EXE) $(BOOT_BIN)
	@mkdir -p $(BUILD)
	@$(ROOT)/scripts/versions.sh > $(BUILD)/versions.txt
	$(EXE) verilog $(BOOT_BIN) > $@

$(BUILD)/top.json: $(BUILD)/soc_board.v rtl/top.v
	yosys -q -l $(BUILD)/yosys.log -p 'read_verilog $(FB_DEFINE) rtl/top.v $(BUILD)/soc_board.v; synth_ecp5 -top top -json $@'

$(BUILD)/top.config: $(BUILD)/top.json $(LPF) colorlight_i9_fb.lpf
	$(ROOT)/scripts/pnr_seeds.sh $(BUILD) --textcfg $@ $(PNR)
	@grep -m1 'TRELLIS_COMB:' $(BUILD)/nextpnr.log
	@grep -m1 'DP16KD:' $(BUILD)/nextpnr.log
	@grep 'Max frequency' $(BUILD)/nextpnr.log | tail -1

# fmax-seed SEED=n: place and route the synthesised design again with
# nextpnr seed n into $(BUILD)/seed<n>/ (takibi#1692: one seed's fmax is
# not a measurement; `make fmax-seeds` at the top runs several). A run
# longer than FMAX_SEED_TIMEOUT seconds is recorded as not converged (#59).
fmax-seed:
	@test -f $(BUILD)/top.json || { echo "fmax-seed: no $(BUILD)/top.json; run make all first" >&2; exit 1; }
	@test -n "$(SEED)" || { echo "fmax-seed: set SEED" >&2; exit 1; }
	$(ROOT)/scripts/fmax_seed.sh $(BUILD) $(SEED) --textcfg $(PNR)

$(BUILD)/top.bit: $(BUILD)/top.config
	ecppack --compress $< $@

resources: $(BUILD)/top.config
	@$(ROOT)/scripts/check_resources.sh $(BUILD)/nextpnr.log $(EXPECT_BRAM) $(MAX_LC)

# limits: the resource budget this configuration is checked against.
limits:
	@echo "EXPECT_BRAM=$(EXPECT_BRAM) MAX_LC=$(MAX_LC)"

names: $(BUILD)/soc_board.v
	$(ROOT)/scripts/check_names.sh $<

prog: $(BUILD)/top.bit
	openFPGALoader -b colorlight-i9 $<

# hdmi-check (#47), FB=1 only: load the SoC into SRAM, let the Takibi
# riscv32 fb harness kernel (already in the flash kernel slot, written by
# Takibi's `scripts/fpga_i9.sh hdmi-fb`) draw its colour bands, capture
# the HDMI output with the UVC dongle and check the bands (ip/hdmi). The
# caller holds the fpga-i9 lease and sets FPGA_I9_LEASE_HELD=1.
HDMI_SETTLE ?= 10
hdmi-check: $(BUILD)/top.bit
	@test "$(FB)" = 1 || { echo "FAIL hdmi-check: needs FB=1" >&2; exit 1; }
	@test "$(FPGA_I9_LEASE_HELD)" = 1 || { echo "FAIL hdmi-check: hold the fpga-i9 lease and set FPGA_I9_LEASE_HELD=1" >&2; exit 1; }
	cd $(ROOT) && dune build ./ip/hdmi/hdmi_check.exe
	openFPGALoader -b colorlight-i9 $<
	sleep $(HDMI_SETTLE)
	$(ROOT)/scripts/hdmi_capture.sh $(BUILD)/hdmi.ppm
	$(ROOT)/_build/default/ip/hdmi/hdmi_check.exe bands $(BUILD)/hdmi.ppm

$(FLASH_IMAGE): $(BUILD)/top.bit $(LINUX)/boot/soc.dtb $(LINUX)/kernel/arch/riscv/boot/Image
	python3 -c 'import sys; \
	  img = bytearray(b"\xff" * $(FLASH_KERNEL)); \
	  bit = open(sys.argv[1], "rb").read(); dtb = open(sys.argv[2], "rb").read(); \
	  assert len(bit) <= $(FLASH_DTB) and len(dtb) <= $(FLASH_KERNEL) - $(FLASH_DTB); \
	  img[0:len(bit)] = bit; img[$(FLASH_DTB):$(FLASH_DTB) + len(dtb)] = dtb; \
	  kernel = open(sys.argv[3], "rb").read(); \
	  assert len(img) + len(kernel) <= $(FLASH_BYTES), "Linux image exceeds SPI flash capacity"; \
	  open(sys.argv[4], "wb").write(img + kernel)' \
	  $(BUILD)/top.bit $(LINUX)/boot/soc.dtb $(LINUX)/kernel/arch/riscv/boot/Image $@
	@ls -l $@

flash: $(FLASH_IMAGE)
	openFPGALoader -b colorlight-i9 --unprotect-flash -f $<

clean:
	rm -rf $(BUILD)

.PHONY: all fmax-seed limits resources names prog hdmi-check flash clean

# The SDRAM data bus and the SPI flash MISO are sampled in the system
# clock domain they are timed against (#46).
CDC_IO_SYNC := sdram_dq flash_miso
include $(ROOT)/mk/cdc.mk
