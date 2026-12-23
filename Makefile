# Top-level driver for the test ladder (see docs/WORKFLOW.md).
#
#   make            setup + langcheck + test + synth + names  (the per-commit gate)
#   make test       stage 1: Cyclesim and model tests (dune test), seconds
#   make verilate   stage 2: the same benches on Verilator, tens of seconds
#   make synth      stage 3: Yosys + nextpnr for every board project
#   make fb-sim     the framebuffer's Verilog in Icarus at the real 50/125 MHz
#                   clock ratio, decoded frames against the model (in ci)
#   make board-sim  the generated iCEstick Verilog, firmware and UART at pin
#                   level in Icarus Verilog (catches board-top problems);
#                   board-sim-i9 does the same for the i9 (slow, in ci)
#   make cdc-timing every clock crossing on the routed designs within the
#                   shorter clock period (nextpnr leaves them untimed; in ci)
#   make cdc-sim    the framebuffer's clock crossings in an asynchronous
#                   Icarus bench over 256 seeds, after eleven planted faults
#                   fail (in ci)
#   make names      naming discipline on the generated Verilog
#   make langcheck  ASCII-only policy on all tracked files
#   make selftest   negative tests for the checks themselves
#   make netlist-sim the S1 MCU bench (lockstep) on the Yosys iCE40 and ECP5
#                   netlists read back into HardCaml, and the iCEstick board
#                   top (firmware in BRAM INIT) (post-synthesis stage S2n);
#                   netlist-sim-i9 does the i9 board top (slow, in ci)
#   make arch-test  riscv-arch-test RV32I on the core, M on the golden model
#   make riscv-tests riscv-tests (ui/um/ua p and v, mi, si; self-checking) on the golden
#                   model (fetches them once; #25)
#   make coremark-sim one CoreMark iteration on the simulated i9 MCU, for CPI
#                   only (bench/coremark, #75; fetches CoreMark once)
#   make linux-model Linux + the REPL booted on the golden SoC model (#25)
#   make ci         everything above, including verilate and icebram-check
#
# The RV32E MCU on an iCEstick (S4, by hand):
#   make mcu        build designs/mcu/build/top.bin (firmware sw/echo.bin)
#   make mcu-prog   build and flash it
#   make mcu-term   open the UART at 115200 baud (TTY=/dev-host/ttyUSB1)
#
# The RV32I MCU on a Colorlight i9 v7.2 with the ext board (S4, by hand):
#   make i9         build designs/mcu_i9/build/top.bit (firmware: Dhrystone)
#   make i9-prog    build and load it over the ext board's DAPLink
#   make i9-term    open the DAPLink serial port (I9_TTY: the DAPLink's
#                   by-id link, so another USB serial device does not matter)
#
# The Linux SoC on the Colorlight i9 (#21):
#   make soc-i9          build designs/soc_i9/build/top.bit
#   make soc-i9-images   the kernel, REPL, boot ROM and device tree (as linux-model)
#   make soc-i9-sim      boot Linux on the SoC RTL with Verilator (L9, minutes)
#   make soc-i9-flash    write the bitstream, the device tree and the kernel
#                        into the SPI flash (then the board boots Linux)
#   make soc-i9-prog     load the bitstream into SRAM only (flash images kept)
# DVI 640x480@60 colour bars on the i9 ext board's HDMI port (takibi #1640):
#   make dvi-i9-prog     build designs/dvi_i9 and load it into SRAM
# Other designs: make -C designs/<name> prog.

# Serial ports: the devcontainer sees the host's /dev read-only under
# /dev-host (devcontainer.json runArgs); device nodes there are usable.
TTY ?= /dev-host/ttyUSB1
I9_TTY ?= $(firstword $(wildcard /dev-host/serial/by-id/usb-ARM_DAPLink*-if01) /dev-host/ttyACM0)

BOARD_PROJECTS := designs/blink designs/hello designs/mcu designs/mcu_i9 designs/dvi_i9

