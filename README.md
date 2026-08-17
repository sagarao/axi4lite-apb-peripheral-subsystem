# AXI4-Lite Peripheral Subsystem

A portfolio SystemVerilog project implementing a complete AXI4-Lite peripheral subsystem: an
AXI-to-APB bridge, an APB address decoder, and three memory-mapped peripherals (Timer, GPIO, PWM),
assembled into one top-level integration and verified end-to-end.

## Architecture

![System flowgraph](docs/system_flowgraph.png)

```
AXI4-Lite Master (testbench / SoC interconnect)
       |  (AXI4-Lite: AW/W/B, AR/R channels)
AXI-to-APB Bridge            (axi2apb_bridge.sv)
       |  (APB: shared paddr/pwdata/pwrite/penable, single psel)
APB Address Decoder          (apb_addr_decoder.sv)
   /          |          \
psel_timer  psel_gpio   psel_pwm
   |           |            |
Timer APB   GPIO APB     PWM APB
wrapper     wrapper      wrapper
   |           |            |
timer_counter gpio_core   pwm_core
```

Only `psel_x` is genuinely per-peripheral; `paddr`/`pwdata`/`pwrite`/`penable` are safely
broadcast to all three wrappers since the bridge's unified FSM guarantees only one AXI
transaction is ever in flight.

## Register map

| Peripheral | Base    | Registers                                              |
|------------|---------|---------------------------------------------------------|
| Timer      | `0x000` | `CTRL` (0x00, WO pulse), `RELOAD` (0x04, R/W), `COUNT` (0x08, RO), `STATUS` (0x0C, RO) |
| GPIO       | `0x100` | `DIR` (0x00, R/W), `OUT` (0x04, R/W), `IN` (0x08, RO)   |
| PWM        | `0x200` | `CTRL` (0x00, WO pulse), `PERIOD` (0x04, R/W), `DUTY` (0x08, R/W), `STATUS` (0x0C, RO) |

Each wrapper validates the *full* register address (not just a narrow bit-slice) and returns
`pslverr` on any address in its 256-byte window that isn't one of its defined registers.

## Repo layout

```
rtl/    - all synthesizable SystemVerilog modules
tb/     - one testbench per module, plus the full end-to-end integration testbench
docs/   - design documents (one per module) and the architecture diagram
```

## Verification

Every module (bridge, decoder, Timer, GPIO, PWM, and the full top-level integration) was taken
through the same discipline:

1. Compile + simulate on Icarus Verilog (`iverilog -g2012`).
2. A dedicated testbench per module, exercising the real interface (AXI-side stimulus only for
   the integration testbench — no whitebox pokes into internal APB signals).
3. A **deliberate-break proof** for every testbench: the RTL is deliberately corrupted (e.g. a
   narrow address decode, a swapped `psel` connection) and the testbench is confirmed to catch
   exactly the injected defect, with everything else unaffected.

The full system integration (`rtl/axi_apb_subsystem.sv`, `tb/axi_apb_subsystem_tb.sv`) passes
21/21 checks, independently confirmed on two simulators: Icarus Verilog and Xilinx XSim/Vivado.
A deliberate `psel_timer`/`psel_gpio` swap at the top level was confirmed to break exactly the
6 checks that depend on that wiring, with the remaining 15 unaffected.

### Real bugs found during development

- **Bridge**: `awready`/`wready` were only asserted in `IDLE`, contradicting the FSM's own
  `WAIT_ADDR`/`WAIT_DATA` states — could accept a write and read simultaneously with only one
  transaction slot. Fixed.
- **Timer/PWM wrappers (v1 -> v2)**: register decode used a narrow 2-bit slice (`paddr[3:2]`)
  instead of the full address, silently aliasing unmapped addresses in the 256-byte window onto
  real registers (e.g. a write to `0x40` could fire a spurious `start` pulse). Fixed by full
  8-bit address validation plus a new `pslverr` output.
- **Top-level integration**: a typo (`apb_sel` instead of the declared `apb_psel`) silently
  compiled as a new, permanently-undriven 1-bit wire (SystemVerilog implicit net declaration),
  which would have meant no peripheral was ever selected — caught only by manually tracing why
  the typo didn't produce a compile error.

## Running the tests

```
iverilog -g2012 -o sim rtl/<module>.sv tb/<module>_tb.sv && vvp sim
```

For the full integration test:

```
iverilog -g2012 -o sim rtl/*.sv tb/axi_apb_subsystem_tb.sv -s axi_apb_subsystem_tb && vvp sim
```

## Status / next steps

- [x] AXI-to-APB bridge
- [x] APB address decoder
- [x] Timer, GPIO, PWM peripherals + wrappers
- [x] Full system integration, cross-simulator verified
- [ ] SystemVerilog Assertions (SVA)
- [ ] UVM verification environment
- [ ] Functional/code coverage
- [ ] Synthesis/timing/area analysis
