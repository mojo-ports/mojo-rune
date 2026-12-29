# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/flat_core/spring.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Closed-form 2nd-order ODE spring table (flat_core/spring, step 129.5 first half).

Port notes:
- `Prop` is a struct around a UInt8 tag with comptime values; `Prop.X` is the Rust `Prop::X`.
- The Rust `Vec<((u64, Prop), Track)>` becomes parallel Lists with the same linear search and order.
- Rust `Option<f32>` results become `Optional[Float32]`.
- Rust `catch_unwind`-free, no threads: the table is an explicit value owned by the caller.
"""
from std.math import cos, exp, isfinite, sin, sqrt

comptime TAU: Float32 = 6.2831855
comptime EPS_GEOM: Float32 = 0.05
comptime EPS_RGBA: Float32 = 0.002
# Matches `rune_motion::Spring::MIN_DURATION` (`crates/rune-motion/src/spring.rs:34`).
comptime MIN_DUR: Float32 = 1e-6


struct Prop(Copyable, ImplicitlyCopyable, Equatable):
    var tag: UInt8

    comptime X = Prop(0)
    comptime Y = Prop(1)
    comptime W = Prop(2)
    comptime H = Prop(3)
    comptime FILL_R = Prop(4)
    comptime FILL_G = Prop(5)
    comptime FILL_B = Prop(6)
    comptime FILL_A = Prop(7)

    def __init__(out self, tag: UInt8):
        self.tag = tag

    def __eq__(self, other: Prop) -> Bool:
        return self.tag == other.tag

    def eps(self) -> Float32:
        return EPS_GEOM if self.tag < 4 else EPS_RGBA


struct SpringParams(Copyable, ImplicitlyCopyable, Equatable):
    var duration: Float32
    var bounce: Float32

    def __init__(out self, duration: Float32, bounce: Float32):
        self.duration = duration
        self.bounce = bounce

    def __eq__(self, other: SpringParams) -> Bool:
        return self.duration == other.duration and self.bounce == other.bounce


def valid_params(p: SpringParams) -> Bool:
    return (
        isfinite(p.duration)
        and p.duration >= MIN_DUR
        and p.duration < 1e4
        and isfinite(p.bounce)
        and p.bounce > -1.0
        and p.bounce < 1.0
    )


def settled(off: Float32, vel: Float32, eps: Float32) -> Bool:
    return abs(off) <= eps and abs(vel) <= eps * 10.0


def exp_term(c: Float64, r: Float64, dt: Float64) -> Tuple[Float64, Float64]:
    var e = exp(r * dt)
    if e == 0.0:
        return (0.0, 0.0)
    return (c * e, c * r * e)


struct Track(Copyable, ImplicitlyCopyable):
    var pos: Float32
    var vel: Float32
    var target: Float32
    var params: SpringParams
    var seen_gen: UInt32

    def __init__(out self, pos: Float32, vel: Float32, target: Float32, params: SpringParams, seen_gen: UInt32):
        self.pos = pos
        self.vel = vel
        self.target = target
        self.params = params
        self.seen_gen = seen_gen


def step(mut t: Track, eps: Float32, dt: Float32) -> Bool:
    var off = t.pos - t.target
    var p = t.params
    if not isfinite(off) or not isfinite(t.vel) or not valid_params(p) or settled(off, t.vel, eps):
        t.pos = t.target
        t.vel = 0.0
        return False
    # Matches `Spring::omega`, `Spring::zeta`, and `Layer::spring_unbounded` in `rune-motion`.
    var w0 = TAU / p.duration
    var z: Float32
    if p.bounce >= 0.0:
        z = 1.0 - p.bounce
    else:
        z = 1.0 / (1.0 + p.bounce)
    if not isfinite(w0) or w0 <= 0.0 or not isfinite(z) or z <= 0.0:
        t.pos = t.target
        t.vel = 0.0
        return False
    var no: Float32
    var nv: Float32
    if abs(z - 1.0) < 1e-4:
        var e = exp(-w0 * dt)
        var c = t.vel + w0 * off
        if e == 0.0:
            no = 0.0
            nv = 0.0
        else:
            no = (off + c * dt) * e
            nv = (t.vel - w0 * c * dt) * e
    elif z < 1.0:
        var sig = z * w0
        var wd = w0 * sqrt(1.0 - z * z)
        var e = exp(-sig * dt)
        var sn = sin(wd * dt)
        var cs = cos(wd * dt)
        var c = (t.vel + sig * off) / wd
        if e == 0.0:
            no = 0.0
            nv = 0.0
        else:
            no = e * (off * cs + c * sn)
            nv = e * (t.vel * cs - (off * wd + sig * c) * sn)
    else:
        # Rationalized roots in f64 avoid cancellation at large zeta.
        var w = Float64(w0)
        var zz = Float64(z)
        var a = Float64(off)
        var v = Float64(t.vel)
        var d = Float64(dt)
        var sum = zz + sqrt(zz * zz - 1.0)
        var r1 = -w / sum
        var r2 = -w * sum
        var c1 = (v - r2 * a) / (r1 - r2)
        var c2 = (r1 * a - v) / (r1 - r2)
        var e1 = exp_term(c1, r1, d)
        var e2 = exp_term(c2, r2, d)
        no = Float32(e1[0] + e2[0])
        nv = Float32(e1[1] + e2[1])
    if not isfinite(no) or not isfinite(nv) or settled(no, nv, eps):
        t.pos = t.target
        t.vel = 0.0
        return False
    t.pos = t.target + no
    t.vel = nv
    return True


struct SpringTable(Copyable, Movable):
    """Per-(id, prop) spring tracks. Insertion order is kept, as in the Rust Vec."""

    var ids: List[UInt64]
    var props: List[UInt8]
    var tracks: List[Track]
    var generation: UInt32

    def __init__(out self):
        self.ids = List[UInt64]()
        self.props = List[UInt8]()
        self.tracks = List[Track]()
        self.generation = 0

    def len(self) -> Int:
        return len(self.tracks)

    def find(self, id: UInt64, prop: Prop) -> Int:
        for i in range(len(self.tracks)):
            if self.ids[i] == id and self.props[i] == prop.tag:
                return i
        return -1

    def begin_frame(mut self):
        var next = self.generation + 1
        self.generation = 1 if next == 0 else next
        if self.generation == 1:
            for i in range(len(self.tracks)):
                self.tracks[i].seen_gen = 0

    def set_target(mut self, id: UInt64, prop: Prop, target: Float32, params: SpringParams):
        if not isfinite(target):
            return
        var snap = not valid_params(params)
        var i = self.find(id, prop)
        if i >= 0:
            self.tracks[i].target = target
            self.tracks[i].params = params
            self.tracks[i].seen_gen = self.generation
            if snap:
                self.tracks[i].pos = target
                self.tracks[i].vel = 0.0
            return
        self.ids.append(id)
        self.props.append(prop.tag)
        self.tracks.append(
            Track(target, 0.0, target, params, self.generation)
        )

    def gc(mut self):
        var g = self.generation
        var keep_ids = List[UInt64]()
        var keep_props = List[UInt8]()
        var keep_tracks = List[Track]()
        for i in range(len(self.tracks)):
            if self.tracks[i].seen_gen == g:
                keep_ids.append(self.ids[i])
                keep_props.append(self.props[i])
                keep_tracks.append(self.tracks[i])
        self.ids = keep_ids^
        self.props = keep_props^
        self.tracks = keep_tracks^

    def advance(mut self, dt: Float32) -> Bool:
        """Advances all tracks by `dt` seconds; returns True while any track is moving."""
        var ok = isfinite(dt) and dt > 0.0
        var any_moving = False
        for i in range(len(self.tracks)):
            var eps = Prop(self.props[i]).eps()
            var moving: Bool
            if ok:
                moving = step(self.tracks[i], eps, dt)
            else:
                moving = not settled(
                    self.tracks[i].pos - self.tracks[i].target, self.tracks[i].vel, eps
                )
            any_moving = any_moving or moving
        return any_moving

    def get(self, id: UInt64, prop: Prop) -> Optional[Float32]:
        var i = self.find(id, prop)
        if i < 0:
            return None
        return Optional[Float32](self.tracks[i].pos)

    def pos_at(self, i: Int) -> Float32:
        return self.tracks[i].pos

    def vel_at(self, i: Int) -> Float32:
        return self.tracks[i].vel
