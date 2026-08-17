# Timer APB Wrapper — Design v2 (adds pslverr for invalid register accesses)

> **Revision note (v1 -> v2):** v1 decoded registers using only `paddr[3:2]` (2 bits -> 4
> combinations, one per defined register), with no check on the remaining address bits. Bug
> (found by Sagar, while working out the decoder/wrapper interconnect): since Timer's whole
> `0x00`-`0xFF` window reaches this wrapper (the top-level decoder only screens on `paddr[9:8]`
> to pick Timer vs GPIO vs PWM), any address inside that window whose `paddr[3:2]` bits happen to
> match a real register's — e.g. `0x40`, `0x80`, `0xF0` (`paddr[3:2]=00`, same as `TIMER_CTRL`) —
> silently aliased onto that register. Worst case: a write to `0x40` with `pwdata[0]=1` would
> silently fire a real `start` pulse, an unintended side effect from what should be an invalid
> access. Fixed in v2 by checking the FULL relevant address (`paddr[7:0]`) against the four exact
> defined register addresses, and reporting anything else as a genuine APB error via a new
> `pslverr` output — consistent with how the top-level decoder already reports its own
> out-of-range addresses. Misaligned addresses (e.g. `0x01`, `0x02`, `0x03`) are also treated as
> invalid, not silently rounded down to the register they'd fall within — same reasoning: an
> access that isn't exactly one of the four defined register addresses has no business succeeding
> silently.
>
> **No changes to `timer_counter.sv`, the AXI-to-APB bridge, or `apb_addr_decoder.sv`** — this
> revision is scoped entirely to `timer_apb_wrapper`. The decoder's `pslverr_timer` input, which
> was previously tied to a constant `1'b0` (Timer wrapper had no genuine error condition), now
> connects to a real signal.

---

## 1. Register map — unchanged

| Register | Address | Type | Behavior |
|---|---|---|---|
| `TIMER_CTRL`   | `0x00` | Write-only | No storage. Bit 0, written 1, fires a single-cycle `start` pulse into the core. Reads always return `32'd0`. |
| `TIMER_RELOAD` | `0x04` | R/W | Real flip-flop. Software writes the countdown value before triggering `start`; readable back. Drives the core's `reload_val` input continuously. |
| `TIMER_COUNT`  | `0x08` | RO | Passthrough of the core's `count` output. |
| `TIMER_STATUS` | `0x0C` | RO | Passthrough of the core's `expired` output (bit 0). |

These are the ONLY four valid addresses in Timer's `0x00`-`0xFF` window. Everything else in that
window — including `0x10`-`0xFF` and any misaligned address like `0x01`/`0x02`/`0x03`/`0x05` — is
now an explicitly **invalid Timer register access**.

---

## 2. Ports (updated — one new output)

**APB slave side (in from decoder):**
`clk, rst` (sync, active-high reset) — `psel, penable, paddr[31:0], pwdata[31:0], pwrite` in —
`prdata[31:0], pready, pslverr` out. **`pslverr` is new in v2.**

**Core instance (`timer_counter`) — unchanged from v1:**
in: `clk`, `rst`, `start`, `reload_val[31:0]`
out: `count[31:0]`, `expired`

---

## 3. Address validity check (new, combinational)

Checks the full byte address, not just `paddr[3:2]` — this is what catches both out-of-range
addresses (`0x10`-`0xFF`) and misaligned ones (`0x01`-`0x03`, etc.) in one condition:

```systemverilog
wire valid_reg = (paddr[7:0] == 8'h00) || (paddr[7:0] == 8'h04) ||
                  (paddr[7:0] == 8'h08) || (paddr[7:0] == 8'h0C);
```

`paddr[31:8]` is not checked here — by the time an access reaches this wrapper, the top-level
decoder has already gated `psel_timer` on `paddr[9:8]==2'b00`, guaranteeing the upper bits placed
this access inside Timer's window. This wrapper only needs to further discriminate *within* that
already-guaranteed window.

`reg_sel` (used for the write/read muxes below) is still derived from `paddr[3:2]` for
convenience, but is now only trusted when `valid_reg` is true — see §4/§5.

---

## 4. Write behavior (updated)

```systemverilog
wire write_commit = psel && penable && pwrite;

always_ff @(posedge clk) begin
    if (rst) begin
        reload_val_reg <= 32'd0;
    end
    else if (write_commit && valid_reg && (reg_sel == ADDR_RELOAD)) begin
        reload_val_reg <= pwdata;
    end
end

// start: unchanged condition, but now also gated on valid_reg — a write to
// an invalid address can never fire start, even if its paddr[3:2] bits
// happen to coincide with ADDR_CTRL's.
assign start = write_commit && valid_reg && (reg_sel == ADDR_CTRL) && pwdata[0];
```

**A write to an invalid address has NO side effects whatsoever** — `reload_val_reg` does not
change, `start` does not fire. This directly fixes the `0x40`-aliases-to-`TIMER_CTRL` bug: `0x40`
now fails `valid_reg`, so even with `pwdata[0]=1`, `start` cannot fire.

---

## 5. Read behavior (updated)

