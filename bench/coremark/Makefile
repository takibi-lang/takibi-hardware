# CoreMark on the i9 MCU (#75; README.md). This is the simulated part: one
# iteration with the performance and one with the validation seeds, on the
# pipelined MCU in Cyclesim, for CPI only. A planted input error must fail
# on its CRC. The board run is `make -C designs/mcu_i9 coremark-check`.
# Needs network access the first time.
ROOT := $(abspath ../..)
RUN := $(ROOT)/_build/default/bench/coremark/run.exe
CLOCK_MHZ = $$($(ROOT)/_build/default/designs/mcu_i9/bin/main.exe clock-mhz)

sim:
	cd $(ROOT) && dune build ./bench/coremark/run.exe ./designs/mcu_i9/bin/main.exe
	./build.sh build/sim_perf.bin perf 1 $(CLOCK_MHZ)
	./build.sh build/sim_valid.bin valid 1 $(CLOCK_MHZ)
	./build.sh build/sim_plant.bin perf 1 $(CLOCK_MHZ) -DPLANT_FAULT
	@if $(RUN) sim perf build/sim_plant.bin > build/sim_plant.log 2>&1; \
	  then echo "FAIL: coremark-sim accepted a corrupted input" >&2; exit 1; \
	  elif grep -q '^FAIL coremark: \[0\]crclist is 0x.*, expected 0xe714' build/sim_plant.log; \
	  then echo "OK: coremark-sim rejects a corrupted input by its CRC"; \
	  else tail -n 3 build/sim_plant.log >&2; echo "FAIL: the corrupted input failed for another reason" >&2; exit 1; fi
	$(RUN) sim perf build/sim_perf.bin | tee build/sim_perf.log
	@grep -q '^performance run: .* CRCs ok' build/sim_perf.log
	@if $(RUN) board perf build/sim_perf.log 12.00 > /dev/null 2>&1; \
	  then echo "FAIL: a one-iteration run was accepted as a board result" >&2; exit 1; \
	  else echo "OK: a one-iteration run is not accepted as a board result"; fi
	$(RUN) sim valid build/sim_valid.bin

.PHONY: sim
