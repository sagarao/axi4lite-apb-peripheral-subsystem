# GPIO and PWM Peripherals + APB Wrappers — Design Plan (v2)

> **v2 revision note:** Fixes to v1 — added the missing `dout` output on the GPIO wrapper,
> resolved the GPIO tri-state/zero conflict (`dout = dir_in & dout_in`, explicit v1
> simplification), finalized all previously-undecided PWM edge cases (`period==0`, `duty==0`,
> `duty>period`, restart, exact cycle timing), and applied exact-address validation (not just
> `paddr[3:2]`) to both wrappers from the start, matching the Timer wrapper's v2 pattern. No
> architectural changes: still bridge -> APB decoder -> per-peripheral APB wrapper -> peripheral
> core, zero-wait-state wrappers (`pready=1` always), no AXI logic in any peripheral.

---

## 1. GPIO core (`gpio_core.sv`)

Simple parallel I/O, 8 lines, direction independently configurable per bit. Purely
combinational/registered passthrough — no FSM, no multi-cycle behavior.

**Ports:**
```systemverilog
module gpio_core (
    input  logic       clk,
    input  logic       rst,
    input  logic [7:0] dir_in,      // 1 = output, 0 = input (from register bank)
    input  logic [7:0] dout_in,     // value to drive when configured as output
    output logic [7:0] dout,        // actual driven value per bit
    output logic [7:0] din,         // captured input value per bit
    input  logic [7:0] pin_in       // physical/external input to the GPIO block
);
```

**Output behavior (v2, resolved — no tri-state modeling):**
```systemverilog
assign dout = dir_in & dout_in;
```
A bit configured as input (`dir_in[i]=0`) forces `dout[i]=0` regardless of `dout_in[i]`; a bit
configured as output (`dir_in[i]=1`) drives `dout[i]=dout_in[i]`. **Explicit v1/v2 simplification:
this core does not model FPGA-style tri-state pads.** `dout` is a plain driven value, always
either 0 or whatever was written — never a high-impedance `z`. Real tri-state/pad-direction
handling (an actual `inout` at the physical pin, or an IOBUF-style primitive) is outside this
peripheral core's scope and would be added at chip-integration time if ever needed.

**Input capture:** `din` is a synchronous 2-flop-deep register capturing `pin_in`, for basic
metastability hygiene on the external async input:
```systemverilog
logic [7:0] sync0, sync1;
always_ff @(posedge clk) begin
    if (rst) begin
        sync0 <= 8'd0;
        sync1 <= 8'd0;
    end else begin
        sync0 <= pin_in;
        sync1 <= sync0;
    end
end
assign din = sync1;
```

---

## 2. GPIO APB wrapper (`gpio_apb_wrapper.sv`)

**Register map:**

| Register   | Addr   | Type | Behavior |
|---|---|---|---|
| `GPIO_DIR` | `0x00` | R/W  | Direction register, one bit per pin. Real flip-flop. |
| `GPIO_OUT` | `0x04` | R/W  | Output value register, one bit per pin. Real flip-flop, drives `gpio_core.dout_in`. |
| `GPIO_IN`  | `0x08` | RO   | Passthrough of `gpio_core.din` — current synchronized input value. |

`0x0C` and everything else in the `0x00`-`0xFF` window is invalid (GPIO only uses 3 of the 4
`paddr[3:2]` slots, unlike Timer/PWM which use all 4).

**Exact-address validity check (v2, full address — same pattern as Timer v2):**
```systemverilog
wire valid_reg = (paddr[7:0] == 8'h00) || (paddr[7:0] == 8'h04) || (paddr[7:0] == 8'h08);
```
Catches out-of-range (`0x0C`-`0xFF`) and misaligned (`0x01`, `0x02`, `0x03`, `0x05`, etc.)
addresses in one condition, identical reasoning to Timer v2.

**Ports (v2, `dout` added):**
```systemverilog
module gpio_apb_wrapper (
    input  logic        clk,
    input  logic        rst,
    input  logic         psel,
    input  logic         penable,
    input  logic [31:0] paddr,
    input  logic [31:0] pwdata,
    input  logic         pwrite,
    output logic [31:0] prdata,
    output logic         pready,
    output logic         pslverr,
    input  logic [7:0]  pin_in,     // pass-through to the core; not memory-mapped
    output logic [7:0]  dout        // pass-through from the core; not memory-mapped — NEW in v2
);
```

