# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/popup/placement.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for rune_shell popup placement: prints the same generated cases and record format
as golden/popup/rust/main.rs (the Rust placement.rs and types.rs). Diff the two outputs. Run it with
pixi run mojo run --Werror --fp-mode contract=off -I crates crates/rune_shell/golden/popup/golden.mojo.
"""
from rune_shell.popup.host.motion import PopupMotionKind, PopupMotionState
from rune_shell.popup.placement import PopupPlacement, sanitize_scale_factor
from rune_shell.popup.types.mod import (
    PopupAnchorEdge,
    PopupAnchorRect,
    PopupConstraintAdjustment,
    PopupGravity,
)


struct Rng(Movable):
    """Xorshift64, the same stream as the Rust printer's Rng."""

    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next(mut self) -> UInt64:
        var x = self.s
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.s = x
        return x

    def int(mut self, lo: Int, hi: Int) -> Int:
        var span = UInt64(hi - lo + 1)
        return lo + Int(self.next() % span)

    def q(mut self, lo: Int, hi: Int) -> Float32:
        return Float32(self.int(lo, hi)) / 8.0

    def flag(mut self) -> Bool:
        return self.next() % 2 == 1


def hexdigit(n: Int) -> String:
    var digits = List[String]()
    for d in range(10):
        digits.append(String(d))
    digits.append("a")
    digits.append("b")
    digits.append("c")
    digits.append("d")
    digits.append("e")
    digits.append("f")
    return digits[n]


def hx(x: Float32) -> String:
    var v = UInt64(x.to_bits())
    var out = String()
    for k in range(8):
        var nib = Int((v >> UInt64((7 - k) * 4)) & 15)
        out += hexdigit(nib)
    return out


def hv(v: SIMD[DType.float32, 2]) -> String:
    return "(" + hx(v[0]) + "," + hx(v[1]) + ")"


def ha(a: SIMD[DType.float32, 4]) -> String:
    return "[" + hx(a[0]) + "," + hx(a[1]) + "," + hx(a[2]) + "," + hx(a[3]) + "]"


def b(v: Bool) -> String:
    if v:
        return "1"
    return "0"


def edge_of(i: Int) -> PopupAnchorEdge:
    if i == 0:
        return PopupAnchorEdge.NoAnchor
    if i == 1:
        return PopupAnchorEdge.Top
    if i == 2:
        return PopupAnchorEdge.Bottom
    if i == 3:
        return PopupAnchorEdge.Left
    if i == 4:
        return PopupAnchorEdge.Right
    if i == 5:
        return PopupAnchorEdge.TopLeft
    if i == 6:
        return PopupAnchorEdge.BottomLeft
    if i == 7:
        return PopupAnchorEdge.TopRight
    return PopupAnchorEdge.BottomRight


def gravity_of(i: Int) -> PopupGravity:
    if i == 0:
        return PopupGravity.NoGravity
    if i == 1:
        return PopupGravity.Top
    if i == 2:
        return PopupGravity.Bottom
    if i == 3:
        return PopupGravity.Left
    if i == 4:
        return PopupGravity.Right
    if i == 5:
        return PopupGravity.TopLeft
    if i == 6:
        return PopupGravity.BottomLeft
    if i == 7:
        return PopupGravity.TopRight
    return PopupGravity.BottomRight


def edge_idx(e: PopupAnchorEdge) -> Int:
    if e == PopupAnchorEdge.NoAnchor:
        return 0
    if e == PopupAnchorEdge.Top:
        return 1
    if e == PopupAnchorEdge.Bottom:
        return 2
    if e == PopupAnchorEdge.Left:
        return 3
    if e == PopupAnchorEdge.Right:
        return 4
    if e == PopupAnchorEdge.TopLeft:
        return 5
    if e == PopupAnchorEdge.BottomLeft:
        return 6
    if e == PopupAnchorEdge.TopRight:
        return 7
    return 8


def gravity_idx(g: PopupGravity) -> Int:
    if g == PopupGravity.NoGravity:
        return 0
    if g == PopupGravity.Top:
        return 1
    if g == PopupGravity.Bottom:
        return 2
    if g == PopupGravity.Left:
        return 3
    if g == PopupGravity.Right:
        return 4
    if g == PopupGravity.TopLeft:
        return 5
    if g == PopupGravity.BottomLeft:
        return 6
    if g == PopupGravity.TopRight:
        return 7
    return 8


