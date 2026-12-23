# Workflow

This document records why this repository uses HardCaml, how it compares
with other hardware description approaches (including for AI-assisted
development), and the workflow we adopt.

## 1. Where HardCaml sits

HardCaml is an RTL library embedded in OCaml. The designer chooses the
registers, pipeline boundaries and cycle behavior. The resulting circuit can
run in Cyclesim without emitting Verilog or compiling a separate HDL simulator
model. In this repository, circuit generators, testbenches, and the instruction
reference model all live in OCaml. The MCU bench also runs on generated Verilog
through the Cyclesim-compatible Hardcaml_verilator API. This gives us a short
path from an RTL change to a test and lets us reuse stimulus and checks across
backends. [Cyclesim][cyclesim] and [Hardcaml_verilator][hc-verilator] document
these interfaces.

### How the alternatives run tests

| Language or tool | Test and verification path |
|------------------|----------------------------|
| Verilog / SystemVerilog | Icarus or Verilator can run RTL tests before synthesis. [cocotb][cocotb] lets Python benches drive supported simulators. Verilator offers [lint-only][vl-lint] and is [primarily two-state][vl-x]. |
| Veryl | Native `veryl test` runs on the built-in simulator using a C compiler, Cranelift JIT or IR interpreter. SystemVerilog and cocotb tests use external simulators. See the [Veryl simulator guide][veryl]. |
| Chisel | [ChiselSim][chisel] drives generated SystemVerilog using Verilator or VCS. FileCheck can inspect generated FIRRTL or SystemVerilog. Separately, [CIRCT Arcilator][arcilator] can simulate supported IR without generating Verilog. |
| SpinalHDL | [SpinalSim][spinal] provides a Scala testbench API backed by external simulators such as Verilator, Icarus and GHDL. [Generation checks][spinal-checks] include combinational loops, latches and unintended clock domain crossings. |
| Bluespec | [BSC][bsc] provides Bluesim for simulation without a Verilog intermediate. The compiler schedules guarded atomic rules. The designer still needs tests for the behavior of the resulting design. |
| Google XLS | [DSLX][xls] supports interpreter and JIT execution and tests for functions and stateful procs. XLS can simulate proc and block IR and provides [SMT property and IR equivalence tools][xls-tools]. Scheduling and lowering affect which behavior each test observes. |

Directed instruction tests, random lockstep and formal equivalence are
available in other flows too. For example, [EQY][eqy] checks equivalence of
RTL designs. To compare iteration costs, measure the same design and
stimulus, with tool versions recorded, and report clean-build time,
rebuild-after-edit time and simulation runtime separately. The local timings
below describe different stages of this project. They do not establish a
performance ranking across HDLs.

[cyclesim]: https://github.com/janestreet/hardcaml/blob/master/docs/quick_overview.md#simulation-with-cyclesim
[hc-verilator]: https://github.com/janestreet/hardcaml_verilator
[cocotb]: https://docs.cocotb.org/en/stable/simulator_support.html
[vl-lint]: https://verilator.org/guide/latest/verilating.html
[vl-x]: https://verilator.org/guide/latest/languages.html#unknown-states
[veryl]: https://doc.veryl-lang.org/book/06_development_environment/07_simulator.html
[chisel]: https://www.chisel-lang.org/docs/explanations/testing
[arcilator]: https://circt.io/architecture.html#backend-arcilator-arc-simulation
[spinal]: https://spinalhdl.github.io/SpinalDoc-RTD/master/SpinalHDL/Simulation/index.html
[spinal-checks]: https://spinalhdl.github.io/SpinalDoc-RTD/master/SpinalHDL/Introduction/SpinalHDL.html
[bsc]: https://github.com/B-Lang-org/bsc
[xls]: https://google.github.io/xls/interpreters/
[xls-tools]: https://github.com/google/xls/blob/main/docs_src/tools.md
[eqy]: https://yosyshq.readthedocs.io/projects/eqy/en/stable/quickstart.html