**Internal registers:** `dir_reg[7:0]`, `dout_reg[7:0]`.

**Write path (identical structure to Timer v2, no pulse register needed — both GPIO registers are
plain level R/W):**
```systemverilog
wire write_commit = psel && penable && pwrite;
wire [1:0] reg_sel = paddr[3:2];

localparam logic [1:0] ADDR_DIR = 2'b00;  // 0x00
localparam logic [1:0] ADDR_OUT = 2'b01;  // 0x04
localparam logic [1:0] ADDR_IN  = 2'b10;  // 0x08

always_ff @(posedge clk) begin
    if (rst) begin
        dir_reg  <= 8'd0;
        dout_reg <= 8'd0;
    end
    else if (write_commit && valid_reg && (reg_sel == ADDR_DIR)) begin
        dir_reg <= pwdata[7:0];
    end
    else if (write_commit && valid_reg && (reg_sel == ADDR_OUT)) begin
        dout_reg <= pwdata[7:0];
    end
end
```
An invalid write (`valid_reg==0`) matches none of the above conditions, so neither register
changes — zero side effects, same guarantee as Timer v2.

**Read path (nested `valid_reg`, same pattern as Timer v2):**
```systemverilog
always_comb begin
    if (!valid_reg) begin
        prdata = 32'd0;
    end
    else begin
        case (reg_sel)
            ADDR_DIR: prdata = {24'd0, dir_reg};
            ADDR_OUT: prdata = {24'd0, dout_reg};
            ADDR_IN:  prdata = {24'd0, din};        // core passthrough
            default:  prdata = 32'd0;               // unreachable given valid_reg guard
        endcase
    end
end
```

**`pslverr` (identical formula to Timer v2):**
```systemverilog
assign pslverr = psel && penable && !valid_reg;
```

**`pready`:** tied high unconditionally — `assign pready = 1'b1;` — same justification as Timer:
nothing in this wrapper is multi-cycle, and an invalid access still completes "instantly," just
with an error response.

**Core instantiation:**
```systemverilog
gpio_core u_gpio_core (
    .clk     (clk),
    .rst     (rst),
    .dir_in  (dir_reg),
    .dout_in (dout_reg),
    .dout    (dout),      // wrapper's own top-level output port
    .din     (din),
    .pin_in  (pin_in)
);
```

---

## 3. PWM core (`pwm_core.sv`)

Counter-based, free-running (wraps, does not one-shot-terminate like Timer). Reuses Timer's
proven `start`-pulse and reset-priority discipline; the one structural difference from Timer is
that this counter *increments and wraps* rather than *decrements to zero*.

**Ports:**
```systemverilog
module pwm_core (
    input  logic        clk,
    input  logic        rst,
    input  logic         start,        // one-cycle pulse — (re)arms the PWM
    input  logic [31:0] period,        // total cycle length, in clk cycles
    input  logic [31:0] duty,          // how many cycles/period the output is high
    output logic         pwm_out,
    output logic         running
);
```

**v2 finalized rules (no "decide during implementation" left open):**

1. **`start` with `period != 0`:** load the internal counter to `0`, set `running <= 1`, enter
   `RUNNING`. The counter then free-runs: increments every cycle, and on reaching `period-1`,
   wraps back to `0` the following cycle (so a period of `N` produces exactly `N` clock cycles per
   PWM cycle — counter values `0` through `N-1`, `N` distinct states).
2. **`start` with `period == 0`:** do NOT enter `RUNNING`. Force `running <= 0`, `pwm_out` reads
   as `0` (via the same combinational rule in point 4, since `eff_duty` is `0` when `period` is
   `0` — see point 5). No counter activity.
3. **No separate `stop` input in v1.** Once `RUNNING` (via a valid `start`), the PWM free-runs
   indefinitely until either `rst` or a new `start` pulse.
