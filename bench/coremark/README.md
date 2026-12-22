# CoreMark on the i9 MCU

CoreMark beside Dhrystone (issue #75). Results: docs/BENCHMARKS.md.

    make coremark-sim                       # simulated, one iteration: CPI only
    make -C designs/mcu_i9 coremark         # the two board bitstreams
    make -C designs/mcu_i9 coremark-check   # Dhrystone and CoreMark on the board

`coremark-check` needs the board: hold Takibi's `fpga-i9` lease and set
`FPGA_I9_LEASE_HELD=1`. From a Takibi checkout, with this clone in HW and
its toolchain on PATH:

    bash -c '. scripts/resource_lease.sh &&
      resource_lease_acquire fpga-i9 coremark-check &&
      FPGA_I9_LEASE_HELD=1 make -C "$HW/designs/mcu_i9" coremark-check'

## What is whose

| File | Origin |
|------|--------|
| `build/src/` (not committed) | [eembc/coremark](https://github.com/eembc/coremark) at 96a71e474305e2ba177bcc5427a46f5429582bc8, fetched by `fetch.sh` |
| `SHA256SUMS` | the benchmark files at that commit; checked before every build |
| `core_portme.h`, `core_portme.c` | ours, not copied from an upstream port |
| `run.ml`, `build.sh`, `Makefile` | ours |

CoreMark is licensed under the Apache License 2.0; the use of its name is
governed by EEMBC's CoreMark Acceptable Use Agreement. Both texts are in the
fetched `build/src/LICENSE.md`. They are not copied here because upstream's
file is not ASCII. CoreMark is a trademark of SPEC; EEMBC, now a part of SPEC, is a registered
trademark of the Embedded Microprocessor Benchmark Consortium.

This revision was chosen because upstream's own `make check` (coremark.md5)
passes on it; the previous main, 1f483d5b, fails that check for coremark.h.

## Rules this port follows

- Only the port layer is ours: the name CoreMark may not be used for a
  modified benchmark, so `fetch.sh` refuses a source that differs from
  `SHA256SUMS`.
- One compiler command builds all files with the same flags (`sw/build.sh`,
  as for Dhrystone: `-O2 -march=rv32im_zicsr`), and the image prints the
  flags that command used.
- A score needs at least 10 s with seeds 0,0,0x66, and correct CRCs with
  those and with 0x3415,0x3415,0x66, both on 2000 bytes. `coremark-check`
  runs both; `run.ml` refuses a wrong CRC, a short run, or a board time
  that differs by more than 2% from the host's clock.
- A CoreMark/MHz figure names the memory: code, data and stack are in block
  RAM, memory and core clock 1:1.
- The simulated iteration is never a score, and prints so.

Time is mcycle divided by the design's clock (`main.exe clock-mhz`). Only
the report uses floating point (libgcc), after the timed part.