all: setup langcheck selftest test formal board-sim netlist-sim synth names

setup:
	@scripts/setup_clone.sh

versions:
	@scripts/versions.sh

langcheck:
	@scripts/check_ascii.sh

selftest:
	@scripts/selftest.sh

test:
	dune build @runtest

verilate:
	@for p in $(BOARD_PROJECTS); do $(MAKE) --no-print-directory -C $$p verilate || exit 1; done

synth:
	@for p in $(BOARD_PROJECTS); do echo "== $$p"; $(MAKE) --no-print-directory -C $$p all || exit 1; done
	@echo "== designs/soc_i9"; $(MAKE) --no-print-directory -C designs/soc_i9 all
	@echo "== designs/soc_i9 FB=1"; $(MAKE) --no-print-directory -C designs/soc_i9 FB=1 BUILD=build-fb all
	@echo "== designs/dvi_i9 MODE=1080p30"; $(MAKE) --no-print-directory -C designs/dvi_i9 MODE=1080p30 all

# fmax-seeds (after synth; takibi#1692): every synthesised design placed and
# routed again with each of SEEDS, FMAX_JOBS at a time, into
# <design>/<build>/seed<n>/nextpnr.log, each job's output in
# <design>/<build>/seed<n>.make.log (its tail is printed when it fails). Its fmax spread is the measurement
# takibi's hardware_publish.sh compares (the median per design and clock).
# The same list is what scripts/pnr_seeds.sh tries, in order, when a
# design's default placement misses timing (#45; the seed kept is in
# <design>/<build>/pnr_seed.txt, PNR_SEED=<n> reproduces it).
SEEDS ?= 1 2 3 4 5
export SEEDS
FMAX_JOBS ?= 5
# Under takibi (TAKIBI_VCPU_LEASE_RUN names its scripts/vcpu_lease_run.sh)
# every many-core step holds the host-wide vCPU lease and runs exactly as
# many jobs as it holds (takibi #1985, #1991). No lease exceeds LEASE_VCPUS
# = min(12, HOST_CPUS/2): takibi's worker cap is half the budget, so a fixed
# 12 could never be granted on a host with fewer than 24 CPUs.
HOST_CPUS ?= $(shell nproc)
LEASE_VCPUS := $(shell h=$$(( $(HOST_CPUS) / 2 )); [ $$h -lt 1 ] && h=1; [ $$h -gt 12 ] && h=12; echo $$h)
lease_min = $(shell a=$(1); b=$(LEASE_VCPUS); [ $$a -lt $$b ] && echo $$a || echo $$b)
FMAX_LEASE_JOBS = $(call lease_min,$(FMAX_JOBS))
FMAX_XARGS = $(if $(TAKIBI_VCPU_LEASE_RUN),$(TAKIBI_VCPU_LEASE_RUN) $(FMAX_LEASE_JOBS) xargs -P $(FMAX_LEASE_JOBS),xargs -P $(FMAX_JOBS))
# Each seed's place and route is bounded by FMAX_SEED_TIMEOUT seconds
# (scripts/fmax_seed.sh, #59); a seed that hits it is listed as "did not
# converge" and has no seed<n>/nextpnr.log, so it adds no fmax.
FMAX_SEED_TIMEOUT ?= 3600
export FMAX_SEED_TIMEOUT
# The same bound for each run of a build's scripts/pnr_seeds.sh (#63): a
# run that hits it counts as a timing miss and the next seed is tried.
PNR_TIMEOUT ?= 3600
export PNR_TIMEOUT
fmax-seeds:
	@for d in $(BOARD_PROJECTS) designs/soc_i9 designs/soc_i9+fb designs/dvi_i9+1080p30; do \
	  for s in $(SEEDS); do echo "$$d $$s"; done; done | \
	  $(FMAX_XARGS) -L 1 sh -c 's=$$1; case $$0 in \
	    *+fb) d=$${0%+fb}; set -- -C $$d FB=1 BUILD=build-fb SEED=$$s; b=build-fb ;; \
	    *+1080p30) d=$${0%+1080p30}; set -- -C $$d MODE=1080p30 SEED=$$s; b=build-1080p30 ;; \
	    *) d=$$0; set -- -C $$d SEED=$$s; b=build ;; esac; \
	    log=$$d/$$b/seed$$s.make.log; \
	    $(MAKE) --no-print-directory "$$@" fmax-seed >$$log 2>&1 || \
	    { echo "fmax-seed failed: $$* (log $$log):" >&2; tail -n 20 $$log >&2; exit 255; }'
	@echo "fmax-seeds: $(words $(SEEDS)) seed(s) per design"
	@find designs -path '*/seed[0-9]*/result' | sort | while read -r r; do \
	  case $$(cat $$r) in timeout*) echo "fmax-seeds: did not converge: $${r%/result} ($$(cat $$r)s)";; esac; done

