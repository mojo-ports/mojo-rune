# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf/src/live.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: same deterministic LatencyHistogram and RssTrend sequence as the scratch Rust printer.

Diff against the Rust output with: python3 -I compare step (stdout of both, `diff`). Floats are printed as IEEE bit patterns.
"""
from rune_perf.live import LatencyHistogram, RssTrend, Quantile, BinRange, VERDICT_WARMING, VERDICT_CALM, VERDICT_BREACH


def opt_str(v: Optional[Int]) -> String:
    if v:
        return "Some(" + String(v.value()) + ")"
    return "None"


def bits_str(v: Optional[Float64]) -> String:
    if v:
        var x = v.value()
        return "Some(" + String(SIMD[DType.float64, 1](x).to_bits[DType.uint64]()[0]) + ")"
    return "None"


def q_str(r: Optional[BinRange]) -> String:
    if r:
        var b = r.value()
        return String(b.lower_ns) + ":" + String(b.upper_ns)
    return "none"


def main():
    var seed: UInt64 = 12345
    var hist = LatencyHistogram(5_000_000)
    for i in range(1500):
        seed = seed * 6364136223846793005 + 1442695040888963407
        var r = seed >> 33
        var w = Int(r % 80_000_000)
        hist.push(w)
        if i % 97 == 0:
            print("push", i, "len=" + String(hist.count()), "breaches=" + String(hist.breaches_count()),
                  "mean=" + opt_str(hist.mean()), "max=" + opt_str(hist.max()))
    var qs: List[Quantile] = [Quantile(0), Quantile(1), Quantile(2), Quantile(3)]
    var names: List[String] = ["P50", "P95", "P99", "P995"]
    for k in range(4):
        print("q", names[k], q_str(hist.quantile(qs[k])))
    var vv = hist.verdict_at(Quantile(3), 100)
    var vname = String("Warming")
    if vv == VERDICT_CALM:
        vname = "Calm"
    elif vv == VERDICT_BREACH:
        vname = "Breach"
    print("verdict", vname)
    _ = hist.replace_latest(1234567)
    print("after replace mean=" + opt_str(hist.mean()))

    var trend = RssTrend(30_000_000_000, 2_000_000_000)
    for i in range(60):
        var t = i * 700_000_000 + (i % 3) * 1_000_000
        seed = seed * 6364136223846793005 + 1442695040888963407
        var jitter = Int((seed >> 33) % 1000)
        trend.push(t, 100_000_000 + i * 4096 + jitter)
        print("trend", i, "len=" + String(trend.count()), "bps=" + bits_str(trend.bytes_per_second()))
    var flat = RssTrend(30_000_000_000, 2_000_000_000)
    for i in range(5):
        flat.push(i * 1_000_000_000, 500)
    print("flat bps=" + bits_str(flat.bytes_per_second()))