## 2. What the defect ledger shows

The [51-entry audit](../BUGS.md#summary) records 3 first discoveries at S0,
1 at S0f and 28 at S1. These 32 entries include faults in testbenches,
reference models and infrastructure. S1 even includes an Icarus discovery
(B-0010). The counts describe this workflow's order of discovery. They do not measure
RTL coverage or predict what another tool would have found.

| Defect | What exposed it |
|--------|-----------------|
| [B-0019](../BUGS.md#b-0019-mcycleminstret-undriven-in-the-core-without-zicsr), [B-0025](../BUGS.md#b-0025-s-mode-registers-read-without-a-driver-when-s-mode-is-off) | HardCaml elaboration detected undriven signals when building configurations with optional features disabled. |
| [B-0049](../BUGS.md#b-0049-combinational-loop-through-the-arbiters-two-bit-sc_block) | HardCaml rejected a dependency cycle at signal-node granularity. The dependency graph had no bit-level cycle. |
| [B-0039](../BUGS.md#b-0039-flash-window-sent-byte-addresses-to-the-flash), [B-0047](../BUGS.md#b-0047-pipeline-fetch-kept-a-stale-instruction-after-two-redirects) | Lockstep exposed a wrong flash byte and a stale fetched instruction. Byte offsets, interrupts and variable memory latency supplied the triggering conditions. |
| [B-0041](../BUGS.md#b-0041-delayed-minstret-increment-counted-the-instruction-that-wrote-minstret) | Running an existing RISC-V test on the core exposed a counter update delayed past a write. The regression runs under `make riscv-tests`, which is separate from `make test`. |
| [B-0048](../BUGS.md#b-0048-an-sc-could-decide-while-the-other-cores-amo-held-the-bus) | SymbiYosys checked a temporal property on generated Verilog and found a three-cycle counterexample. The ALU equivalence test is a separate Hardcaml_verify check with an intentionally faulty variant. |
| [B-0023](../BUGS.md#b-0023-i9-start-up-hold-would-be-skipped-yosys-chose-a-power-up-1-flip-flop), [B-0024](../BUGS.md#b-0024-amo-read-modify-write-in-one-cycle-missed-the-50-mhz-target), [B-0046](../BUGS.md#b-0046-sdram-read-data-sampled-one-cycle-late-on-the-board) | The synthesized netlist exposed a power-up value, place and route exposed a missed clock target, and the physical board exposed an SDRAM timing assumption. |

For AI-assisted changes, OCaml type errors and elaboration failures give
early feedback, and expect tests show behavioral diffs. Derive expected
values independently, by hand or from a reference model, before promoting
changed output. The ledger does not measure agent proficiency by language.

## 3. The workflow we adopt

### Test ladder

These stages describe the checks and where they run. See the root Makefile
for the checks each aggregate target invokes.

| Stage | What | Command | Runs |
|-------|------|---------|------|
| S0 | OCaml type check, HardCaml elaboration checks; SAT equivalence proofs (`Hardcaml_verify.Sec` + z3) | `dune build`, `make test` | default gate |
| S0f | Formal proofs of temporal properties with SymbiYosys (sby: BMC, k-induction, cover) on the generated Verilog; properties in hand-written SystemVerilog next to the .sby files (formal/) | `make formal` | default gate and CI |
| S1 | Cyclesim expect tests; OCaml golden model | `make test` | default gate |
| S1 | existing RISC-V instruction tests with self-checks and core lockstep | `make riscv-tests` | in CI |
| S1 | also: riscv-arch-test RV32I (independent reference signatures) on the plain and the i9 core, lockstep; Cyclesim like the rest of S1, but a separate command because it fetches the tests | `make arch-test` | in CI |
| S2 | the same benches on Verilator | `make verilate` | before pushing; in CI |
| S2b | the generated board Verilog with firmware, four-state, pin-level UART (Icarus) | `make board-sim` | default gate |
| S2n | post-synthesis: the Yosys iCE40 and ECP5 netlists read back into HardCaml (`hardcaml_of_verilog`, cell models in `testlib/netlist`); the MCU benches in lockstep (iCEstick echo, i9 interrupt test), and the board tops with the firmware only in block RAM initial values and the full start-up hold | `make netlist-sim` (i9 board top: `make netlist-sim-i9`) | default gate (i9 board top: CI only) |
| S3 | Yosys + nextpnr (LCs, Fmax), expected BRAM count, naming check | `make synth names` | default gate |
| S4 | iCEstick (frozen), Colorlight i9 | `make mcu-prog`, `make i9-prog` | milestones, by hand |

Two axes run in parallel from the first module:

1. **Function** (S1, S2): checked by simulation. Shared benches such as
   the MCU bench take a `Cyclesim.t`, so they can run the same stimulus and
   checks on Cyclesim and Verilator. CPU lockstep compares the core and
   `rv32_model` instruction by instruction at retirement.
2. **Physical** (S3): synthesized from day one. On a 1280-LC part, "does it
   fit" fails before "does it work". LC count and Fmax are logged per change.

### Verification pilots (#35)

The cache and SDRAM Cyclesim test reports coverage of full and partial
writes crossed with hit and miss, and rereads following a conflict
eviction. A reference tag model classifies the requests. The test checks
its predicted read hit count against the RTL and still compares the read
data with the reference memory.

- `make -C formal eqy-uart` proves the generated UART transmitter
  equivalent to a generic Yosys netlist after one synchronous reset edge.
  Both outputs are proved together and subsequent inputs are unconstrained.
  A different baud divisor must produce a counterexample.
- `make formal-rv32` (takibi #1690) runs riscv-formal, pinned by commit
  in formal/riscv-formal.lock and fetched by scripts/fetch_riscv_formal.sh,
  on the base RV32I core with its RVFI record (`Core.create ~rvfi`): the
  37 RV32I instruction checks and reg, pc_fwd, pc_bwd, causal and unique at
  depth 20, against an unconstrained memory bus. A planted bug (SUB
  computes ADD, EXPERIMENT=rvfi-planted-sub) must fail insn_sub. It takes
  minutes on many cores, so it is not in `make ci`: takibi's
  hardware_publish.sh runs the whole matrix on every core-tier rev before
  pushing it (takibi #1919). Then the same on the pipelined core (takibi #1915,
  formal/rv32p; `Pipeline.create ~rvfi ~altops`, separate unconstrained
  instruction and data ports): the RV32I and RV32M instruction checks at
  depth 20 (divisions 45), pc_bwd, causal and unique at 20, reg and
  pc_fwd at 15, with boolector. M results are riscv-formal's ALTOPS
  functions there (real multiplication does not finish in the solver), so
  the M arithmetic itself stays on the lockstep bench. A planted bug (EX
  does not forward C's result to rs2, EXPERIMENT=rvfi-planted-bypass)
  must fail reg. Liveness and hang on both cores (takibi #1916): the
  retire after any non-halting retire comes within 20 cycles (rv32,
  trigger at 10, check at 30; 90 on the pipeline, whose divisions take
  32 and where an interrupt entry can discard one and enter a handler
  that starts with another, takibi #1983), and the first retire comes by cycle 20 (60 on the pipeline). Only
  these two checks bound the bus: under RISCV_FORMAL_FAIRNESS the
  wrappers assume each ready/rvalid input is low at most 2 cycles in a
  row. A planted hang (a LUI that never leaves Read_rs2, or EX on the
  pipeline; EXPERIMENT=rvfi-planted-hang) must fail both
  (rv32-hang-negative, rv32p-hang-negative). Machine CSRs (takibi
  #1917): csrw for mstatus, mtvec, mscratch, mepc and mcause (rd gets the
  old value, the write is what CSRRW/S/C say, no trap, pc + 4) and
  csr_ill for fff, sstatus, satp (no such CSR) and writes to cycle and
  mvendorid (read-only) at depth 20, on the pipeline and on the
  multi-cycle core with Zicsr (`rvfi_verilog.exe zicsr`, formal/rv32z).
  The RVFI CSR fields (`Core.Rvfi_csr`) report the written value before
  WARL legalisation, as riscv-formal's NERV does, and only for CSR
  instructions. csrw also covers mcycle and minstret, writable on both
  cores (#1982). A synchronous trap already
  retires as riscv-formal expects (the faulting instruction with trap = 1
  and pc_wdata at the handler). Interrupts (takibi #1983): the wrappers
  leave irq free; an interrupt entry is no RVFI record, and the handler's
  first retire has intr = 1 (riscv-formal's convention, which exempts it
  from pc_fwd and its predecessor from pc_bwd). cover must reach such a
  retire on both cores; formal/rv32z also runs liveness, hang, pc_fwd and
  pc_bwd past the three CSR writes that enable an interrupt. A planted
  interrupt entry that leaves mstatus.MIE set (EXPERIMENT=rvfi-planted-intr)
  must fail liveness (rv32z-intr-negative, rv32p-intr-negative): with the
  earlier encoding (the entry as an insn = 0 trap record) it passed, and
  cover failed. Planted CSRRC-sets and
  read-only-write-does-not-trap bugs (EXPERIMENT=rvfi-planted-csr) must
  fail every csrw check and csr_ill_c00, csr_ill_f11
  (rv32z-csr-negative, rv32p-csr-negative). Not covered yet: the csrc_*
  checks, the interrupt vector and mepc/mcause on entry (riscv-formal
  has no spec for them; lockstep bench), the A extension (stock riscv-formal has no checks
  for it; lockstep bench) (takibi #1918).
- `make formal-rv32-smoke` (takibi #1947), in `make ci`: the subset of
  `make formal-rv32` that takes about 3 minutes with 12 solvers at a time.
  pc_bwd, causal, unique, liveness and hang on both cores (the hang
  controls stay in the full matrix), one or two instruction checks per kind
  on each core (#79: the pipeline leaves out divu, rem, remu, mulh, mulhsu,
  mulhu, lbu, lh and lhu; the multi-cycle core the loads and stores, the
  immediate forms but addi, and bne, bge, bltu and bgeu), the pipeline's machine CSR checks
  (#1917; rv32z's in the full matrix), the pipeline's interrupt cover
  (#1983), and both planted-bug controls; reg and pc_fwd and the hang,
  CSR and interrupt controls stay in the full matrix. `make -C formal
  smoke-matrix`, run first and without a solver, requires that the full
  matrix runs every check the smoke leaves out.
- `make -C formal sva-uart` checks the transmitter's idle level and frame
  timing in Verilator. It checks start and stop bits, the busy interval,
  and return to idle. Suppressing the start bit must fail the frame
  assertion. The shared OCaml UART bench checks the transmitted bytes.

### What each stage cannot see

Cyclesim is a zero-delay, two-state simulator. It cannot see timing (setup,
hold, Fmax), X propagation (uninitialised state), what Yosys infers (BRAM
vs. LCs), physical clock behavior or pin assignment. S2b checks four-state behavior
at the board interface, S2n exercises models of the synthesized cells, S3
checks resources and timing, and S4 tests the physical board. Each check
depends on the fidelity of its model and the scenarios it exercises.

### Three-stage simulation (RTL, post-synthesis, post-route)

The usual FPGA ladder simulates the RTL, the post-synthesis netlist and
the placed-and-routed netlist with cell delays (issue #19). Here:

- RTL: S1, S2, S2b.
- Post-synthesis: S2n, inside the HardCaml ecosystem, for both families
  (`synth_ice40`, `synth_ecp5`). Yosys's netlist becomes a HardCaml
  circuit, so the same OCaml benches (including lockstep against the
  golden model) run on it in Cyclesim. Each cell model is checked against
  the RTL of a small design in every block RAM port width (ECP5 also with
  initial contents read back, because Yosys ships no DP16KD model), and
  complementing every LUT must make the stage fail. Flip-flops start at
  the value the cell model gives them (iCE40: 0; ECP5: their set/reset
  value), so power-up assumptions are tested too (B-0023). Two-state
  only: X propagation stays with S2b.
- Post-route with delays: not simulated. nextpnr's static timing analysis (S3) checks
  the constrained paths against the clock targets. Board tests exercise
  external interfaces whose behavior also depends on physical devices.

### Iteration rules

- Every defect goes into `BUGS.md`, including those caught at S0/S1
  during development before a commit.
- A defect seen at S2 or S4 gets a regression test at the cheapest stage
  that reproduces it, and a `BUGS.md` entry with "found at" and "catchable
  at". Defects that remain catchable only at S4 are the experiment's answer.
- Bring every new kind of I/O to the board early (blink, then UART, then the
  core), so reset, clocking, BRAM and pinout problems surface once; after
  that, core development stays at S1-S3 between milestones.
- The UART is the board's printf: tests compare the same byte stream from
  Cyclesim, Verilator and the board.

### Program loading without a bootloader

A UART bootloader would cost logic on a 1280-LC device. Instead:

1. The board generator (`designs/mcu/bin/main.exe placeholder`) fills the
   RAM with pseudo-random bytes (fixed seeds) and writes them to
   `placeholder_bN.hex`, one file per byte lane. This design is
   synthesised and placed once (`build/placeholder.asc`, about 16 s).
2. `main.exe hex` splits the firmware into `firmware_bN.hex`.
3. `icebram` finds each lane's BRAMs by their placeholder contents and
   replaces them with the firmware (`build/top.asc`), then `icepack`.
   A firmware-only change takes about 0.3 s.

Checks: every build verifies that only `.ram_data` sections changed
(`scripts/strip_ram_data.sh`); `make icebram-check` (part of `make ci`)
verifies that the result is byte-identical to synthesising with the
firmware directly. The placeholder must be random: icebram cannot locate
low-entropy contents such as runs of zeros, and the register file's
all-zero BRAMs must never match. Simulators load the same image through
the MCU's load port.

### What runs where (MCU)

Historical per-check timings from this project. These are not full clean
suite timings or controlled simulator benchmarks.

| Check | Stage | Cost |
|-------|-------|------|
| ALU and immediate generator equal their references (SAT, all inputs) | S0 | < 1 s |
| Decoder classifies 362k instruction words like the golden model | S1 | ~1 s |
| Core lockstep: directed programs, every trap, 300 random programs | S1 | ~2 s |
| MCU runs the C echo firmware, UART in/out, lockstep (46k instructions) | S1 | ~2 s |
| Same MCU test on Verilator | S2 | ~11 s |
| Same MCU test on the Yosys iCE40 netlist (lockstep) | S2n | ~17 s |
| iCEstick top netlist boots from BRAM INIT, echoes at pin level | S2n | ~12 s |
| i9 MCU ECP5 netlist: interrupt test in lockstep | S2n | ~30 s |
| i9 top ECP5 netlist: full start-up hold, firmware from DP16KD INITVAL | S2n (`make ci`) | ~65 s |
| Fits: LC budget, exactly 10 BRAMs, Fmax, all flip-flops named | S3 | ~16 s |
| icebram swap equals direct synthesis | S3 (`make ci`) | ~16 s |

### CPU configurations

The frozen iCEstick MCU uses RV32E. The i9 MCU uses the pipelined RV32I
core, and the i9 Linux SoC uses the multi-cycle RV32IMA core with Zicsr,
privileged modes and Sv32. The core benches use `rv32_model` for lockstep.
See the [README](../README.md) for current board configurations.

### Out of scope for now

ASIC concerns (SRAM macros, OpenROAD, Tiny Tapeout) are deferred; when they
come, a substantial rewrite is expected. Only the naming and hierarchy
discipline is enforced now, because it is cheap to keep and expensive to
add later.