# cdc-check (issue #46): the structural clock-domain-crossing check on every
# ECP5 design's synthesised netlist (ip/cdc), after its planted controls
# (dune test ip/cdc) are refused. Synthesises what is missing.
CDC_DESIGNS := designs/mcu_i9 designs/dvi_i9 designs/jtag_i9 designs/soc_i9
cdc-check:
	dune build @ip/cdc/runtest
	@for p in $(CDC_DESIGNS); do echo "== $$p"; $(MAKE) --no-print-directory -C $$p cdc-check || exit 1; done
	@echo "== designs/soc_i9 FB=1"; $(MAKE) --no-print-directory -C designs/soc_i9 FB=1 BUILD=build-fb cdc-check
	@echo "== designs/dvi_i9 MODE=1080p30"; $(MAKE) --no-print-directory -C designs/dvi_i9 MODE=1080p30 cdc-check

# cdc-timing (issue #46 slice 2): nextpnr-ecp5 cannot relate two clocks
# (not even two outputs of one PLL) and ignores SDC false paths, so it
# leaves every path between clocks unconstrained; this bounds each one on
# the routed design by the shorter clock period and fails on a crossing
# the structural check and the router disagree about (ip/cdc/src/pnr_timing.ml).
# Places what is missing.
cdc-timing:
	dune build @ip/cdc/runtest
	@for p in $(CDC_DESIGNS); do echo "== $$p"; $(MAKE) --no-print-directory -C $$p cdc-timing || exit 1; done
	@echo "== designs/soc_i9 FB=1"; $(MAKE) --no-print-directory -C designs/soc_i9 FB=1 BUILD=build-fb cdc-timing
	@echo "== designs/dvi_i9 MODE=1080p30"; $(MAKE) --no-print-directory -C designs/dvi_i9 MODE=1080p30 cdc-timing

# cdc-sim (issue #46 slice 3): the framebuffer's crossings in an asynchronous
# Icarus bench (ip/fb/sim/tb_cdc.v: random clock phase and jitter, reset
# release per domain, random synchroniser resolution, random register
# traffic) over CDC_SIM_SEEDS seeds, after eleven planted faults are shown to
# fail for the rule each names (ip/fb/sim/cdc_sim.sh, fb_sim.exe cdc-tally)
CDC_SIM_SEEDS ?= 256
CDC_SIM_JOBS ?= $(HOST_CPUS)
# Under takibi the two asynchronous sims hold LEASE_VCPUS of the vCPU lease
# and run that many seeds at a time (takibi #1991); the dune builds before
# them are not leased.
SIM_RUN = $(if $(TAKIBI_VCPU_LEASE_RUN),$(TAKIBI_VCPU_LEASE_RUN) $(LEASE_VCPUS) $(1) $(LEASE_VCPUS),$(1) $(CDC_SIM_JOBS))
cdc-sim:
	dune build ./ip/fb/sim/fb_sim.exe ./ip/cdc/bin/cdc_check.exe
	$(call SIM_RUN,sh ip/fb/sim/cdc_sim.sh build/cdc_sim $(CDC_SIM_SEEDS))

# dvi-x2-sim (#48): Dvi_tx_x2's pixel-to-serial clock crossing in an
# asynchronous Icarus bench (ip/dvi/sim/tb_dvi_x2.v: random clock phase,
# jitter, per-domain reset release, random synchroniser resolution) over
# DVI_X2_SIM_SEEDS seeds, after its two planted faults are shown to fail
# (ip/dvi/sim/x2_sim.sh)
DVI_X2_SIM_SEEDS ?= 64
dvi-x2-sim:
	dune build ./ip/dvi/sim/dvi_sim.exe ./ip/cdc/bin/cdc_check.exe
	$(call SIM_RUN,sh ip/dvi/sim/x2_sim.sh build/dvi_x2_sim $(DVI_X2_SIM_SEEDS))

board-sim:
	$(MAKE) --no-print-directory -C designs/mcu board-sim

# S2 of the framebuffer (takibi #1628): the generated Verilog in Icarus with
# the SoC clock at 50 MHz and the pixel clock at 125 MHz (ip/fb/sim); two
# decoded frames against Fb_model, and the flipped nibble order must fail.
fb-sim:
	dune build ./ip/fb/sim/fb_sim.exe
	@mkdir -p build/fb_sim
	_build/default/ip/fb/sim/fb_sim.exe verilog > build/fb_sim/fb_top.v
	iverilog -g2012 -DTRACE='"build/fb_sim/trace.txt"' -o build/fb_sim/tb.vvp ip/fb/sim/tb_fb.v build/fb_sim/fb_top.v
	vvp -n build/fb_sim/tb.vvp > build/fb_sim/vvp.log
	_build/default/ip/fb/sim/fb_sim.exe check build/fb_sim/trace.txt

# Post-synthesis stage (#20); the second run is its negative test: with
# every LUT complemented the bench must fail.
NETLIST_EXE := _build/default/ip/mcu/netlist/main.exe
netlist-sim:
	dune build ./ip/mcu/netlist/main.exe ./sw/echo_rv32e.bin ./sw/irq_rv32i.bin
	$(NETLIST_EXE) _build/default/sw/echo_rv32e.bin build/netlist_sim
	@if $(NETLIST_EXE) --invert-luts _build/default/sw/echo_rv32e.bin build/netlist_sim >/dev/null 2>&1; \
	  then echo "FAIL: netlist-sim accepted a netlist with inverted LUTs" >&2; exit 1; \
	  else echo "OK: netlist-sim rejects a netlist with inverted LUTs"; fi
	$(MAKE) --no-print-directory -C designs/mcu netlist-sim
	$(NETLIST_EXE) --ecp5 _build/default/sw/irq_rv32i.bin build/netlist_sim_ecp5
	@if $(NETLIST_EXE) --ecp5 --invert-luts _build/default/sw/irq_rv32i.bin build/netlist_sim_ecp5 >/dev/null 2>&1; \
	  then echo "FAIL: ECP5 netlist-sim accepted a netlist with inverted LUTs" >&2; exit 1; \
	  else echo "OK: ECP5 netlist-sim rejects a netlist with inverted LUTs"; fi

# The i9 board-level netlist runs the full start-up hold (about a minute).
netlist-sim-i9:
	$(MAKE) --no-print-directory -C designs/mcu_i9 netlist-sim

# riscv-arch-test (RV32I, reference signatures) on the core; fetches the
# tests on first use. Issue #17.
arch-test:
	$(MAKE) --no-print-directory -C bench/arch_test run

# Linux on the golden SoC model (#25): kernel, REPL, boot ROM, device tree.
linux-model:
	$(MAKE) --no-print-directory -C sw/linux model

riscv-tests:
	$(MAKE) --no-print-directory -C bench/riscv_tests run

