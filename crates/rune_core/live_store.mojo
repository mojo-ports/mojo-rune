# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/live.rs (Source, Wake, Subscription)
# and crates/rune-core/src/live/seqlock.rs, single-threaded redesign (threads: step 158).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Arena store behind `Live`, `LiveText`, `LiveRev` and the window wake.

Every Rust `Arc<Source>` is a `UInt32` handle into the parallel lists of `LiveStore`; the arena never
frees a source, so handle equality is pointer identity (`Arc::ptr_eq`). The seqlock slot becomes plain
fields: one writer, no torn reads, and the same `op_seq` rules (`(generation << 2) | kind`, bumped on
every observable publish, unchanged by `store_quiet`).

Wake: the Rust callback becomes a fire counter. `fires` counts what the callback would have run for,
and `fires_hidden` counts fires that happened while the window was hidden (must stay 0). The host
drains the counters instead of being called. `Subscription` is the index of a listener cell.

Deviations: listeners are a flat list (`lst_*`), newest entry last, walked newest first as Rust's
prepend-list is. Clock identity is the caller's `UInt64` id; linear start times are kept per
(source, clock) with no pruning of dead clocks (Rust drops them through `Weak`). Wakes are never
reclaimed; `release_wake` only marks them dead so `notify` skips them. The thread-race tests are
replayed deterministically in tests/test_live_threads.mojo.
Build with `--fp-mode contract=off` for bit-exact comparisons.
"""
from std.math import isfinite
from std.memory import bitcast

comptime KIND_MASK: UInt64 = 3
comptime KIND_SET: UInt64 = 0
comptime KIND_SNAP: UInt64 = 1
comptime KIND_PULSE: UInt64 = 2
comptime KIND_MOVING: UInt64 = 3

comptime MODE_LIVE: UInt8 = 0
comptime MODE_DECL: UInt8 = 1
comptime MODE_AUTO_CLOSED: UInt8 = 2
comptime MODE_AUTO_OPEN: UInt8 = 3

comptime WAKE_PENDING: UInt8 = 1
comptime WAKE_HIDDEN: UInt8 = 2


@fieldwise_init
struct Snapshot(Copyable, ImplicitlyCopyable):
    """Coherent `(op_seq, value, active, hold_ns)` of one source."""
    var op_seq: UInt64
    var value: UInt128
    var active: UInt128
    var hold_ns: UInt64

    def kind(self) -> UInt64:
        return self.op_seq & KIND_MASK


def wrap_inc(x: UInt64) -> UInt64:
    """`x.wrapping_add(1)` (Mojo 1.3 has no wrapping operator)."""
    return 0 if x == UInt64.max else x + 1


def next_op_seq(cur_op_seq: UInt64, kind: UInt64) -> UInt64:
    """`(((cur >> 2) + 1) << 2) | kind`, wrapping like the Rust `wrapping_add`."""
    return (wrap_inc(cur_op_seq >> 2) << 2) | (kind & KIND_MASK)


struct LiveStore(Movable):
    # ---- sources (one entry per Rust `Source`), indexed by handle
    var value: List[UInt128]
    var active: List[UInt128]
    var hold_ns: List[UInt64]
    var op_seq: List[UInt64]
    var mode: List[UInt8]
    var rev: List[UInt64]  # LiveRev's counter (an AtomicU64 beside the Source in Rust)
    var text: List[String]  # LiveText payload; `value` holds its revision
    var is_linear: List[Bool]
    var lin_from: List[UInt128]
    var lin_duration: List[Float64]
    # linear starts: flat, one row per (source, clock) that has started
    var start_src: List[UInt32]
    var start_clock: List[UInt64]
    var start_at: List[Float64]
    # listeners: flat, appended; the Rust prepend-list is walked newest first
    var lst_src: List[UInt32]
    var lst_wake: List[UInt32]
    var lst_active: List[Bool]
    # wakes, indexed by wake handle
    var wake_flags: List[UInt8]
    var wake_alive: List[Bool]
    var wake_fires: List[Int]
    var wake_fires_hidden: List[Int]

    def __init__(out self):
        self.value = List[UInt128]()
        self.active = List[UInt128]()
        self.hold_ns = List[UInt64]()
        self.op_seq = List[UInt64]()
        self.mode = List[UInt8]()
        self.rev = List[UInt64]()
        self.text = List[String]()
        self.is_linear = List[Bool]()
        self.lin_from = List[UInt128]()
        self.lin_duration = List[Float64]()
        self.start_src = List[UInt32]()
        self.start_clock = List[UInt64]()
        self.start_at = List[Float64]()
        self.lst_src = List[UInt32]()
        self.lst_wake = List[UInt32]()
        self.lst_active = List[Bool]()
        self.wake_flags = List[UInt8]()
        self.wake_alive = List[Bool]()
        self.wake_fires = List[Int]()
        self.wake_fires_hidden = List[Int]()

    # ------------------------------------------------------------------ sources

    def new_source(mut self, value: UInt128, initial_kind: UInt64, mode: UInt8) -> UInt32:
        """`Source::new_with_kind_and_mode`: the op sequence starts at generation 0 with `initial_kind`."""
        var h = UInt32(len(self.value))
        self.value.append(value)
        self.active.append(0)
        self.hold_ns.append(0)
        self.op_seq.append(initial_kind & KIND_MASK)
        self.mode.append(mode)
        self.rev.append(0)
        self.text.append(String(""))
        self.is_linear.append(False)
        self.lin_from.append(0)
        self.lin_duration.append(0.0)
        return h

    def snapshot(self, h: UInt32) -> Snapshot:
        var i = Int(h)
        return Snapshot(self.op_seq[i], self.value[i], self.active[i], self.hold_ns[i])

    def load_value(self, h: UInt32) -> UInt128:
        return self.value[Int(h)]

    def load_kind(self, h: UInt32) -> UInt64:
        return self.op_seq[Int(h)] & KIND_MASK

    def publish_set(mut self, h: UInt32, bits: UInt128) -> Bool:
        """`Live::set`: false (and no generation change) when `(value, kind)` is already SET or SNAP at `bits`."""
        var i = Int(h)
        var cur_op = self.op_seq[i]
        var cur_kind = cur_op & KIND_MASK
        if (cur_kind == KIND_SET or cur_kind == KIND_SNAP) and self.value[i] == bits:
            return False
        self.value[i] = bits
        self.op_seq[i] = next_op_seq(cur_op, KIND_SET)
        return True

    def publish_snap(mut self, h: UInt32, bits: UInt128) -> Bool:
        """`Live::snap`: false when already SNAP at `bits`."""
        var i = Int(h)
        var cur_op = self.op_seq[i]
        if (cur_op & KIND_MASK) == KIND_SNAP and self.value[i] == bits:
            return False
        self.value[i] = bits
        self.op_seq[i] = next_op_seq(cur_op, KIND_SNAP)
        return True

    def publish_moving(mut self, h: UInt32, bits: UInt128, velocity: UInt128):
        var i = Int(h)
        var cur_op = self.op_seq[i]
        self.value[i] = bits
        self.active[i] = velocity
        self.op_seq[i] = next_op_seq(cur_op, KIND_MOVING)

    def publish_pulse(mut self, h: UInt32, active_bits: UInt128, rest_bits: UInt128, hold_ns: UInt64):
        var i = Int(h)
        var cur_op = self.op_seq[i]
        self.value[i] = rest_bits
        self.active[i] = active_bits
        self.hold_ns[i] = hold_ns
        self.op_seq[i] = next_op_seq(cur_op, KIND_PULSE)

    def store_quiet(mut self, h: UInt32, bits: UInt128):
        """`Live::store_quiet`: changes the value but not `op_seq`."""
        self.value[Int(h)] = bits

    def bump_text_rev(mut self, h: UInt32, kind: UInt64):
        var i = Int(h)
        var cur_op = self.op_seq[i]
        var v = self.value[i]
        self.value[i] = 0 if v == UInt128.max else v + 1
        self.op_seq[i] = next_op_seq(cur_op, kind)

    # ------------------------------------------------------------------ wakes

    def new_wake(mut self) -> UInt32:
        """`Wake::new`: starts visible and idle."""
        var w = UInt32(len(self.wake_flags))
        self.wake_flags.append(0)
        self.wake_alive.append(True)
        self.wake_fires.append(0)
        self.wake_fires_hidden.append(0)
        return w

    def release_wake(mut self, w: UInt32):
        """Dropping the last `Arc<Wake>`: subscriptions stop reaching it."""
        self.wake_alive[Int(w)] = False

    def wake_fire(mut self, w: UInt32):
        var i = Int(w)
        if (self.wake_flags[i] & WAKE_HIDDEN) != 0:
            self.wake_fires_hidden[i] += 1
        self.wake_fires[i] += 1

    def wake_set_visible(mut self, w: UInt32, visible: Bool) -> UInt8:
        var i = Int(w)
        var old = self.wake_flags[i]
        if visible:
            self.wake_flags[i] = old & ~WAKE_HIDDEN
        else:
            self.wake_flags[i] = old | WAKE_HIDDEN
        return old

    def wake_after_visibility(mut self, w: UInt32, visible: Bool, old: UInt8):
        if visible and old == (WAKE_HIDDEN | WAKE_PENDING):
            self.wake_fire(w)

    def wake_set_pending(mut self, w: UInt32) -> UInt8:
        var i = Int(w)
        var old = self.wake_flags[i]
        self.wake_flags[i] = old | WAKE_PENDING
        return old

    def wake_after_publish(mut self, w: UInt32, old: UInt8):
        # Only a publisher that found an idle window wakes, and only while the window is visible.
        if old == 0 and (self.wake_flags[Int(w)] & WAKE_HIDDEN) == 0:
            self.wake_fire(w)

    def wake_visible(mut self, w: UInt32, visible: Bool):
        """`Wake::visible`: change visibility, then deliver a show that finds pending work."""
        var old = self.wake_set_visible(w, visible)
        self.wake_after_visibility(w, visible, old)

    def wake_notify(mut self, w: UInt32):
        """`Wake::notify`: mark pending and wake if this publisher found the window idle."""
        var old = self.wake_set_pending(w)
        self.wake_after_publish(w, old)

    def wake_take_visible(mut self, w: UInt32) -> Bool:
        """The host takes the flags; true when any were set."""
        var i = Int(w)
        var old = self.wake_flags[i]
        self.wake_flags[i] = 0
        return old != 0

    def wake_visible_pending(self, w: UInt32) -> Bool:
        return self.wake_flags[Int(w)] == WAKE_PENDING

    def wake_probe(self, w: UInt32) -> Tuple[Bool, Bool]:
        """(visible, pending)."""
        var f = self.wake_flags[Int(w)]
        return (
            (f & WAKE_HIDDEN) == 0,
            (f & WAKE_PENDING) != 0,
        )

    # ------------------------------------------------------------------ subscriptions

    def subscribe(mut self, src: UInt32, w: UInt32) -> UInt32:
        """`Source::subscribe`: one listener per (source, wake); a repeat re-activates it and returns the same cell."""
        for k in range(len(self.lst_src) - 1, -1, -1):
            if self.lst_src[k] == src and self.lst_wake[k] == w:
                self.lst_active[k] = True
                return UInt32(k)
        var k = UInt32(len(self.lst_src))
        self.lst_src.append(src)
        self.lst_wake.append(w)
        self.lst_active.append(True)
        return k

    def set_subscription_active(mut self, sub: UInt32, active: Bool):
        """`subscription.active.store`."""
        self.lst_active[Int(sub)] = active

    def notify(mut self, src: UInt32):
        """`Source::notify`: wake every active listener whose wake is alive, newest first."""
        for k in range(len(self.lst_src) - 1, -1, -1):
            if self.lst_src[k] == src and self.lst_active[k]:
                var w = self.lst_wake[k]
                if self.wake_alive[Int(w)]:
                    self.wake_notify(w)

    def has_active_subscribers(self, src: UInt32) -> Bool:
        """True for a linear source, or any active listener on a live wake."""
        if self.is_linear[Int(src)]:
            return True
        for k in range(len(self.lst_src)):
            if self.lst_src[k] == src and self.lst_active[k] and self.wake_alive[Int(self.lst_wake[k])]:
                return True
        return False
