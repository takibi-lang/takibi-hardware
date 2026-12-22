# Defect ledger

This file is the experiment's data. Every defect found in this repository is
recorded here, whichever stage found it -- including S0/S1 failures that
were fixed before anything was committed -- so that at the end we
can answer: how many defects did the cheap HardCaml stages catch, and what
kinds of defect only the expensive stages could find?

Testbench, toolchain and golden-model defects are recorded too, in their own
category, because they cost iterations just the same.

## Stages

| Stage | Tool | Typical cost |
|-------|------|--------------|
| S0 | OCaml type check and HardCaml elaboration (width mismatch, combinational loop, undriven wire) | seconds |
| S0f | Formal proofs with SymbiYosys on the generated Verilog (`make formal`): bounded model checking and k-induction of properties written next to it | seconds |
| S1 | Cyclesim expect tests, OCaml golden model (`make test`) | seconds |
| S2 | Same benches on Verilator (`make verilate`) | tens of seconds |
| S2b | The generated board Verilog with firmware, four-state, pin-level UART, Icarus (`make board-sim`) | seconds to minutes |
| S2n | Post-synthesis: the Yosys iCE40 / ECP5 netlist read back into HardCaml, S1 MCU bench in lockstep and the board tops at pin level (`make netlist-sim`, `make netlist-sim-i9`) | tens of seconds |
| S3 | Yosys + nextpnr: resources, timing, naming (`make synth names`) | seconds |
| S4 | iCEstick (frozen) or Colorlight i9 hardware (`make mcu-prog`, `make i9-prog`) | minutes, manual |

## Analysis (audit of B-0001..B-0016, 2026-10-28)

This section is a historical snapshot of the first 16 entries, not a
claim about the current design. See Summary for the full ledger counts.

Root-cause categories, independent of the stage that found them:

| Category | Defects | Notes |
|----------|---------|-------|
| Implicit assumption about silicon or tools, not written in the source | B-0004, B-0012, B-0014 | collision semantics of BRAM, Yosys cost of init style, power-up state and BRAM readiness |
| Environment drift (different tool releases) | B-0013, B-0015 | gcc and Yosys/nextpnr differ between devcontainer and CI |
| Testbench timing or protocol | B-0001, B-0005, B-0006, B-0010, B-0016 | the benches are as error-prone as the RTL |
| Our own checks and scripts | B-0003, B-0007, B-0008, B-0011 | each check now has a negative test |
| Golden model / assembler | B-0002 | |
| Area | B-0009 | caught by the LC budget |
| RTL function | none so far | the core, MCU and UART passed lockstep on their first run |

Findings for the project's question:
- Every RTL-level functional property was settled by the cheap stages;
  no functional RTL defect has reached S2 or S4.
- The only defect seen first on hardware (B-0014) is about start-up: the
  core read block RAM 1.25 us after configuration (confirmed by
  ablation). No simulation stage can see it: Cyclesim, Verilator and the
  four-state board simulation all model a chip that is ready at time 0.
  It is the first data point of an S4-only class, and it is not an RTL
  logic error but an assumption about the silicon. The four-state board
  simulation (`make board-sim`) still closes the neighbouring gap
  (uninitialised memories, registers without reset), which two-state
  Cyclesim hides by starting everything at 0.
- Results that depend on the toolchain (instruction counts, LC counts)
  must not be compared across environments; record versions.

Prevention now in place: `make board-sim` in every `make`; explicit
initial contents for memories whose contents matter; reset hold after
configuration; flashing gated on all S3 checks; tool versions recorded;
one change per board experiment, or an ablation switch (AGENTS.md).

### Would formal tools have prevented the S4 defects? (2026-11-06)

The four defects found at S4 (B-0014, B-0015, B-0044, B-0046) were
checked against the formal tools of the oss-cad-suite (SymbiYosys, eqy,
mcy). None of them would have been prevented: each is a wrong assumption
about something outside the RTL, and a proof only checks the RTL against
the properties and models we write, so a wrong model is proved as well.

| Defect | Wrong assumption | Formal tools |
|--------|------------------|--------------|
| B-0014 | silicon: block RAM readable right after configuration | no: start-up is in no model |
| B-0015 | process: Makefile dependencies, tool versions | no: not a design property |
| B-0044 | hard primitive: undocumented JTAGG timing | no: a model with the wrong timing passes |
| B-0046 | board: CAS latency counted from the wrong edge | no: the read latency is a parameter, and its value was the error |