# CoreMark on the simulated i9 MCU: CRCs checked, not a score (#75).
coremark-sim:
	$(MAKE) --no-print-directory -C bench/coremark sim

# The i9 board simulation takes about 2 minutes (Icarus, UART output).
board-sim-i9:
	$(MAKE) --no-print-directory -C designs/mcu_i9 board-sim

names:
	@for p in $(BOARD_PROJECTS); do $(MAKE) --no-print-directory -C $$p names || exit 1; done
	@$(MAKE) --no-print-directory -C designs/soc_i9 names
	@$(MAKE) --no-print-directory -C designs/dvi_i9 MODE=1080p30 names

ci: langcheck selftest test formal formal-rv32-smoke arch-test riscv-tests coremark-sim linux-model board-sim fb-sim netlist-sim netlist-sim-i9 board-sim-i9 verilate synth names cdc-check cdc-timing cdc-sim dvi-x2-sim icebram-check ecpbram-check

dvi-i9-prog:
	$(MAKE) --no-print-directory -C designs/dvi_i9 prog

soc-i9:
	$(MAKE) -C designs/soc_i9

soc-i9-images:
	$(MAKE) --no-print-directory -C sw/linux images

SOC_LINUX := build/linux
soc-i9-sim: soc-i9-images
	dune build ./designs/soc_i9/sim/main.exe ./sw/linux/boot/boot.bin
	./_build/default/designs/soc_i9/sim/main.exe --verilator \
	  _build/default/sw/linux/boot/boot.bin $(SOC_LINUX)/boot/soc.dtb \
	  $(SOC_LINUX)/kernel/arch/riscv/boot/Image \
	  --input 'help\recho hello from U-mode\r' --until 'hello from U-mode' \
	  | tee build/soc_i9_sim.log

soc-i9-flash: soc-i9
	$(MAKE) -C designs/soc_i9 flash

soc-i9-prog: soc-i9
	$(MAKE) -C designs/soc_i9 prog

# Formal proofs with SymbiYosys on the generated Verilog (formal/, S0f).
formal:
	$(MAKE) --no-print-directory -C formal

# riscv-formal on the RV32I core and on the pipeline, each with its
# planted-bug controls (takibi #1690, #1915, #1916 liveness/hang, #1917
# machine CSRs, #1983 interrupts; formal/rv32, formal/rv32p, formal/rv32z).
# Slow (minutes on many cores), so not in ci. Under takibi
# (TAKIBI_VCPU_LEASE_RUN names its scripts/vcpu_lease_run.sh, as
# hardware_publish.sh sets it) the matrix holds FORMAL_VCPUS of the host-wide
# vCPU lease and runs exactly that many solvers (JOBS is fixed to it), so it
# no longer takes every core from a leased smoke or QEMU lane (takibi #1985).
# Without the variable JOBS is the caller's (run.sh defaults it to nproc).
FORMAL_VCPUS ?= $(LEASE_VCPUS)
FORMAL_LEASE = $(if $(TAKIBI_VCPU_LEASE_RUN),$(TAKIBI_VCPU_LEASE_RUN) $(FORMAL_VCPUS) env JOBS=$(FORMAL_VCPUS))
formal-rv32:
	$(FORMAL_LEASE) $(MAKE) --no-print-directory -C formal rv32 rv32-negative rv32p rv32p-negative rv32-hang-negative rv32p-hang-negative rv32z rv32z-csr-negative rv32p-csr-negative rv32z-intr-negative rv32p-intr-negative rv32p-cut-negative

