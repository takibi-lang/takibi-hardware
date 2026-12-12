# The structural clock-domain-crossing check (issue #46) on a design's
# synthesised netlist, $(BUILD)/top.json. Included by the ECP5 design
# Makefiles; a design sets CDC_IO_SYNC to the input pins that are
# synchronous to the clock that captures them (timed by I/O constraints,
# not synchronised), e.g. the SDRAM data bus.
#
#   make cdc-check

CDC_EXE := $(ROOT)/_build/default/ip/cdc/bin/cdc_check.exe

cdc-check: $(BUILD)/top.json
	cd $(ROOT) && dune build ./ip/cdc/bin/cdc_check.exe
	$(CDC_EXE) $(BUILD)/top.json $(addprefix --io-sync ,$(CDC_IO_SYNC))

.PHONY: cdc-check
