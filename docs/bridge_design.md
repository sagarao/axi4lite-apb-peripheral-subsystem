# AXI4-Lite-to-APB Bridge — Complete Design (v3, implementation-ready)

> **v3 fix (found by Sagar):** v2's state table listed `arready=1` unconditionally in
> `IDLE`, but the actual capture logic only processes a read when neither `awvalid`
> nor `wvalid` is also asserted that cycle (writes have priority). That mismatch is a
> real AXI protocol violation: `ARVALID && ARREADY` both high on a cycle IS the read
> transfer completing, by definition (Concept 2) — asserting READY is a binding
> commitment to process what's offered, not a conditional maybe. If the master sees
> `ARREADY=1` while offering `ARVALID`, it will conclude the read was accepted and
> move on — even if the FSM internally decided to service the write instead, silently
> dropping the read with no error. Fixed by making `arready` a function of
> `awvalid`/`wvalid` as well as state, so it is only ever asserted when the read will
> actually be processed this cycle. `awready`/`wready` needed no such fix — writes
> always win the priority tie regardless of `arvalid`, so asserting them whenever
> `state==IDLE` is always truthful.

---

## 1. Purpose

Translates one AXI4-Lite transaction into one APB transaction and back. Speaks AXI on
its slave port, APB on its master port. Knows nothing about Timer/GPIO/PWM. Single
unified FSM (not separate write/read FSMs — see §5 for why).

---

## 2. Interface

**AXI4-Lite slave port (in from master):**

| Signal | Dir | Width |
|---|---|---|
| `clk`, `rst` | in | 1 |
| `awaddr` | in | 32 |
| `awvalid` | in | 1 |
| `awready` | out | 1 |
| `wdata` | in | 32 |
| `wstrb` | in | 4 | accepted, unused in v1 |
| `wvalid` | in | 1 |
| `wready` | out | 1 |
| `bresp` | out | 2 |
| `bvalid` | out | 1 |
| `bready` | in | 1 |
| `araddr` | in | 32 |
| `arvalid` | in | 1 |
| `arready` | out | 1 |
| `rdata` | out | 32 |
| `rresp` | out | 2 |
| `rvalid` | out | 1 |
| `rready` | in | 1 |

**APB master port (out toward decoder/peripherals):**

| Signal | Dir | Width |
|---|---|---|
| `paddr` | out | 32 |
| `pwdata` | out | 32 |
| `pwrite` | out | 1 |
| `psel` | out | 1 | single, generic |
| `penable` | out | 1 |
| `prdata` | in | 32 |
| `pready` | in | 1 |
| `pslverr` | in | 1 |

---

## 3. Internal state

7 states: `IDLE`, `WAIT_DATA`, `WAIT_ADDR`, `APB_SETUP`, `APB_ACCESS`, `WRITE_RESP`, `READ_SEND`.

Registers: `awaddr_reg[31:0]`, `araddr_reg[31:0]`, `wdata_reg[31:0]`, `is_write`,
`pslverr_reg`, `prdata_reg[31:0]`.

---

## 4. Full state table (corrected)

| State | `awready` | `wready` | `arready` | `psel` | `penable` | `bvalid` | `rvalid` | Behavior |
|---|---|---|---|---|---|---|---|---|
| `IDLE` | 1 | 1 | **`!awvalid && !wvalid`** | 0 | 0 | 0 | 0 | See priority logic, §4.1 — `arready` now truthfully reflects whether the read will actually be taken this cycle. |
| `WAIT_DATA` | 0 | 1 | 0 | 0 | 0 | 0 | 0 | Have address (write). On `wvalid`: capture `wdata_reg`, `is_write<=1`, → `APB_SETUP`. |
| `WAIT_ADDR` | 1 | 0 | 0 | 0 | 0 | 0 | 0 | Have data (write). On `awvalid`: capture `awaddr_reg`, `is_write<=1`, → `APB_SETUP`. |
| `APB_SETUP` | 0 | 0 | 0 | 1 | 0 | 0 | 0 | Drive `paddr` (from `awaddr_reg`/`araddr_reg` per `is_write`), `pwdata`=`wdata_reg` if `is_write`, `pwrite=is_write`. 1 cycle → `APB_ACCESS`. |
| `APB_ACCESS` | 0 | 0 | 0 | 1 | 1 | 0 | 0 | Held steady. Wait `pready`. On `pready`: capture `pslverr_reg` (+`prdata_reg` if read) → `WRITE_RESP` if `is_write` else `READ_SEND`. |
| `WRITE_RESP` | 0 | 0 | 0 | 0 | 0 | 1 | 0 | `bresp`=SLVERR/OKAY. On `bready` → `IDLE`. |
| `READ_SEND` | 0 | 0 | 0 | 0 | 0 | 0 | 1 | `rdata`/`rresp` from captured values. On `rready` → `IDLE`. |

### 4.1 Combinational READY outputs (corrected — separate from the sequential FSM body)

```systemverilog
assign awready = (state == IDLE);
assign wready  = (state == IDLE);
assign arready = (state == IDLE) && !awvalid && !wvalid;
```

