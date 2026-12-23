# History

A dated log of the project, newest entry first. Each entry records what was
done, what was learned, and the numbers measured that day.

## 2026-12-23: 21 instruction checks fewer in the smoke (#79)

- With the 50 MHz pipeline (takibi#2001) the smoke took 249 s of its 300 s at
  load 12, and a publish at load 35 was killed at 301 s with 68 of 97 checks
  passed and none failed. Its instruction checks cost more on that core:
  insn_lui 22 -> 52 and insn_div 107 -> 156 (10^9 solver instructions).
- The smoke now keeps one or two checks of each kind and leaves 21 more to
  the full matrix: on the pipeline divu, rem, remu, mulh, mulhsu, mulhu, lbu,
  lh, lhu; on the multi-cycle core slti, sltiu, ori, andi, xori, slli, srli,
  srai, bne, bge, bltu, bgeu. The budget stays 300 s (maintainer's decision).
- What is lost: a bug in one of those instructions alone no longer fails make
  ci. The full matrix finds it, before every core publish.
- `smoke-matrix`, before the smoke and without a solver, requires that
  formal-rv32 runs every check the smoke leaves out; its control takes
  insn_rem out of the matrix and must fail.
- Measured: 156 s at load 12, 76 checks, 1434 solver seconds in the pool
  (2390 in the 249 s run).
- Formal files only; the generated Verilog is unchanged.

## 2026-12-23: liveness_ch0 of the smoke with four registers cut free (#79)

- The pipeline's liveness_ch0 took up to 290 s of the smoke's 300 s budget in
  a publish. Main figure here: instructions executed by the solver, which
  repeat to 0.1 %; CPU time for the same problem varied up to 2.7 times with
  the host's load. Solver seeds change nothing on this problem, so the spread
  was measured by handing the solver the same circuit in shuffled order
  (yosys `rename -scramble-name`). 10^9 instructions, default order and four
  shuffles:

  | liveness_ch0 | default | shuffles | worst |
  |---|---|---|---|
  | 8eb6a72, before the writable counters | 266 | 248, 523, 266, 626 | 626 (312 s) |
  | 2a25f20, whole core | 475 | 264, 744, 413, 987 | 987 (493 s) |
  | mcycle, minstret free | 255 | 236, 400, 297, 278 | 400 |
  | and the register file's read data | 126 | 168, 166, 168, 142 | 168 |
  | and the EX operands instead | 124 | 134, 133, 155, 136 | 155 (76 s) |

- So the writable counters made the check harder in every order (1.06 to 1.8
  times), but the order alone moves it further: either core can miss 300 s on
  an unlucky one.
- The smoke now runs it with mcycle, minstret, ex_a and ex_b free
  (formal/rv32p/liveness_ch0.cut.ys, which says why a pass still holds for
  the real core). The full matrix keeps the whole core; it has no time limit
  of its own, there or in takibi's hardware_publish.sh, so an unlucky order
  costs time there and cannot fail a publish.
- `rv32p-cut-negative` (in formal-rv32): with the cut the planted hang and the
  planted interrupt bug still fail, and a renamed or no longer registered
  mcycle or ex_a stops the check.
- The smoke took 191 s of its 300 s (load 14.6 at the end) with liveness_ch0
  at 51 s. No single check bounds it now: 1890 solver seconds share ten slots,
  most of them the instruction checks of both cores.
- Formal files only; the generated Verilog is unchanged.

## 2026-12-22: mcu_i9 from 40 to 50 MHz (takibi#2001)

- One path limited every nextpnr seed: commit-stage decode, CSR read and
  trap decision -> forward -> branch -> redirect -> fetch queue (B-0077).
  Forwarding only the c_result register and registering the decoded bits
  and forwarding matches removed it without a new stage. mcu_i9 now also
  passes --placer-heap-timingweight 30, as soc_i9 does.
- 10 seeds, median (min-max): 42.48 (40.96-44.14) -> 59.40 (52.14-60.57) MHz;
  5276 -> 4525 TRELLIS_COMB. MAX_LC stays 5400.
- Board, 50 MHz: CoreMark 88.55 -> 110.69 (2.2138 per MHz, CPI 1.559, both
  unchanged); Dhrystone 24.83 -> 31.03 DMIPS (458,522 cycles for 500 runs,
  unchanged). Both gain 25%, the clock ratio.
- CoreMark runs 1400 iterations now: 1100 would take 9.9 s at 50 MHz, and
  the rules need 10 s.

## 2026-12-22: CoreMark on mcu_i9, the 40 MHz baseline (#75 step 1)

- CoreMark beside Dhrystone: bench/coremark fetches eembc/coremark at
  96a71e47 (checksums verified before every build, not committed) and has our
  own port layer. `make coremark-sim` (in make ci) checks CRCs and CPI in
  Cyclesim; `make -C designs/mcu_i9 coremark-check` runs Dhrystone and
  CoreMark on the board from one placed and routed design.
- Board, 40 MHz, GCC 15.2.0 -O2: CoreMark 88.55, CoreMark/MHz 2.214, CPI
  1.559; Dhrystone 0.621 DMIPS/MHz, 24.83 DMIPS, CPI 1.667. Both seed sets
  validated (12.4 s each). takibi#2001 compares with these.
- Simulation and board give the same CPI to three decimals.
- The first board run's check missed the first UART line behind a NUL byte
  (B-0075).

## 2026-12-22: writable mcycle/minstret; mcu_i9 MAX_LC 5000 -> 5400 (takibi#1982)

- The cores now write mcycle and minstret without S-mode too, as the
  privileged specification requires (B-0074). The pipeline gains write
  muxes on two 64-bit counters.
- mcu_i9, pinned toolchain, default seed: 4879 -> 5276 TRELLIS_COMB,
  41.32 -> 43.22 MHz against 40 MHz (one placement each, so the fmax
  difference is not a gain), 32 DP16KD unchanged.
- 5276 exceeds the old MAX_LC of 5000. The maintainer raised it to 5400
  rather than leave the counters read-only on the MCU; it stays a check on
  growth (12% of the LFE5U-45F used), not a device limit.

## 2026-12-22: every many-core make step under takibi's vCPU lease (takibi#1991)

- With TAKIBI_VCPU_LEASE_RUN set, cdc-sim, dvi-x2-sim and fmax-seeds hold
  the lease as the formal smoke and matrix already did (takibi#1984,
  #1985), and each runs as many jobs as it holds. Without it nothing
  changes (B-0073).
- The lease is min(12, nproc/2): takibi grants a worker at most half the
  host, so the fixed 12 was refused on a host with fewer than 24 CPUs. The
  smoke's solver pool shrinks with it; its 300 s budget does not grow, so a
  small host may miss it.

## 2026-12-20: soc_i9 placer timing weight; OSS CAD Suite trial (takibi#1692)

- soc_i9's PNR passes --placer-heap-timingweight 30 (default 10).
- soc_i9 FB=1, 10 nextpnr seeds each, median (min-max) of the 50 MHz core
  clock: OSS CAD Suite 2026-10-28 54.81 (51.18-55.65), with the flag
  55.54 (54.56-57.55); 2026-12-19 52.90 (49.44-55.15), with the flag
  54.18 (51.78-58.07). The 10% goal (55 MHz) is met only with the flag on
  the pinned suite, by a thin margin.
- The pin stays at 2026-10-28: 2026-12-19's Verilator 5.055 aborts every
  hardcaml_verilator simulation (B-0071). Its Yosys 0.72 also adds area:
  soc_i9 FB=1 10618 -> 11047 TRELLIS_COMB.

## 2026-12-17: soc_i9 HARTS=2 FB=1 budget, fmax seed timeout (#60, #59)

- MAX_LC for soc_i9 HARTS=2 FB=1 is 19000: #58 measured 16881
  TRELLIS_COMB and 94 DP16KD (unchanged EXPECT_BRAM) on 2026-12-17; the
  old HARTS=2 budget of 16000 would have failed the build (B-0067).
- Each fmax-seed run is bounded by FMAX_SEED_TIMEOUT (default 3600 s); a
  seed that hits it is recorded as "did not converge" in
  seed<n>/result and contributes no fmax (B-0068; #58's HARTS=2 seed 5
  routed for about 3 h).
- scripts/pnr_seeds.sh bounds each build run by PNR_TIMEOUT (default
  3600 s) through the same helper, scripts/pnr_bounded.sh; a run that
  hits it is treated as a timing miss and the next seed is tried
  (B-0069, #63).

## 2026-12-17: cdc-timing, the crossings on the routed design (#46 slice 2)

- What nextpnr-ecp5 0.11 can constrain: clock periods only. It does not
  relate two outputs of one PLL, and its SDC reader takes create_clock
  and a set_false_path that it ignores. So every path between two clocks
  is an unconstrained "cross-domain path", including soc_i9 FB=1's
  related pixel (25 MHz CLKOS) -> bit (125 MHz CLKOP) path, which slice 1
  had listed as "timed by place and route" (B-0065).
- make cdc-timing (in ci): pnr_seeds.sh keeps nextpnr's --report; the
  structural check's clock pairs must each be a cross-domain path there
  within the shorter clock period (related: the missing setup check;
  synchronised: a datapath-only maximum delay), and nextpnr must report
  no other. soc_i9 FB=1, the kept placement at 1274114: system -> pixel 1.23 ns of
  20, pixel -> system 1.24 ns of 20, pixel -> bit 1.77 ns of 8. mcu_i9,
  dvi_i9, jtag_i9 and plain soc_i9 have no clock-to-clock path.
- Not covered: clock-network skew and hold on the related pair; I/O
  paths (listed only, nextpnr takes no I/O timing).

## 2026-12-12: soc_i9 sim --fb (takibi #1628 work item 3)

- designs/soc_i9/sim/main.exe --fb builds the SoC with the framebuffer for
  takibi's bare driver test: the pixel and bit clocks toggle with the
  system clock (one rate in Verilator), so STATUS.FRAME advances every
  420000 cycles. Soc_harness.run takes ?framebuffer.
- Fb_contract's Takibi rendering: constants are `const` (usable in
  refinement bounds), plus FB_MEM_WINDOW_BYTES and io struct FbMem (the
  16 MiB pixel window). takibi's bare driver test passes on the --fb sim.

## 2026-12-12: framebuffer S2 and S3 (takibi #1628)

- S2: make fb-sim runs the generated framebuffer Verilog in Icarus with
  the SoC clock at 50 MHz and the pixel clock at 125 MHz (ip/fb/sim:
  tb_fb.v drives the bus and records the lanes, fb_sim.exe decodes them
  with Dvi_bench): frame 0 black and frame 1 the image, 307200 pixels
  each, 0 errors; the flipped nibble order gives 288122 errors. 2.5 min.
- FB=1 for designs/soc_i9: a second EHXPLLL (125 MHz), the lanes through
  ODDRX1F on the HDMI pins (colorlight_i9_fb.lpf, `define FB in
  rtl/top.v). B-0059: the first FB=1 generation failed (dvi_tx port name
  clash under hierarchy); fixed, with a hierarchical elaboration test.
- S3 with FB=1 (pinned toolchain): 94 DP16KD (estimate was 94), 2
  EHXPLLL, 10827 TRELLIS_COMB; timing fails: 45.68 MHz system (50), 59.18
  MHz pixel (125), both through the 19-block BRAM output mux (B-0060,
  open at first). Fixed the same day: Dvi_tx's new `Clock pixel domain
  puts the pixel logic on a real 25 MHz clock (CLKOS of the bit-clock
  PLL) with only the shift registers at 125 MHz; the pixel memory is
  explicit 2048-word blocks with registered outputs and a registered
  block mux; CPU reads of it take one more cycle. FB=1: system 50.41 MHz,
  pixel 82.54 MHz, bit 283.93 MHz, 94 DP16KD, 10511 TRELLIS_COMB. S2
  (make fb-sim) now runs three clocks (50, 25, 125 MHz) and still decodes
  both frames with 0 errors. FB=0 soc_i9 unchanged (18 DP16KD, 54.31
  MHz), dvi_i9 unchanged (181 MHz).

## 2026-12-11: framebuffer with palette and DVI scanout (takibi #1628, stage 1)

- New ip/fb: Fb_contract (region bases, register offsets, fields, reset
  values, format codes; the RTL decodes from it), Framebuffer (four
  byte-lane RAMs of 38400 words, a CPU port on the SoC clock and a read
  port on the 125 MHz pixel clock; CTRL and PALETTE shadowed and copied
  at the start of vertical blank under a two-flop req/ack toggle; STATUS
  back through two flops, the frame counter in Gray code), Fb_model (the
  reference picture), and bin/contract.exe, which prints the contract as
  a Takibi source file (maintainer decision D60 Q2 (b) in takibi).
- Soc_top.Config.framebuffer (default false; soc_i9 keeps it off): fb at
  0x3000_0000 and its registers at 0x3100_0000, new ports pixel_clock,
  pixel_clear, dvi_d0, dvi_d1 (unused and zero without it).
- The pixel pipeline fits in Dvi_tx's five clocks per pixel: address,
  word -> nibble, palette colour, sampled in the fifth clock; Dvi_tx is
  unchanged. The Dvi bench's capture now takes ports (capture_ports) so a
  design embedding Dvi_tx can reuse it.
- S1: contract consistency and its Takibi rendering (expect test);
  register block (reset values, RO writes and partial writes ignored,
  palette round trip); pixel memory words, halfwords, bytes and an
  out-of-range write; four 640x480 frames decoded from the TMDS lanes
  against Fb_model (frame 0 black before the first blank, frame 1 the
  image, a palette write in the middle of frame 1 seen only from frame 2,
  CTRL.TEST in frame 2 giving colour bars in frame 3): 0 errors in every
  frame, STATUS.FRAME 4. Negative test: the same capture against the model
  with the nibble order flipped is rejected. SoC test: the core reads
  "TFB" from ID, writes and reads back pixel bytes and CTRL.
- No defect met at S0/S1 in this slice. Not done yet: S2 (Verilator, real
  50/125 MHz ratio), S3 (EXPECT_BRAM with FB=1, Fmax), a board top.

## 2026-12-10: DVI 640x480@60 test pattern on the i9 HDMI port (takibi #1640)

- New ip/dvi: TMDS encoder (two pipeline stages, pixel enable), an OCaml
  reference model written from the DVI 1.0 flow chart, raster timing,
  colour bars and a transmitter that loads four 10-bit shift registers
  every fifth clock and sends two bits per clock through ODDRX1F. One
  clock domain: 125 MHz from the PLL, pixel clock exactly 25 MHz
  (59.5 Hz frames); the TMDS clock lane is the symbol 0000011111.
- designs/dvi_i9: board top, pins G19/H20, E20/F19, C20/D19, J19/K19
  (blue, green, red, clock) from wuxx/Colorlight-FPGA-Projects 5042201f
  (i5-v6.0 HDMI block), each pair as two LVCMOS33 pins in opposite phase.
- S1: encoder equals the model over 100k random inputs with random
  enables; model round-trips all bytes through a receiver decoder with
  |cnt| <= 8; 640x480 raster (800x525, hsync 96 at x=656, vsync 2 lines at
  y=490); end-to-end decode of all four lanes for a tiny mode and a full
  640x480 frame (307200 pixels, no errors). Negative tests for both
  comparisons. Two bench defects (B-0056, B-0057).
- S3, pinned toolchain: 425 TRELLIS_COMB, no DP16KD, Fmax 181 MHz at a
  125 MHz target.

## 2026-12-03: enable BusyBox multi-call dispatch (#34)

- Enabled CONFIG_BUSYBOX so the bare command prints usage and dispatches
  applets (B-0055). The model checks the banner, --list, and
  busybox cat /proc/meminfo before checking shell respawn.
- The stripped binary grew by 808 bytes to 252,144 bytes. The kernel
  image stayed at 2,334,772 bytes. Rebuilt the i9 flash image.

## 2026-12-03: OSS verification pilots (#35)

- Seed 5 exercised all four cache write bins in 5,000 transactions.
  Full writes hit/missed 230/654 times, partial writes 201/581 times,
  and reads revisited conflict-evicted lines 2,529 times. The full SoC
  unit-test directory took about 2.5 s on a warm build.
- EQY proved the UART RTL equivalent to a generic Yosys netlist after
  synchronous reset in about one second (ABC PDR). A changed baud divisor
  produced a counterexample. Grouping ready and tx avoided an invalid
  partition abstraction (B-0054).
- The Verilator UART assertions passed and rejected a suppressed start bit.
  The existing SymbiYosys arbiter proof, cover check, and negative case
  now run under make ci.

## 2026-12-03: minimal BusyBox UART console on the i9 (#34)

- Added opt-in BusyBox images and a golden-model boot test. BusyBox init
  uses static console nodes, mounts procfs, and respawns a root ash login
  shell on ttyS0. The pinned bare-metal GCC builds soft-float musl and
  links BusyBox with static CRT objects for RV32IMA.
- Legacy PTY registration exhausted early boot memory (B-0052). The
  BusyBox kernel disables legacy PTYs. Linux UAPI headers enable the init
  serial console probe (B-0053).
- BusyBox is 251,336 bytes stripped. The kernel with initramfs is
  2,334,772 bytes, versus 2,211,896 bytes for the benchmark REPL image.
  The golden model reports 5,360 KiB available at boot and 3,972 KiB
  MemAvailable with the root shell running. Procfs and shell respawn
  passed on the model, and the REPL still answers its help command.
- S4: backed up the i9 SPI flash, then wrote the 4,497,460-byte BusyBox
  flash image via DAPLink. The board reported 5,360 KiB available at boot
  and 3,816 KiB MemAvailable from ash. UART command execution, shell
  respawn, and UID 0 passed.

## 2026-11-26: readable shell substitutions in the Takibi slide theme

- Fixed `docs/talks/theme/takibi.css`: highlight.js marks a command
  substitution inside a double-quoted shell string as `hljs-subst`, and
  the imported Marp default theme colored it #1f2328 for a light
  background. On the Takibi code background (#111936) that was a 1.09:1
  contrast ratio, so `$(opam env ...)` disappeared. The theme now uses
  the amber literal color #ffc16c (10.77:1).
- Rebuilt the 2026-11-28 deck and rendered all 9 slides to PNG with
  Marp; the quoted `eval` line is readable again.
- Translated the 2026-11-28 deck to English and replaced the Unicode
  waveterm drawing with an ASCII redrawing, following the repository's
  ASCII-only policy.

## 2026-11-23: verification workflow audit

- Checked simulator and verification paths against upstream documentation,
  including Veryl's native simulator, CIRCT Arcilator and XLS proc tests.
- Linked first-discovery examples to the actual checks in BUGS.md. Separated
  local iteration costs from cross-tool performance claims and documented
  that the B-0041 regression runs through `make riscv-tests`.

## 2026-11-17: defect ledger audit for the RTL study-group LT

- Drafted 12 English Marp slides for RTL Meetup (19) on 2026-11-21,
  with one slide per verification stage and questions for expert feedback.
- Added shared Marp build targets, the Takibi theme and icon assets, and
  a presentation pace timer. Linked the talk and build commands in README.

- Recounted B-0001..B-0051 by first observed stage and recorded class.
  S0: 3, S0f: 1, S1: 28, S2: 0, S2b: 2, S2n: 3, S3: 10, S4: 4.
- Normalized B-0016's historical "S2 board-sim" label to S2b. Replaced
  the stale summary and its no-functional-defects claim; marked the
  first-16-entry analysis as historical. All 51 entries count once.
- The cheap stages first exposed 32/51 recorded defects, including
  verification infrastructure; this is not an RTL coverage measurement.

## 2026-11-06: two cores, Linux SMP on the i9 (#9), formal proofs (S0f)

- Speed (#23, evaluated): answering cache read hits in the tag-compare
  cycle (one cycle less per access) put block RAM -> hit -> bus rvalid ->
  core state on the critical path: 44.1 MHz with two cores (52 before).
  About 15-20% fewer cycles for 12% lower clock, and in the way of a
  faster clock: not kept.

- Maintainer decisions: Linux SMP, a shared cache (coherent by
  construction; for the kernel all three schemes look the same), the
  multi-cycle core (S/U, Sv32); the pipeline gets S-mode later.
- Model: harts with shared RAM, reservations lost on other harts'
  stores, CLINT/PLIC per hart; boot ROM with SBI IPI and RFENCE, spinwait
  boot, mailboxes in the top 4 KiB of RAM (also with one hart). Linux SMP
  on the model: 'smp: Brought up 1 node, 2 CPUs'.
- Hardware: Soc_top ~harts:2, a bus bridge per core and Soc.Arbiter (one
  transaction at a time, AMO lock, SC writes first, snoops, sc_block).
  14358 TRELLIS_COMB, 18 DP16KD, 52.0 MHz.
- New stage S0f (make formal): SymbiYosys proves by k-induction on the
  generated Verilog that no other write is granted between an SC's
  decision and its write, that the AMO lock excludes the other core, one
  transaction at a time. It found B-0048 (an SC deciding while the other
  core's AMO held the lock) before the two-core SoC had ever run.
- Two-core lockstep in Cyclesim (test_smp.ml: LR/SC and AMOs on one
  counter): B-0049 (node-level loop), B-0050 (bench).
- Board: Linux 6.18 SMP boots to the REPL with 2 CPUs ('SBI IPI extension
  detected', 'smp: Brought up 1 node, 2 CPUs'). Dhrystone per core 0.143
  DMIPS/MHz (0.203 with one core: the cores share the cache and bus).

## 2026-11-05 (2): the pipelined core (#4), DMIPS on the i9 (#23)

- Rv32.Pipeline: IF, ID, EX, commit; branches predicted not taken
  (resolved in EX, 2 bubbles); all side effects in the commit stage
  (memory, CSRs, traps, interrupts taken there before an instruction
  starts); register file in distributed RAM (asynchronous reads), C->ID
  and C->EX forwarding, a load-use bubble (load data is not forwarded to
  the ALU: timing). Machine mode, M, A, Zifencei; separate instruction and
  data ports (true dual-port BRAM in the MCU).
- Verification: random lockstep suites (ALU/branches/memory; CSRs, M, A,
  traps and interrupts; with random wait states on both ports): 0
  failures after B-0047 (stale fetch after two redirects, wait states
  only). riscv-tests rv32ui/um/ua/mi on the pipeline: 71/71 (mcsr,
  instret_overflow, breakpoint skipped: M-mode configuration, as the model).
  MCU firmware (echo, Dhrystone, interrupts) and the ECP5 netlist stage
  in lockstep.
- i9 MCU now uses it: Dhrystone CPI 2.69 -> 1.67 (0.621 DMIPS/MHz on the
  board). Fmax 54.5 -> 40.8 MHz (critical: commit-stage completion ->
  EX/ID advance -> fetch queue), so the PLL runs at 40 MHz: 24.8 DMIPS
  instead of 19.3 (+29%). 4698 TRELLIS_COMB (MAX_LC raised to 5000).
- #23: the barrel shifter for the MCU (CPI 2.69 -> 2.67, +449 LUTs) is
  off; the pipeline at 40 MHz is the better DMIPS trade-off. The Linux
  SoC keeps the multi-cycle core (Sv32, S-mode) for now.

## 2026-11-05: Linux L2-L7 in hardware, the SoC on the i9 at 50 MHz (#21)

- Board: the Colorlight i9 arrived; the MCU loads over the ext board's
  DAPLink from the devcontainer (`make i9-prog`), Dhrystone prints 0.385
  DMIPS/MHz on hardware as in simulation. I9_TTY now uses the DAPLink's
  by-id link (a Raspberry Pi Debug Probe is ttyACM0 here).
- L2/L3 (#6): S/U modes, delegation, S-mode CSRs, SRET, Sstc, counter
  enables, Sv32 with I/D TLBs (8 entries, direct mapped) and a page-table
  walker (Svade; faults are decided on the PTE in memory). riscv-tests on
  the core in lockstep: 139/139 (p and v environments, rv32mi, rv32si).
  Random lockstep suites: S/U (test_smode.ml) and Sv32 under random page
  tables (test_mmu.ml), 0 failures. No RTL defect in the MMU reached
  lockstep; the random tests' own defects were B-0027..B-0030, B-0032..34.
- L4 (#26): request/ready + rvalid bus with wait states; block RAM keeps
  the old cycle counts (MCU CPI unchanged); every random suite and the
  riscv-tests on the core also run with random wait states.
- L5 (#7): SDRAM controller (EM638325, RMW for partial writes since DQM is
  tied low) and a command-level SDRAM model with the datasheet timing;
  B-0035 (command register reset to MODE REGISTER SET) found by the model.
- L6 (#27): SPI flash window with streaming of sequential words (64
  cycles per word); W25Q64 model. B-0039 (byte addresses) found by the SoC
  lockstep.
- L7 (#28): CLINT, PLIC and a 16550 with 16-byte FIFOs; CLINT and PLIC
  equal to the L0 models under random traffic.
- SoC (ip/soc/src/soc_top.ml) with a board-level Cyclesim harness (SDRAM,
  flash and serial-line models around it, the core in lockstep):
  memories, UART, timer and PLIC interrupts.
- designs/soc_i9: the SoC on the board (hand-written Verilog shell for the
  SDRAM DQ pins and USRMCLK). Timing went from 34.3 to 50.6 MHz (B-0043:
  bus request register, delayed minstret increment, a Mem state for
  memory instructions with S-mode, registered PTEs). 7432 TRELLIS_COMB,
  1 DP16KD (boot ROM). The flash image (bitstream, DTB, kernel) is one
  file written by `make soc-i9-flash`.
- Board (S4): the memtest boot ROM passed 8 MiB SDRAM passes with the
  default I/O timing (inverted SDRAM clock, CAS latency 2, falling-edge
  capture) and read the factory data in the flash correctly. With the
  flash image written (`--unprotect-flash` needed: the flash came
  block-protected; the original contents were dumped first), **Linux 6.18
  boots on the board to the REPL** and answers help/echo/uptime/bench:
  `bench syscall 1000` 73 ms (73 us per call), `bench memcpy 64` 64 ms,
  without caches. No defect was found first on the board.
- JTAG (#10): `openFPGALoader --detect` and OpenOCD reach the ECP5 TAP
  through the DAPLink (IDCODE 0x41112043). OpenOCD needs
  LD_PRELOAD=libhidapi-libusb (no /dev/hidraw in the devcontainer).
  designs/jtag_i9: a 32-bit register behind JTAGG's ER1 (IR 0x32), read
  and written with irscan/drscan at 1 MHz. The first version read
  corrupted words: JTAGG registers TDI and samples TDO on the falling
  edge (B-0044, the first defect found on the i9); fixed as LiteX does.
- REPL (#24): cycles from rdtime (Linux allows only time in U-mode),
  bench sleep for the timer wake-up latency, bench dhrystone (riscv-tests'
  Dhrystone inside the REPL, U-mode).
- L8 (#7): a 32 KiB unified write-through cache with SDRAM line reads
  (18 DP16KD). It exposed B-0046 on the board (SDRAM data sampled one
  cycle late; single reads had worked by bus hold). Barrel shifter in the
  SoC's core (+374 LUTs); for the i9 MCU it gave CPI 2.69 -> 2.67 for +449
  LUTs and stays off there (#23).
- L9 (#29): Linux boots to the REPL on the SoC RTL in Verilator with the
  board models, every instruction in lockstep: 39.2M instructions, 369M
  cycles (7.4 s at 50 MHz) with the cache, 574M cycles (11.5 s) without;
  about 25 to 37 minutes at 0.25 Mcycles/s.
- Board, Linux with cache and barrel shifter (U-mode, rdtime x 50):
  Dhrystone 0.203 DMIPS/MHz (2791 cycles/run, 10.2 DMIPS at 50 MHz),
  syscall 1770 cycles, memcpy 98 cycles/word, 1 ms sleep +3 ms latency.
  Without the cache: syscall 73 ms/1000, memcpy 64 KiB in 64 ms.
- Testing: most defects of the day were found at S1 (models, lockstep,
  riscv-tests); S3 found the Fmax and naming problems; Verilog generation
  found a port named `time` (B-0031, now an S1 test).

## 2026-10-29: M and A extensions in the core (#5, Linux L1)

- Decoder: M, A, FENCE.I behind flags; checked against the model on 1.67M
  words (all A funct5 codes with aq/rl now in the exhaustive part).
- Core: multiply in one extra cycle (33 x 33 product registered, 4
  MULT18X18D on the ECP5), restoring divide (32 cycles), LR as a load
  with a reservation, SC in Execute, AMO read / register / write. Core
  ~reset_pc for tests linked at 0x8000_0000.
- Checks: random lockstep with M/A and random interrupts (0 failures),
  riscv-arch-test M 8/8 on the core, riscv-tests rv32ui/um/ua 59/59 on the
  core in lockstep with the model. testlib/netlist: MULT18X18D model,
  checked against RTL (3000 random products, 0 mismatches).
- B-0024 (S3): the one-cycle AMO read-modify-write missed 50 MHz (45.6
  MHz); fixed with an extra state, 52.8 MHz.
- i9: 3981 TRELLIS_COMB (budget 4500), Dhrystone 0.385 DMIPS/MHz (19.3
  DMIPS at 50 MHz), CPI 2.69.

## 2026-10-29: Linux plan (#21) and L0 on the golden model (#25)

- Maintainer decisions for #21: MMU (Sv32, S-mode Linux), own M-mode boot
  stub instead of OpenSBI, UART with interrupts (16550 + PLIC), DTB at a
  fixed offset in the flash read in place, no XIP, a C REPL as the only
  user program (shared with Takibi for benchmarks). Child issues #24-#29;
  closed #13, #15, #17.
- rv32_model: M, A, Zifencei, S/U modes with delegation, S-mode CSRs,
  SRET, SFENCE.VMA, Sstc, counter enables, Sv32 with Svade, PMP/trigger
  CSRs reading zero, RAM at a configurable base. Behaviour without the new
  flags unchanged (all core lockstep suites pass).
- Independent checks: riscv-arch-test M 8/8 on the model; riscv-tests
  139/139 on the model (rv32ui/um/ua in p and v environments, rv32mi,
  rv32si; ma_data and pmpaddr skipped with reasons).
- Toolchain: Linux 6.18.59 LTS and Bootlin riscv32 musl GCC 15.3.0 pinned
  (the bare-metal xPack GCC cannot link the kernel's vDSO); flex, bison,
  bc, cpio from apt.
- models/soc_model: Soc_map (single source for the memory map), CLINT,
  PLIC, 16550 models, device tree and C header generated from it.
  sw/linux/boot: 316-byte boot ROM with the M-mode stub; sw/repl: 9.8 KB
  REPL on nolibc.
- Result (`make linux-model`, in CI): the model boots Linux to the REPL and
  the REPL answers. Every L0 question answered: SBI base + Sstc is
  enough; the DTB in the flash window works; Svade works; a Linux GCC is
  needed for the kernel; the boot to init takes 30.6M instructions
  (35M with five REPL commands), the kernel 2.2 MB, 5.5 MB of 8 MB RAM
  free. The model runs at about 4 MIPS (boot to the REPL in 9 s).

## 2026-10-29: i9 system clock 50 MHz from the PLL

- The maintainer asked to measure performance as DMIPS (CPI x Fmax) and to
  optimise later (#23); for now the i9 runs at 50 MHz, below the
  estimated Fmax of 54 MHz.
- designs/mcu_i9/src/pll.ml: EHXPLLL with dividers searched for the target
  (same as ecppll for 50 MHz: CLKI 1, CLKFB 2, CLKOP 12). The MCU is held
  in reset until the synchronised LOCK and the start-up hold. One setting
  (Mcu_i9.clock_mhz) drives the PLL, nextpnr (`main.exe clock-mhz`), the
  UART divider, the hold and the testbenches. EXPERIMENT=no-pll runs from
  the 25 MHz pin.
- Checked: a target above Fmax fails the build (70 MHz: "FAIL at 70.00
  MHz", make exits with an error).
- Icarus board-sim: behavioural EHXPLLL stand-in (tb_cells.v, lock after
  50 us). Netlist stage: EHXPLLL as CLKOP = CLKI, locked (one clock).
- i9: 54.07 MHz estimated at 50, 2798 TRELLIS_COMB; Dhrystone 0.370
  DMIPS/MHz = 18.5 DMIPS. The i9 netlist stage now takes about 2 minutes
  (the hold is twice as many cycles).

## 2026-10-29: fetch overlap (#4, step 2)

- Core ~fetch_overlap: an instruction that does not use the memory bus
  fetches its successor in Execute at the exact next pc and goes on to
  Decode; not after CSR/MRET, not when an interrupt is due. The `fetch`
  output marks the boundary where the interrupt decision is made, and
  the benches sample irq there.
- Lockstep (random programs with and without random interrupts, directed
  interrupt tests, riscv-arch-test 37/37, the i9 netlist stages) passed
  on the first run; no defect.
- i9 Dhrystone: CPI 3.26 -> 2.64, 1535 cycles/run, 0.370 DMIPS/MHz
  (9.3 DMIPS at 25 MHz). 2874 TRELLIS_COMB, 53.8 MHz. iCEstick unchanged.

## 2026-10-29: post-synthesis stage for the ECP5 (S2n); B-0022, B-0023

- docs/WORKFLOW.md and BUGS.md stage tables brought up to date (S2b was
  missing in BUGS.md; S2n and S4 now name both boards).
- testlib/netlist: ECP5 cell models (LUT4, PFUMX, L6MUX21, CCU2C,
  TRELLIS_FF, TRELLIS_DPR16X4, DP16KD). Yosys has no DP16KD model, so the
  cell test also reads back initial contents in every width; that found
  B-0022 in our own model (narrow modes skip array bit 8).
- i9 MCU netlist (2260 LUT4, 32 DP16KD): interrupt test in lockstep,
  60k instructions, 342 interrupts, about 30 s (`make netlist-sim`).
- i9 top netlist, full start-up hold, firmware only in DP16KD INITVAL
  (`make netlist-sim-i9`, about 65 s, in CI). It found B-0023: Yosys had
  mapped the hold counter's msb to a flip-flop that powers up as 1, so
  the i9 would have skipped the B-0014 hold. Fix: the generator states
  power-up 0 for every register without a reset. First byte now at
  21.2 ms. i9 2688 TRELLIS_COMB.
- Issue #22 filed: clock-domain-crossing plan for the Ethernet MAC
  (RGMII); #19 got an addendum.

## 2026-10-29: dual register-file read (#4, step 1)

- Core ~dual_read: a second register-file copy, read in Decode together
  with the first, removes the Read_rs2 state. On in the i9 configuration,
  off on the iCEstick (frozen, 1122 LCs unchanged).
- Lockstep: the random suites (with and without Zicsr and random
  interrupts) and riscv-arch-test (37/37) also run on the dual-read core;
  all passed on the first run, no defect.
- Dhrystone on the i9 (pinned GCC 15.2, rv32i_zicsr): CPI 4.26 -> 3.26,
  1898 cycles/run, 0.299 DMIPS/MHz (7.5 DMIPS at 25 MHz). Area 2516 ->
  2766 TRELLIS_COMB (budget raised to 3200), 57.0 MHz.

## 2026-10-29: Zicsr, traps and interrupts in hardware (#3)

- The maintainer froze the iCEstick (full); new features go to the ECP5
  only. The board check of the 21.8 ms start-up hold (B-0017) passed.
- Decoder: CSR, MRET, WFI behind ~zicsr; 362k words per configuration
  agree with the model.
- Core ~zicsr: M-mode CSRs as in rv32_model, mcycle/minstret, trap entry
  once mtvec <> 0, MRET, interrupts in Fetch (external > software >
  timer). Lockstep takes mip and the counters from the hardware, injects
  interrupts where the core took them and checks priority and missed
  interrupts (negative tests). Random programs with CSR accesses and
  random interrupts: 600 programs, 87k instructions, 2696 interrupts, 0
  failures.
- MCU Config.zicsr (i9): IRQ_ENABLE (UART RX/TX -> MEIP), MSIP, 64-bit
  MTIME/MTIMECMP (MTIP); sw/irq exercises every source in lockstep;
  Dhrystone reads mcycle/minstret (CPI 4.26). MMIO CYCLE/INSTRET dropped
  on the i9.
- Area (pinned toolchain): i9 1438 -> 2516 TRELLIS_COMB (budget 2800),
  60.3 MHz; iCEstick 1122 LCs (Zicsr off).
- Defects: B-0019 (S0), B-0020, B-0021 (S1).

## 2026-10-29: pinned toolchain (#11, #12)

- toolchain/: OSS CAD Suite 2026-10-28 (Yosys 0.70+255, nextpnr 0.11.1+83,
  Icarus 14 devel, Verilator 5.053 devel, z3 4.15.5), xPack
  riscv-none-elf-gcc 15.2.0-1 (multilibs rv32e, rv32i, rv32im), and the
  127 opam packages (hardcaml v0.17.1) with exact versions.
- scripts/toolchain.sh installs them under ~/.takibi-hardware (bind mount
  in the devcontainer, actions/cache in CI keyed by each pin, the same
  script in cloud sessions); `check` fails on unpinned tools (selftest).
  apt no longer installs EDA tools or the cross compiler.
- scripts/with-toolchain.sh DATE|pinned|system runs any command with
  another OSS CAD Suite, building into build-<toolchain>/, to tell tool
  defects from ours.
- New reference numbers (pinned toolchain): iCEstick MCU 1143 LCs (1110 on
  Yosys 0.33), 46.0 MHz; hello 115 LCs (113); i9 58.4 MHz; Dhrystone CPI
  4.27 (4.25 with gcc 13). B-0018: the netlist reader had to skip Yosys
  0.70's $scopeinfo cells.

## 2026-10-29: three-stage simulation survey (#19), post-synthesis stage (#20)

- Survey of the article on RTL / post-synthesis / post-route simulation:
  RTL was covered (S1, S2, S2b), post-synthesis was missing, post-route
  delay simulation adds nothing over nextpnr's STA for this design.
- Readable Verilog: intermediate signals named with let%hw / let%hw_var /
  apply_names in the UART, hello, core and MCU. Anonymous wires: mcu
  745 -> 695, hello 116 -> 109; LCs unchanged. Full_path naming rejected
  (redundant prefixes in non-flattened modules), auto_label_hierarchical_
  ports has no effect without flattening.
- S2n (`make netlist-sim`): Yosys netlist read back with
  hardcaml_of_verilog, iCE40 cells modelled in OCaml (testlib/netlist).
  The MCU lockstep bench passes on the netlist (46,207 instructions,
  200k cycles in 13 s); the iCEstick top netlist boots from BRAM INIT and
  echoes at pin level (12 s). An Icarus gate-level run of the same netlist
  was too slow for the gate. Negative tests: inverted LUTs fail both the
  cell test and the MCU run.
- B-0017: the start-up hold was 10.9 ms, not the documented >= 20 ms
  (counter one bit short since 80f33cd). Fixed (21.8 ms at 12 MHz), S1
  test added. iCEstick 1110 LCs.

## 2026-10-29: riscv-arch-test (#17)

- bench/arch_test: riscv-arch-test 2.7.4 (the last release that ships
  reference signatures, produced by independent simulators) fetched on
  demand; our model_test.h ends tests with EBREAK, no trap handler (no
  CSRs yet). The runner executes each test on the core in Cyclesim in
  lockstep with rv32_model and compares the signature with the reference.
- Result: 37/37 RV32I tests pass (about 5 s); jalr-01 is skipped because
  it does not assemble with current binutils (`la x0, 5b`). This is the
  first check of the core and the golden model against an oracle that is
  not ours. No defect found.
- Not covered yet: RV32E (the 3.x tests have no shipped references; they
  could be run against our model only), tests needing traps (#3).

## 2026-10-29: i9 bring-up preparation (#16)

- Issues filed: toolchain pinning and checks (#11-#15, to be done in a
  later session with persistent storage), i9 bring-up (#16),
  riscv-arch-test (#17).
- Mcu.Startup: the start-up reset hold (about 20 ms at any clock,
  EXPERIMENT=no-hold) shared by both board tops.
- i9 top: reset hold; the single LED shows slow blink (not started),
  steady (firmware started, set by crt0), fast blink (core halted).
- i9 board simulation (Dhrystone 50 runs, pin-level UART) passes; it takes
  about 2 minutes in Icarus, so it runs in `make ci` and before
  `make i9-prog`, not in `make`.
- docs/BRINGUP_I9.md: checklist for the first board session.

## 2026-10-28 (late night): B-0014 root cause by ablation

- On the board: EXPERIMENT=no-hold fails (no output), EXPERIMENT=
  no-regfile-init works. The cause is starting the core 1.25 us after
  configuration; the 22 ms reset hold fixes it. S4-only: board-sim passes
  without the hold.
- Lesson recorded in AGENTS.md: change one thing per board experiment or
  provide an ablation switch; here the switch made a second round trip to
  the board enough.

## 2026-10-28 (night): board works; audit of all defects

- The diagnostic build (80f33cd) works on the iCEstick: banner, echo and
  upper-cased lines. designs/hello also works, so pins and port were
  never the problem.
- Audit (BUGS.md, "Analysis"): no functional RTL defect has escaped the
  cheap stages; the one board-only defect is about power-up state, the
  class two-state Cyclesim hides by construction. Two changes were made
  at once, so the root cause of B-0014 is still to be decided by an
  ablation on the board (EXPERIMENT=no-hold / no-regfile-init).
- The maintainer's build log showed 1139 LCs (over budget) yet flashed:
  `prog` now requires all S3 checks; tool versions are recorded per build
  (B-0015).

## 2026-10-28 (evening): first board test, no UART output (B-0014)

- The maintainer flashed designs/mcu onto the iCEstick: no banner, no echo.
  First S4 observation of the project.
- Added `make board-sim`: the exact generated Verilog (board top + MCU,
  firmware loaded by $readmemh) in Icarus Verilog with a pin-level UART
  model. It boots, prints the banner and echoes, so the fault is not in
  the RTL, the firmware or the RAM initialisation as simulated.
- Four-state simulation exposed two implicit assumptions about silicon:
  registers without reset start at 0 (modelled in the testbench, since
  HardCaml v0.17 cannot express initial register values) and the
  register file starts at 0 (now explicit in the generated Verilog).
- A first hypothesis (non-zero register file in the bitstream) was checked
  against the flashed .asc and rejected.
- Diagnostic build for the next board test: 22 ms reset hold after
  configuration, LEDs for heartbeat / halted / firmware progress.
- Expect tests no longer contain compiler-dependent counts (B-0013): the
  devcontainer's gcc differs from Ubuntu 24.04's.

## 2026-10-28 (later): RV32I, Colorlight i9 port, Dhrystone and comparison

Direction (maintainer): target the Colorlight i9 v7.2 (ECP5 LFE5U-45F)
instead of pico-ice; first RV32I plus a Dhrystone and area comparison with
the riscv-ice40 survey cores; pipeline, M, MMU, caches/SDRAM, Ethernet MAC
and dual core are deferred to issues.

- RV32I: the golden model, decoder and core take `base` (Rv32i | Rv32e).
  The decoder matches the model on 362k words for both; random lockstep
  passes for both (31k and 41k instructions). The register file grows
  from 16 to 32 entries at no block-RAM cost.
- ip/rv32e renamed ip/rv32; the MCU moved to ip/mcu with a Config
  (base, RAM size, baud divider, optional counters); designs/mcu and the
  new designs/mcu_i9 are thin board tops sharing ip/mcu/gen.
- Firmware: minimal libc (printf, string functions), linker scripts per
  RAM size, sw/build.sh; Dhrystone 2.2 from riscv-tests (BSD) with a
  harness reading memory-mapped CYCLE/INSTRET.
- Dhrystone runs in Cyclesim in lockstep with the model (48k instructions,
  no mismatch): 2562 cycles/run, CPI 4.25, 0.222 DMIPS/MHz.
- Colorlight i9 flow (mk/ecp5.mk): synth_ecp5, nextpnr-ecp5, ecpbram swap
  (bit-identical to direct synthesis), ecppack, openFPGALoader. 1491/43848
  LUT slots, 340 FFs, 32 DP16KD (64 KiB), 57 MHz against 25 MHz. Pins from
  wuxx/Colorlight-FPGA-Projects (clock P3, UART J17/H18 via the ext
  board's DAPLink, LED L2); not yet tried on hardware.
- Reference comparison (docs/BENCHMARKS.md): same Dhrystone binary on
  PicoRV32 and FemtoRV32 Quark in iverilog; core-only area for those and
  Hazard3. rv32 is the smallest core in LUTs; its Dhrystone score (0.222)
  sits between PicoRV32 with 1-cycle memory (0.172) / zero-wait memory
  (0.231) and FemtoRV32 Quark (0.279). The 4-cycle minimum per
  instruction (single-port register file in block RAM) is the main cost.
- Build-time finding: per-byte `initial` assignments for 64 KiB took Yosys
  5.5 minutes; `$readmemh` takes seconds (B-0012).
- Defects: B-0009..B-0012 (one resource, caught by the LC budget; the rest
  in scripts and testbenches). Again no functional RTL defect.

## 2026-10-28: RV32E MCU running C over UART (simulation and synthesis)

- Layout: reusable blocks in `ip/`, board top levels in `designs/`, golden
  models in `models/`, firmware in `sw/` (OpenTitan-style ip/top split).
- ip/uart: added a receiver (two-flop synchronizer, mid-bit sampling), a
  serial-line driver and an incremental monitor for benches, and an ASCII
  waveform test. hardcaml_waveterm only draws Unicode boxes, so
  `testlib/ascii_wave.ml` maps them to `-|+`.
- ip/rv32e: multi-cycle RV32E core (4 cycles per instruction, loads 5,
  shifts 5 + shamt; serial shifter instead of a barrel shifter to save
  area). ALU (one shared 33-bit adder for ADD/SUB/SLT/SLTU/branches) and
  immediate generator (per-bit-range muxes) are proved equal to plain
  references with Hardcaml_verify.Sec + z3; a mutant proves the check can
  fail. The decoder matches the golden model on 362,148 words. The core
  matches the model in lockstep on directed programs, every trap, and 300
  random 80-instruction programs (all passed on the first run).
- models/rv32_model: memory-mapped I/O hooks. In lockstep, I/O loads take
  the value the hardware read, because UART status depends on timing.
- designs/mcu: core + 4 KiB RAM (four 1024 x 8 byte lanes) + UART + LEDs.
  sw/echo (C, riscv64-unknown-elf-gcc -march=rv32e -mabi=ilp32e, 431
  bytes) runs in Cyclesim and on Verilator: banner, echo, upper-cased line,
  line length on the LEDs; 46,208 instructions in lockstep, no mismatch.
- iCE40HX1K: 1079/1280 LCs (84%), 10/16 BRAMs, 46 MHz (12 MHz needed).
- S3 additions: `check_resources.sh` (exact BRAM count per design);
  `check_names.sh` now only counts clocked flip-flops.
- Costs: all S0/S1 tests ~5 s; MCU on Verilator ~11 s; MCU synthesis ~16 s.
- Defects: B-0004..B-0008. The cheap stages found everything so far, but
  all hardware-relevant defects were in testbenches and checks, not in the
  RTL; nothing has been on a board yet.
- Later the same day: `make mcu`, `make mcu-prog`, `make mcu-term` at the
  top level; per-design logic-cell budgets (MAX_LC; mcu 1130, blink 50,
  hello 150) enforced by check_resources.sh, with self-tests.
- icebram flow for the MCU: synthesise once with pseudo-random placeholder
  RAM contents, then swap the firmware into the bitstream per byte lane.
  Firmware-only rebuild: 16.5 s -> 0.33 s. The swapped bitstream is
  byte-identical to direct synthesis (checked by `make icebram-check`).
  Learned: swapping back is impossible because firmware has runs of
  zeros that icebram cannot locate, so the per-build check compares the
  bitstream minus `.ram_data` instead.
- Policy: GitHub text (issues, comments, PRs) must be English ASCII,
  enforced by Claude Code and Codex PreToolUse hooks modelled on takibi.
- Tools added: z3 (SAT for Hardcaml_verify), hardcaml_verify,
  gcc-riscv64-unknown-elf.

## 2026-10-26: toolchain, test ladder, UART, RV32E model

- Verified that the devcontainer toolchain also works in a Claude Code cloud
  session (Ubuntu 24.04): yosys, nextpnr-ice40, icestorm from apt; OCaml
  5.3.0 and hardcaml v0.17.1 from opam. Cloud sessions do not use the
  devcontainer, so `.claude/hooks/session-start.sh` now installs the same
  tools. The network policy had to allow `opam.ocaml.org`; with that, all
  sources came from the opam cache even while `codeload.github.com` was
  still blocked.
- Built the test ladder (docs/WORKFLOW.md): S1 Cyclesim expect tests, S2 the
  same bench on Verilator via hardcaml_verilator, S3 Yosys + nextpnr with a
  flip-flop naming check, S4 the board (`make prog`, by hand).
- blink: split into library / generator / test; uses `Hierarchy` and a
  named counter. 29 LCs, ~179 MHz.
- uart: 8N1 transmitter (Always state machine) and a "Hello, iCEstick!"
  top level with a power-on reset (the board has no reset button). Software
  UART decoder in the bench, so the same expected bytes apply to Cyclesim,
  Verilator and a terminal capture from the board. 113 LCs, ~143-160 MHz
  (varies with placement seed), 0 anonymous flip-flops.
- Stage cost: `dune test` for all projects ~2 s incremental; the Verilator
  stage for uart ~21 s (two C++ model builds).
- rv32_model: RV32E decoder, executor with a per-instruction retirement
  record (for future lockstep comparison with the core), traps, and a small
  assembler so tests need no RISC-V toolchain.
- Defects found: three, all at S1 or S3 (BUGS.md B-0001..B-0003).
- Toolchain findings:
  - HardCaml v0.17 API differs from older examples: `select s hi lo` is
    positional; wires use `<==`.
  - hardcaml_verilator v0.17.0 hard-codes `--no-threads` for Verilator 4,
    which Verilator 5 rejects; set `verilator_version = V5`. In quiet mode
    it runs `cmd &>file` through /bin/sh; dash parses that as a background
    job, so the build races the link and fails with "Could not find
    verilator shared library". Workaround: `verbose = true`.
- Policy: English/ASCII-only repository, enforced by `.githooks/` and CI
  (modelled on takibi-lang/takibi).
- Policy: defects caught at every stage, including S0 (elaboration) and S1
  failures fixed before committing, are recorded in BUGS.md.
- Policy: agents push directly to `main`; no branches or pull requests.
- Decision on a UART bootloader: not now. It would cost LCs on a 1280-LC
  part. Program images will instead be swapped into the BRAM initial values
  of an already placed-and-routed bitstream with `icebram`, which takes
  seconds and costs no logic (docs/WORKFLOW.md).
