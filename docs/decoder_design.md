# APB Address Decoder — Final Design Spec

Status: ready for implementation. Sits between the AXI-to-APB bridge and the three
peripherals. Purely combinational, stateless — no clock/reset needed for its core logic.

---

## 1. Role in the system

```
BRIDGE (single generic psel, paddr, pwdata, pwrite, penable)
   │
   ▼
DECODER  ──psel_timer──► Timer APB wrapper
   │      ──psel_gpio ──► GPIO APB wrapper
   │      ──psel_pwm  ──► PWM APB wrapper
   │
   └──(no match)──► default slave (synthesizes PREADY=1,PSLVERR=1, prevents a hang)
```

The bridge produces exactly **one** generic `psel` meaning "a transaction is active
right now" — it has no idea which peripheral exists. The decoder's entire job: given
that one `psel` plus the current `paddr`, decide which *one* of the per-peripheral
`psel_x` lines (if any) should be asserted this cycle.

---

## 2. Memory map

| Peripheral | Base address | Range | Select condition |
|---|---|---|---|
| Timer | `0x0000_0000` | `0x0000_0000`–`0x0000_00FF` | `paddr[9:8] == 2'b00` |
| GPIO  | `0x0000_0100` | `0x0000_0100`–`0x0000_01FF` | `paddr[9:8] == 2'b01` |
| PWM   | `0x0000_0200` | `0x0000_0200`–`0x0000_02FF` | `paddr[9:8] == 2'b10` |

256-byte windows per peripheral (far more than any currently need — Timer uses 4
registers) chosen so selection reduces to a 2-bit compare instead of a full range
check. `paddr[9:8]=2'b11` is intentionally unassigned → falls through to the default
slave.

---

## 3. Interface

| Signal | Dir | Notes |
|---|---|---|
| `bridge_psel`   | in  | from bridge: "a transaction is active" |
| `paddr[31:0]`   | in  | passed through unchanged to whichever peripheral is selected |
| `pwdata/pwrite/penable` | in/passthrough | broadcast to all peripherals unchanged (only the selected one reacts, via its own psel_x) |
| `psel_timer/gpio/pwm` | out | exactly one high at a time, or none (default slave case) |
| `default_sel`   | out (internal) | high when no real peripheral matches — drives the default slave |
| `pready/prdata/pslverr` (to bridge) | out | muxed from whichever peripheral is selected, OR from the default slave |

---

## 4. Decoder logic (per-peripheral select — pure combinational)

```systemverilog
assign psel_timer  = bridge_psel && (paddr[9:8] == 2'b00);
assign psel_gpio   = bridge_psel && (paddr[9:8] == 2'b01);
assign psel_pwm    = bridge_psel && (paddr[9:8] == 2'b10);
assign default_sel = bridge_psel && (paddr[9:8] == 2'b11);
```

`bridge_psel &&` is required on every line — without it, a stale leftover `paddr`
value sitting on the bus between transactions could falsely assert a `psel_x` when no
transaction is actually happening. Gating on `bridge_psel` guarantees `psel_x` is only
ever high during a real, live transaction.

By construction, address ranges are non-overlapping, so **at most one** of
`psel_timer`/`psel_gpio`/`psel_pwm`/`default_sel` is ever high at once — no
arbitration logic is needed anywhere in this module.

## 5. Response mux (peripheral → bridge direction)

```systemverilog
assign pready  = psel_timer ? pready_timer  :
                  psel_gpio  ? pready_gpio   :
                  psel_pwm   ? pready_pwm    :
                  default_sel ? 1'b1         : 1'b0;   // default slave: always instantly ready

assign prdata  = psel_timer ? prdata_timer  :
                  psel_gpio  ? prdata_gpio   :
                  psel_pwm   ? prdata_pwm    : 32'd0;

assign pslverr = psel_timer ? pslverr_timer :
                  psel_gpio  ? pslverr_gpio  :
                  psel_pwm   ? pslverr_pwm   :
                  default_sel ? 1'b1         : 1'b0;   // default slave: always errors
```

(Note the `default:`-equivalent coverage on every mux — Concept 5's inferred-latch
lesson applies here too, even though this is `assign`-style continuous logic rather
than an `always_comb` case statement.)

## 6. Why this prevents the hang risk identified earlier

If `paddr` falls outside all three real ranges, `default_sel` is the only thing
asserted, and it unconditionally drives `pready=1, pslverr=1` back to the bridge —
so the bridge's `_APB_ACCESS` state always sees a `PREADY` within one cycle, no
matter what address arrives. This is what turns "address that hits nothing" from a
potential permanent hang into a clean, immediate `SLVERR` response.

## 7. What this module explicitly does NOT do

- Does not track "busy" state for any peripheral — not needed, since the bridge
  guarantees strictly one transaction in flight at a time (see design note below).
- Does not care how long a selected peripheral takes to respond — that's entirely
  between the bridge (`_APB_ACCESS` wait) and the peripheral's own `PREADY` logic.
- Does not need its own clock/reset for the core mux/select logic (purely
  combinational) — though the surrounding module file may still declare `clk`/`rst`
  ports for consistency/future-proofing even if unused by this logic.

---

## 8. Design note: bus-transaction timescale vs. peripheral-behavior timescale

Worth keeping in mind while implementing and testing: one full AXI/APB transaction
(capture → SETUP → ACCESS → response) takes on the order of 4-6 clock cycles. A
peripheral's own internal behavior — e.g. Timer's `RUNNING` state — can persist for
however many cycles `reload_val` specifies, completely independent of bus activity.
"CPU writes `TIMER_CTRL` again while the timer is mid-countdown" means: transaction #1
fully completed (bridge back to idle) long ago, then transaction #2 arrives later as
its own fully independent, fully serialized transaction, which happens to land while
Timer's *internal* `RUNNING` state (from transaction #1) is still in progress. The
decoder and bridge never see or need to reason about "overlapping" transactions —
only Timer's own FSM sees the second `start` pulse and reacts per its own rules
(Decision 8: unconditional restart from any state).

---

## 9. Next steps

1. Implement `apb_addr_decoder.sv` per this spec.
2. Testbench: verify each address range selects the correct `psel_x` and only that
   one, verify `paddr[9:8]=11` (and a mid-range garbage address) triggers
   `default_sel` with immediate `PREADY=1,PSLVERR=1`, verify `psel_x` stays low when
   `bridge_psel=0` regardless of `paddr` (stale-address safety check).
3. Combine with the bridge (already designed) and `timer_apb_wrapper` (next to build)
   for the first full end-to-end AXI→Timer path.
