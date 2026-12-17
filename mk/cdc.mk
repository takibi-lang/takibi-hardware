# The structural clock-domain-crossing check (issue #46) on a design's
# synthesised netlist, $(BUILD)/top.json. Included by the ECP5 design
# Makefiles; a design sets CDC_IO_SYNC to the input pins that are
# synchronous to the clock that captures them (timed by I/O constraints,
# not synchronised), e.g. the SDRAM data bus.
#
#   make cdc-check
#   make cdc-timing   slice 2: the same check, then every clock crossing on
#                     the routed design (nextpnr's report, $(BUILD)/report.json,
#                     written by the placement CDC_PNR_OUT) is a
#                     cross-domain path within the shorter clock period
#                     (ip/cdc/src/pnr_timing.ml)

CDC_EXE := $(ROOT)/_build/default/ip/cdc/bin/cdc_check.exe

cdc-check: $(BUILD)/top.json
	cd $(ROOT) && dune build ./ip/cdc/bin/cdc_check.exe
	$(CDC_EXE) $(BUILD)/top.json $(addprefix --io-sync ,$(CDC_IO_SYNC))

CDC_PNR_OUT ?= $(BUILD)/top.config

cdc-timing: $(CDC_PNR_OUT)
	@test $(BUILD)/report.json -nt $(BUILD)/top.json || { echo "cdc-timing: $(BUILD)/report.json is missing or older than the netlist; remove $(CDC_PNR_OUT) and place again" >&2; exit 1; }
	cd $(ROOT) && dune build ./ip/cdc/bin/cdc_check.exe
	$(CDC_EXE) $(BUILD)/top.json $(addprefix --io-sync ,$(CDC_IO_SYNC)) --pnr-report $(BUILD)/report.json

.PHONY: cdc-check cdc-timing