4. **A later `start` restarts the PWM** using whatever `period`/`duty` values are present on the
   input ports *at that moment* — counter resets to `0` again, same as point 1. (`period`/`duty`
   are expected to be driven continuously by the wrapper's own flip-flops, exactly like Timer's
   `reload_val_reg` — they don't need their own separate capture register inside the core, since
   the wrapper already guarantees they're stable.)
5. **Duty saturation (resolved):**
   ```systemverilog
   logic [31:0] eff_duty;
   assign eff_duty = (duty > period) ? period : duty;
   ```
   If `duty > period`: `eff_duty = period`, so `pwm_out` is high for the entire period (comparison
   in point 6 becomes `counter < period`, true for all valid counter values `0..period-1`) — output
   permanently high while running.
   If `duty == 0`: `eff_duty = 0`, so `pwm_out` is always low while running (comparison is
   `counter < 0`, never true for an unsigned counter).
6. **Output generation (combinational, always live):**
   ```systemverilog
   assign pwm_out = running && (counter < eff_duty);
   ```
   High for exactly the first `eff_duty` cycles of each `period`-length cycle, low for the
   remaining `period - eff_duty` cycles, repeating every `period` cycles. Gated by `running` so
   `pwm_out` reads `0` whenever the core has never been started (or was started with `period==0`).
7. **Reset:** `rst` forces `counter <= 0`, `running <= 0` (and therefore `pwm_out` reads `0`,
   since it's gated on `running`) — unconditional top priority, same as every other module this
   session.

**Full sequential body:**
```systemverilog
logic [31:0] counter;
logic [31:0] eff_duty;
assign eff_duty = (duty > period) ? period : duty;
assign pwm_out  = running && (counter < eff_duty);

always_ff @(posedge clk) begin
    if (rst) begin
        counter <= 32'd0;
        running <= 1'b0;
    end
    else if (start) begin
        if (period != 32'd0) begin
            counter <= 32'd0;
            running <= 1'b1;
        end
        else begin
            counter <= 32'd0;
            running <= 1'b0;
        end
    end
    else if (running) begin
        if (counter == period - 32'd1) begin
            counter <= 32'd0;
        end
        else begin
            counter <= counter + 32'd1;
        end
    end
end
```

---

## 4. PWM APB wrapper (`pwm_apb_wrapper.sv`)

**Register map (unchanged from v1):**

| Register     | Addr   | Type       | Behavior |
|---|---|---|---|
| `PWM_CTRL`   | `0x00` | Write-only | No storage. Bit 0 written 1 (on a valid, committed write) fires a one-cycle `start` pulse. Reads always return `32'd0`. |
| `PWM_PERIOD` | `0x04` | R/W        | Real flip-flop, drives `pwm_core.period`. |
| `PWM_DUTY`   | `0x08` | R/W        | Real flip-flop, drives `pwm_core.duty`. |
| `PWM_STATUS` | `0x0C` | RO         | Passthrough of `pwm_core.running`, bit 0. |

**Exact-address validity check (v2 — same pattern as Timer v2 and the GPIO wrapper above; PWM
happens to use all four `paddr[3:2]` slots, but the check is still done on the full address for
consistency, not left as a 2-bit-only shortcut):**
```systemverilog
wire valid_reg = (paddr[7:0] == 8'h00) || (paddr[7:0] == 8'h04) ||
                  (paddr[7:0] == 8'h08) || (paddr[7:0] == 8'h0C);
```

**Ports:**
```systemverilog
module pwm_apb_wrapper (
    input  logic        clk,
    input  logic        rst,
    input  logic         psel,
    input  logic         penable,
    input  logic [31:0] paddr,
    input  logic [31:0] pwdata,
    input  logic         pwrite,
    output logic [31:0] prdata,
    output logic         pready,
    output logic         pslverr,
    output logic          pwm_out     // pass-through from the core; not memory-mapped
);
```

**Internal registers:** `period_reg[31:0]`, `duty_reg[31:0]`.

**Write path (identical structure to Timer v2 — `PWM_CTRL` mirrors `TIMER_CTRL` exactly):**
```systemverilog
wire write_commit = psel && penable && pwrite;
wire [1:0] reg_sel = paddr[3:2];

localparam logic [1:0] ADDR_CTRL   = 2'b00;  // 0x00
localparam logic [1:0] ADDR_PERIOD = 2'b01;  // 0x04
localparam logic [1:0] ADDR_DUTY   = 2'b10;  // 0x08
localparam logic [1:0] ADDR_STATUS = 2'b11;  // 0x0C

always_ff @(posedge clk) begin
    if (rst) begin
        period_reg <= 32'd0;
        duty_reg   <= 32'd0;
    end
    else if (write_commit && valid_reg && (reg_sel == ADDR_PERIOD)) begin
        period_reg <= pwdata;
    end
    else if (write_commit && valid_reg && (reg_sel == ADDR_DUTY)) begin
        duty_reg <= pwdata;
    end
end

// start: combinational pulse, no storage — same reasoning as TIMER_CTRL.
// Gated on valid_reg so an alias address can never fire it (same fix as
// Timer v1->v2).
assign start = write_commit && valid_reg && (reg_sel == ADDR_CTRL) && pwdata[0];
```
An invalid write changes neither `period_reg` nor `duty_reg`, and cannot fire `start` — zero side
effects, identical guarantee to every other v2 wrapper.

**Read path:**
```systemverilog
always_comb begin
    if (!valid_reg) begin
        prdata = 32'd0;
    end
    else begin
        case (reg_sel)
            ADDR_CTRL:   prdata = 32'd0;               // write-only, no storage
            ADDR_PERIOD: prdata = period_reg;
            ADDR_DUTY:   prdata = duty_reg;
            ADDR_STATUS: prdata = {31'd0, running};    // core passthrough
            default:     prdata = 32'd0;               // unreachable given valid_reg guard
        endcase
    end
end
```

**`pslverr` / `pready`:** identical formulas to Timer v2 and the GPIO wrapper above —
`pslverr = psel && penable && !valid_reg`; `pready` tied high unconditionally.

**Core instantiation:**
```systemverilog
pwm_core u_pwm_core (
    .clk     (clk),
    .rst     (rst),
    .start   (start),
    .period  (period_reg),
    .duty    (duty_reg),
    .pwm_out (pwm_out),      // wrapper's own top-level output port
    .running (running)
);
```

---

## 5. Top-level decoder interconnect (unchanged architecture — bridge -> decoder -> wrapper ->
core; no AXI logic added to any peripheral, no separate bridges)

```systemverilog
gpio_apb_wrapper u_gpio_wrapper (
    .clk(clk), .rst(rst),
    .psel(psel_gpio), .penable(penable), .paddr(paddr), .pwdata(pwdata), .pwrite(pwrite),
    .prdata(prdata_gpio), .pready(pready_gpio), .pslverr(pslverr_gpio),
    .pin_in(gpio_pin_in),      // top-level external input port
    .dout(gpio_dout)           // top-level external output port — NEW in v2
);

pwm_apb_wrapper u_pwm_wrapper (
    .clk(clk), .rst(rst),
    .psel(psel_pwm), .penable(penable), .paddr(paddr), .pwdata(pwdata), .pwrite(pwrite),
    .prdata(prdata_pwm), .pready(pready_pwm), .pslverr(pslverr_pwm),
    .pwm_out(pwm_output)       // top-level external output port
);
```

In `apb_addr_decoder`'s instantiation, replace the GPIO/PWM placeholder ties
(`pready_gpio=1'b1`, `pslverr_gpio=1'b0`, `prdata_gpio=32'd0`, and same for PWM) with these
wrappers' real `pready_gpio`/`pslverr_gpio`/`prdata_gpio` and `pready_pwm`/`pslverr_pwm`/
`prdata_pwm` outputs — identical swap already done for Timer's `pslverr_timer` in the Timer v2
interconnect update. No other change to the decoder or bridge.

---

## 6. Testing plan (both wrappers/cores, same rigor as Timer v2 — compile+simulate for real, then
deliberately break the RTL once per module and confirm the testbench actually catches it)

