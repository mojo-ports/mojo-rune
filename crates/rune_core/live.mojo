# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/live.rs (Live, LiveText, LiveRev,
# Tween, Binding, Bound, LatchOp, Property); the store is live_store.mojo.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Latest-wins property values. Single-threaded: `Live` is a handle into a `LiveStore` that the caller passes in.

Mapping: `Live<T>` becomes `Live` with one typed method family per value shape (`set_f32`, `set_lanes`...),
because Mojo 1.3 cannot give stdlib SIMD or the `Color` struct a `LiveValue` trait from this module. The
encoding is the Rust one: NaN is rejected, ±inf clamps to ±f32::MAX, -0.0 becomes +0.0, and multi-lane
values pack lane k at bits 32k. `Bound` is not generic; it only stores handles.

Deviations: `Binding` is built from `Live.binding()`, `Tween.binding()` (Rust `From<&T>`); `Bound.new` takes
a `Binding`. `Bound::matches_for_diff` compares the `enter`/`leave` anims by presence only, because
`Anim` has no equality in the Mojo motion port (open item, see the step 56 report). `Bound` struct literal
test is not ported (no struct-literal construction hook). `Bound.read` takes the clock id, not `&Arc<()>`.
Build with `--fp-mode contract=off` for bit-exact comparisons.
"""
from std.math import isfinite, isnan
from std.memory import bitcast
from rune_core.live_store import (
    LiveStore,
    Snapshot,
    wrap_inc,
    KIND_SET,
    KIND_SNAP,
    KIND_PULSE,
    KIND_MOVING,
    KIND_MASK,
    MODE_LIVE,
    MODE_DECL,
    MODE_AUTO_CLOSED,
    MODE_AUTO_OPEN,
)
from rune_motion.curve import Anim, sanitize_rest_within

comptime F32_MAX: Float32 = 3.4028234663852886e38
comptime MAX_LIVE_SIZE: Float32 = 1_000_000.0

comptime LATCH_SNAP: UInt8 = 0
comptime LATCH_SET: UInt8 = 1
comptime LATCH_PULSE: UInt8 = 2
comptime LATCH_MOVING: UInt8 = 3

# Property codes (Rust `Property` order).
comptime P_OPACITY: UInt8 = 0
comptime P_OFFSET: UInt8 = 1
comptime P_SCALE: UInt8 = 2
comptime P_ROTATION: UInt8 = 3
comptime P_ROTATE_Y: UInt8 = 4
comptime P_ROTATE_X: UInt8 = 5
comptime P_FILL: UInt8 = 6
comptime P_RECT: UInt8 = 7
comptime P_BLUR: UInt8 = 8
comptime P_MOTION_BLUR: UInt8 = 9
comptime P_MOTION_BLUR_AFFINE: UInt8 = 10
comptime P_TRIM: UInt8 = 11
comptime P_TEXT_COLOR: UInt8 = 12
comptime P_BORDER: UInt8 = 13
comptime P_SHADOW: UInt8 = 14
comptime P_GRADIENT_TOP: UInt8 = 15
comptime P_GRADIENT_BOTTOM: UInt8 = 16
comptime P_CONIC_ANGLE: UInt8 = 17
comptime P_DASH_PHASE: UInt8 = 18
comptime P_RANGE_VALUE: UInt8 = 19
comptime P_ICON_PROGRESS: UInt8 = 20
comptime P_WIDTH_FRAC: UInt8 = 21
comptime P_HEIGHT_FRAC: UInt8 = 22
comptime P_WIDTH: UInt8 = 23
comptime P_HEIGHT: UInt8 = 24


def property_is_color(p: UInt8) -> Bool:
    return (
        p == P_FILL
        or p == P_TEXT_COLOR
        or p == P_BORDER
        or p == P_SHADOW
        or p == P_GRADIENT_TOP
        or p == P_GRADIENT_BOTTOM
    )


def property_is_layout_size(p: UInt8) -> Bool:
    return p == P_WIDTH or p == P_HEIGHT


# ---------------------------------------------------------------- encoding

def lane_bits(x: Float32) -> Optional[UInt32]:
    """`f32::encode`: None for NaN; 0.0 for ±0.0; otherwise clamp to ±f32::MAX."""
    if isnan(x):
        return Optional[UInt32]()
    var y: Float32 = 0.0
    if x != 0.0:
        y = x
        if y < -F32_MAX:
            y = -F32_MAX
        elif y > F32_MAX:
            y = F32_MAX
    return Optional[UInt32](bitcast[DType.uint32](y))


def lane_value(bits: UInt128) -> Float32:
    """`f32::decode`: the low 32 bits as an f32."""
    return bitcast[DType.float32](UInt32(bits & UInt128(0xFFFFFFFF)))


def encode_f32(x: Float32) -> Optional[UInt128]:
    var b = lane_bits(x)
    if not b:
        return Optional[UInt128]()
    return Optional[UInt128](UInt128(b.value()))


def encode_lanes(v: SIMD[DType.float32, 4], n: Int) -> Optional[UInt128]:
    """`[f32; n]::encode` for n = 2 or 4: any NaN lane rejects the whole value."""
    var out: UInt128 = 0
    for k in range(n):
        var b = lane_bits(v[k])
        if not b:
            return Optional[UInt128]()
        out |= UInt128(b.value()) << UInt128(32 * k)
    return Optional[UInt128](out)


def decode_lanes(bits: UInt128) -> SIMD[DType.float32, 4]:
    return SIMD[DType.float32, 4](
        lane_value(bits),
        lane_value(bits >> 32),
        lane_value(bits >> 64),
        lane_value(bits >> 96),
    )


def encode_declarative_size(value: Float32) -> UInt128:
    """Finite: clamp to [0, MAX_LIVE_SIZE], -0.0 becomes +0.0. Non-finite: NaN bits."""
    if isfinite(value):
        var c = value
        if c < 0.0:
            c = 0.0
        elif c > MAX_LIVE_SIZE:
            c = MAX_LIVE_SIZE
        if c == 0.0:
            c = 0.0
        return UInt128(bitcast[DType.uint32](c))
    return UInt128(bitcast[DType.uint32](Float32(0.0) / Float32(0.0)))


# ---------------------------------------------------------------- latch ops

@fieldwise_init
struct LatchOp(Copyable, ImplicitlyCopyable):
    """What a `Bound` read tells the element to do. `a`/`b`: Snap/Set bits in `a`; Pulse `active` in `a`,
    `rest` in `b`; Moving `to` in `a`, `velocity` in `b`. `hold` is seconds (Pulse only)."""
    var kind: UInt8
    var a: UInt128
    var b: UInt128
    var hold: Float64


def decode_op(snap: Snapshot) -> LatchOp:
    var k = snap.kind()
    if k == KIND_SNAP:
        return LatchOp(LATCH_SNAP, snap.value, 0, 0.0)
    if k == KIND_SET:
        return LatchOp(LATCH_SET, snap.value, 0, 0.0)
    if k == KIND_MOVING:
        return LatchOp(LATCH_MOVING, snap.value, snap.active, 0.0)
    return LatchOp(LATCH_PULSE, snap.active, snap.value, Float64(snap.hold_ns) * 1e-9)


# ---------------------------------------------------------------- linear tween

def linear_sample(from_bits: UInt128, duration: Float64, to_bits: UInt128, elapsed: Optional[Float64]) -> Tuple[UInt128, Bool]:
    """`Linear::sample`: (bits, active)."""
    if not isfinite(duration) or duration <= 0.0:
        return (to_bits, False)
    if not elapsed or not isfinite(elapsed.value()):
        return (from_bits, False)
    var t = elapsed.value() / duration
    if t < 0.0:
        t = 0.0
    elif t > 1.0:
        t = 1.0
    if t >= 1.0:
        return (to_bits, False)
    if t == 0.0:
        return (from_bits, True)
    var bits: UInt128 = 0
    for lane in range(4):
        var sh = UInt128(32 * lane)
        var a = Float64(lane_value(from_bits >> sh))
        var b = Float64(lane_value(to_bits >> sh))
        var r = Float32(a * (1.0 - t) + b * t)
        var e = lane_bits(r)
        var u: UInt32 = 0
        if e:
            u = e.value()
        bits |= UInt128(u) << sh
    return (bits, True)


def linear_find_start(s: LiveStore, src: UInt32, clock: UInt64) -> Int:
    for k in range(len(s.start_src)):
        if s.start_src[k] == src and s.start_clock[k] == clock:
            return k
    return -1


def linear_start(mut s: LiveStore, src: UInt32, clock: UInt64, now: Float64) -> Optional[Float64]:
    """`Linear::start`: the clock's first finite read is its start; later reads return it."""
    var k = linear_find_start(s, src, clock)
    if k >= 0:
        return Optional[Float64](s.start_at[k])
    if not isfinite(now):
        return Optional[Float64]()
    s.start_src.append(src)
    s.start_clock.append(clock)
    s.start_at.append(now)
    return Optional[Float64](now)


