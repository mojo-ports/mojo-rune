# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf/src/live.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded, allocation-free live performance reducers.

Durations are plain `Int` nanoseconds (monotonic, non-negative). `Optional` stands in for
upstream `Option`. Upstream's packed `u32` samples and bitset of breaches are kept as
`List`s here; the observable results (bins, breaches, mean, max, slopes) are the same.
`BudgetVerdict` is returned as an `Int` code (see `VERDICT_*`) instead of a payload enum.
"""

comptime LATENCY_WINDOW: Int = 1_000
comptime LATENCY_BINS: Int = 256
comptime FINE_BINS: Int = 200  # [0, 10 ms) by 50 us
comptime COARSE_BINS: Int = 55  # [10 ms, 65 ms) by 1 ms
comptime OVERFLOW_BIN: Int = 255  # [65 ms, inf)
comptime FINE_LIMIT_NS: Int = 10_000_000
comptime COARSE_LIMIT_NS: Int = 65_000_000
comptime FINE_STEP_NS: Int = 50_000
comptime COARSE_STEP_NS: Int = 1_000_000
comptime U32_MAX_NS: Int = 4_294_967_295
comptime RSS_CAPACITY: Int = 24
comptime RSS_MIN_POINTS: Int = 3
comptime NS_PER_SEC: Int = 1_000_000_000

comptime VERDICT_WARMING: Int = 0
comptime VERDICT_CALM: Int = 1
comptime VERDICT_BREACH: Int = 2


def _ns_u32(ns: Int) -> Int:
    """Saturating clamp to `u32::MAX` nanoseconds, as upstream `dur_to_ns_u32`."""
    if ns > U32_MAX_NS:
        return U32_MAX_NS
    return ns


def _secs_f64(ns: Int) -> Float64:
    """`Duration::as_secs_f64` for a non-negative nanosecond count."""
    var secs = ns // NS_PER_SEC
    var nanos = ns % NS_PER_SEC
    return Float64(secs) + Float64(nanos) / 1e9


def _nearest_rank(n: Int, num: Int, den: Int) -> Int:
    """1-based nearest rank `ceil(n * num / den)` for `n >= 1`, at least 1."""
    var r = (n * num + den - 1) // den
    if r < 1:
        return 1
    return r


@fieldwise_init
struct Quantile(Copyable, ImplicitlyCopyable, Equatable):
    """Supported nearest-rank quantiles for `LatencyHistogram`: 0 = P50, 1 = P95, 2 = P99, 3 = P995."""

    var code: Int

    def rank(self, n: Int) -> Int:
        if self.code == 0:
            return _nearest_rank(n, 1, 2)
        if self.code == 1:
            return _nearest_rank(n, 19, 20)
        if self.code == 2:
            return _nearest_rank(n, 99, 100)
        return _nearest_rank(n, 199, 200)


def quantile_p50() -> Quantile:
    return Quantile(0)


def quantile_p95() -> Quantile:
    return Quantile(1)


def quantile_p99() -> Quantile:
    return Quantile(2)


def quantile_p995() -> Quantile:
    return Quantile(3)


@fieldwise_init
struct BinRange(Copyable, ImplicitlyCopyable, Equatable):
    """Half-open range `[lower_ns, upper_ns)`; `upper_ns == -1` means no upper bound (`[65 ms, inf)`)."""

    var lower_ns: Int
    var upper_ns: Int


def _bin_of_ns(ns: Int) -> Int:
    if ns < FINE_LIMIT_NS:
        return ns // FINE_STEP_NS
    if ns < COARSE_LIMIT_NS:
        return FINE_BINS + (ns - FINE_LIMIT_NS) // COARSE_STEP_NS
    return OVERFLOW_BIN


def _bin_range(idx: Int) -> BinRange:
    if idx < FINE_BINS:
        return BinRange(idx * 50_000, (idx + 1) * 50_000)
    if idx < OVERFLOW_BIN:
        var ms = 10 + (idx - FINE_BINS)
        return BinRange(ms * 1_000_000, (ms + 1) * 1_000_000)
    return BinRange(65_000_000, -1)


struct LatencyHistogram(Movable):
    """Rolling 1,000-sample latency histogram with 256 fixed bins and exact breach, mean and max."""

    var budget_ns: Int
    var samples: List[Int]
    var breached: List[Bool]
    var head: Int
    var len: Int
    var bins: List[Int]
    var breaches: Int
    var sum_ns: Int

    def __init__(out self, budget_ns: Int):
        self.budget_ns = budget_ns
        self.samples = List[Int](length=LATENCY_WINDOW, fill=0)
        self.breached = List[Bool](length=LATENCY_WINDOW, fill=False)
        self.head = 0
        self.len = 0
        self.bins = List[Int](length=LATENCY_BINS, fill=0)
        self.breaches = 0
        self.sum_ns = 0

    def budget(self) -> Int:
        return self.budget_ns

    def _evict_slot(mut self, slot: Int):
        var evicted = self.samples[slot]
        var old_bin = _bin_of_ns(evicted)
        self.bins[old_bin] = self.bins[old_bin] - 1 if self.bins[old_bin] > 0 else 0
        if self.breached[slot]:
            self.breaches = self.breaches - 1 if self.breaches > 0 else 0
        self.sum_ns = self.sum_ns - evicted if self.sum_ns > evicted else 0

    def push(mut self, work_ns: Int):
        """Inserts one work duration in O(1), evicting the oldest sample when full."""
        var ns = _ns_u32(work_ns)
        var is_breach = work_ns >= self.budget_ns
        if self.len == LATENCY_WINDOW:
            var slot = self.head
            self._evict_slot(slot)
            self.samples[slot] = ns
            self.breached[slot] = is_breach
            self.head = (self.head + 1) % LATENCY_WINDOW
        else:
            var idx = (self.head + self.len) % LATENCY_WINDOW
            self.samples[idx] = ns
            self.breached[idx] = is_breach
            self.len += 1
        var bin = _bin_of_ns(ns)
        self.bins[bin] += 1
        if is_breach:
            self.breaches += 1
        self.sum_ns += ns

    def replace_latest(mut self, work_ns: Int) -> Bool:
        """Updates the most recently pushed sample. False when empty."""
        if self.len == 0:
            return False
        var slot = (self.head + self.len - 1) % LATENCY_WINDOW
        self._evict_slot(slot)
        var ns = _ns_u32(work_ns)
        var is_breach = work_ns >= self.budget_ns
        self.samples[slot] = ns
        self.breached[slot] = is_breach
        self.bins[_bin_of_ns(ns)] += 1
        if is_breach:
            self.breaches += 1
        self.sum_ns += ns
        return True

    def count(self) -> Int:
        return self.len

    def is_empty(self) -> Bool:
        return self.len == 0

    def quantile(self, q: Quantile) -> Optional[BinRange]:
        """Half-open bin range holding the nearest-rank quantile, or None when empty."""
        if self.len == 0:
            return None
        var rank = q.rank(self.len)
        var cumulative = 0
        for idx in range(LATENCY_BINS):
            cumulative += self.bins[idx]
            if cumulative >= rank:
                return _bin_range(idx)
        return _bin_range(OVERFLOW_BIN)

    def breaches_count(self) -> Int:
        return self.breaches

    def verdict_at(self, q: Quantile, target: Int) -> Int:
        """`VERDICT_WARMING`, `VERDICT_CALM` or `VERDICT_BREACH` at quantile `q`."""
        if self.len < target or self.len == 0:
            return VERDICT_WARMING
        var rank = q.rank(self.len)
        if self.len - self.breaches < rank:
            return VERDICT_BREACH
        return VERDICT_CALM

    def mean(self) -> Optional[Int]:
        """Exact arithmetic mean in nanoseconds, or None when empty."""
        if self.len == 0:
            return None
        return self.sum_ns // self.len

    def max(self) -> Optional[Int]:
        if self.len == 0:
            return None
        var best = 0
        for i in range(self.len):
            var v = self.samples[(self.head + i) % LATENCY_WINDOW]
            if v > best:
                best = v
        return best

    def clear(mut self):
        self.head = 0
        self.len = 0
        self.breached = List[Bool](length=LATENCY_WINDOW, fill=False)
        self.bins = List[Int](length=LATENCY_BINS, fill=0)
        self.breaches = 0
        self.sum_ns = 0


struct RssTrend(Movable):
    """Bounded OLS slope estimator for resident memory over monotonic elapsed time."""

    var horizon_ns: Int
    var minimum_span_ns: Int
    var point_t: List[Int]
    var point_y: List[Int]
    var head: Int
    var len: Int

    def __init__(out self, horizon_ns: Int, minimum_span_ns: Int):
        self.horizon_ns = horizon_ns
        self.minimum_span_ns = minimum_span_ns
        self.point_t = List[Int](length=RSS_CAPACITY, fill=0)
        self.point_y = List[Int](length=RSS_CAPACITY, fill=0)
        self.head = 0
        self.len = 0

    def push(mut self, elapsed_ns: Int, resident_bytes: Int):
        """Records a byte count at monotonic `elapsed_ns`. Out-of-order points are rejected;
        a duplicate timestamp replaces the latest byte count."""
        if self.len > 0:
            var back_idx = (self.head + self.len - 1) % RSS_CAPACITY
            var last_t = self.point_t[back_idx]
            if elapsed_ns < last_t:
                return
            if elapsed_ns == last_t:
                self.point_y[back_idx] = resident_bytes
                return
        while self.len > 0:
            var front_t = self.point_t[self.head]
            if elapsed_ns - front_t > self.horizon_ns:
                self.head = (self.head + 1) % RSS_CAPACITY
                self.len -= 1
            else:
                break
        if self.len == RSS_CAPACITY:
            self.head = (self.head + 1) % RSS_CAPACITY
            self.len -= 1
        var idx = (self.head + self.len) % RSS_CAPACITY
        self.point_t[idx] = elapsed_ns
        self.point_y[idx] = resident_bytes
        self.len += 1

    def count(self) -> Int:
        return self.len

    def is_empty(self) -> Bool:
        return self.len == 0

    def bytes_per_second(self) -> Optional[Float64]:
        """Signed bytes/second from centered OLS, or None when unavailable."""
        if self.len < RSS_MIN_POINTS:
            return None
        var t0 = self.point_t[self.head]
        var y0 = self.point_y[self.head]
        var t_last = self.point_t[(self.head + self.len - 1) % RSS_CAPACITY]
        var span = t_last - t0
        if span == 0 or span < self.minimum_span_ns:
            return None

        var all_equal = True
        var sum_t: Float64 = 0.0
        var sum_y: Float64 = 0.0
        var n = Float64(self.len)
        for i in range(self.len):
            var t = self.point_t[(self.head + i) % RSS_CAPACITY]
            var y = self.point_y[(self.head + i) % RSS_CAPACITY]
            if y != y0:
                all_equal = False
            sum_t += _secs_f64(t - t0)
            sum_y += Float64(y - y0)
        if all_equal:
            return Float64(0.0)

        var mean_t = sum_t / n
        var mean_y = sum_y / n
        var sxx: Float64 = 0.0
        var sxy: Float64 = 0.0
        for i in range(self.len):
            var t = self.point_t[(self.head + i) % RSS_CAPACITY]
            var y = self.point_y[(self.head + i) % RSS_CAPACITY]
            var dt = _secs_f64(t - t0) - mean_t
            var dy = Float64(y - y0) - mean_y
            sxx += dt * dt
            sxy += dt * dy
        if not (sxx > 0.0) or sxy - sxy != 0.0:
            return None
        var slope = sxy / sxx
        if slope - slope != 0.0:
            return None
        if slope == 0.0:
            return Float64(0.0)
        return slope

    def clear(mut self):
        self.head = 0
        self.len = 0


def cache_hit_rate(hits: UInt64, misses: UInt64) -> Optional[Float64]:
    """Hit fraction, or None when there were no lookups (never an invented 0% or 100%)."""
    var total = Float64(hits) + Float64(misses)
    if hits == 0 and misses == 0:
        return None
    return Float64(hits) / total