def main():
    var rng = Rng(UInt64(0x9E3779B97F4A7C15))
    var scales = List[Float32]()
    scales.append(0.0)
    scales.append(-1.0)
    scales.append(1.0)
    scales.append(1.25)
    scales.append(1.5)
    scales.append(2.0)
    scales.append(2.5)
    scales.append(3.0)
    scales.append(0.5)
    var cases = 1500
    for i in range(cases):
        # Anchor: a rectangle, or a zero-sized point for at_point.
        var anchor: PopupAnchorRect
        if rng.int(0, 4) == 0:
            var px0 = rng.q(-200, 800)
            var py0 = rng.q(-200, 800)
            anchor = PopupAnchorRect.from_point(px0, py0)
        else:
            var ax = rng.q(-200, 800)
            var ay = rng.q(-200, 800)
            var aw = rng.q(0, 400)
            var ah = rng.q(0, 200)
            anchor = PopupAnchorRect(ax, ay, aw, ah)
        var sw = rng.q(0, 400)
        var sh = rng.q(0, 320)
        var size = SIMD[DType.float32, 2](sw, sh)
        var gap = rng.q(-8, 40)
        var px = rng.q(-100, 300)
        var py = rng.q(-100, 300)
        var kind = rng.int(0, 5)
        var p: PopupPlacement
        if kind == 0:
            p = PopupPlacement(anchor, size)
        elif kind == 1:
            p = PopupPlacement.below(anchor, size, gap)
        elif kind == 2:
            p = PopupPlacement.above(anchor, size, gap)
        elif kind == 3:
            p = PopupPlacement.right_of(anchor, size, gap)
        elif kind == 4:
            p = PopupPlacement.left_of(anchor, size, gap)
        else:
            p = PopupPlacement.at_point(px, py, size)
        if rng.flag():
            var mw = rng.q(-4, 40)
            var mh = rng.q(-4, 40)
            p = p.min_size(mw, mh)
        if rng.flag():
            var ei = rng.int(0, 8)
            p = p.anchor(edge_of(ei))
        if rng.flag():
            var gi = rng.int(0, 8)
            p = p.gravity(gravity_of(gi))
        if rng.flag():
            var ox = rng.q(-40, 40)
            var oy = rng.q(-40, 40)
            p = p.offset(ox, oy)
        if rng.flag():
            var g1 = rng.q(-8, 40)
            p = p.gap(g1)
        elif rng.flag():
            var gx = rng.q(-8, 40)
            var gy = rng.q(-8, 40)
            p = p.gap_xy(gx, gy)
        var cbits = UInt32(rng.int(0, 63))
        p = p.constraints(PopupConstraintAdjustment.from_bits_truncate(cbits))
        if rng.flag():
            var fx = rng.flag()
            p = p.flip_x(fx)
        if rng.flag():
            var fy = rng.flag()
            p = p.flip_y(fy)
        if rng.flag():
            var rx = rng.flag()
            p = p.resize_x(rx)
        if rng.flag():
            var ry = rng.flag()
            p = p.resize_y(ry)
        if rng.flag():
            p = p.reactive(True)
        if rng.flag():
            var psw = rng.q(-8, 400)
            var psh = rng.q(-8, 400)
            p = p.parent_size(psw, psh)
        if rng.flag():
            var serial = UInt32(rng.int(0, 1000))
            p = p.parent_configure_serial(serial)
        var ux = rng.q(-800, 800)
        var uy = rng.q(-800, 800)
        var uw = rng.q(0, 1600)
        var uh = rng.q(0, 1600)
        var usable = PopupAnchorRect(ux, uy, uw, uh)
        var scale_in = scales[rng.int(0, 8)]
        var ei2 = rng.int(0, 8)
        var gi2 = rng.int(0, 8)
        var e = edge_of(ei2)
        var g = gravity_of(gi2)

        var res = p.resolve_in_bounds(usable, scale_in)
        var pr = res.physical_rect()
        var ps = res.physical_size()

        var psize_s = String("-")
        var pm = p.get_parent_size()
        if pm:
            psize_s = hv(pm.value())
        var pserial_s = String("-")
        var pc = p.get_parent_configure_serial()
        if pc:
            pserial_s = String(pc.value())

        var line = String(i)
        line += " valid=" + b(p.is_valid())
        line += " anchor=" + String(edge_idx(p.get_anchor()))
        line += " grav=" + String(gravity_idx(p.get_gravity()))
        line += " rect=" + ha(p.anchor_rect().to_array())
        line += " size=" + hv(p.size())
        line += " min=" + hv(p.get_min_size())
        line += " off=" + hv(p.get_offset())
        line += " gap=" + hv(p.get_gap())
        line += " cons=" + String(p.get_constraints().bits())
        line += " react=" + b(p.is_reactive())
        line += " psize=" + psize_s
        line += " pserial=" + pserial_s
        line += " eff=" + ha(p.effective_anchor_rect().to_array())
        line += " get_size=" + hv(p.size())
        line += " sanitize=" + hx(sanitize_scale_factor(scale_in))
        line += " res_rect=" + ha(res.rect().to_array())
        line += " phys=" + String(ps[0]) + "," + String(ps[1])
        line += (
            " phys_rect=" + String(pr[0]) + "," + String(pr[1]) + "," + String(pr[2]) + "," + String(pr[3])
        )
        line += " scale=" + hx(res.scale_factor())
        line += " fx=" + b(res.flipped_x())
        line += " fy=" + b(res.flipped_y())
        line += " sx=" + b(res.slid_x())
        line += " sy=" + b(res.slid_y())
        line += " rx=" + b(res.resized_x())
        line += " ry=" + b(res.resized_y())
        line += " constrained=" + b(res.is_constrained())
        line += " ef=" + String(edge_idx(e.flip_x()))
        line += " egx=" + String(edge_idx(e.flip_y()))
        line += " gfx=" + String(gravity_idx(g.flip_x()))
        line += " gfy=" + String(gravity_idx(g.flip_y()))
        line += " ar_valid=" + b(anchor.is_valid())
        line += " ar_nonempty=" + b(anchor.is_non_empty())
        line += " contains=" + b(anchor.contains(px, py))
        line += " usable=" + ha(usable.to_array())
        line += " scale_in=" + hx(scale_in)
        print(line)
    motion_section()