### 4.2 Sequential FSM body

```systemverilog
always_ff @(posedge clk) begin
  if (rst) begin
    state <= IDLE; bvalid <= 0; rvalid <= 0;
  end else begin
    case (state)
      IDLE: begin
        if (awvalid && wvalid) begin
          awaddr_reg <= awaddr; wdata_reg <= wdata;
          is_write <= 1'b1; state <= APB_SETUP;
        end else if (awvalid) begin
          awaddr_reg <= awaddr; state <= WAIT_DATA;
        end else if (wvalid) begin
          wdata_reg <= wdata; state <= WAIT_ADDR;
        end else if (arvalid) begin      // only reached because arready already
                                          // guaranteed !awvalid && !wvalid this cycle
          araddr_reg <= araddr; is_write <= 1'b0; state <= APB_SETUP;
        end
      end
      WAIT_DATA: if (wvalid) begin
        wdata_reg <= wdata; is_write <= 1'b1; state <= APB_SETUP;
      end
      WAIT_ADDR: if (awvalid) begin
        awaddr_reg <= awaddr; is_write <= 1'b1; state <= APB_SETUP;
      end
      APB_SETUP: state <= APB_ACCESS;
      APB_ACCESS: if (pready) begin
        pslverr_reg <= pslverr;
        if (!is_write) prdata_reg <= prdata;
        state <= is_write ? WRITE_RESP : READ_SEND;
      end
      WRITE_RESP: if (bready) state <= IDLE;
      READ_SEND:  if (rready) state <= IDLE;
    endcase
  end
end
```

Notice the `arvalid` branch's comment in `IDLE`: because `arready` (the combinational
output) is now defined identically to the *condition* under which this branch is
reached (`!awvalid && !wvalid`), the two can never disagree — the READY output and
the actual captured behavior are now provably consistent by construction, not just by
careful matching.

**Fixed priority: writes win over reads** on simultaneous offers — unchanged from v2,
still a deliberate, documented limitation (possible read starvation under sustained
back-to-back writes; out of scope to fix with round-robin arbitration for v1).

---

## 5. Why one unified FSM instead of two (write FSM + read FSM)

Earlier version used two independent FSMs. Bug found during review: AXI allows
`AWVALID`+`WVALID` and `ARVALID` on the same cycle; two separate FSMs could both
simultaneously drive the same shared `psel`/`penable`/`paddr`/`pwdata`/`pwrite` wires
— a real multi-driver conflict. Fixed with one state register / one path through the
FSM at a time: `awready`/`wready`/`arready` only asserted in the shared `IDLE` state,
every other state has all three effectively unavailable (0 or, for `arready`,
condition-gated), making simultaneous read+write processing structurally impossible.

---

## 6. Rules this module must satisfy

1. **Reset unconditional top priority**, checked first, every cycle.
2. **READY is a binding commitment**, not a conditional maybe — if READY and VALID are
   both high on a cycle, that transfer WILL be processed. (This is the rule v3 fixes
   a violation of — now enforced structurally per §4.1/§4.2.)
3. **VALID stays stable with its data until READY.** `bvalid`/`bresp` fixed once
   entered in `WRITE_RESP` until `bready`; `rvalid`/`rdata`/`rresp` likewise in
   `READ_SEND`. APB side: `paddr`/`pwdata`/`pwrite`/`psel` held steady from
   `APB_SETUP` through `APB_ACCESS` until `pready`.
4. **`penable` low for exactly the one cycle of `APB_SETUP`**, high through `APB_ACCESS`.
5. **No bursts, one outstanding transaction at a time** — true by construction (§5).
6. **Pulse discipline** — no signal computed as `(state == X)` when it should only be
   true for the one cycle transitioning into X.

---

## 7. Testing plan

Dummy APB stub: configurable N-cycle `pready` delay (N=0 and N>0), `pslverr`-injection mode.

- AW-then-W, W-then-AW, AW+W together
- Plain read
- Back-to-back writes; back-to-back reads
- `bready`/`rready` held low for multiple cycles
- Reset mid-transaction, various states
- SLVERR path
- **Simultaneous write+read offer** (`AWVALID`+`WVALID`+`ARVALID` same `IDLE` cycle):
  confirm write serviced first, **confirm `arready` is actually LOW that cycle** (this
  is the specific case the v3 fix targets — check the signal value directly, not just
  the end behavior), read correctly serviced once `IDLE` is reached again.
- Read arrives during an in-progress write (`ARVALID` while FSM is anywhere
  mid-write): confirm `arready` stays low the entire time.
- **New, v3-specific regression check**: with only `ARVALID` asserted (no AW/W
  activity at all), confirm `arready` DOES go high and the read IS processed — i.e.
  the fix didn't overcorrect into never accepting reads.

---

## 8. Explicitly out of scope for this module (deferred)

- Address decoding / per-peripheral `psel_x` generation — separate module, deferred.
- Anything Timer/GPIO/PWM-specific — this module is fully generic.
