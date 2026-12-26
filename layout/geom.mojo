# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/geom/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Geometry primitives: optional floats, Size/Rect/Line, AvailableSpace and the `maybe_*` math.

Rust `Option<f32>` is modelled by `Opt` (value + presence flag). No NaN sentinels are used.
"""


@fieldwise_init
struct Opt(Copyable, ImplicitlyCopyable):
    var v: Float32
    var s: Bool

    @staticmethod
    def none() -> Opt:
        return Opt(0.0, False)

    @staticmethod
    def of(x: Float32) -> Opt:
        return Opt(x, True)

    def is_some(self) -> Bool:
        return self.s

    def is_none(self) -> Bool:
        return not self.s

    def unwrap_or(self, d: Float32) -> Float32:
        return self.v if self.s else d

    def or_(self, o: Opt) -> Opt:
        return self if self.s else o

    # --- Option<f32>.maybe_*(Option<f32>) -> Option<f32>
    def maxo(self, r: Opt) -> Opt:
        if not self.s:
            return self
        return Opt(max(self.v, r.v) if r.s else self.v, True)

    def mino(self, r: Opt) -> Opt:
        if not self.s:
            return self
        return Opt(min(self.v, r.v) if r.s else self.v, True)

    def clampo(self, mn: Opt, mx: Opt) -> Opt:
        if not self.s:
            return self
        return Opt(fclamp_o(self.v, mn, mx), True)

    def addo(self, r: Opt) -> Opt:
        if not self.s:
            return self
        return Opt(self.v + r.v if r.s else self.v, True)

    def subo(self, r: Opt) -> Opt:
        if not self.s:
            return self
        return Opt(self.v - r.v if r.s else self.v, True)

    # --- Option<f32>.maybe_*(f32) -> Option<f32>
    def maxf(self, r: Float32) -> Opt:
        return Opt(max(self.v, r), True) if self.s else self

    def minf(self, r: Float32) -> Opt:
        return Opt(min(self.v, r), True) if self.s else self

    def addf(self, r: Float32) -> Opt:
        return Opt(self.v + r, True) if self.s else self

    def subf(self, r: Float32) -> Opt:
        return Opt(self.v - r, True) if self.s else self

    def eq(self, o: Opt) -> Bool:
        if self.s != o.s:
            return False
        return (not self.s) or self.v == o.v


# --- f32.maybe_*(Option<f32>) -> f32
def fmax_o(x: Float32, r: Opt) -> Float32:
    return max(x, r.v) if r.s else x


def fmin_o(x: Float32, r: Opt) -> Float32:
    return min(x, r.v) if r.s else x


def fclamp_o(x: Float32, mn: Opt, mx: Opt) -> Float32:
    # Rust: self.maybe_min(max).maybe_max(min)
    return fmax_o(fmin_o(x, mx), mn)


def fadd_o(x: Float32, r: Opt) -> Float32:
    return x + r.v if r.s else x


def fsub_o(x: Float32, r: Opt) -> Float32:
    return x - r.v if r.s else x


def fclamp(x: Float32, mn: Float32, mx: Float32) -> Float32:
    return max(min(x, mx), mn)


def fnn(v: Float32) -> Float32:
    """finite_non_neg: non-finite -> 0, else max(v, 0)."""
    if not is_finite(v):
        return 0.0
    return max(v, 0.0)


def is_finite(v: Float32) -> Bool:
    return v == v and v - v == 0.0


def fz(v: Float32) -> Float32:
    """finite_or_zero."""
    return v if is_finite(v) else 0.0


def fopt(o: Opt) -> Opt:
    """finite_opt."""
    if o.s and is_finite(o.v):
        return o
    return Opt.none()


@fieldwise_init
struct Opt2[T: ImplicitlyCopyable & Deinitable](Copyable, ImplicitlyCopyable):
    """Rust `Option<T>` for small copyable payloads."""

    var v: Self.T
    var s: Bool


@fieldwise_init
struct Size[T: ImplicitlyCopyable & Deinitable](Copyable, ImplicitlyCopyable):
    var width: Self.T
    var height: Self.T


@fieldwise_init
struct Rect[T: ImplicitlyCopyable & Deinitable](Copyable, ImplicitlyCopyable):
    var left: Self.T
    var right: Self.T
    var top: Self.T
    var bottom: Self.T


@fieldwise_init
struct Line[T: ImplicitlyCopyable & Deinitable](Copyable, ImplicitlyCopyable):
    var start: Self.T
    var end: Self.T


@fieldwise_init
struct Point[T: ImplicitlyCopyable & Deinitable](Copyable, ImplicitlyCopyable):
    var x: Self.T
    var y: Self.T


comptime Sz = Size[Float32]
comptime OSz = Size[Opt]
comptime Rc = Rect[Float32]
comptime BSz = Size[Bool]


def sz(w: Float32, h: Float32) -> Sz:
    return Sz(w, h)


def sz0() -> Sz:
    return Sz(0.0, 0.0)


def rc0() -> Rc:
    return Rc(0.0, 0.0, 0.0, 0.0)


def osz_none() -> OSz:
    return OSz(Opt.none(), Opt.none())


def osz(w: Opt, h: Opt) -> OSz:
    return OSz(w, h)


def osz_some(w: Float32, h: Float32) -> OSz:
    return OSz(Opt.of(w), Opt.of(h))


def osz_or(a: OSz, b: OSz) -> OSz:
    return OSz(a.width.or_(b.width), a.height.or_(b.height))


def osz_maxo(a: OSz, b: OSz) -> OSz:
    return OSz(a.width.maxo(b.width), a.height.maxo(b.height))


def osz_max(a: OSz, b: Sz) -> OSz:
    return OSz(a.width.maxf(b.width), a.height.maxf(b.height))


def osz_add(a: OSz, b: Sz) -> OSz:
    return OSz(a.width.addf(b.width), a.height.addf(b.height))


def osz_addo(a: OSz, b: OSz) -> OSz:
    return OSz(a.width.addo(b.width), a.height.addo(b.height))


def osz_sub(a: OSz, b: Sz) -> OSz:
    return OSz(a.width.subf(b.width), a.height.subf(b.height))


def osz_clamp(a: OSz, mn: OSz, mx: OSz) -> OSz:
    return OSz(a.width.clampo(mn.width, mx.width), a.height.clampo(mn.height, mx.height))


def osz_finite(a: OSz) -> OSz:
    return OSz(fopt(a.width), fopt(a.height))


def apply_aspect_ratio(a: OSz, ratio: Opt) -> OSz:
    if not ratio.s:
        return a
    if a.width.s and not a.height.s:
        return OSz(a.width, Opt.of(a.width.v / ratio.v))
    if a.height.s and not a.width.s:
        return OSz(Opt.of(a.height.v * ratio.v), a.height)
    return a


def rc_sum_h(r: Rc) -> Float32:
    return r.left + r.right


def rc_sum_v(r: Rc) -> Float32:
    return r.top + r.bottom


def rc_sum_axes(r: Rc) -> Sz:
    return Sz(r.left + r.right, r.top + r.bottom)


def rc_add(a: Rc, b: Rc) -> Rc:
    return Rc(a.left + b.left, a.right + b.right, a.top + b.top, a.bottom + b.bottom)


def rc_union(a: Rc, b: Rc) -> Rc:
    return Rc(min(a.left, b.left), max(a.right, b.right), min(a.top, b.top), max(a.bottom, b.bottom))


@fieldwise_init
struct AvailableSpace(Copyable, ImplicitlyCopyable):
    """kind: 0 = Definite(v), 1 = MinContent, 2 = MaxContent."""

    var kind: UInt8
    var v: Float32

    @staticmethod
    def definite(v: Float32) -> AvailableSpace:
        return AvailableSpace(0, v)

    @staticmethod
    def min_content() -> AvailableSpace:
        return AvailableSpace(1, 0.0)

    @staticmethod
    def max_content() -> AvailableSpace:
        return AvailableSpace(2, 0.0)

    def is_definite(self) -> Bool:
        return self.kind == 0

    def is_min_content(self) -> Bool:
        return self.kind == 1

    def is_max_content(self) -> Bool:
        return self.kind == 2

    def into_option(self) -> Opt:
        return Opt.of(self.v) if self.kind == 0 else Opt.none()

    def unwrap_or(self, d: Float32) -> Float32:
        return self.v if self.kind == 0 else d

    def maybe_set(self, o: Opt) -> AvailableSpace:
        return AvailableSpace(0, o.v) if o.s else self

    # maybe_* with f32 rhs
    def minf(self, r: Float32) -> AvailableSpace:
        return AvailableSpace(0, min(self.v, r)) if self.kind == 0 else self

    def maxf(self, r: Float32) -> AvailableSpace:
        return AvailableSpace(0, max(self.v, r)) if self.kind == 0 else self

    def addf(self, r: Float32) -> AvailableSpace:
        return AvailableSpace(0, self.v + r) if self.kind == 0 else self

    def subf(self, r: Float32) -> AvailableSpace:
        return AvailableSpace(0, self.v - r) if self.kind == 0 else self

    # maybe_* with Option rhs
    def maxo(self, r: Opt) -> AvailableSpace:
        return AvailableSpace(0, fmax_o(self.v, r)) if self.kind == 0 else self

    def subo(self, r: Opt) -> AvailableSpace:
        return AvailableSpace(0, fsub_o(self.v, r)) if self.kind == 0 else self

    def clampo(self, mn: Opt, mx: Opt) -> AvailableSpace:
        return AvailableSpace(0, fclamp_o(self.v, mn, mx)) if self.kind == 0 else self

    def eq(self, o: AvailableSpace) -> Bool:
        if self.kind != o.kind:
            return False
        return self.kind != 0 or self.v == o.v


comptime ASz = Size[AvailableSpace]


def asz_max_content() -> ASz:
    return ASz(AvailableSpace.max_content(), AvailableSpace.max_content())


def asz_min_content() -> ASz:
    return ASz(AvailableSpace.min_content(), AvailableSpace.min_content())


def sanitize_available_space(s: AvailableSpace) -> AvailableSpace:
    if s.kind == 0 and not is_finite(s.v):
        return AvailableSpace.max_content()
    return s