def kind_name(k: PopupMotionKind) -> String:
    if k == PopupMotionKind.Idle:
        return "idle"
    if k == PopupMotionKind.Running:
        return "run"
    return "wait"


def hx64(x: Float64) -> String:
    var v = UInt64(x.to_bits())
    var out = String()
    for k in range(16):
        var nib = Int((v >> UInt64((15 - k) * 4)) & 15)
        out += hexdigit(nib)
    return out


def motion_section():
    """Popup motion pacing, mirroring the Rust motion_section (1/8 s ticks, f64 bit patterns)."""
    var rng = Rng(UInt64(0x2545F4914F6CDD1D))
    for i in range(400):
        var st = PopupMotionState.idle()
        var now = Float64(rng.int(0, 64)) / 8.0
        for step in range(12):
            now += Float64(rng.int(0, 16)) / 8.0
            var pending = rng.flag()
            var gap = st.gap_for_frame(now)
            var due = st.is_due(now)
            var nd = st.next_delay(now, pending)
            var before = kind_name(st.kind())
            var animating = rng.int(0, 2) == 0
            var has_wake = rng.flag()
            var wake = Float64(0.0)
            if has_wake:
                wake = Float64(rng.int(0, 40)) / 8.0
            st.record_after_frame(now, animating, has_wake, wake)
            var nd_s = String("-")
            if nd:
                nd_s = hx64(nd.value())
            var wake_s = String("-")
            if has_wake:
                wake_s = hx64(wake)
            var line = "m " + String(i) + "." + String(step)
            line += " now=" + String(Int(now * 8.0))
            line += " before=" + before
            line += " gap=" + hx64(gap)
            line += " due=" + b(due)
            line += " pending=" + b(pending)
            line += " nd=" + nd_s
            line += " anim=" + b(animating)
            line += " wake=" + wake_s
            line += " after=" + kind_name(st.kind())
            print(line)