def linear_peek_start(s: LiveStore, src: UInt32, clock: UInt64, now: Float64) -> Optional[Float64]:
    """`Linear::peek_start`: like `linear_start` without recording the start."""
    var k = linear_find_start(s, src, clock)
    if k >= 0:
        return Optional[Float64](s.start_at[k])
    if isfinite(now):
        return Optional[Float64](now)
    return Optional[Float64]()


def elapsed_since(start: Optional[Float64], now: Float64) -> Optional[Float64]:
    if start:
        return Optional[Float64](now - start.value())
    return Optional[Float64]()


# ---------------------------------------------------------------- Live

@fieldwise_init
struct Live(Copyable, ImplicitlyCopyable):
    """Handle to a published value. Equal bit patterns do not wake."""
    var source: UInt32

    @staticmethod
    def new_bits(mut s: LiveStore, bits: UInt128) -> Live:
        return Live(s.new_source(bits, KIND_SET, MODE_LIVE))

    @staticmethod
    def new_f32(mut s: LiveStore, value: Float32) -> Live:
        var e = encode_f32(value)
        return Live.new_bits(s, e.value() if e else UInt128(0))

    @staticmethod
    def new_lanes(mut s: LiveStore, v: SIMD[DType.float32, 4], n: Int) -> Live:
        var e = encode_lanes(v, n)
        return Live.new_bits(s, e.value() if e else UInt128(0))

    # publish, returning whether the stored bit pattern changed
    def set_bits(self, mut s: LiveStore, bits: UInt128) -> Bool:
        if not s.publish_set(self.source, bits):
            return False
        s.notify(self.source)
        return True

    def set_f32(self, mut s: LiveStore, value: Float32) -> Bool:
        var e = encode_f32(value)
        if not e:
            return False
        return self.set_bits(s, e.value())

    def set_lanes(self, mut s: LiveStore, v: SIMD[DType.float32, 4], n: Int) -> Bool:
        var e = encode_lanes(v, n)
        if not e:
            return False
        return self.set_bits(s, e.value())

    def set_with_velocity_bits(self, mut s: LiveStore, bits: UInt128, velocity: UInt128):
        s.publish_moving(self.source, bits, velocity)
        s.notify(self.source)

    def set_with_velocity_f32(self, mut s: LiveStore, value: Float32, velocity: Float32) -> Bool:
        var e = encode_f32(value)
        var v = encode_f32(velocity)
        if not e or not v:
            return False
        self.set_with_velocity_bits(s, e.value(), v.value())
        return True

    def snap_bits(self, mut s: LiveStore, bits: UInt128) -> Bool:
        if not s.publish_snap(self.source, bits):
            return False
        s.notify(self.source)
        return True

    def snap_f32(self, mut s: LiveStore, value: Float32) -> Bool:
        var e = encode_f32(value)
        if not e:
            return False
        return self.snap_bits(s, e.value())

    def pulse_bits(self, mut s: LiveStore, active: UInt128, rest: UInt128, hold_ns: UInt64):
        s.publish_pulse(self.source, active, rest, hold_ns)
        s.notify(self.source)

    def pulse_f32(self, mut s: LiveStore, active: Float32, rest: Float32, hold_ns: UInt64) -> Bool:
        var a = encode_f32(active)
        var r = encode_f32(rest)
        if not a or not r:
            return False
        self.pulse_bits(s, a.value(), r.value(), hold_ns)
        return True

    def store_quiet_bits(self, mut s: LiveStore, bits: UInt128):
        s.store_quiet(self.source, bits)

    def get_bits(self, s: LiveStore) -> UInt128:
        return s.load_value(self.source)

    def get_f32(self, s: LiveStore) -> Float32:
        return lane_value(s.load_value(self.source))

    def get_lanes(self, s: LiveStore) -> SIMD[DType.float32, 4]:
        return decode_lanes(s.load_value(self.source))

    def binding(self) -> Binding:
        """`From<&Live<T>> for Binding<T>`."""
        return Binding(self.source, Optional[Anim](), Optional[Anim](), Optional[Float32]())

    def smooth_with(self, anim: Anim) -> Binding:
        return Binding(self.source, Optional[Anim](anim.copy()), Optional[Anim](), Optional[Float32]())