### GPIO core + wrapper
- `GPIO_DIR`/`GPIO_OUT` write/read round-trip.
- `dout = dir_in & dout_in` behavior: set `dir_reg` to a mixed pattern (e.g. `8'b1010_1010`), set
  `dout_reg` to all-ones, confirm the wrapper's `dout` output equals `dir_reg` exactly (output
  bits pass `dout_in`, input bits forced to 0) — **explicitly exercises the new `dout` port**.
  Repeat with `dout_reg` set to a different, non-all-ones pattern to confirm it's a real AND, not
  just `dir_reg` echoed.
- `GPIO_IN` reflects `pin_in` after the 2-cycle synchronizer delay — drive `pin_in`, wait exactly
  2 clock cycles, confirm `din`/`GPIO_IN` updates only then (not 1 cycle, not 0).
- **Invalid address `0x0C`:** write and read, confirm `pslverr=1`, `prdata=0` on read.
- **Out-of-range addresses** (`0x10`, `0x80`, `0xFF`): confirm `pslverr=1`.
- **Misaligned addresses** (`0x01`, `0x02`, `0x03`, `0x05`, `0x09`): confirm `pslverr=1`.
- **Regression:** all 3 valid registers (`0x00`, `0x04`, `0x08`) confirm `pslverr=0`.
- **Invalid write has zero side effects:** write `0x0C` with a nonzero payload while `dir_reg`/
  `dout_reg` hold known values; confirm both unchanged after; confirm a subsequent valid write to
  `GPIO_OUT` still works correctly afterward.