# The riscv-formal smoke subset in make ci (takibi #1947): of both cores'
# instruction checks one or two per kind (#79; formal/Makefile lists them,
# and its smoke-matrix, run first and without a solver, requires that
# formal-rv32 runs every check left out) plus pc_bwd, causal, unique, liveness, hang (#1916),
# the pipeline's machine CSR checks (#1917; rv32z's run in formal-rv32) and the two planted-bug
# controls, concurrently (one pool of 10 solver slots + 2 controls; 156 s
# on the 24-CPU host at load 12, #79). The full formal-rv32 matrix gates takibi's
# hardware_publish.sh (takibi #1919). The Verilog is generated first,
# serially: two dune builds in one tree abort on its lock.
RV32_FORMAL_VERILOG := build/rv32_rvfi.v build/rv32_rvfi_planted.v build/rv32p_rvfi.v build/rv32p_rvfi_planted.v
#
# The 5-minute budget is enforced (takibi #1984): scripts/time_budget.sh
# kills the solver run at SMOKE_BUDGET_SECS and fails make ci by name, and
# prints the elapsed time when it passes. The solvers are 12 at most
# (formal/Makefile's SMOKE_JOBS pool of 10 + the two controls); under takibi,
# TAKIBI_VCPU_LEASE_RUN names its scripts/vcpu_lease_run.sh and the run holds
# SMOKE_VCPUS of the host-wide vCPU budget, so QEMU lanes cannot take those
# cores. The clock starts once the lease is granted. On a host with fewer
# than 24 CPUs the lease degrades to LEASE_VCPUS and the pool to the slots
# left beside the two controls (takibi #1991); the run is then slower and may
# miss the budget, by name. Raising the budget is the maintainer's decision,
# not a fix for a red smoke.
SMOKE_BUDGET_SECS ?= 300
SMOKE_VCPUS ?= $(LEASE_VCPUS)
SMOKE_LEASE = $(if $(TAKIBI_VCPU_LEASE_RUN),$(TAKIBI_VCPU_LEASE_RUN) $(SMOKE_VCPUS))
SMOKE_POOL = $(if $(TAKIBI_VCPU_LEASE_RUN),SMOKE_JOBS=$(shell j=$$(( $(SMOKE_VCPUS) - 2 )); [ $$j -lt 1 ] && j=1; [ $$j -gt 10 ] && j=10; echo $$j))
formal-rv32-smoke:
	$(MAKE) --no-print-directory -C formal $(RV32_FORMAL_VERILOG)
	$(MAKE) --no-print-directory -C formal smoke-matrix
	$(SMOKE_LEASE) scripts/time_budget.sh $(SMOKE_BUDGET_SECS) formal-rv32-smoke $(MAKE) --no-print-directory -C formal -j3 $(SMOKE_POOL) rv32-rv32p-smoke rv32-negative rv32p-negative

# JTAG from the fabric (#10): load designs/jtag_i9, then drscan ER1.
jtag-test:
	$(MAKE) -C designs/jtag_i9 prog jtag-test

mcu:
	$(MAKE) -C designs/mcu

mcu-prog:
	$(MAKE) -C designs/mcu prog

i9:
	$(MAKE) -C designs/mcu_i9

i9-prog:
	$(MAKE) -C designs/mcu_i9 prog

i9-term:
	picocom -b 115200 $(I9_TTY)

ecpbram-check:
	$(MAKE) -C designs/mcu_i9 ecpbram-check

icebram-check:
	$(MAKE) -C designs/mcu icebram-check

mcu-term:
	picocom -b 115200 $(TTY)

clean:
	dune clean
	@for p in $(BOARD_PROJECTS); do $(MAKE) --no-print-directory -C $$p clean; done

.PHONY: cdc-timing cdc-sim dvi-x2-sim fb-sim dvi-i9-prog formal formal-rv32 formal-rv32-smoke jtag-test soc-i9 soc-i9-images soc-i9-sim soc-i9-flash soc-i9-prog versions arch-test riscv-tests coremark-sim linux-model board-sim board-sim-i9 netlist-sim netlist-sim-i9 mcu mcu-prog mcu-term i9 i9-prog i9-term ecpbram-check icebram-check all setup langcheck selftest test verilate synth fmax-seeds names ci clean