# ---------------------------------------------------------------- Tween

@fieldwise_init
struct Tween(Copyable, ImplicitlyCopyable):
    """A linear render-time track: `live` holds the target, `Linear` on the source has `from` and duration."""
    var live: Live

    @staticmethod
    def linear_f32(mut s: LiveStore, from_value: Float32, to_value: Float32, duration_secs: Float64) -> Tween:
        var live = Live.new_f32(s, to_value)
        var from_bits = encode_f32(from_value)
        s.is_linear[Int(live.source)] = True
        s.lin_from[Int(live.source)] = from_bits.value() if from_bits else UInt128(0)
        s.lin_duration[Int(live.source)] = duration_secs
        return Tween(live)

    def binding(self) -> Binding:
        return self.live.binding()


# ---------------------------------------------------------------- Binding

struct Binding(Copyable):
    """A `Live` plus its optional smoothing animations. `threshold` is the builder's rest_within value."""
    var live: UInt32
    var enter: Optional[Anim]
    var leave: Optional[Anim]
    var threshold: Optional[Float32]

    def __init__(out self, live: UInt32, var enter: Optional[Anim], var leave: Optional[Anim], var threshold: Optional[Float32]):
        self.live = live
        self.enter = enter^
        self.leave = leave^
        self.threshold = threshold^

    def rest(var self, var leave: Anim) -> Binding:
        """`Binding::rest`: same as `rest_with` for a spring."""
        return self^.rest_with(leave^)

    def rest_with(var self, var leave: Anim) -> Binding:
        """`Binding::rest_with`: the leave anim inherits the builder threshold unless it has its own."""
        if not leave.rest_within:
            leave.rest_within = self.threshold
        self.leave = Optional[Anim](leave^)
        return self^

    def rest_within(var self, pos: Float32) -> Binding:
        """`Binding::rest_within`: applies to enter and leave in either order; invalid values clear."""
        var t = sanitize_rest_within(pos)
        self.threshold = t
        if self.enter:
            var e = self.enter.value().copy()
            e.rest_within = t
            self.enter = Optional[Anim](e^)
        if self.leave:
            var l = self.leave.value().copy()
            l.rest_within = t
            self.leave = Optional[Anim](l^)
        return self^


# ---------------------------------------------------------------- LiveText

@fieldwise_init
struct LiveText(Copyable, ImplicitlyCopyable):
    """Latest-wins text; `value` in the store is its revision, the text itself is `LiveStore.text`."""
    var source: UInt32

    @staticmethod
    def new(mut s: LiveStore, text: String) -> LiveText:
        var h = s.new_source(0, KIND_SNAP, MODE_LIVE)
        s.text[Int(h)] = text
        return LiveText(h)

    def get(self, s: LiveStore) -> String:
        return s.text[Int(self.source)]

    def set(self, mut s: LiveStore, text: String) -> Bool:
        return self.write(s, text, False)

    def set_instant(self, mut s: LiveStore, text: String) -> Bool:
        return self.write(s, text, True)

    def write(self, mut s: LiveStore, text: String, instant: Bool) -> Bool:
        var kind = KIND_SNAP if instant else KIND_SET
        var same_kind = s.load_kind(self.source) == kind
        if s.text[Int(self.source)] == text and (not instant or same_kind):
            return False
        s.text[Int(self.source)] = text
        s.bump_text_rev(self.source, kind)
        s.notify(self.source)
        return True

    def is_dirty(self, s: LiveStore, seen: Optional[UInt128]) -> Bool:
        return not (seen and seen.value() == s.load_value(self.source))

    def read_mode(self, s: LiveStore, mut seen: Optional[UInt128]) -> Tuple[Bool, String, Bool]:
        """(dirty, text, instant). `instant` is true on first attach or after a snap."""
        if seen and seen.value() == s.load_value(self.source):
            return (False, String(""), False)
        var initial = not seen
        var snap = s.snapshot(self.source)
        var instant = initial or snap.kind() == KIND_SNAP
        seen = Optional[UInt128](snap.value)
        return (True, s.text[Int(self.source)], instant)