- **Reset:** confirm `dir_reg`, `dout_reg` clear to 0; confirm `dout` output goes to 0
  (since `dir_reg=0` forces it via the AND); confirm `din`'s synchronizer flops clear.

### PWM core (standalone, before wrapper)
- **`period != 0` basic case:** e.g. `period=10`, `duty=4` — confirm `pwm_out` is high for
  exactly cycles `0`-`3` (4 cycles) of each period, low for cycles `4`-`9` (6 cycles), repeating,
  measured over at least 3 full periods.
- **`period == 0`:** `start` with `period=0` — confirm `running` stays `0` and `pwm_out` stays `0`
  indefinitely (no counter activity).
- **`duty == 0`:** `period=10, duty=0` — confirm `pwm_out` is low for all 10 cycles of every
  period, `running=1` throughout.
- **`duty == period`:** `period=10, duty=10` — confirm `pwm_out` is high for all 10 cycles (no
  saturation triggered, this is the boundary — `eff_duty=duty=period` exactly).
- **`duty > period` (saturation):** `period=10, duty=15` — confirm `eff_duty` behaves as `10`,
  i.e. `pwm_out` is high for all 10 cycles of every period (same observable behavior as the
  `duty==period` case, confirming the saturation clamp).
- **Restart via new `start`:** run for a few cycles mid-period with one `period`/`duty`, then
  issue a fresh `start` with DIFFERENT `period`/`duty` values — confirm the counter resets to 0
  immediately (does not finish the old period first) and adopts the new values from that cycle
  onward.
- **Exact cycle counting:** for at least one case (e.g. `period=5`), explicitly count and confirm
  the counter visits exactly 5 distinct states (`0,1,2,3,4`) before wrapping, not 4 or 6 (classic
  off-by-one check).
- **Reset mid-run:** assert `rst` while `running=1` mid-period; confirm `counter`, `running` both
  clear to 0 immediately, `pwm_out` goes low.

### PWM wrapper
- `PWM_CTRL` write-only: reads always return 0, including immediately after a write that fired
  `start`.
- `start` fires only during ACCESS (`penable=1`), never during SETUP — same SETUP-lingering test
  technique as the Timer wrapper's Test 4a/4b.
- `PWM_PERIOD`/`PWM_DUTY` write/read round-trip.
- `PWM_STATUS` tracks `running` live, no wrapper-induced lag.
- Full end-to-end: write `PERIOD`/`DUTY`, write `CTRL` to start, confirm `PWM_STATUS` reads
  `running=1` and the wrapper's `pwm_out` port shows the correct waveform shape (spot-check a few
  cycles against the core-level timing already verified above).
- **Invalid address (`0x40`, alias-shaped like the original Timer bug) write with bit0=1:**
  confirm `pslverr=1` AND `start` does NOT fire (core state unchanged) — direct regression for the
  same class of bug found in Timer v1.
- **Out-of-range / misaligned addresses:** same sweep as GPIO's list above, adapted to PWM's
  window.
- **Regression:** all 4 valid registers confirm `pslverr=0`.
- **Invalid write has zero side effects,** and a subsequent real `PWM_CTRL` start still works
  correctly afterward — same pattern as Timer v2's Test 15.
- **Reset:** confirm `period_reg`, `duty_reg` clear to 0, and (via the core) `running`/`pwm_out`
  also clear.
