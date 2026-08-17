# Decoder <-> Timer APB Wrapper Interconnect

Top-level wiring between `apb_addr_decoder` and `timer_apb_wrapper` (the first of three
eventual peripheral connections; GPIO/PWM follow the identical pattern once built).

```systemverilog
// Broadcast signals — same wires fan out to ALL peripheral wrappers unchanged.
// Only the selected wrapper's own psel_x actually reacts.
apb_addr_decoder u_decoder (
    .clk           (clk),
    .rst           (rst),
    .bridge_psel   (psel),          // from bridge
    .paddr         (paddr),         // from bridge
    .pwdata        (pwdata),        // from bridge
    .pwrite        (pwrite),        // from bridge
    .penable       (penable),       // from bridge

    .psel_timer    (psel_timer),    // -> timer_apb_wrapper.psel
    .psel_gpio     (psel_gpio),     // -> gpio wrapper (not built yet)
    .psel_pwm      (psel_pwm),      // -> pwm wrapper (not built yet)

    .pready_timer  (pready_timer),  // <- timer_apb_wrapper.pready
    .prdata_timer  (prdata_timer),  // <- timer_apb_wrapper.prdata
    .pslverr_timer (1'b0),          // Timer never errors — see rationale below

    .pready_gpio   (1'b1),          // tie off until GPIO exists (placeholder)
    .prdata_gpio   (32'd0),
    .pslverr_gpio  (1'b0),
    .pready_pwm    (1'b1),          // tie off until PWM exists (placeholder)
    .prdata_pwm    (32'd0),
    .pslverr_pwm   (1'b0),

    .pready        (pready),        // -> bridge
    .prdata        (prdata),        // -> bridge
    .pslverr       (pslverr)        // -> bridge
);

timer_apb_wrapper u_timer_wrapper (
    .clk     (clk),
    .rst     (rst),
    .psel    (psel_timer),   // <- decoder's per-peripheral select, NOT the bridge's raw psel
    .penable (penable),      // broadcast, same as decoder's own penable input
    .paddr   (paddr),        // broadcast
    .pwdata  (pwdata),       // broadcast
    .pwrite  (pwrite),       // broadcast
    .prdata  (prdata_timer), // -> decoder
    .pready  (pready_timer)  // -> decoder
);
```

## Key points

1. **`psel_timer` replaces the bridge's raw `psel` as the wrapper's `psel` input.** The wrapper
   must only react when the decoder has actually selected Timer's address range — not merely
   whenever the bridge has any transaction active. Everything else (`paddr`, `pwdata`, `pwrite`,
   `penable`) is broadcast unchanged to every wrapper; `psel_x` is the only signal that
   distinguishes "this transaction is for me" per peripheral.

2. **`pslverr_timer` tied to `1'b0` at the top level, not a wrapper output.** The decoder's mux
   interface requires every peripheral behind it to supply a `pslverr` signal (generic,
   peripheral-agnostic contract — same reasoning as the decoder's own "does not care how long a
   peripheral takes" design note). But the Timer wrapper itself has no real failure mode: its
   address decode is total (`paddr[3:2]`, 2 bits, exactly 4 registers, no gaps), and `pready` is
   unconditionally high. Since it can never actually fail, tying its `pslverr` input on the
   decoder side to a constant `1'b0` is the honest choice — no wrapper-side change needed.

3. **GPIO/PWM ports tied off as placeholders** until those wrappers exist, so the decoder can be
   instantiated and tested standalone with just Timer connected. `pready_x` tied high (never
   blocks), `pslverr_x` tied low (never errors), `prdata_x` tied to 0 (inert) — mirrors exactly
   how the decoder's own testbench already stubbed these signals.