# ---------------------------------------------------------------- LiveRev

@fieldwise_init
struct LiveRev(Copyable, ImplicitlyCopyable):
    """Counter whose bump wakes subscribers. The counter is `LiveStore.rev`."""
    var source: UInt32

    @staticmethod
    def new(mut s: LiveStore) -> LiveRev:
        return LiveRev(s.new_source(0, KIND_SET, MODE_LIVE))

    def get(self, s: LiveStore) -> UInt64:
        return s.rev[Int(self.source)]

    def bump(self, mut s: LiveStore) -> UInt64:
        s.rev[Int(self.source)] = wrap_inc(s.rev[Int(self.source)])
        s.notify(self.source)
        return s.rev[Int(self.source)]


# ---------------------------------------------------------------- Bound

struct Bound(Copyable):
    """One element's binding: the source, the property, its anims and the last value it saw."""
    var source: UInt32
    var property: UInt8
    var enter: Optional[Anim]
    var leave: Optional[Anim]
    var seen_set: Bool
    var seen_value: UInt128
    var seen_op: UInt64

    def __init__(out self, source: UInt32, property: UInt8, var enter: Optional[Anim], var leave: Optional[Anim]):
        self.source = source
        self.property = property
        self.enter = enter^
        self.leave = leave^
        self.seen_set = False
        self.seen_value = 0
        self.seen_op = 0

    @staticmethod
    def new(binding: Binding, property: UInt8) -> Bound:
        return Bound(binding.live, property, binding.enter.copy(), binding.leave.copy())

    @staticmethod
    def declarative_f32(mut s: LiveStore, value: Float32, var anim: Anim, property: UInt8) -> Bound:
        var h = s.new_source(encode_declarative_size(value), KIND_SET, MODE_DECL)
        return Bound(h, property, Optional[Anim](anim^), Optional[Anim]())

    @staticmethod
    def declarative_auto(mut s: LiveStore, open: Bool, var anim: Anim, property: UInt8) -> Bound:
        var bits: UInt128 = UInt128(bitcast[DType.uint32](Float32(0.0) / Float32(0.0))) if open else UInt128(0)
        var mode = MODE_AUTO_OPEN if open else MODE_AUTO_CLOSED
        var h = s.new_source(bits, KIND_SET, mode)
        return Bound(h, property, Optional[Anim](anim^), Optional[Anim]())

    def mode(self, s: LiveStore) -> UInt8:
        return s.mode[Int(self.source)]

    def is_declarative(self, s: LiveStore) -> Bool:
        return self.mode(s) != MODE_LIVE

    def is_auto_size(self, s: LiveStore) -> Bool:
        var m = self.mode(s)
        return m == MODE_AUTO_CLOSED or m == MODE_AUTO_OPEN

    def is_auto_open(self, s: LiveStore) -> Bool:
        return self.mode(s) == MODE_AUTO_OPEN

    def same_identity(self, s: LiveStore, other: Bound) -> Bool:
        if self.property != other.property:
            return False
        var a = self.mode(s)
        var b = s.mode[Int(other.source)]
        if self.is_auto_size(s) and other.is_auto_size(s):
            return True
        if a == MODE_DECL and b == MODE_DECL:
            return True
        return a == MODE_LIVE and b == MODE_LIVE and self.source == other.source

    def matches_for_diff(self, s: LiveStore, other: Bound) -> Bool:
        """Deviation: enter/leave compared by presence only (see the module docstring)."""
        var m = self.mode(s)
        if self.property != other.property or self.enter.__bool__() != other.enter.__bool__():
            return False
        if self.leave.__bool__() != other.leave.__bool__() or m != s.mode[Int(other.source)]:
            return False
        if m == MODE_LIVE:
            return self.source == other.source
        return s.load_value(self.source) == s.load_value(other.source)

    def raw_value_bits(self, s: LiveStore) -> UInt128:
        return s.load_value(self.source)

    def mark_seen_current(mut self, s: LiveStore):
        var snap = s.snapshot(self.source)
        self.seen_set = True
        self.seen_value = snap.value
        self.seen_op = snap.op_seq

    def mark_pending_set(mut self):
        self.seen_set = True
        self.seen_value = 0
        self.seen_op = UInt64.max

    def replace_target_f32(mut self, mut s: LiveStore, value: Float32):
        var bits: UInt128 = 0
        if isfinite(value):
            bits = encode_declarative_size(value)
        self.source = s.new_source(bits, KIND_SET, self.mode(s))

    def attach(self, mut s: LiveStore, clock: UInt64, now: Float64):
        if s.is_linear[Int(self.source)]:
            _ = linear_start(s, self.source, clock, now)

    def is_tween(self, s: LiveStore) -> Bool:
        return s.is_linear[Int(self.source)]

    def peek_f32(self, s: LiveStore) -> Optional[Float32]:
        if s.is_linear[Int(self.source)]:
            return Optional[Float32]()
        return Optional[Float32](lane_value(s.load_value(self.source)))

    def peek_f32_at(self, s: LiveStore, clock: UInt64, now: Float64) -> Float32:
        var bits = s.load_value(self.source)
        if s.is_linear[Int(self.source)]:
            var elapsed = elapsed_since(linear_peek_start(s, self.source, clock, now), now)
            var r = linear_sample(s.lin_from[Int(self.source)], s.lin_duration[Int(self.source)], bits, elapsed)
            return lane_value(r[0])
        return lane_value(bits)

    def peek_read(self, s: LiveStore, clock: UInt64, now: Float64) -> Tuple[Optional[LatchOp], Bool]:
        """Read-only twin of `read`: nothing recorded, the tween clock not started."""
        var snap = s.snapshot(self.source)
        if s.is_linear[Int(self.source)]:
            var elapsed = elapsed_since(linear_peek_start(s, self.source, clock, now), now)
            var r = linear_sample(s.lin_from[Int(self.source)], s.lin_duration[Int(self.source)], snap.value, elapsed)
            var differs = not self.seen_set or self.seen_value != r[0] or self.seen_op != snap.op_seq
            var op = Optional[LatchOp]()
            if differs:
                op = Optional[LatchOp](LatchOp(LATCH_SNAP, r[0], 0, 0.0))
            return (op, r[1])
        if self.seen_set and self.seen_value == snap.value and self.seen_op == snap.op_seq:
            return (Optional[LatchOp](), False)
        if not self.seen_set:
            return (Optional[LatchOp](LatchOp(LATCH_SNAP, snap.value, 0, 0.0)), False)
        return (Optional[LatchOp](decode_op(snap)), False)

    def read(mut self, mut s: LiveStore, clock: UInt64, now: Float64) -> Tuple[Optional[LatchOp], Bool]:
        var snap = s.snapshot(self.source)
        if s.is_linear[Int(self.source)]:
            var elapsed = elapsed_since(linear_start(s, self.source, clock, now), now)
            var r = linear_sample(s.lin_from[Int(self.source)], s.lin_duration[Int(self.source)], snap.value, elapsed)
            if self.seen_set and self.seen_value == r[0] and self.seen_op == snap.op_seq:
                return (Optional[LatchOp](), r[1])
            self.seen_set = True
            self.seen_value = r[0]
            self.seen_op = snap.op_seq
            return (Optional[LatchOp](LatchOp(LATCH_SNAP, r[0], 0, 0.0)), r[1])
        if self.seen_set and self.seen_value == snap.value and self.seen_op == snap.op_seq:
            return (Optional[LatchOp](), False)
        var initial = not self.seen_set
        self.seen_set = True
        self.seen_value = snap.value
        self.seen_op = snap.op_seq
        if initial:
            return (Optional[LatchOp](LatchOp(LATCH_SNAP, snap.value, 0, 0.0)), False)
        return (Optional[LatchOp](decode_op(snap)), False)
