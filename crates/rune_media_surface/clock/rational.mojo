# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-surface/src/clock/rational.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Exact rational frame rates, signed frame indices and overflow-safe rational timestamps.

Deviations: Rust i128/u128 are Int128/UInt128. Rust Duration (u64 seconds + u32 nanos) is carried
as its total nanosecond count in UInt128; to_duration_* return None when the seconds do not fit in
u64, as Rust does. Rust Option is Optional. Checked i128 ops use explicit overflow tests.
"""

comptime NANOS_PER_SEC: UInt128 = 1000000000
comptime TWO_POW_127: UInt128 = UInt128(1) << 127
comptime U64_MASK: UInt128 = 0xFFFFFFFFFFFFFFFF


def _gcd_u32(a: UInt32, b: UInt32) -> UInt32:
    var x = a
    var y = b
    while y != 0:
        var r = x % y
        x = y
        y = r
    return x


def _gcd_u128(a: UInt128, b: UInt128) -> UInt128:
    var x = a
    var y = b
    while y != 0:
        var r = x % y
        x = y
        y = r
    return x


def _abs_u128(x: Int128) -> UInt128:
    if x >= 0:
        return UInt128(x)
    return UInt128(0) - UInt128(x)


def _checked_mul_u128(a: UInt128, b: UInt128) -> Optional[UInt128]:
    if a == 0 or b <= UInt128.max // a:
        return a * b
    return None


def _checked_mul_i128(a: Int128, b: Int128) -> Optional[Int128]:
    if a == 0 or b == 0:
        return Int128(0)
    var negative = (a < 0) != (b < 0)
    var mag = _checked_mul_u128(_abs_u128(a), _abs_u128(b))
    if not mag:
        return None
    var m = mag.value()
    if negative:
        if m == TWO_POW_127:
            return Int128.min
        if m > TWO_POW_127:
            return None
        return -Int128(m)
    if m > UInt128(Int128.max):
        return None
    return Int128(m)


def _checked_add_i128(a: Int128, b: Int128) -> Optional[Int128]:
    var r = a + b
    if (a >= 0) == (b >= 0) and (r >= 0) != (a >= 0):
        return None
    return r


def _checked_sub_i128(a: Int128, b: Int128) -> Optional[Int128]:
    var r = a - b
    if (a >= 0) != (b >= 0) and (r >= 0) != (a >= 0):
        return None
    return r


def _checked_neg_i128(a: Int128) -> Optional[Int128]:
    if a == Int128.min:
        return None
    return -a


@fieldwise_init
struct _Wide(Copyable, ImplicitlyCopyable):
    """Unsigned 256-bit value as (hi, lo) 128-bit halves."""

    var hi: UInt128
    var lo: UInt128


def _mul_u128_wide(a: UInt128, b: UInt128) -> _Wide:
    var a_lo = a & U64_MASK
    var a_hi = a >> 64
    var b_lo = b & U64_MASK
    var b_hi = b >> 64

    var ll = a_lo * b_lo
    var lh = a_lo * b_hi
    var hl = a_hi * b_lo
    var hh = a_hi * b_hi

    var mid = (ll >> 64) + (lh & U64_MASK) + (hl & U64_MASK)
    var lo = (ll & U64_MASK) | ((mid & U64_MASK) << 64)
    var hi = hh + (lh >> 64) + (hl >> 64) + (mid >> 64)
    return _Wide(hi, lo)


def _div_rem_u256(n: _Wide, d: _Wide) -> Tuple[_Wide, _Wide]:
    """Exact 256-bit unsigned division; requires d != 0."""
    if n.hi == 0 and d.hi == 0:
        return (_Wide(UInt128(0), n.lo // d.lo), _Wide(UInt128(0), n.lo % d.lo))
    var q_hi = UInt128(0)
    var q_lo = UInt128(0)
    var r_hi = UInt128(0)
    var r_lo = UInt128(0)

    var bit = 256
    while bit > 0:
        bit -= 1
        var n_bit: UInt128
        if bit >= 128:
            n_bit = (n.hi >> UInt128(bit - 128)) & 1
        else:
            n_bit = (n.lo >> UInt128(bit)) & 1
        r_hi = (r_hi << 1) | (r_lo >> 127)
        r_lo = (r_lo << 1) | n_bit

        var ge = r_hi > d.hi or (r_hi == d.hi and r_lo >= d.lo)
        if ge:
            var borrow = r_lo < d.lo
            r_lo = r_lo - d.lo
            r_hi = r_hi - d.hi - (UInt128(1) if borrow else UInt128(0))
            if bit >= 128:
                q_hi = q_hi | (UInt128(1) << UInt128(bit - 128))
            else:
                q_lo = q_lo | (UInt128(1) << UInt128(bit))
    return (_Wide(q_hi, q_lo), _Wide(r_hi, r_lo))


enum _RoundMode(Copyable, ImplicitlyCopyable):
    case Floor
    case HalfUp
    case Ceil


def frames_to_duration(frames: UInt64, sample_rate: UInt32) -> UInt128:
    """Converts a frame count at `sample_rate` Hz into whole nanoseconds, using integer math."""
    if sample_rate == 0 or frames == 0:
        return UInt128(0)
    var rate = UInt128(sample_rate)
    var f = UInt128(frames)
    var secs = f // rate
    var rem = f % rate
    var nanos = (rem * NANOS_PER_SEC) // rate
    return secs * NANOS_PER_SEC + nanos


@fieldwise_init
struct AudioPosition(Copyable, ImplicitlyCopyable):
    """Monotonic playback position snapshot reported by `AudioOutput::position`.

    `latency` is a Duration carried as nanoseconds.
    """

    var _heard_frames: UInt64
    var _accepted_frames: UInt64
    var _sample_rate: UInt32
    var _queued_frames: UInt64
    var _latency: UInt128

    @staticmethod
    def new_raw(
        heard_frames: UInt64,
        accepted_frames: UInt64,
        sample_rate: UInt32,
        queued_frames: UInt64,
        latency: UInt128,
    ) -> AudioPosition:
        """Constructs a raw `AudioPosition` snapshot for internal media-crate producers."""
        return AudioPosition(heard_frames, accepted_frames, sample_rate, queued_frames, latency)

    def heard_frames(self) -> UInt64:
        """Frames heard at the speakers since open or the last flush."""
        return self._heard_frames

    def accepted_frames(self) -> UInt64:
        """Cumulative frames confirmed accepted by the OS output device."""
        return self._accepted_frames

    def duration(self) -> UInt128:
        """Playback time corresponding to `heard_frames`, in nanoseconds."""
        return frames_to_duration(self._heard_frames, self._sample_rate)

    def queued_frames(self) -> UInt64:
        """Unread frames still buffered in the app push ring."""
        return self._queued_frames

    def latency(self) -> UInt128:
        """Estimated latency of accepted-but-unheard audio, in nanoseconds."""
        return self._latency


@fieldwise_init
struct FrameRate(Copyable, ImplicitlyCopyable):
    """Exact rational frame rate `num / den` frames per second, reduced.

    Storing numerator and denominator as integers prevents drift on NTSC rates such as
    24000 / 1001 (23.976 fps).
    """

    var _num: UInt32
    var _den: UInt32

    comptime NTSC_23_976 = FrameRate(24000, 1001)
    comptime NTSC_29_97 = FrameRate(30000, 1001)
    comptime NTSC_59_94 = FrameRate(60000, 1001)
    comptime FPS_24 = FrameRate(24, 1)
    comptime FPS_25 = FrameRate(25, 1)
    comptime FPS_30 = FrameRate(30, 1)
    comptime FPS_50 = FrameRate(50, 1)
    comptime FPS_60 = FrameRate(60, 1)
    comptime FPS_120 = FrameRate(120, 1)

    @staticmethod
    def new(num: UInt32, den: UInt32) -> Optional[FrameRate]:
        """Creates a reduced frame rate; None if num == 0 or den == 0."""
        if num == 0 or den == 0:
            return None
        var g = _gcd_u32(num, den)
        return FrameRate(num // g, den // g)

    @staticmethod
    def from_integer(fps: UInt32) -> Optional[FrameRate]:
        """Creates an integer frame rate `fps / 1`; None if fps == 0."""
        return FrameRate.new(fps, 1)

    def num(self) -> UInt32:
        return self._num

    def den(self) -> UInt32:
        return self._den

    def as_f64(self) -> Float64:
        """Approximate frames per second, for display or diagnostics only."""
        return Float64(self._num) / Float64(self._den)

    def frame_duration_rational(self) -> RationalTime:
        """Exact duration of one frame in seconds (`den / num`)."""
        return RationalTime.new_reduced(Int128(self._den), UInt128(self._num))

    def frame_duration(self) -> UInt128:
        """Duration of one frame in nanoseconds, rounded to the nearest nanosecond."""
        var d = self.frame_duration_rational().to_duration_round()
        if d:
            return d.value()
        return UInt128(0)

    def frame_time(self, frame: FrameIndex) -> RationalTime:
        """Exact presentation timestamp of `frame` (`frame * den / num` seconds)."""
        return RationalTime.new_reduced(
            Int128(frame.value) * Int128(self._den), UInt128(self._num)
        )

    def frame_at_time(self, time: RationalTime) -> FrameIndex:
        """`floor(time * num / den)` by exact integer arithmetic, clamped to Int64."""
        var rate_num = UInt128(self._num)
        var rate_den = UInt128(self._den)
        var abs_time_num = _abs_u128(time.num())
        var g1 = _gcd_u128(abs_time_num, rate_den)
        var g2 = _gcd_u128(rate_num, time.den())

        var a = abs_time_num // g1
        var b = rate_num // g2
        var c = time.den() // g2
        var d = rate_den // g1

        var num_wide = _mul_u128_wide(a, b)
        var den_wide = _mul_u128_wide(c, d)
        var qr = _div_rem_u256(num_wide, den_wide)
        var q = qr[0]
        var rem = qr[1]
        var rem_nonzero = rem.hi != 0 or rem.lo != 0

        if time.num() >= 0:
            if q.hi > 0 or q.lo >= UInt128(Int64.max):
                return FrameIndex(Int64.max)
            return FrameIndex(Int64(q.lo))
        var min_abs = UInt128(1) << 63
        if q.hi > 0:
            return FrameIndex(Int64.min)
        var mag = q.lo
        if rem_nonzero:
            mag = UInt128.max if mag == UInt128.max else mag + 1
        if mag >= min_abs:
            return FrameIndex(Int64.min)
        return FrameIndex(-Int64(mag))

    def frame_at_duration(self, nanos: UInt128) -> FrameIndex:
        """`floor(duration * num / den)` from a non-negative Duration given in nanoseconds."""
        var num = nanos * UInt128(self._num)
        var den = NANOS_PER_SEC * UInt128(self._den)
        var q = num // den
        if q >= UInt128(Int64.max):
            return FrameIndex(Int64.max)
        return FrameIndex(Int64(q))

    def frame_at_audio_samples(self, samples: UInt64, sample_rate: UInt32) -> Optional[FrameIndex]:
        """`floor((samples / sample_rate) * num / den)` without nanosecond quantization."""
        if sample_rate == 0:
            return None
        var num = UInt128(samples) * UInt128(self._num)
        var den = UInt128(sample_rate) * UInt128(self._den)
        var q = num // den
        if q >= UInt128(Int64.max):
            return FrameIndex(Int64.max)
        return FrameIndex(Int64(q))

    def __eq__(self, other: Self) -> Bool:
        return self._num == other._num and self._den == other._den

    def __lt__(self, other: Self) -> Bool:
        var lhs = UInt64(self._num) * UInt64(other._den)
        var rhs = UInt64(other._num) * UInt64(self._den)
        return lhs < rhs

    def to_string(self) -> String:
        if self._den == 1:
            return String(self._num) + " fps"
        return String(self._num) + "/" + String(self._den) + " fps"


@fieldwise_init
struct FrameIndex(Copyable, ImplicitlyCopyable, Equatable):
    """Signed integer timeline frame index; negative values are pre-roll."""

    var value: Int64

    comptime ZERO = FrameIndex(0)

    def get(self) -> Int64:
        return self.value

    def is_non_negative(self) -> Bool:
        return self.value >= 0

    def clamp_non_negative(self) -> FrameIndex:
        if self.value < 0:
            return FrameIndex.ZERO
        return self

    def checked_add(self, delta: Int64) -> Optional[FrameIndex]:
        var r = Int128(self.value) + Int128(delta)
        if r > Int128(Int64.max) or r < Int128(Int64.min):
            return None
        return FrameIndex(Int64(r))

    def saturating_add(self, delta: Int64) -> FrameIndex:
        var r = Int128(self.value) + Int128(delta)
        if r > Int128(Int64.max):
            return FrameIndex(Int64.max)
        if r < Int128(Int64.min):
            return FrameIndex(Int64.min)
        return FrameIndex(Int64(r))

    def checked_sub(self, delta: Int64) -> Optional[FrameIndex]:
        var r = Int128(self.value) - Int128(delta)
        if r > Int128(Int64.max) or r < Int128(Int64.min):
            return None
        return FrameIndex(Int64(r))

    def saturating_sub(self, delta: Int64) -> FrameIndex:
        var r = Int128(self.value) - Int128(delta)
        if r > Int128(Int64.max):
            return FrameIndex(Int64.max)
        if r < Int128(Int64.min):
            return FrameIndex(Int64.min)
        return FrameIndex(Int64(r))

    def next(self) -> FrameIndex:
        return self.saturating_add(1)

    def prev(self) -> FrameIndex:
        return self.saturating_sub(1)

    def diff(self, other: FrameIndex) -> Int128:
        """Exact signed distance `self - other`."""
        return Int128(self.value) - Int128(other.value)


@fieldwise_init
struct RationalTime(Copyable, ImplicitlyCopyable, Equatable):
    """Exact signed rational timestamp in seconds, canonical: den > 0, gcd(|num|, den) == 1,
    zero stored as 0 / 1."""

    var _num: Int128
    var _den: UInt128

    comptime ZERO = RationalTime(0, 1)

    @staticmethod
    def new(num: Int128, den: UInt128) -> Optional[RationalTime]:
        """Creates a reduced timestamp `num / den` seconds; None when den == 0."""
        if den == 0:
            return None
        return RationalTime.new_reduced(num, den)

    @staticmethod
    def new_reduced(num: Int128, den: UInt128) -> RationalTime:
        """Internal constructor; requires den > 0."""
        if num == 0:
            return RationalTime.ZERO
        var absv = _abs_u128(num)
        var g = _gcd_u128(absv, den)
        var reduced_abs = absv // g
        var reduced_den = den // g
        var reduced_num: Int128
        if num < 0:
            if reduced_abs == TWO_POW_127:
                reduced_num = Int128.min
            else:
                reduced_num = -Int128(reduced_abs)
        else:
            reduced_num = Int128(reduced_abs)
        return RationalTime(reduced_num, reduced_den)

    @staticmethod
    def from_secs(secs: Int64) -> RationalTime:
        return RationalTime(Int128(secs), 1)

    @staticmethod
    def from_millis(millis: Int64) -> RationalTime:
        return RationalTime.new_reduced(Int128(millis), 1000)

    @staticmethod
    def from_micros(micros: Int64) -> RationalTime:
        return RationalTime.new_reduced(Int128(micros), 1000000)

    @staticmethod
    def from_nanos(nanos: Int128) -> RationalTime:
        return RationalTime.new_reduced(nanos, NANOS_PER_SEC)

    @staticmethod
    def from_duration(nanos: UInt128) -> RationalTime:
        """Exact timestamp from a non-negative Duration given in nanoseconds."""
        return RationalTime.new_reduced(Int128(nanos), NANOS_PER_SEC)

    @staticmethod
    def from_audio_samples(samples: UInt64, sample_rate: UInt32) -> Optional[RationalTime]:
        """`samples / sample_rate` seconds; None if sample_rate == 0."""
        if sample_rate == 0:
            return None
        return RationalTime.new_reduced(Int128(samples), UInt128(sample_rate))

    @staticmethod
    def from_audio_position(pos: AudioPosition) -> RationalTime:
        """`heard_frames / sample_rate` seconds at the native sample rate."""
        if pos._sample_rate > 0:
            return RationalTime.new_reduced(Int128(pos._heard_frames), UInt128(pos._sample_rate))
        return RationalTime.from_duration(pos.duration())

    def num(self) -> Int128:
        return self._num

    def den(self) -> UInt128:
        return self._den

    def is_zero(self) -> Bool:
        return self._num == 0

    def is_negative(self) -> Bool:
        return self._num < 0

    def as_secs_f64(self) -> Float64:
        """Approximate seconds, for display or diagnostics only."""
        return Float64(self._num) / Float64(self._den)

    def checked_neg(self) -> Optional[RationalTime]:
        var neg = _checked_neg_i128(self._num)
        if not neg:
            return None
        return RationalTime(neg.value(), self._den)

    def checked_add(self, rhs: RationalTime) -> Optional[RationalTime]:
        var g = _gcd_u128(self._den, rhs._den)
        var lhs_scale = rhs._den // g
        var rhs_scale = self._den // g
        var lcm_den = _checked_mul_u128(rhs_scale, rhs._den)
        if not lcm_den or lhs_scale > UInt128(Int128.max) or rhs_scale > UInt128(Int128.max):
            return None
        var lhs_num = _checked_mul_i128(self._num, Int128(lhs_scale))
        var rhs_num = _checked_mul_i128(rhs._num, Int128(rhs_scale))
        if not lhs_num or not rhs_num:
            return None
        var total = _checked_add_i128(lhs_num.value(), rhs_num.value())
        if not total:
            return None
        return RationalTime.new_reduced(total.value(), lcm_den.value())

    def checked_sub(self, rhs: RationalTime) -> Optional[RationalTime]:
        var g = _gcd_u128(self._den, rhs._den)
        var lhs_scale = rhs._den // g
        var rhs_scale = self._den // g
        var lcm_den = _checked_mul_u128(rhs_scale, rhs._den)
        if not lcm_den or lhs_scale > UInt128(Int128.max) or rhs_scale > UInt128(Int128.max):
            return None
        var lhs_num = _checked_mul_i128(self._num, Int128(lhs_scale))
        var rhs_num = _checked_mul_i128(rhs._num, Int128(rhs_scale))
        if not lhs_num or not rhs_num:
            return None
        var diff = _checked_sub_i128(lhs_num.value(), rhs_num.value())
        if not diff:
            return None
        return RationalTime.new_reduced(diff.value(), lcm_den.value())

    def abs_diff(self, other: RationalTime) -> Optional[RationalTime]:
        """Checked `|self - other|`."""
        if self._cmp(other) >= 0:
            return self.checked_sub(other)
        return other.checked_sub(self)

    def to_duration_floor(self) -> Optional[UInt128]:
        """Non-negative timestamp to nanoseconds, rounded down; None if negative or too large."""
        return self._to_duration_with_mode(_RoundMode.Floor)

    def to_duration_round(self) -> Optional[UInt128]:
        """Non-negative timestamp to nanoseconds, rounded half-up; None if negative or too large."""
        return self._to_duration_with_mode(_RoundMode.HalfUp)

    def to_duration_ceil(self) -> Optional[UInt128]:
        """Non-negative timestamp to nanoseconds, rounded up; None if negative or too large."""
        return self._to_duration_with_mode(_RoundMode.Ceil)

    def _to_duration_with_mode(self, mode: _RoundMode) -> Optional[UInt128]:
        if self._num < 0:
            return None
        var n = UInt128(self._num)
        var d = self._den
        var secs = n // d
        var rem = n % d

        var nanos: UInt128
        var sub_rem: UInt128
        if rem <= UInt128.max // NANOS_PER_SEC:
            var scaled = rem * NANOS_PER_SEC
            nanos = scaled // d
            sub_rem = scaled % d
        else:
            var qr = _div_rem_u256(_mul_u128_wide(rem, NANOS_PER_SEC), _Wide(UInt128(0), d))
            nanos = qr[0].lo
            sub_rem = qr[1].lo

        var round_up: Bool
        if mode == _RoundMode.Floor:
            round_up = False
        elif mode == _RoundMode.Ceil:
            round_up = sub_rem > 0
        else:
            round_up = sub_rem > 0 and sub_rem >= d - sub_rem
        if round_up:
            nanos += 1
            if nanos == NANOS_PER_SEC:
                nanos = 0
                secs += 1

        if secs > U64_MASK:
            return None
        return secs * NANOS_PER_SEC + nanos

    def _cmp(self, other: RationalTime) -> Int:
        """Returns -1, 0 or 1 comparing self with other, exact via 256-bit cross products."""
        var sa = 0 if self._num == 0 else (1 if self._num > 0 else -1)
        var sb = 0 if other._num == 0 else (1 if other._num > 0 else -1)
        if sa != sb:
            return -1 if sa < sb else 1
        if sa == 0:
            return 0
        var lhs = _mul_u128_wide(_abs_u128(self._num), other._den)
        var rhs = _mul_u128_wide(_abs_u128(other._num), self._den)
        var c = 0
        if lhs.hi != rhs.hi:
            c = -1 if lhs.hi < rhs.hi else 1
        elif lhs.lo != rhs.lo:
            c = -1 if lhs.lo < rhs.lo else 1
        return c if sa > 0 else -c

    def __lt__(self, other: RationalTime) -> Bool:
        return self._cmp(other) < 0

    def to_string(self) -> String:
        if self._den == 1:
            return String(self._num) + "s"
        return String(self._num) + "/" + String(self._den) + "s"