Where formal tools do pay: properties over many interleavings of the
RTL itself. B-0048 (an SC deciding during the other core's AMO) was
found by sby (S0f), and pipeline-control defects such as B-0047 are of
the same kind. B-0049 (combinational loop) is a structural check that
Yosys can make at synthesis.

For the project's question: the S4-only class comes from assumptions
outside the RTL. The cheaper defence there is not a proof but writing the
assumption down next to the code (the SDRAM timing derivation in
soc_i9.ml after B-0046) and small board experiments with an ablation
switch (memtest, EXPERIMENT=...).

## Fields

- **Found at**: the stage where the defect was first observed. OCaml
  syntax errors and API misuse are not defects; elaboration errors that
  describe wrong hardware (a width mismatch, a combinational loop) are S0.
- **Catchable at**: the cheapest stage that can reproduce it, after the
  regression test was added. If this is S4, explain why no cheaper stage can.
- **Class**: one of `logic` (wrong function), `timing` (handshake or
  off-by-one cycle), `reset/init`, `x-propagation`, `clocking`, `io/pinout`,
  `resource` (does not fit), `fmax`, `inference` (BRAM/DSP not inferred as
  intended), `naming`, `testbench`, `model`, `toolchain`.
- **Regression**: the test that now catches it.

## Summary

Audited against all 51 entries (B-0001..B-0051) on 2026-11-17.
Counts use the first observed stage (Found at), not Catchable at.
B-0016 uses S2b, the current name for board-sim.

| Found at | Count |
|----------|-------|
| S0 | 3 |
| S0f | 1 |
| S1 | 28 |
| S2 | 0 |
| S2b | 2 |
| S2n | 3 |
| S3 | 10 |
| S4 | 4 |
| **Total** | **51** |

By recorded class (parenthetical detail omitted; historical labels retained):

| Class | Count |
|-------|-------|
| RTL structure | 1 |
| fmax | 2 |
| implicit assumption about silicon or tools | 1 |
| inference | 1 |
| io/pinout | 2 |
| logic | 6 |
| model | 2 |
| naming | 2 |
| our own checks | 2 |
| process / environment | 1 |
| reset/init | 2 |
| resource | 1 |
| specification / off-by-one | 1 |
| testbench | 20 |
| testbench timing or protocol | 2 |
| timing | 1 |
| toolchain | 4 |
| **Total** | **51** |

S0, S0f and S1 first exposed 32 of 51 recorded defects. These counts
include testbench, model, checking-tool and process defects; they are not
a measurement of RTL defect coverage or a comparison with Verilog.
Functional logic defects are recorded, including B-0039, B-0041, B-0047
and B-0048. Four defects were first observed at S4; B-0015 is catchable
at S3 and B-0044 at S1 once the primitive timing is modeled correctly.

## Entries

### B-0078: a late loader exit shortened the host's time of a board run

- Date: 2026-12-22
- Project: scripts/uart_capture.sh, designs/mcu_i9 coremark-check (takibi
  #2001; the script is #75's)
- Found at: S4 (second of three board runs); Found-by: hardware; Catchable
  at: S3 (scripts/selftest.sh)
- Class: our own checks (script)
- Symptom: a correct CoreMark run was refused: "the board counted 12.648 s,
  the host 12.32 s" (2% allowed). The same bitstream gave 12.63 s next.
- Cause: the script looked for the first line only after openFPGALoader had
  exited, but the program starts when the FPGA is configured, before that.
  A loader that exits late moves the host's start time. The loader's exit
  was not timed in the failing run, so that it was late there is inferred;
  the self-test reproduces the mechanism.
- Fix: the script polls while the loader runs; a failed loader still fails.
- Regression: scripts/selftest.sh runs it on a pty with a loader that exits
  after the first line (the old script measured 0.81 s for 1.5 s).

### B-0077: every seed of the pipelined MCU was limited by one commit-to-fetch path

- Date: 2026-12-22
- Project: ip/rv32 (Pipeline), designs/mcu_i9 (takibi #2001; the path
  family of B-0051)
- Found at: S3 (nextpnr, 10 seeds); Found-by: design; Catchable at: S3
  (seeds of one netlist; no cheaper stage has routing delays, though the
  logic depth is visible after synthesis)
- Class: fmax
- Symptom: the MCU without an MMU ran at 40 MHz while soc_i9 meets 50. Its
  Fmax over 10 seeds: median 42.48 MHz (40.96-44.14). soc_i9 is no
  counter-example: it uses the multi-cycle core, which has no forwarding.
- Cause: in all 10 seeds the critical path ends at the fetch queue
  (q0_pc) and has 16-19 ns of routing in 22.7-24.4 ns. In RTL terms: C's
  instruction is decoded, reads a CSR and decides whether it traps or
  takes an interrupt (9 seeds start at c_insn, one at mtime, whose
  comparison with mtimecmp raises the timer interrupt); that decides whether and what C writes back; the value is forwarded into the
  ALU, the branch comparison resolves, and the redirect gates the ID/EX
  advance and the fetch queue's clock enables. Four stages' decisions in
  one cycle, most of them for cases that cannot matter: a trapping C
  flushes EX anyway, and a redirect empties the queue anyway.
- Fix: the same four stages, in two steps (seeds 1-10 each, CoreMark CPI
  1.559 and Dhrystone CPI 1.67 throughout):

  | Step | Fmax median (min-max), MHz | TRELLIS_COMB |
  |------|---------------------------|-------------:|
  | before | 42.48 (40.96-44.14) | 5276 |
  | nextpnr --placer-heap-timingweight 30 only | 43.06 (41.44-45.32) | 5276 |
  | 1: forward only c_result; EX leaves on "C is not waiting for memory"; a redirect clears EX instead of gating the enables | 47.36 (44.43-50.31) | 4936 |
  | 2: decoded bits and forwarding matches in registers; CSR legality decided in ID | 58.42 (54.46-61.38) | 4472 |
  | 2, built for 50 MHz | 56.83 (51.36-60.28) | 4525 |
  | 2 for 50 MHz, with --placer-heap-timingweight 30 (kept) | 59.40 (52.14-60.57) | 4525 |

  The one cost is a bubble when an instruction uses the result of the CSR
  read or SC right before it. Not tried, because not needed: registering
  the redirect (one more cycle per taken branch) and a third multiplier
  cycle. The next limits, near 60 MHz, are block RAM output -> load
  alignment -> ex_a/ex_b and the forwarded branch comparison -> next pc.
- Regression: `make synth` fails below 50 MHz; the random lockstep suites,
  riscv-tests and riscv-formal (formal/rv32p) cover the new forwarding.
  Planted: no bubble after a late result, a redirect that leaves EX
  valid, and an AMO that C does not wait for each fail the random
  lockstep; a CSR access that is wrongly legal does not, only
  riscv-formal's csr_ill sees it.

### B-0076: the CoreMark build wrote its image under a path resolved after cd

- Date: 2026-12-22
- Project: bench/coremark/build.sh (#75)
- Found at: S1 (first simulation, no image to load); Found-by: test;
  Catchable at: S1
- Class: our own checks (script)
- Symptom: build.sh succeeded, but the image was not where the caller
  asked: it was in bench/coremark/bench/coremark/build/.
- Cause: the relative output path was made absolute after `cd` into the
  script's directory.
- Fix: resolve it before the `cd`.
- Regression: `make coremark-sim` and `make -C designs/mcu_i9 coremark`
  both pass relative paths from different directories.

### B-0075: the CoreMark board check missed the first UART line

- Date: 2026-12-22
- Project: designs/mcu_i9 coremark-check, bench/coremark/run.ml (#75)
- Found at: S4 (first board run); Found-by: hardware; Catchable at: S1
- Class: testbench
- Symptom: the board's run was complete, but the check failed with "a port
  layer line is missing", and the start time was never seen.
- Cause: the capture starts with one NUL byte, most likely the UART line
  being low while the FPGA is reconfigured with the port already open. The
  patterns were anchored at the start of the line and the parser compared
  whole lines, so both missed the first one. Cyclesim's UART monitor starts
  after reset and never sees such a byte.
- Fix: the patterns are not anchored, and the parser drops leading NULs
  (only those: a NUL later in the report still fails).
- Regression: run.exe sim puts a NUL in front of the simulated report
  before checking it (`make coremark-sim`, in make ci).

### B-0074: mcycle/minstret ignored writes without S-mode

- Date: 2026-12-21
- Project: ip/rv32 Core (Zicsr without S) and Pipeline (takibi #1982)
- Found at: S0f (riscv-formal csrw_mcycle/csrw_minstret, takibi #1917);
  Found-by: test; Catchable at: S0f (riscv-formal csrw)
- Class: specification deviation
- Symptom: csrw mcycle (or minstret, or the high halves) left the counter
  unchanged on the multi-cycle core with Zicsr but no S and on the
  pipeline; riscv-formal's csrw_mcycle and csrw_minstret failed.
- Cause: a deliberate choice (Rv32_model.Machine reads the counters from
  the core; writes were wired only with S), but the privileged
  specification makes both counters MRW.
- Fix: both cores write the counters in every Zicsr configuration; the
  written value is what the next instruction reads and counting goes on
  from it (the writing instruction does not count in minstret). The SoC
  core (S) is unchanged: its generated Verilog is byte-identical.
- Regression: csrw_mcycle and csrw_minstret in formal/rv32z and
  formal/rv32p (the rv32p ones in make ci's formal-rv32-smoke); the
  expect tests "counter writes" in ip/rv32/test (test_zicsr, test_pipeline).

### B-0073: a fixed 12-vCPU lease could never be granted below 24 CPUs; the sims took every core

- Date: 2026-12-22
- Project: Makefile (takibi #1991, after #1984, #1985); make ci, fmax-seeds
- Found at: S0f (audits of takibi #1984 and #1985); Found-by: review;
  Catchable at: S3 (scripts/selftest.sh)
- Class: our own checks (process)
- Symptom: SMOKE_VCPUS and FORMAL_VCPUS were 12, but takibi's worker cap
  is half the vCPU budget, so on a host with fewer than 24 CPUs the lease
  refused the smoke and the matrix ("can never fit the budget"). cdc-sim
  and dvi-x2-sim ran nproc seeds at a time and fmax-seeds 5 place-and-route
  jobs, all outside the lease, beside a leased smoke.
- Cause: the lease size was a constant taken from the 24-CPU host, and
  only the two formal steps were put under the lease.
- Fix: LEASE_VCPUS = min(12, HOST_CPUS/2) is the default of every lease;
  under TAKIBI_VCPU_LEASE_RUN cdc-sim and dvi-x2-sim hold LEASE_VCPUS and
  run that many seeds at a time, fmax-seeds holds min(FMAX_JOBS,
  LEASE_VCPUS) and runs that many jobs; the smoke's solver pool is the
  lease less its two controls. Without the variable nothing changes.
- Regression: scripts/selftest.sh checks the lease and job count of
  cdc-sim, dvi-x2-sim, fmax-seeds, formal-rv32-smoke and formal-rv32 at
  HOST_CPUS=64, 8 and 1, and the plain command lines without the lease.

### B-0072: make ci's riscv-formal smoke had a budget nobody enforced

- Date: 2026-12-21
- Project: formal (takibi #1984, #1947); make ci formal-rv32-smoke
- Found at: S0f (timing make ci for takibi #1917); Found-by: test;
  Catchable at: S0f (make ci)
- Class: our own checks (process)
- Symptom: the 5-minute smoke took 160 s at host load 16 and 273-353 s
  at load about 40 on 24 CPUs; make ci stayed green either way, so the
  budget held only by luck.
- Cause: the budget was a comment. The two cores also ran in separate
  solver pools (6 and 5 slots): the multi-cycle core finished first and
  its slots stayed idle while five pipeline checks ran on.
- Fix: scripts/time_budget.sh kills the run at SMOKE_BUDGET_SECS (300)
  and fails make ci by name, printing the elapsed time otherwise; one
  pool of SMOKE_JOBS (10) slots for both cores (formal/rv32/pool.sh);
  optional takibi vCPU lease (TAKIBI_VCPU_LEASE_RUN, 12 slots). The lease
  covers only QEMU guests: other unleased CPU work on the host can still
  push the smoke over the bound, which is now a named red make ci.
- Regression: scripts/selftest.sh (time_budget.sh overrun, report,
  status); make formal-rv32-smoke SMOKE_BUDGET_SECS=30 fails with
  "over budget".

### B-0071: Verilator 5.055 (OSS CAD Suite 2026-12-19) aborts every hardcaml_verilator simulation

- Date: 2026-12-20
- Project: toolchain (takibi #1692, the OSS CAD Suite refresh); make verilate
- Found at: S0 (make ci with the candidate pin); Found-by: test;
  Catchable at: S0 (make ci)
- Class: toolchain
- Symptom: make verilate fails on the first Verilator design
  (designs/hello): "%Error: verilated.cpp:3607: VerilatedContext already
  has a model registered under hierarchical path 'TOP'". The same tree
  passes with OSS CAD Suite 2026-10-28 (Verilator 5.053 devel); the
  result follows the toolchain, not our sources.
- Cause: Verilator 5.055 refuses a second model under one hierarchical
  name in a context; hardcaml_verilator v0.17 (opam pin) creates its
  models under the default name 'TOP'. Not analysed further.
- Fix: none yet. The pin stays at 2026-10-28 until a suite whose
  Verilator works with hardcaml_verilator is chosen, or the binding is
  changed (takibi #1692, maintainer decision).
- Regression: make ci (make verilate) with the candidate pin.

### B-0070: riscv-formal runner read a failed proof as a pass

- Date: 2026-12-20
- Project: formal/rv32/run.sh (takibi #1690, riscv-formal stage 1)
- Found at: S0f (the planted-bug control, make -C formal rv32-negative,
  on its first run); Found-by: test; Catchable at: S0f (negative control)
- Class: checking tool
- Symptom: with SUB planted to compute ADD, the runner printed
  "PASS insn_sub_ch0" although sby's log said "Assert failed" and
  "DONE (FAIL, rc=0)".
- Cause: genchecks.py writes "expect pass,fail" into every .sby file, so
  sby exits 0 on a failed proof; the first runner took the exit status as
  the verdict.
- Fix: run.sh takes the verdict from the log's "DONE (PASS" line only.
- Regression: make -C formal rv32-negative requires insn_sub to fail on
  the planted bug and finds "Assert failed" in its log; with the old
  runner it fails ("the planted SUB bug passed insn_sub").

### B-0069: a build's seed search ran nextpnr with no time bound

- Date: 2026-12-17
- Project: scripts/pnr_seeds.sh, every board build (takibi-hardware #63)
- Found at: S0 (the #59/#60 audit: B-0068 bounded fmax_seed.sh only);
  Found-by: review; Catchable at: S0 (script self-test)
- Class: checking tool
- Symptom: a placement that never converges would hang the build that
  ships a bitstream exactly as B-0068 hung fmax-seeds, with no result.
- Cause: B-0068 put the bound into fmax_seed.sh alone; pnr_seeds.sh, the
  other caller of nextpnr, kept its own unbounded invocation.
- Fix: the bound is one sourced helper, scripts/pnr_bounded.sh, used by
  both scripts. pnr_seeds.sh bounds each run by PNR_TIMEOUT (default
  3600 s, exported by the top Makefile); a run that hits it counts as a
  timing miss, the next seed is tried, its partial log is kept as
  nextpnr.timeout.log, and under PNR_SEED it fails.
- Regression: scripts/selftest.sh runs pnr_seeds.sh with a fake nextpnr
  that sleeps on chosen seeds; with the old unbounded script the
  self-test fails ("pnr_seeds kept a run that did not converge").

### B-0068: an fmax seed that never converges hung make fmax-seeds

- Date: 2026-12-17
- Project: Makefile fmax-seeds, every design's fmax-seed (takibi-hardware #59)
- Found at: S3 (the #58 HARTS=2 measurement: seed 5's route ran about 3 h
  of CPU and was killed by hand); Found-by: review; Catchable at: S0
  (script self-test)
- Class: checking tool
- Symptom: one non-converging nextpnr route blocked the whole fmax-seeds
  run with no bound and no result; the only way out was a manual kill,
  which also failed the run.
- Cause: fmax-seed ran nextpnr with no time bound, and nothing treated
  "did not converge" as an outcome rather than an error.
- Fix: scripts/fmax_seed.sh bounds each run by FMAX_SEED_TIMEOUT
  (default 3600 s), records seed<n>/result as "routed" or
  "timeout <s>", keeps a timed-out log as nextpnr.timeout.log (so its
  placement estimates are never read as an fmax) and exits 0;
  fmax-seeds lists the seeds that did not converge.
- Regression: scripts/selftest.sh runs fmax_seed.sh on a fake nextpnr
  that sleeps (timeout recorded, no nextpnr.log, exit 0), finishes
  (routed) and errors (refused); with the timeout case disabled the
  self-test fails.

### B-0067: soc_i9 had no resource budget for HARTS=2 FB=1

- Date: 2026-12-17
- Project: designs/soc_i9 Makefile (takibi-hardware #60)
- Found at: S3 (the #58 measurement: 16881 TRELLIS_COMB against MAX_LC
  16000); Found-by: review; Catchable at: S0 (Makefile self-test)
- Class: checking tool
- Symptom: `HARTS=2 FB=1 make -C designs/soc_i9` would fail
  check_resources although the design fits (38% of the LUTs).
- Cause: MAX_LC chose 16000 for any HARTS=2 build, a budget set before
  the framebuffer existed; the FB=1 case was added for one core only.
- Fix: MAX_LC 19000 for HARTS=2 FB=1 (16881 measured, the same ~12%
  headroom as the other cases); EXPECT_BRAM stays 94 (measured, the
  second hart shares the cache). `make -C designs/soc_i9 limits` prints
  a configuration's budget.
- Regression: scripts/selftest.sh checks each soc_i9 configuration's
  #58 measurement against its `limits` with check_resources, and that
  the HARTS=2 FB=1 measurement is refused under the HARTS=2 budget;
  with the old MAX_LC the self-test fails.

### B-0066: cdc-timing's first draft did not know a clock straight from a pin

- Date: 2026-12-17
- Project: ip/cdc (Pnr_timing, takibi-hardware #46 slice 2)
- Found at: S1 (the new real-nextpnr control in ip/cdc/test/test_pnr_timing.ml,
  before anything was committed); Found-by: the control; Catchable at: S1
- Class: our own checks
- Symptom: the control's routed two-clock design failed with "nextpnr
  clock clk_b$TRELLIS_IO_IN is not a net of the netlist", and clock a
  had no period at all.
- Cause: (1) nextpnr renames a clock net driven by an input buffer to
  `<port>$TRELLIS_IO_IN`; the draft only stripped the `$glbnet$` prefix
  of a promoted global. (2) nextpnr lists a clock in the report's fmax
  section only when it has a path of its own; the control's clock a had
  a single flop that only launched the crossing.
- Fix: the check maps `<port>$TRELLIS_IO_IN` to the port's net; the
  control's source flag is a toggle so that clock a has its own path. A
  real design clock without a period still fails, by design: its
  crossings cannot be bounded.
- Regression: the control itself ("the real nextpnr report of a
  synchronised crossing passes").

### B-0065: the framebuffer's pixel -> bit clock path was never timed

- Date: 2026-12-17
- Project: designs/soc_i9 FB=1, ip/cdc (takibi-hardware #46 slice 2)
- Found at: S3 (reading nextpnr's report of soc_i9 FB=1 for slice 2);
  Found-by: worker; Catchable at: S3
- Class: clocking (our own checks)
- Symptom: the structural check listed the 30 pixel-clock -> bit-clock
  inputs (CLKOS and CLKOP of one EHXPLLL, ratio 5, same phase) as
  "related-clock paths (one PLL; timed by place and route)", but
  nextpnr-ecp5 0.11 reported the path only as an unconstrained
  "cross-domain path" (1.77 ns, no check against the 8 ns bit period).
  The two system <-> pixel crossings were unconstrained too. The path met
  8 ns by luck of placement; nothing would have failed if it had not.
- Cause: nextpnr does not relate two outputs of one PLL, and its SDC
  reader takes only create_clock and an ignored set_false_path. The
  slice 1 comment assumed place and route timed related clocks.
- Fix: `make cdc-timing` (ip/cdc/src/pnr_timing.ml, in `make ci`):
  pnr_seeds.sh keeps nextpnr's `--report`, and every pair of clocks the
  structural check finds must be a cross-domain path in that report
  within the shorter clock period; a cross-domain path the structural
  check does not know, a crossing missing from the report and a clock
  without a period fail.
- Regression: ip/cdc/test/test_pnr_timing.ml: a real nextpnr report
  passes; planted reports (too slow, related too slow, an unknown pair,
  a missing pair, a clock without a period) are refused.

### B-0064: the framebuffer's test video mode dropped every pixel-memory write

- Date: 2026-12-16
- Project: ip/fb test builds (`Framebuffer.create ~test_mode:true`; takibi-hardware #46 slice 3)
- Found at: S3 (cdc-sim's structural run of the d70747b prototype: Yosys
  logged "removing const-x lane" for every pixel RAM and the palette
  RAM's read address became a constant); Found-by: worker while
  prototyping the distributed-RAM palette; Catchable at: S1
- Class: logic
- Symptom: in a test build the pixel memory was never written, so cdc-sim
  and the structural controls ran without the pixel memory and its
  read path (the colour index was constant). Real builds were not
  affected: stage1's word count is not a power of two.
- Cause: `cpu_in_range = cpu_word <:. words` with `cpu_word` [word_bits]
  wide; in the test mode `words` = 2^word_bits = 128 truncates to 0 in
  7 bits, so the comparison was always false. Approved code (1077884)
  did not see it: no test read pixel memory back in the test mode.
- Fix: every word is in range when `words` is a power of two (the
  comparison is kept for stage1, whose generated Verilog is unchanged).
- Regression: cdc-tally requires the structural baseline to list
  dual-clock RAM cells of both fb_mem and palette_ram read in the pixel
  domain (64 and 6 now); before the fix the baseline listed none.

### B-0063: a shadow write in the framebuffer copy cycle could tear one palette entry

- Date: 2026-12-13
- Project: ip/fb (takibi-lang/takibi #1628, takibi-hardware #46)
- Found at: review (the coordinator, on the B-0062 fix's comment that
  accepted a one-frame torn capture); Catchable at: S3 (an asynchronous
  bench with random synchroniser resolution, #46 slice 3 control j)
- Class: clocking
- Symptom: none observed (Cyclesim has one clock). On hardware a write
  landing in the pixel side's copy cycle can capture a palette entry or
  CTRL with some bits old and some new for one frame, which breaks the
  contract that a frame never mixes two palettes.
- Cause: the pixel side copied the live shadow registers, which the
  system clock may change at any time; the B-0062 handshake only made the
  write that raised the request old enough.
- Fix: the pixel side requests the copy at the start of vertical blank
  ([copy_req], two flops into the system clock). The system clock takes a
  snapshot of the shadow registers (including that cycle's write) and
  toggles [copy_ack]; the pixel side copies the snapshot once [copy_ack]
  arrives through two flops. The snapshot changes only at the next
  frame's request, so the copied registers are always settled. This also
  replaces B-0062's req/dirty logic: one copy per frame, whatever the
  number of writes.
- Regression: test_fb.ml scanout (palette[3] and palette[4] in one frame,
  0 errors in every frame) and fb-sim still pass; the tear itself needs
  two clocks and is slice 3's control j, which must fail with the old RTL.

### B-0062: an even number of shadow writes in one frame cancelled the copy

- Date: 2026-12-12
- Project: ip/fb (takibi-lang/takibi #1628, takibi-hardware #46)
- Found at: review (the independent review of the #46 slice 1 commit,
  reading framebuffer.ml's req/ack handshake); Catchable at: S1
- Class: logic
- Symptom: none observed: every test wrote CTRL and PALETTE in odd
  numbers per frame (16 palette entries plus CTRL at start-up, one entry
  mid-frame). With two writes in one frame, frame 2 of the scanout test
  shows the old palette (38169 pixel errors).
- Cause: each shadow write flipped [req]; the pixel side copies when its
  synchronised [req] differs from [ack]. Two writes between two vertical
  blanks return [req] to its old value, so nothing is copied until a later
  odd write. The comment also claimed the shadow registers were stable
  for two pixel clocks at the copy, which holds only for the write that
  raised the request.
- Fix: [req] toggles once per copy: a write sets [dirty]; when no request
  is outstanding ([req] equals [ack] synchronised back into the system
  clock through two flops), a dirty shadow toggles [req]. Writes while a
  request is outstanding keep [dirty], so a second copy follows. The
  comment now states the one-frame torn capture a write in the copy cycle
  can cause and that the next blank repairs it.
- Regression: test_fb.ml "scanout matches the model" now writes
  palette[3] and palette[4] in the same frame (fails with the old RTL:
  0 0 38169 0).

### B-0061: framebuffer vblank status synchronised from a comparator, not a flop

- Date: 2026-12-12
- Project: ip/fb in designs/soc_i9 with FB=1 (takibi-lang/takibi #1628, takibi-hardware #46)
- Found at: S3 (the new structural CDC check, `make cdc-check`, on the
  first run against the FB=1 netlist); Catchable at: S3
- Class: clocking
- Symptom: cdc-check: `board.soc.framebuffer.vblank_s1 (DI): unsynchronised
  crossing into clock board._33 from clock board._40[2]
  [board.soc.framebuffer._165[5..8]] (logic before the synchroniser's
  first flop)`. No simulation showed it: every clock in Cyclesim and
  Icarus is an ideal edge, and no stage simulates a glitch.
- Cause: STATUS.in_vblank was synchronised into the system clock from
  `in_vblank = y >= height`, a comparator on the pixel-domain line
  counter. While several counter bits change, the comparator can glitch,
  and a glitch the first synchroniser flop catches is a false vblank one
  system clock long.
- Fix: the synchroniser takes `in_vblank_d`, the pixel-domain register of
  the same signal (one pixel clock later, 40 ns of 1.4 ms vblank).
- Regression: `make cdc-check` (the FB=1 netlist must pass; its planted
  control `bad_unsync` in ip/cdc/test is the same shape).

### B-0060: framebuffer read paths through the BRAM output mux miss both clocks

- Date: 2026-12-12
- Project: ip/fb in designs/soc_i9 with FB=1 (takibi-lang/takibi #1628)
- Found at: S3; Catchable at: S3 (no Cyclesim or Icarus stage models
  routing delay)
- Class: fmax
- Symptom: nextpnr (pinned toolchain): system clock 45.68 MHz (target 50),
  pixel clock 59.18 MHz (target 125). 94 DP16KD, 10827 TRELLIS_COMB.
- Cause: each byte lane of the pixel memory is 19 DP16KD; Yosys muxes
  their outputs in LUTs after the block RAM's 5.6-5.8 ns clock-to-out.
  Pixel side: RAM output -> 19-way mux -> nibble select -> register in one
  8 ns cycle (critical path 16.9 ns, 3.9 ns of it one route across the
  die). System side: RAM output -> 19-way mux -> read data -> the core's
  load alignment -> register file write (21.9 ns). The design proposal had
  flagged the pixel-side mux as the timing risk.
- Progress (2026-12-12): explicit 2048-word blocks with registered
  block outputs, a registered block mux, a registered pixel address and a
  second CPU read cycle: system 51.54 / 49.81 MHz (placement noise around
  50), pixel 67.30 then 86.14 MHz. The remaining pixel path is palette
  mux -> TMDS encoder (2.65 ns logic, 8.96 ns routing on a die whose
  block RAMs are 87% used): logic that only changes every fifth clock but
  is timed for one 8 ns cycle, which nextpnr cannot be told.
- Fix (2026-12-12, maintainer choice (a) via the takibi coordinator):
  Dvi_tx gains a [`Clock] pixel domain: raster, pixel source and TMDS
  encoders on a real 25 MHz pixel clock (CLKOS of the same PLL as the
  125 MHz bit clock, Ecp5.Pll.create_full), only the phase counter and
  shift registers on the bit clock. The framebuffer's pixel side runs one
  pixel per clock with a 4-period pipeline (Dvi_tx delays de and syncs to
  match, [pixel_latency]); [`Enable] keeps the one-clock form for Cyclesim
  and designs/dvi_i9. Result, pinned toolchain: system 50.41 MHz (50),
  pixel 82.54 MHz (25), bit 283.93 MHz (125); 94 DP16KD, 10511
  TRELLIS_COMB. The system clock's critical path is now in the core and
  cache, not the framebuffer, so no extra CPU-side register was added.
- Earlier proposed next step: run the pixel logic (raster, memory read, palette,
  TMDS encoders) on a real 25 MHz clock from the same PLL and keep only
  the shift registers at 125 MHz, instead of a 1-in-5 enable.
- Original plan: build the pixel memory as explicit 2048-word
  blocks in Hardcaml with a register after each block's pixel port and a
  pipelined mux (the five-clock pixel window has room: address, block
  out, mux, colour, sample), and a second read cycle on the CPU side
  (Soc_top already answers the boot ROM a cycle later).
- Regression: the FB=1 soc_i9 build's resources/timing check (make
  FB=1 -C designs/soc_i9 BUILD=build-fb).

### B-0059: Framebuffer's pixel callback crossed the dvi_tx module boundary

- Date: 2026-12-12
- Project: ip/fb (framebuffer, takibi-lang/takibi #1628)
- Found at: S0 (elaboration, first FB=1 soc_i9 Verilog generation);
  Catchable at: S0
- Class: RTL structure
- Symptom: `FB=1 make -C designs/soc_i9` failed generating soc_board.v:
  "Input port names are not unique (circuit_name dvi_tx) (repeated
  (clear clock))". Every S1 test had passed.
- Cause: Framebuffer instantiated Dvi_tx.hierarchical with a [pixel]
  callback that reads Framebuffer's own signals (palette, CTRL, the RAM's
  pixel port, both domains' clock and clear). In a hierarchical
  elaboration those become extra inputs of module dvi_tx, and the outer
  clock/clear names clash with dvi_tx's own ports. The S1 tests built the
  design with flatten_design:true, where no module boundary exists.
  designs/dvi_i9's callback reads only x, so it never met this.
- Fix: Framebuffer uses Dvi_tx.create (flat inside module framebuffer).
- Regression: "framebuffer elaborates hierarchically" (ip/fb/test)
  generates the Verilog with flatten_design:false; with the old code it
  raises the same error.

### B-0058: openFPGALoader v1.2.0 silently drops a flash write under BP=7

- Date: 2026-12-10
- Project: designs/soc_i9 flash images (found from the takibi repository,
  takibi-lang/takibi #1631, tracked in #1636)
- Found at: S4; Catchable at: S4 (only with --verify or a read-back)
- Class: toolchain
- Symptom: writing a kernel image to the SPI flash at 0x210000 printed
  Erasing/Writing Done, but the board kept booting the old Linux image;
  a read-back still held the old Image header, and --verify reported
  "Verification failed at 2162690".
- Cause: the i9's W25Q64 status register read 0x1c (BP=7, TB=0), which
  protects the whole chip. openFPGALoader v1.2.0 (OSS CAD Suite
  2026-10-28) took the protected range as 0x400000-0x7fffff, did not
  unprotect before writing below it, and reported success.
- Fix: none in the tool yet. Workaround in the takibi repository
  (scripts/fpga_i9.sh): run `openFPGALoader -b colorlight-i9
  --unprotect-flash` on its own before a flash write, and always write
  with --verify. designs/soc_i9's flash target already passes
  --unprotect-flash in the same call; whether that call suffices under
  BP=7 is not verified here.
- Regression: takibi's fpga-i9-kernel-smoke requires the Takibi line on
  the UART after the write; no cheaper stage can see the chip's state.

### B-0057: Dvi_bench read the DDR lanes one clock after the shift-register load

- Date: 2026-12-10
- Project: ip/dvi (DVI test pattern, takibi #1640)
- Found at: S1; Catchable at: S1
- Class: testbench timing or protocol
- Symptom: the first end-to-end run reported the clock lane not equal to
  0000011111 and nearly every symbol wrong, in both the tiny mode and
  640x480, while the encoder-versus-model and timing tests passed.
- Cause: the bench cycled the simulation before reading d0/d1 in the
  iteration after the load, so every reassembled symbol started two bits
  late. The RTL was right.
- Fix: read the outputs before the clock edge and start a symbol on the
  edge after a cycle with pixel_enable; the bench now fails if a load
  arrives at any bit count other than ten.
- Regression: "dvi_tx end to end" (tiny mode and 640x480) checks the clock
  lane and every pixel; "end to end rejects swapped colours" is its
  negative test.

### B-0056: hand-worked TMDS symbol for 0xff was wrong in the expectation

- Date: 2026-12-10
- Project: ip/dvi (takibi #1640)
- Found at: S1; Catchable at: S1
- Class: testbench
- Symptom: the "model: known symbols" expect test printed 0b1000000000
  (cnt -8) for 0xff where the test expected 0b1011111111 (cnt 6).
- Cause: the expected value was written from memory, not worked through
  the DVI 1.0 flow chart. 0xff selects XNOR mode, q_m = 0_11111111, and
  with zero disparity the low byte is inverted: 0b1000000000.
- Fix: the expectation, with the derivation in the test comment. The
  model was right; it also round-trips every byte through an independent
  receiver decoder.
- Regression: the same expect test.

### B-0055: the minimal BusyBox image omitted the multi-call entry point

- Date: 2026-12-03
- Project: sw/linux (BusyBox console, #34)
- Found at: S4 (maintainer's UART session); Catchable at: S1
- Class: logic
- Symptom: invoking busybox reported "applet not found"; named applet
  links such as cat still worked.
- Cause: the allnoconfig build enabled individual applets but left
  CONFIG_BUSYBOX disabled.
- Fix: enable CONFIG_BUSYBOX in the minimal configuration.
- Regression: model-busybox checks the bare command banner, the applet
  list, and the output of busybox cat /proc/meminfo.

### B-0054: EQY split correlated UART outputs into independent partitions

- Date: 2026-12-03
- Project: formal (UART equivalence, #35)
- Found at: S0f (UART RTL vs. Yosys netlist); Catchable at: S0f
- Class: testbench
- Symptom: EQY proved ready equivalent but reported a counterexample for tx
  on the unchanged transmitter.
- Cause: the common idle condition drives both outputs. Proving tx separately
  allowed the equivalence checker to abstract ready independently of the
  internal transmitter state that determines tx.
- Fix: hide internal names and group tx and ready in the same partition.
  Start both implementations with the same synchronous clear edge.
- Regression: make -C formal eqy-uart proves the unchanged netlist and
  requires a counterexample for a different baud divisor.

### B-0053: BusyBox init tried to log to an absent virtual console

- Date: 2026-12-03
- Project: sw/linux (BusyBox console, #34)
- Found at: S1 (Linux on the golden SoC model); Catchable at: S1
- Class: toolchain
- Symptom: every init action printed "can't log to /dev/tty5" on UART.
- Cause: the bare-metal compiler did not define __linux__. BusyBox
  compiled out the Linux VT probe that selects stderr for a serial console.
- Fix: compile BusyBox with __linux__ and the pinned Linux UAPI headers.
- Regression: model-busybox checks that init starts and respawns ash
  without reporting the missing log console.

### B-0052: legacy PTY registration exhausted RAM before BusyBox init

- Date: 2026-12-03
- Project: sw/linux (BusyBox console, #34)
- Found at: S1 (Linux on the golden SoC model); Catchable at: S1
- Class: resource
- Symptom: the kernel panicked with "System is deadlocked on memory"
  before launching /init on the 8 MiB SoC.
- Cause: the larger built-in initramfs reduced early boot memory headroom.
  The allocation failure traced through tty_register_driver to pty_init,
  which registers the legacy PTYs before the kernel frees init memory.
- Fix: disable CONFIG_LEGACY_PTYS in the BusyBox kernel fragment. The
  interactive session uses the physical UART ttyS0.
- Regression: make -C sw/linux model-busybox boots to ash, reads procfs,
  and checks that the root shell respawns after exiting.

### B-0051: the i9 MCU pipeline fell below 40 MHz after unrelated changes

- Date: 2026-11-06
- Project: ip/rv32 (Pipeline, #4), designs/mcu_i9
- Found at: S3, in CI (4 runs in a row: 37.62 MHz, FAIL at 40 MHz); the
  local build had passed at 40.82 MHz before; Catchable at: S3
- Class: fmax
- Symptom: `make synth` failed in CI after the dual-core commits.
- Cause: the pipeline was committed with a 2% margin; later changes to
  shared code moved the placement. Two long paths: the commit stage's
  trap decision -> flush -> fetch address -> fetch queue, and C's result
  forwarded into the MULT18X18D.
- Fix: a flush redirects fetch one cycle later (no request in the flush
  cycle) and no longer gates the ID/EX advance; multiply and divide start
  from the operand registers (waiting while C writes a source). 41.3 MHz.
  Process: I had not run `make` before pushing the dual-core commits.
- Regression: `make synth` (the build fails below the target).

### B-0050: lockstep fed an AMO with rd = x0 a stale loaded value

- Date: 2026-11-05
- Project: ip/rv32/bench/lockstep.ml (two-core lockstep, #9)
- Found at: S1 (test_smp.ml: the model's AMOADD wrote 2 where the core
  wrote 81); Catchable at: S1
- Class: testbench
- Symptom: a mismatch at the first `amoadd x0, x6, (x2)`.
- Cause: with two cores, data loads take the core's loaded value, which
  the bench read from the retiring instruction's rd write. `amoadd x0`
  writes no register, so the model used the previous load's value.
- Fix: the cores output what the retiring load, LR or AMO read
  (retire_load), and the bench uses that.
- Regression: test_smp.ml (AMOADD with rd = x0 on a shared counter).

### B-0049: combinational loop through the arbiter's two-bit sc_block

- Date: 2026-11-05
- Project: ip/soc (Arbiter, #9)
- Found at: S0 (HardCaml: "Combinational loop" when the SoC test built
  the simulation); Catchable at: S0
- Class: logic
- Symptom: the one-core SoC no longer elaborated.
- Cause: sc_block was one 2-bit output; core 1's bit depends on core 0's
  mem_sc, and core 0 took its bit out of the same concatenation, so the
  graph had core 0's mem_sc -> sc_block -> core 0's sc_block -> mem_sc.
  No bit-level loop exists, but HardCaml checks node-level dependencies.
- Fix: one output per core; the same for the input with the cores'
  mem_sc (only core 0's is needed), which looped the same way once the
  two-core test built the SoC.
- Regression: every SoC test elaborates the arbiter; test_smp.ml the
  two-core SoC.

### B-0048: an SC could decide while the other core's AMO held the bus

- Date: 2026-11-05
- Project: ip/soc (Arbiter, dual core, #9)
- Found at: S0f (sby, bounded model checking: a 3-cycle counterexample
  before the two-core SoC had ever been simulated); Catchable at: S0f
- Class: logic
- Symptom: core 0's AMO read is granted and locks the bus; in the same
  cycle core 1 decides that its SC succeeds (core 0's bridge holds a read,
  not a write, so nothing blocks it); after the read data, the lock lets
  core 0's AMO write go first. On the same word the SC's atomicity is
  broken (a lost update).
- Cause: sc_block only looked at the other core's ungranted writes, not
  at its AMO read or the lock it holds.
- Fix: an SC also waits while the other core has an ungranted AMO read or
  holds the lock.
- Regression: formal/arbiter.sby proves (k-induction) that no write of the
  other core is granted between an SC's decision and its write; `make
  formal` also checks that the old rule (EXPERIMENT=arbiter-b0048) fails.

### B-0047: pipeline fetch kept a stale instruction after two redirects

- Date: 2026-11-05
- Project: ip/rv32 (Pipeline, #4)
- Found at: S1 (random lockstep with wait states: the core retired the
  instruction after an interrupt entry instead of the handler's first);
  Catchable at: S1
- Class: logic
- Symptom: 3 of 300 random programs with interrupts and random memory
  latency; none with block-RAM timing.
- Cause: fetches were tagged with a one-bit epoch that each redirect
  toggled; an MRET and an interrupt redirected twice while one slow fetch
  was outstanding, the epoch was back to its old value and the stale
  instruction was accepted.
- Fix: one outstanding fetch at a time, so a flag: a redirect marks the
  outstanding fetch stale and its data is dropped.
- Regression: test_pipeline.ml (random programs with interrupts and wait
  states on both ports).

### B-0046: SDRAM read data sampled one cycle late on the board

- Date: 2026-11-05
- Project: designs/soc_i9 (SDRAM I/O timing, #21, #7)
- Found at: S4 (the memtest boot ROM with the cache: 7 of 8 words wrong,
  each the next word's value); Catchable at: S4 only (see below)
- Class: io/pinout (board-level timing)
- Symptom: line reads (eight READs on consecutive cycles) returned word
  k + 1 in slot k; the same with capture at 60 or 70 ns. Linux without the
  cache had booted on the board with the same setting.
- Cause: the timing estimate counted the CAS latency from the wrong edge:
  with CL 2 the data is driven after T1 and is valid at T2 (36..52 ns
  after our launching edge), not after T2. We sampled at 70 ns. Single
  reads still worked because the SDRAM releases the bus and the line
  keeps the last value for a while; consecutive reads have the next word
  there instead.
- Fix: capture on the falling edge at 50 ns, read_latency 2 (memtest:
  0 errors with line reads; EXPERIMENT=sdram-late restores the old
  setting).
- Regression: the memtest boot ROM on the board (the cache makes it use
  line reads). No simulation stage can catch it: the SDRAM model takes the
  read latency as a parameter of the board, and the choice of that number
  is the error. A written timing derivation (now in soc_i9.ml) is the
  cheaper check.

### B-0045: JTAG test model presented TDI one cycle early

- Date: 2026-11-05
- Project: ip/ecp5/test/test_jtag_reg.ml (#10)
- Found at: S1; Catchable at: S1
- Class: testbench
- Symptom: the register received the written value shifted right by one.
- Cause: the model of JTAGG showed TDI bit k in Shift-DR period k; the
  TAP samples it at the edge that ends period k, so JTDI shows it in
  period k + 1 (and a stale bit in the first period).
- Fix: the model presents bit k one period later (a stale 1 first).
- Regression: the test itself.

### B-0044: ER1 register read back corrupted words through JTAGG

- Date: 2026-11-05
- Project: ip/ecp5 (Jtag_reg), designs/jtag_i9 (#10)
- Found at: S4 (OpenOCD drscan on the board: 0x127e0261 instead of
  0xcafe5679); Catchable at: S1, with a model of JTAGG's timing
- Class: io/pinout (the interface timing of a hard primitive)
- Symptom: the low half (the written value) mostly right, the captured
  constant corrupted; moving TDO to a falling-edge register made it worse.
- Cause: JTAGG's undocumented timing: JTDI is TDI registered on the rising
  edge (one cycle late, stale in the first shift cycle, the last bit in
  Exit1-DR) and JTDO1 is sampled on the falling edge. The first design
  shifted on the rising edge with JTDI as if it were TDI. No simulation
  stage could see this: the primitive has no model in the repository and
  its behaviour is not in Lattice's documentation (LiteX and Hazard3 encode
  it after Tom Verbeure's measurements).
- Fix: run the register on the falling edge, drive JTDO1 from the next
  state, skip the stale first JTDI and take the last bit in Exit1-DR (as
  LiteX's ECP5 JTAG PHY).
- Regression: test_jtag_reg.ml drives the register through a model of
  JTAGG with this timing (S1); `make -C designs/jtag_i9 jtag-test` on
  the board.

### B-0043: the first SoC build ran at 34 MHz (target 50)

- Date: 2026-11-05
- Project: ip/soc, ip/rv32 (the Linux SoC on the i9, #21)
- Found at: S3 (nextpnr: 34.27 MHz, FAIL at 50 MHz); Catchable at: S3
- Class: fmax
- Symptom: the SoC failed timing; each fix exposed the next path.
- Cause, in order: (1) core address -> decode -> target ready (flash
  streaming compare) -> core state, a combinational loop through the bus;
  (2) the retire decision feeding the 64-bit minstret carry chain; (3) AGU
  adder -> data TLB -> trap decision; (4) read data -> PTE checks -> page
  fault entry; plus an unregistered LED output.
- Fix: a request register between core and bus (one cycle per access);
  minstret increments one cycle late (B-0041 came from this); with S-mode,
  loads/stores/atomics use the address registered at the end of Execute
  (a Mem state, one cycle per memory instruction); the page-table walk
  registers each PTE before checking it; a registered LED. 52.68 MHz.
- Regression: the build fails below the target frequency.

### B-0042: anonymous flip-flops in the UART FIFOs

- Date: 2026-11-05
- Project: ip/soc (16550, #28)
- Found at: S3 (`make names`: 24 anonymous flip-flops); Catchable at: S3
- Class: naming
- Symptom: the naming check failed on the SoC.
- Cause: HardCaml's Fifo leaves its registers unnamed, even with a scope.
- Fix: Small_fifo, a 16-entry register FIFO with every flip-flop named
  (the FIFOs now hold exactly 16 bytes; HardCaml's held 17).
- Regression: `make names` covers designs/soc_i9.

### B-0041: delayed minstret increment counted the instruction that wrote minstret

- Date: 2026-11-05
- Project: ip/rv32 (core, timing work for the SoC, #21)
- Found at: S1 (riscv-tests rv32mi-p-instret_overflow on the core, test
  case 2); Catchable at: S1
- Class: logic
- Symptom: `csrwi minstret, 0; csrr a0, minstret` read 1.
- Cause: to take the retire decision out of the 64-bit carry chain, the
  increment was moved one cycle after the retirement. The write still
  overrode the increment of its own cycle, but the writing instruction's
  own increment now arrived in the next cycle, after the write.
- Fix: a write to minstret/minstreth also drops the pending increment.
- Regression: rv32mi-p-instret_overflow on the core (`make riscv-tests`).

### B-0040: SoC test handler branched one instruction short

- Date: 2026-11-05
- Project: ip/soc/test/test_soc.ml (#21)
- Found at: S1; Catchable at: S1
- Class: testbench
- Symptom: 14409 external interrupts and no echo (lockstep: no mismatch,
  the model did the same).
- Cause: the handler's `bne` skipped the 7-word timer path with offset
  28; a branch offset counts from the branch itself, so it landed on the
  timer path's MRET and the UART interrupt was never claimed.
- Fix: offset 32.
- Regression: the test's expected output (the echo).

### B-0039: flash window sent byte addresses to the flash

- Date: 2026-11-05
- Project: ip/spi_flash (#27)
- Found at: S1 (the SoC test in lockstep: `lbu` from the flash window
  returned the byte one word later); Catchable at: S1
- Class: logic
- Symptom: an LBU at flash offset 0x101 loaded the byte at 0x105.
- Cause: the window used the full byte address for READ and for the
  streaming comparison. The core puts a byte in its lane of the word, so
  the window must return the aligned word; the window's own test only used
  word addresses.
- Fix: the window uses the word address.
- Regression: test_flash.ml reads at random byte offsets inside the word;
  test_soc.ml.

### B-0038: UART test read IIR before sampling irq (argument evaluation order)

- Date: 2026-11-05
- Project: ip/soc/test/test_uart16550.ml (#28)
- Found at: S1; Catchable at: S1
- Class: testbench
- Symptom: "ETBEI with the FIFO empty: irq false IIR c2", an impossible
  combination.
- Cause: `printf ... (irq ()) (read 2)`: OCaml evaluates arguments right
  to left, so the IIR read (which clears the THRE interrupt) ran first.
- Fix: bind the irq sample before the read.
- Regression: the test's expectation (irq true with IIR c2).

### B-0037: flash test fed the model the previous cycle's pins

- Date: 2026-11-05
- Project: ip/spi_flash/test/test_flash.ml (#27)
- Found at: S1; Catchable at: S1
- Class: testbench
- Symptom: every word read back with each byte shifted by one bit.
- Cause: after switching the outputs to clock_edge:Before (B-0036) the
  model also read SCK/MOSI/CS# from them, i.e. from the cycle before; the
  model ran one cycle behind the controller.
- Fix: registered pins are read after the edge, the combinational
  handshake before it.
- Regression: the test itself; its negative case (MISO a cycle late) must
  fail.

### B-0036: flash test sampled the combinational ready after the clock edge

- Date: 2026-11-05
- Project: ip/spi_flash/test/test_flash.ml (#27)
- Found at: S1; Catchable at: S1
- Class: testbench
- Symptom: the test hung waiting for read data.
- Cause: `ready` depends on the request inputs; the test looked at the
  value computed with the previous inputs and took an unaccepted request
  for accepted.
- Fix: evaluate the cycle with the new inputs before the edge (as the
  core harness does) and look at ready/rvalid there.
- Regression: as B-0037.

### B-0035: SDRAM command register reset to MODE REGISTER SET

- Date: 2026-11-05
- Project: ip/sdram (controller, #7)
- Found at: S1 (the SDRAM model: "command 0 during the 200 us power-up",
  "MODE REGISTER SET after 0 refreshes"); Catchable at: S1
- Class: reset/init
- Symptom: the model saw MRS on every cycle of the power-up wait.
- Cause: the registered RAS#/CAS#/WE# pins reset to 000, which is MODE
  REGISTER SET, and the controller only writes NOP from the first cycle
  after reset.
- Fix: the command register resets to NOP (111).
- Regression: test_sdram.ml (the model checks the power-up sequence).

### B-0034: Sv32 random test: the M handler clobbered the interrupted S handler

- Date: 2026-11-05
- Project: ip/rv32/test/test_mmu.ml (random Sv32 lockstep programs, #6)
- Found at: S1; Catchable at: S1
- Class: testbench
- Symptom: 6 of 100 programs did not end (no lockstep mismatch).
- Cause: both handlers used x28/x29; an M interrupt inside the S handler
  overwrote the sepc value being computed, and SRET went to 0.
- Fix: the M handler has its own temporaries (x25, x26).
- Regression: the test itself (every program must end with EBREAK).

### B-0033: Sv32 random test enabled M interrupts during its setup

- Date: 2026-11-05
- Project: ip/rv32/test/test_mmu.ml (random Sv32 lockstep programs, #6)
- Found at: S1; Catchable at: S1
- Class: testbench
- Symptom: a program entered the body at the wrong address.
- Cause: mstatus.MIE was set before the final MRET; an interrupt after
  mepc was written replaced mepc with the interrupted setup pc.
- Fix: enable through MPIE, which MRET copies into MIE.
- Regression: as B-0034.

### B-0032: Sv32 random test jumped into data pages that may be executable

- Date: 2026-11-05
- Project: ip/rv32/test/test_mmu.ml (random Sv32 lockstep programs, #6)
- Found at: S1; Catchable at: S1
- Class: testbench
- Symptom: programs ran until the cycle limit (no lockstep mismatch).
- Cause: the targets meant to raise an instruction page fault included
  the data pages, whose random permissions can include X; the core then
  executed random data.
- Fix: only targets that are never executable.
- Regression: as B-0034.

### B-0031: core input port named `time`, a Verilog keyword

- Date: 2026-11-05
- Project: ip/rv32 (core, S/U modes, #6)
- Found at: S2b (Verilog generation for the iCEstick board simulation:
  "port name has already been defined or matches a reserved identifier
  (name time)"); Catchable at: S1
- Class: naming
- Symptom: `make` stopped at board-sim; every Cyclesim test had passed.
- Cause: the new CLINT time input was called `time`. Cyclesim never
  prints names; the first Verilog output was in the board flows.
- Fix: renamed to `mtime`.
- Regression: test_smode.ml prints the S configuration of the core as
  Verilog (S1).

### B-0030: S/U random test never ran its body in M-mode

- Date: 2026-11-05
- Project: ip/rv32/test/test_smode.ml (random S/U lockstep programs, #6)
- Found at: S1; Catchable at: S1
- Class: testbench
- Symptom: the coverage line had no ECALL from M (cause 11).
- Cause: mepc pointed at the MRET itself (off by one word), so the first
  MRET returned to itself; the second one ran with MPP = 0 and dropped
  every program to U-mode before the body.
- Fix: mepc = the word after the MRET.
- Regression: the test prints which (target mode, cause) entries occurred;
  M:11 is in the expectation, so a lost privilege level shows up.

### B-0029: S/U random test delegated EBREAK, so programs ran off the end

- Date: 2026-11-05
- Project: ip/rv32/test/test_smode.ml (random S/U lockstep programs, #6)
- Found at: S1; Catchable at: S1
- Class: testbench
- Symptom: 2 of 300 programs reached pc 0x1000 (model: access fault).
- Cause: a random medeleg value `0xb1ff land r` could set bit 3; EBREAK,
  which ends a program through the M handler, went to the S handler and
  was skipped, and execution fell through the handlers into zeroed memory.
- Fix: the random medeleg values never contain bit 3.
- Regression: none beyond the test itself (all programs must end with
  the EBREAK halt).

### B-0028: S/U random test could leave TSR set while an interrupt arrived

- Date: 2026-11-05
- Project: ip/rv32/test/test_smode.ml (random S/U lockstep programs, #6)
- Found at: S1; Catchable at: S1
- Class: testbench
- Symptom: found while chasing B-0029 (same run-off-the-end symptom).
- Cause: an arbitrary mstatus write was followed by a second instruction
  clearing TSR; an interrupt between the two entered the S handler with
  TSR set, and its SRET trapped.
- Fix: mask TSR out of the value before the single mstatus write.
- Regression: as B-0029.

### B-0027: S/U random test branched into the middle of instruction sequences

- Date: 2026-11-05
- Project: ip/rv32/test/test_smode.ml (random S/U lockstep programs, #6)
- Found at: S1; Catchable at: S1
- Class: testbench
- Symptom: lockstep mismatch: the model took a fetch page fault where
  the core (no MMU yet) executed the next instruction.
- Cause: a forward branch placed before an item skipped a distance that
  did not include that item, landing inside a later `li`/`csrw` pair;
  satp was written with a stale temporary (bit 31 from menvcfgh), which
  turned on Sv32 in the model only.
- Fix: the distance includes the item the branch precedes.
- Regression: the test itself (300 programs per configuration).

### B-0026: model passed rv32mi instret_overflow only because its counters read zero

- Date: 2026-11-05
- Project: models/rv32_model, bench/riscv_tests, ip/rv32 (core, #6)
- Found at: S1 (riscv-tests rv32mi on the core in lockstep: test case 2
  failed); Catchable at: S1
- Class: model
- Symptom: rv32mi-p-instret_overflow passed on the model and failed on
  the core.
- Cause: the test writes minstret and expects to read the written value.
  The core ignored counter writes, a choice shared with the model; the
  model stores no counters and, standalone, reads them as zero, so the
  expected zero matched by accident. The model run was a vacuous pass.
- Fix: the core's mcycle/minstret(h) are writable with S-mode (the write
  overrides that cycle's increment); the model documents that standalone
  counter reads are zero.
- Regression: rv32mi-p-instret_overflow on the core (`make riscv-tests`).

### B-0025: S-mode registers read without a driver when S-mode is off

- Date: 2026-11-05
- Project: ip/rv32 (core, S/U modes, #6)
- Found at: S0 (HardCaml elaboration: "circuit input signal must have a
  port name (unassigned wire?)", width 32, building the i9 MCU);
  Catchable at: S0
- Class: logic
- Symptom: every MCU test with Zicsr but without S failed to elaborate.
- Cause: the trap vector selection (interrupts and synchronous traps) and
  the SRET next-pc mux read stvec and sepc directly. Without [~s] these
  registers are never assigned, so their input wire was left undriven.
- Fix: read them through the same constant-without-S accessor as the other
  S-mode state.
- Regression: the existing MCU and core tests (configurations without S)
  elaborate the core on every `make test`.

### B-0024: AMO read-modify-write in one cycle missed the 50 MHz target

- Date: 2026-10-29
- Project: ip/rv32 (core, A extension)
- Found at: S3 (nextpnr: 45.55 MHz, FAIL at 50 MHz; the build stopped);
  Catchable at: S3
- Class: timing (critical path)
- Symptom: the first i9 build with M and A failed timing.
- Cause: in the Amo state the block RAM output (5.6 ns clock-to-out)
  went through the AMO ALU (an adder for AMOADD, comparators for
  MIN/MAX) and straight back into the block RAM's write data.
- Fix: register the old value (Amo), compute and write in a new state
  (Amo_write); one more cycle per AMO. 52.81 MHz.
- Regression: the timing check itself (the build fails below the target,
  #15); lockstep and riscv-tests cover the extra state.

### B-0023: i9 start-up hold would be skipped: Yosys chose a power-up-1 flip-flop

- Date: 2026-10-29
- Project: designs/mcu_i9 (Mcu.Startup), ip/mcu/gen
- Found at: S2n (ECP5 board-level netlist); Catchable at: S2n
- Class: implicit assumption about silicon or tools (power-up state)
- Symptom: in the i9 top-level netlist the MCU printed its first byte at
  0.2 ms instead of after the 20 ms start-up hold (B-0014, B-0017).
- Cause: the hold counter `boot_count` has no reset and relies on
  powering up as 0. HardCaml v0.17 cannot state that, so the Verilog had
  no initial value and Yosys was free to choose one: it implemented the
  counter's msb (`mux2 msb msb (d+1)`) as a TRELLIS_FF with REGSET=SET,
  which Yosys's own cell model starts at 1, ending the hold at once. RTL
  simulation (Cyclesim, Verilator) and the Icarus board-sim cannot see
  this; the board-sim testbench even forced the counter. The same holds
  for the MCU's por_count and the LED counters. Not yet seen on a board
  (the i9 has not arrived); on the chip the hold would most likely have
  been missing.
- Fix: the MCU generator emits `initial <reg> = 0;` for every register
  without a reset (boot_count, por_count, and the boards' heartbeat /
  blink), and fails if one is missing; Yosys then keeps power-up 0. The
  iCEstick testbench no longer forces power-up values.
- Regression: `make netlist-sim-i9` checks that the first byte comes after
  min_hold_ms (it failed before the fix).

### B-0022: DP16KD model put narrow-mode data on the wrong array bits

- Date: 2026-10-29
- Project: testlib/netlist (ECP5 cell models)
- Found at: S1 (cell test with initial contents); Catchable at: S1
- Class: our own checks (model of a vendor cell)
- Symptom: the initial-content test of a 4-bit wide RAM failed: Yosys's
  INITVAL had bits where the model expected none.
- Cause: Yosys ships no behavioural DP16KD model; ours assumed the 16
  data bits of the x1/x2/x4 modes are array bits 0-15. They are 0-7 and
  9-16 (bit 8 is the first half's parity bit). Read/write tests without
  initial contents cannot see this, because the mapping is consistent
  with itself.
- Fix: map narrow-mode bits around bit 8; derived from the INITVAL Yosys
  produced for known contents.
- Regression: testlib/netlist/test/test_ecp5_cells.ml (initial contents
  in every width).

### B-0021: interrupt test firmware broke the MCU bench's typing protocol

- Date: 2026-10-29
- Project: sw/irq (new firmware)
- Found at: S1; Catchable at: S1
- Class: testbench timing or protocol
- Symptom: the i9 interrupt test printed its self-test line and echoed
  only the first key ("> I"); the bench never typed the rest.
- Cause: the MCU bench types the next key only after the previous one is
  echoed unchanged (B-0006); the new firmware echoed keys upper-cased.
- Fix: echo as typed and print the upper-cased line on Enter, as sw/echo.
- Regression: the i9 interrupt test in ip/mcu/test/test_mcu.ml.

### B-0020: core harness sampled the Fetch flag one cycle late

- Date: 2026-10-29
- Project: ip/rv32/bench (core harness, Zicsr)
- Found at: S1; Catchable at: S1
- Class: testbench timing or protocol
- Symptom: the new missed-interrupt/priority check reported "core took
  interrupt N, expected none" for every interrupt.
- Cause: the harness read the core's `fetch` output before
  `Cyclesim.cycle_before_clock_edge`, i.e. the previous cycle's value, so
  it recorded the irq input of the wrong cycle (same family as B-0001).
- Fix: read it after the combinational update.
- Regression: the directed interrupt tests and the checker's negative
  tests (`lockstep catches interrupt mistakes`) in ip/rv32/test/test_zicsr.ml.

### B-0019: mcycle/minstret undriven in the core without Zicsr

- Date: 2026-10-29
- Project: ip/rv32 (core)
- Found at: S0 (HardCaml elaboration, "circuit input signal must have a
  port name (unassigned wire?)"); Catchable at: S0
- Class: RTL structure (undriven register)
- Symptom: every non-Zicsr build failed to elaborate after the counters
  were added.
- Cause: the counter registers were assigned only in the Zicsr branch of
  the Always block; an Always register that is never assigned has an
  undriven input.
- Fix: assign them 0 without Zicsr (removed by synthesis).
- Regression: every existing S1 test elaborates the non-Zicsr core.

### B-0018: netlist reader rejected Yosys 0.70's $scopeinfo cells

- Date: 2026-10-29
- Project: testlib/netlist
- Found at: S2n; Catchable at: S2n
- Class: our own checks (assumption about a tool's output)
- Symptom: after moving to the pinned OSS CAD Suite (Yosys 0.70), the
  board-level netlist simulation stopped with "Unsupported cell
  $scopeinfo". The MCU-level run, from a flattened HardCaml circuit, was
  not affected.
- Cause: newer Yosys keeps the flattened module hierarchy as `$scopeinfo`
  cells; Yosys 0.33 did not emit them. The reader rejects every unknown
  cell on purpose, so it failed loudly instead of mis-simulating.
- Fix: skip `$scopeinfo` (no logic).
- Regression: `make netlist-sim` runs the hierarchical board top on the
  pinned Yosys.

### B-0017: start-up hold was half the documented length

- Date: 2026-10-29
- Project: ip/mcu (Mcu.Startup), designs/mcu, designs/mcu_i9
- Found at: S2n (by eye); Catchable at: S1
- Class: specification / off-by-one (counter width)
- Symptom: the new board-level netlist simulation printed the prompt at
  12.5 ms, while Mcu.Startup, AGENTS.md and the iCEstick top promise a
  hold of at least 20 ms (about 22 ms). The RTL board-sim log showed the
  same time; nobody had compared it with the documentation.
- Cause: the hold ends when the counter's msb rises, after 2^(width-1)
  cycles, but the width was chosen as ceil_log2(cycles) so the hold was
  2^17 cycles = 10.9 ms at 12 MHz (10.5 ms on the i9). This dates from
  80f33cd (18-bit counter "2^18 cycles, about 22 ms"). B-0014 was fixed on
  the board with this 10.9 ms hold, so the shorter hold is known to work.
- Fix: width = ceil_log2(cycles) + 1: 21.8 ms at 12 MHz, 21.0 ms at
  25 MHz. The i9 testbench's start value for boot_count follows the new
  width (it skips most of the hold). The longer hold is strictly more
  conservative and has not been flashed yet.
- Regression: ip/mcu/test/test_startup.ml (S1) measures the hold at
  three clock rates against min_hold_ms; it failed before the fix
  (1025 cycles for a minimum of 2000).

### B-0016: board-sim testbench: Verilog has no \r string escape

- Date: 2026-10-28
- Project: designs/mcu (tb_top.v)
- Found at: S2b (board-sim); Catchable at: S2b
- Class: testbench
- Symptom: the board simulation printed the right text but reported FAIL.
- Cause: the expected tail was written as the string "\r\nHI\r\n> ";
  Verilog string literals support \n but not \r, so it never matched (and
  the first version also compared 12 bytes against an 8-byte string).
- Fix: compare against 64'h0d0a48490d0a3e20.
- Regression: `make board-sim` (its PASS line is required by make).

### B-0015: flashing bypassed the S3 checks; LC counts differ between toolchains

- Date: 2026-10-28
- Project: mk/icestick.mk, mk/ecp5.mk
- Found at: S4 (maintainer's build log); Catchable at: S3
- Class: process / environment
- Symptom: the maintainer's `make mcu-prog` reported 1139 LCs, over the
  1130 budget, and flashed anyway. The same sources give 1119 LCs with
  the cloud/CI toolchain.
- Cause: `prog` depended only on the bitstream, not on `resources` and
  `names`; and the devcontainer's Yosys/nextpnr differ from Ubuntu
  24.04's (as its gcc does, B-0013).
- Fix: `prog` and `flash` depend on `all names`; every build writes
  `build/versions.txt` (`scripts/versions.sh`), CI prints the versions;
  the iCEstick budget is 1160 to cover the observed spread.
- Regression: the Makefile dependency.

### B-0014: no UART output from the MCU on the iCEstick

- Date: 2026-10-28
- Project: designs/mcu
- Found at: S4 (maintainer, first board test)
- Status: fixed by commit 80f33cd (board confirmed: banner, echo, upper
  case). Root cause decided by ablation on the board (2026-10-28):
  - EXPERIMENT=no-hold (register file initialised, no reset hold): no
    output -- the defect reproduces.
  - EXPERIMENT=no-regfile-init (reset hold, no explicit initialisation):
    works.
  So the cause is (A): the core started fetching from block RAM about
  1.25 us (15 cycles) after configuration. The most likely mechanism is
  that iCE40 block RAM is not readable that early after configuration;
  the experiment shows only that waiting fixes it, not which part of the
  chip needs the time.
- Symptom: after `make mcu-prog`, `make mcu-term` showed nothing and typed
  keys were not echoed. `designs/hello` (no CPU, no RAM) worked on the
  same board, port and pins.
- What simulation says: the generated Verilog with the firmware in the
  RAM boots and echoes at pin level in Icarus Verilog (`make board-sim`).
- The two changes in 80f33cd and what each predicts:
  - (A) Reset hold of about 22 ms after configuration (before: the core
    fetched from block RAM 15 cycles, 1.25 us, after configuration).
    No simulator models block RAM right after configuration, so if (A)
    is the cause the class is reset/init and it is catchable only at S4.
  - (B) Explicit zero initialisation of the register file (x0 is never
    written and reads as the RAM's initial value). Without it,
    `make board-sim` fails (four-state X), so if (B) is the cause on the
    maintainer's toolchain the class is reset/init, catchable at S2
    board-sim. On the cloud toolchain the register file was already zero
    in the bitstream.
- Ablation (on the board, one flash each):
  `make -C designs/mcu clean && EXPERIMENT=no-hold make mcu-prog` and
  `make -C designs/mcu clean && EXPERIMENT=no-regfile-init make mcu-prog`.
- Found at: S4; Catchable at: S4 only. No simulator models the chip right
  after configuration; `make board-sim` passes with EXPERIMENT=no-hold.
- Class: reset/init (silicon start-up timing).
- Regression: the reset-hold rule in AGENTS.md; `EXPERIMENT=no-hold`
  remains available to re-check on new boards or toolchains. (B) was not
  the cause, but its fix stays because it makes board-sim honest.

### B-0013: MCU expect tests depended on the cross compiler's version

- Date: 2026-10-28
- Project: ip/mcu (test)
- Found at: S1 (maintainer's devcontainer); Catchable at: S1
- Class: testbench
- Symptom: `make` failed locally with different retired-instruction and
  cycle counts (Dhrystone 129582 cycles instead of 128112), while CI and
  the cloud session passed.
- Cause: the expectations contained counts that depend on the code gcc
  generates; the devcontainer image ships a different gcc release than
  Ubuntu 24.04. The hardware behaved identically (same output, lockstep
  clean, same CPI 4.25).
- Fix: expectations hold only hardware-determined facts: program output
  with numbers masked, LEDs, trap, lockstep result, and the Dhrystone CPI.
- Regression: `ip/mcu/test/test_mcu.ml`.

### B-0012: Yosys took 5.5 minutes to read 64 KiB of RAM initial values

- Date: 2026-10-28
- Project: ip/mcu/gen (designs/mcu_i9)
- Found at: S3; Catchable at: S3
- Class: toolchain
- Symptom: the i9 build took 5 min 39 s, of which 5 min 27 s in Yosys.
- Cause: the generator wrote one `ram_bN[i] = 8'hxx;` per byte (65,536
  assignments); Yosys processes them very slowly.
- Fix: one `initial $readmemh(...)` per lane reading the hex file the
  generator already writes. Build time 17.8 s; bitstreams unchanged.
- Regression: none automated (CI time would show it).

### B-0011: benchmark scripts: newline-split list, SIGPIPE under pipefail

- Date: 2026-10-28
- Project: bench/ref_cores
- Found at: S1 (running the scripts); Catchable at: S1
- Class: testbench
- Symptom: area.sh stopped after FemtoRV with no error message;
  dhrystone.sh exited immediately with no output.
- Cause: the Hazard3 source list was built with newlines, and
  `IFS='|' read` only reads the first line, so the read command and top
  name were wrong; `yes | head` fails under `set -o pipefail` because
  `yes` dies of SIGPIPE.
- Fix: space-separated list; `yes ... || true`.
- Regression: none.

### B-0010: reference testbench could not reach the I/O registers on FemtoRV

- Date: 2026-10-28
- Project: bench/ref_cores (tb_femtorv.v)
- Found at: S1 (iverilog); Catchable at: S1
- Class: testbench
- Symptom: FemtoRV32 Quark ran until the testbench timeout and printed
  nothing.
- Cause: FemtoRV32's ADDR_WIDTH defaults to 24, so stores to the UART at
  0x1000_0000 (bit 28) were truncated to address 0 and overwrote the
  program. riscv-ice40's memory map fits in 24 bits; ours does not.
- Fix: the Dhrystone testbench instantiates it with ADDR_WIDTH=32 (area
  figures keep riscv-ice40's configuration).
- Regression: `make -C bench/ref_cores dhrystone`.

### B-0009: cycle/instret counters pushed the iCEstick MCU over its LC budget

- Date: 2026-10-28
- Project: ip/mcu, designs/mcu
- Found at: S3 (MAX_LC); Catchable at: S3
- Class: resource
- Symptom: `make` failed with 1195 LCs against a budget of 1130 after the
  MCU gained two 32-bit memory-mapped counters for Dhrystone.
- Cause: 64 flip-flops, two 32-bit incrementers and a wider I/O mux,
  about 100 LCs on a 1280-LC part.
- Fix: `Config.counters`, off for the iCEstick, on for the i9 (1093 LCs).
- Regression: the MAX_LC budget itself.

### B-0008: naming check ignored leading whitespace under mawk

- Date: 2026-10-28
- Project: scripts/check_names.sh
- Found at: S3 (the check's own negative test); Catchable at: S3
- Class: toolchain (our own check)
- Symptom: a test file with an anonymous flip-flop passed the check.
- Cause: the awk program used `\s`, which mawk (Ubuntu's default awk) does
  not support, so indented names never matched `^_[0-9]+$`.
- Fix: use `[ \t]`.
- Regression: `scripts/selftest.sh` (run by `make`).

### B-0007: naming check counted combinational case muxes as flip-flops

- Date: 2026-10-28
- Project: scripts/check_names.sh, designs/mcu
- Found at: S3; Catchable at: S3
- Class: toolchain (our own check)
- Symptom: 11 "anonymous flip-flops" in the MCU, 6 of them not registers.
- Cause: HardCaml emits `case` multiplexers as `always @*` blocks with
  non-blocking `<=`; the check treated every `<=` target as a flip-flop.
  The other 5 were real: the RAM lanes' read-data registers (now named
  `ram_bN_q`).
- Fix: only targets inside `always @(posedge ...)` count.
- Regression: `scripts/selftest.sh` (run by `make`).

### B-0006: MCU testbench typed ahead and overran the one-byte RX buffer

- Date: 2026-10-28
- Project: designs/mcu (bench)
- Found at: S1; Catchable at: S1
- Class: testbench
- Symptom: the first character of every line was missing from the echo
  ("> ello"), while lockstep with the model stayed clean.
- Cause: the simulated typist sent the next key after *any* output, so it
  typed before the banner and during the banner; the second byte
  overwrote the first in the MCU's one-byte receive buffer. The hardware
  behaves as designed, but a real fast typist would lose characters the
  same way.
- Fix: the typist waits for the echo of each key (and for the "> " prompt
  after Enter). The one-byte buffer is documented in `sw/common/mcu.h`.
- Regression: `designs/mcu/test/test_mcu.ml`.

### B-0005: decoder test read outputs without completing a cycle

- Date: 2026-10-28
- Project: ip/rv32e (test)
- Found at: S1; Catchable at: S1
- Class: testbench
- Symptom: every instruction word "mismatched" with all decoder outputs 0.
- Cause: the test called `cycle_check` and `cycle_before_clock_edge` but
  read the default (after-edge) outputs, which were never updated.
- Fix: use `Cyclesim.cycle` for the purely combinational decoder.
- Regression: `ip/rv32e/test/test_decode.ml`.

### B-0004: Yosys added read/write collision logic around every BRAM

- Date: 2026-10-28
- Project: ip/rv32e, designs/mcu (experiment before writing them)
- Found at: S3; Catchable at: S3
- Class: inference
- Symptom: a 1024 x 8 RAM and a 16 x 32 RAM mapped to 4 SB_RAM40_4K but
  also cost 98 flip-flops and 51 LUTs; hand-written canonical Verilog did
  the same.
- Cause: Yosys 0.33 preserves defined read-during-write behaviour, which
  the iCE40 BRAM does not provide, by adding bypass logic.
- Fix: the `no_rw_check` attribute on every RAM (HardCaml
  `~attributes:[Rtl_attribute.create "no_rw_check"]`), and designs that
  never use read data from a same-cycle write. Result: 0 flip-flops, 1 LUT.
- Regression: `scripts/check_resources.sh` checks the BRAM count; the LC
  count is reported. (A per-design LC ceiling would catch this exact
  regression; not added yet.)

### B-0003: anonymous combinational `reg` misread as a flip-flop

- Date: 2026-10-26
- Project: uart (scripts/check_names.sh)
- Found at: S3 (`make names`); Catchable at: S3
- Class: toolchain (our own check)
- Symptom: the first naming check flagged `reg [7:0] _71` in the hello top.
- Cause: HardCaml emits a multiplexer (the message ROM) as a combinational
  `always` block with a `reg` declaration. The check counted `reg`
  declarations instead of flip-flops.
- Fix: the check now looks at targets of non-blocking assignments; the ROM
  output was also named `tx_byte`.
- Regression: none automated; `scripts/check_names.sh` header documents it.

### B-0002: assembler range-checked shift amounts as registers

- Date: 2026-10-26
- Project: rv32_model (asm.ml)
- Found at: S1; Catchable at: S1
- Class: model
- Symptom: `Asm.srai 6 5 4` and `srai 5 6 31` raised "RV32E has no x28/x31".
- Cause: `slli/srli/srai` reused the R-type encoder, which validates the
  rs2 field as an RV32E register, but that field holds the shift amount.
- Fix: dedicated `shift_imm` encoder.
- Regression: `rv32_model/test/test_machine.ml` "arithmetic ..." and
  "assembler round-trips ..." tests.

### B-0001: testbench sampled `ready` one cycle late

- Date: 2026-10-26
- Project: uart
- Found at: S1; Catchable at: S1
- Class: testbench
- Symptom: sending "OK\n" decoded as "O\n".
- Cause: the bench read outputs with `Cyclesim.outputs ~clock_edge:Before`,
  i.e. the values from before the last clock edge, so it saw the
  transmitter still idle and pushed "K" in the cycle the transmitter had
  already started on "O"; the byte was dropped.
- Fix: read outputs after the edge (the default).
- Regression: `uart/test/test_uart.ml` "uart_tx sends queued bytes back to back".

## Template

    ### B-NNNN: <one-line title>

    - Date:
    - Project:
    - Found at: S?; Catchable at: S?
    - Class:
    - Symptom:
    - Cause:
    - Fix:
    - Regression:
