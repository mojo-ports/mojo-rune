# Golden driver: prints the same lines as golden/el_tx_commit/main.rs (upstream rune-el el/tx/commit.rs).
# Commit labels: A Animate, U Unprompted, I Instant, S Settle, K SettleKeepScroll, L SettleAnimated.
# Floats are printed as thousandths, truncated toward zero.
from rune_motion.curve import Anim, Curve
from rune_motion.spring import Spring

from rune_el.el.tx.commit import Commit, MotionSource


def lab(c: Commit) -> String:
    if c.tag == Commit.ANIMATE:
        return "A"
    if c.tag == Commit.UNPROMPTED:
        return "U"
    if c.tag == Commit.INSTANT:
        return "I"
    if c.tag == Commit.SETTLE:
        return "S"
    if c.tag == Commit.SETTLE_KEEP_SCROLL:
        return "K"
    return "L"


def b(x: Bool) -> String:
    if x:
        return "1"
    return "0"


def q(x: Float32) -> String:
    return String(Int(x * 1000.0))


def all_commits() -> List[Commit]:
    var v = List[Commit]()
    for t in range(6):
        v.append(Commit(UInt8(t)))
    return v^


def main():
    var all = all_commits()
    for ai in range(len(all)):
        var a = all[ai]
        for u in [False, True]:
            print("T", lab(a), b(u), a.trace_name(u))
        print("W", lab(a), lab(a.without_input()))
        print("I", lab(a), lab(a.instant()))
        print("N", lab(a), lab(a.animated()))
        print("P", lab(a), b(a.snaps()), b(a.lands()), b(a.pins_bottom()))
        for s in [False, True]:
            print("X", lab(a), b(s), lab(a.snap(s)))
        for oi in range(len(all)):
            var o = all[oi]
            print("M", lab(a), lab(o), lab(a.merge(o)))
    for s in [False, True]:
        for l in [False, True]:
            print("C", b(s), b(l), lab(Commit.new(s, l)))
    var springs = List[Spring]()
    springs.append(Spring(Float32(0.25), Float32(0.0)))
    springs.append(Spring(Float32(1.0), Float32(0.5)))
    springs.append(Spring(Float32(2.0), Float32(-0.5)))
    for i in range(len(springs)):
        var m = MotionSource(springs[i])
        print("S", q(m.get_spring().duration), q(m.get_spring().bounce))
    var linears = List[Float32]()
    linears.append(Float32(0.0))
    linears.append(Float32(0.001))
    linears.append(Float32(0.25))
    linears.append(Float32(3.0))
    for i in range(len(linears)):
        var m = MotionSource.curve(Anim.from_curve(Curve.linear(linears[i])))
        print(
            "V",
            q(m.get_spring().duration),
            q(m.get_spring().bounce),
            q(m.get_anim().curve.logical_duration()),
        )
    var m = MotionSource.curve(Anim.from_spring(Spring(Float32(1.0), Float32(0.5))))
    print("Vs", q(m.get_spring().duration), q(m.get_spring().bounce))