```systemverilog
always_comb begin
    if (!valid_reg) begin
        prdata = 32'd0;
    end
    else begin
        case (reg_sel)
            ADDR_CTRL:   prdata = 32'd0;             // write-only, no storage
            ADDR_RELOAD: prdata = reload_val_reg;
            ADDR_COUNT:  prdata = count;              // core passthrough
            ADDR_STATUS: prdata = {31'd0, expired};   // core passthrough
            default:     prdata = 32'd0;              // unreachable given valid_reg guard; kept for no-inferred-latch discipline
        endcase
    end
end
```

A read from an invalid address returns `32'd0` — same bit pattern as a `TIMER_CTRL` read, but for
a different reason (no valid register selected at all, vs. a genuinely write-only register). The
distinguishing signal for software is `pslverr`, not `prdata`'s value — see §6.

---

## 6. `pslverr` — new output

```systemverilog
assign pslverr = psel && penable && !valid_reg;
```

Asserted for exactly one cycle, the same `ACCESS` cycle as any other response signal, whenever a
transaction (read OR write) targets an address inside Timer's window that isn't one of the four
defined registers. Applies uniformly to reads and writes — there is no special case where an
invalid write is silently OK but an invalid read errors, or vice versa; both are simply invalid
accesses.

`pready` remains **unconditionally `1'b1`, unchanged from v1** — an invalid access is still
instantly (and truthfully) "done" from a timing perspective; it's just done with an error
response rather than a success. This mirrors exactly how the top-level decoder's own default
slave behaves (`pready=1, pslverr=1` together, no extra wait states for an error).

---

## 7. Updated interface summary

```systemverilog
module timer_apb_wrapper (
    input  logic        clk,
    input  logic        rst,
    input  logic         psel,
    input  logic         penable,
    input  logic [31:0] paddr,
    input  logic [31:0] pwdata,
    input  logic         pwrite,
    output logic [31:0] prdata,
    output logic         pready,
    output logic         pslverr    // NEW in v2
);
```

---

## 8. Rules this module must satisfy (updated)

1. Reset unconditional top priority for `reload_val_reg`.
2. `start` exactly one cycle wide, AND only ever fires for the exact `TIMER_CTRL` address — never
   for an alias.
3. `TIMER_CTRL` has no storage — reads always return 0.
4. `pready` truthful-and-trivial: tied high, valid for both successful and error responses alike.
5. No inferred latches — `prdata` mux has full case coverage including `default`, now nested
   inside the `valid_reg` check.
6. **New: `pslverr` must be truthful** — asserted if and only if the current transaction's
   address does not exactly match one of the four defined registers, checked on the full
   `paddr[7:0]`, for both reads and writes. An invalid write must never have any side effect.

---

## 9. Updated testing plan

All v1 cases still apply (RELOAD round-trip, CTRL write-only, start-only-on-ACCESS timing,
COUNT/STATUS live tracking, restart-from-DONE, reset-mid-countdown, RELOAD-only-doesn't-start),
plus:

- **`0x40` write with `pwdata[0]=1`**: confirm `pslverr=1`, confirm `start` does NOT fire (core
  stays in its prior state) — this is the exact case that exposed the bug.
- **`0x80`, `0xF0` reads**: confirm `pslverr=1`, `prdata=0`.
- **Misaligned valid-register-adjacent addresses** `0x01`, `0x02`, `0x03`, `0x05`: confirm
  `pslverr=1` on each — proves the check isn't accidentally re-truncating via `paddr[3:2]`
  somewhere.
- **Regression**: re-run all four real register addresses (`0x00`/`0x04`/`0x08`/`0x0C`) and
  confirm `pslverr=0` on every one — proves the new check doesn't false-positive on legitimate
  accesses.
- **Invalid write has zero side effects**: write `0x40` with `pwdata[0]=1` while the core is
  IDLE; confirm `count`/`expired` unchanged, then send a real `TIMER_CTRL` write and confirm the
  core starts normally afterward (proves the invalid access didn't corrupt any wrapper-internal
  state either).

---

## 10. Updated top-level decoder interconnect assumptions

Only one line changes from the previously delivered interconnect doc — `pslverr_timer` now
connects to a real signal instead of a tied-off constant:

```systemverilog
timer_apb_wrapper u_timer_wrapper (
    .clk     (clk),
    .rst     (rst),
    .psel    (psel_timer),
    .penable (penable),
    .paddr   (paddr),
    .pwdata  (pwdata),
    .pwrite  (pwrite),
    .prdata  (prdata_timer),
    .pready  (pready_timer),
    .pslverr (pslverr_timer)   // NEW: was tied to 1'b0 in v1, now a real wrapper output
);

apb_addr_decoder u_decoder (
    // ... unchanged ...
    .pslverr_timer (pslverr_timer),   // was (1'b0) in the v1 interconnect doc
    // ... unchanged ...
);
```

GPIO/PWM wrappers, once built, should follow this same pattern from the start (real `pslverr`
output, full-address validity check) rather than repeating v1's shortcut.

---

## 11. Explicitly out of scope (unchanged)

- `wstrb`/byte-enable partial writes — full-word writes only.
- Any GPIO/PWM-specific logic.
