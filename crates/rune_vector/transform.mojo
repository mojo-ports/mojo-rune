# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/transform.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""2D affine matrix (`Affine2`) and decomposed animatable transform (`Transform2D`) for retained vector scenes.

Column-major 2x3 storage `[a, b, c, d, tx, ty]` in y-down coordinates (`x' = a*x + c*y + tx`,
`y' = b*x + d*y + ty`), matching `rune_motion.value.Transform.to_affine`.

Deviations: Rust `[f32; 6]` is `SIMD[float32, 8]` (lanes 6 and 7 unused); Rust `[f32; 2]` is
`SIMD[float32, 2]`; `Option<Self>` is `Optional[Affine2]`; `From<rune_motion::Transform>` is the free
function `transform2d_from_motion`; sin and cos call the C library's combined `__sincosf_stret`, as a release
Rust build's `f32::sin_cos` does, so rotation matches bit for bit.
"""
from std.math import isfinite, sqrt, tan
from rune_motion.value import Transform
from rune_shape.libm_ffi import sin_cos_f32

comptime IDENTITY_EPS: Float32 = 1e-6
comptime DET_EPS: Float32 = 1e-12
comptime FRAC_PI_2: Float32 = 1.5707963267948966
comptime RADS_PER_DEG: Float32 = 0.017453292519943295
# Limit skew angle strictly away from +-pi/2 so `tan()` never overflows or produces NaN.
comptime MAX_SKEW_RAD: Float32 = FRAC_PI_2 - 1e-3


def libm_sin_cos(x: Float32) -> Tuple[Float32, Float32]:
    """(sin x, cos x) from the C library, as a Rust release build's `f32::sin_cos` computes them.

    Release Rust merges sin and cos into Apple's combined `__sincosf_stret`, so this calls that too
    (see `rune_shape.libm_ffi.sin_cos_f32`). rune_motion's `sin_cos` is a different polynomial and
    differs by 1 ulp on about a quarter of angles, which shows up as 1-ulp stroke point differences
    in the Lottie golden corpus.
    """
    return sin_cos_f32(x)


def finite_or(v: Float32, fallback: Float32) -> Float32:
    if isfinite(v):
        return v
    return fallback


struct Affine2(Copyable, ImplicitlyCopyable, Defaultable):
    """Column-major 2x3 affine transform `[a, b, c, d, tx, ty]` in y-down coordinates.

    Maps `[x, y]` to `[a*x + c*y + tx, b*x + d*y + ty]`. Positive rotation turns clockwise on screen.
    """
    var m: SIMD[DType.float32, 8]

    def __init__(out self):
        self.m = SIMD[DType.float32, 8](1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0)

    def __init__(out self, a: Float32, b: Float32, c: Float32, d: Float32, tx: Float32, ty: Float32):
        self.m = SIMD[DType.float32, 8](a, b, c, d, tx, ty, 0.0, 0.0)

    @staticmethod
    def IDENTITY() -> Affine2:
        return Affine2()

    @staticmethod
    def translate(tx: Float32, ty: Float32) -> Affine2:
        """Pure translation by `(tx, ty)`."""
        return Affine2(1.0, 0.0, 0.0, 1.0, tx, ty)

    @staticmethod
    def scale(sx: Float32, sy: Float32) -> Affine2:
        """Non-uniform scale by `(sx, sy)` about the origin."""
        return Affine2(sx, 0.0, 0.0, sy, 0.0, 0.0)

    @staticmethod
    def uniform_scale(s: Float32) -> Affine2:
        return Affine2.scale(s, s)

    @staticmethod
    def rotate(radians: Float32) -> Affine2:
        """Clockwise rotation by `radians` about the origin. Non-finite angles return identity."""
        if not isfinite(radians) or radians == 0.0:
            return Affine2()
        var sc = libm_sin_cos(radians)
        var s = sc[0]
        var c = sc[1]
        return Affine2(c, s, -s, c, 0.0, 0.0)

    @staticmethod
    def rotate_about(radians: Float32, pivot: SIMD[DType.float32, 2]) -> Affine2:
        """Clockwise rotation by `radians` about `pivot`. Non-finite inputs return identity."""
        if (
            not isfinite(radians)
            or not isfinite(pivot[0])
            or not isfinite(pivot[1])
            or radians == 0.0
        ):
            return Affine2()
        var sc = libm_sin_cos(radians)
        var s = sc[0]
        var c = sc[1]
        var tx = pivot[0] - (c * pivot[0] - s * pivot[1])
        var ty = pivot[1] - (s * pivot[0] + c * pivot[1])
        return Affine2(c, s, -s, c, tx, ty)

    @staticmethod
    def skew(skew_x: Float32, skew_y: Float32) -> Affine2:
        """2D skew by `(skew_x, skew_y)` radians about the origin.

        Angles are clamped strictly inside (-pi/2, pi/2); non-finite inputs fall back to 0.0.
        """
        var kx = tan(min(max(finite_or(skew_x, 0.0), -MAX_SKEW_RAD), MAX_SKEW_RAD))
        var ky = tan(min(max(finite_or(skew_y, 0.0), -MAX_SKEW_RAD), MAX_SKEW_RAD))
        return Affine2(1.0, ky, kx, 1.0, 0.0, 0.0)

    def concat(self, rhs: Affine2) -> Affine2:
        """Matrix product `self * rhs`: applies `rhs` first, then `self`."""
        var m0 = self.m[0]
        var m1 = self.m[1]
        var m2 = self.m[2]
        var m3 = self.m[3]
        var m4 = self.m[4]
        var m5 = self.m[5]
        var n0 = rhs.m[0]
        var n1 = rhs.m[1]
        var n2 = rhs.m[2]
        var n3 = rhs.m[3]
        var n4 = rhs.m[4]
        var n5 = rhs.m[5]
        return Affine2(
            m0 * n0 + m2 * n1,
            m1 * n0 + m3 * n1,
            m0 * n2 + m2 * n3,
            m1 * n2 + m3 * n3,
            m0 * n4 + m2 * n5 + m4,
            m1 * n4 + m3 * n5 + m5,
        )

    def then(self, after: Affine2) -> Affine2:
        """Applies `self` first, then `after` (`after.concat(self)`)."""
        return after.concat(self)

    def transform_point(self, p: SIMD[DType.float32, 2]) -> SIMD[DType.float32, 2]:
        var a = self.m[0]
        var b = self.m[1]
        var c = self.m[2]
        var d = self.m[3]
        var tx = self.m[4]
        var ty = self.m[5]
        return SIMD[DType.float32, 2](a * p[0] + c * p[1] + tx, b * p[0] + d * p[1] + ty)

    def determinant(self) -> Float32:
        """Determinant `a*d - b*c` (signed area scale factor)."""
        return self.m[0] * self.m[3] - self.m[1] * self.m[2]

    def is_finite(self) -> Bool:
        for i in range(6):
            if not isfinite(self.m[i]):
                return False
        return True

    def is_identity(self) -> Bool:
        """True when every entry is within 1e-6 of IDENTITY."""
        var a = self.m[0]
        var b = self.m[1]
        var c = self.m[2]
        var d = self.m[3]
        var tx = self.m[4]
        var ty = self.m[5]
        return (
            abs(a - 1.0) <= IDENTITY_EPS
            and abs(b) <= IDENTITY_EPS
            and abs(c) <= IDENTITY_EPS
            and abs(d - 1.0) <= IDENTITY_EPS
            and abs(tx) <= IDENTITY_EPS
            and abs(ty) <= IDENTITY_EPS
        )

    def is_axis_aligned_positive(self) -> Bool:
        """True when the transform has no rotation, skew or reflection (allows axis-aligned fast paths)."""
        var a = self.m[0]
        var b = self.m[1]
        var c = self.m[2]
        var d = self.m[3]
        var tx = self.m[4]
        var ty = self.m[5]
        return (
            isfinite(a)
            and isfinite(d)
            and isfinite(tx)
            and isfinite(ty)
            and abs(b) <= IDENTITY_EPS
            and abs(c) <= IDENTITY_EPS
            and a > 0.0
            and d > 0.0
        )

    def stroke_scale(self) -> Float32:
        """Isotropic geometric-mean scale `sqrt(|det|)`; 0.0 for non-finite matrices."""
        var det = self.determinant()
        if isfinite(det):
            return sqrt(abs(det))
        return 0.0

    def as_array(self) -> SIMD[DType.float32, 8]:
        """Raw column-major `[a, b, c, d, tx, ty]` lanes (lanes 6 and 7 are padding)."""
        return self.m

    def inverse(self) -> Optional[Affine2]:
        """Multiplicative inverse, or None when singular or non-finite."""
        var a = self.m[0]
        var b = self.m[1]
        var c = self.m[2]
        var d = self.m[3]
        var tx = self.m[4]
        var ty = self.m[5]
        var det = a * d - b * c
        if not isfinite(det) or abs(det) <= DET_EPS:
            return None
        var inv = 1.0 / det
        var ia = d * inv
        var ib = -b * inv
        var ic = -c * inv
        var id = a * inv
        var itx = -(ia * tx + ic * ty)
        var ity = -(ib * tx + id * ty)
        var out = Affine2(ia, ib, ic, id, itx, ity)
        if out.is_finite():
            return out
        return None


struct Transform2D(Copyable, ImplicitlyCopyable, Defaultable):
    """Decomposed 2D transform whose components interpolate independently (no unwanted shear).

    Order of application about `pivot`: scale, skew, rotate, translate.
    """
    var translate: SIMD[DType.float32, 2]
    var scale: SIMD[DType.float32, 2]
    var rotate: Float32
    var skew: SIMD[DType.float32, 2]
    var pivot: SIMD[DType.float32, 2]

    def __init__(out self):
        self.translate = SIMD[DType.float32, 2](0.0, 0.0)
        self.scale = SIMD[DType.float32, 2](1.0, 1.0)
        self.rotate = 0.0
        self.skew = SIMD[DType.float32, 2](0.0, 0.0)
        self.pivot = SIMD[DType.float32, 2](0.0, 0.0)

    def __init__(
        out self,
        translate: SIMD[DType.float32, 2],
        scale: SIMD[DType.float32, 2],
        rotate: Float32,
        skew: SIMD[DType.float32, 2],
        pivot: SIMD[DType.float32, 2],
    ):
        self.translate = translate
        self.scale = scale
        self.rotate = rotate
        self.skew = skew
        self.pivot = pivot

    @staticmethod
    def IDENTITY() -> Transform2D:
        return Transform2D()

    @staticmethod
    def new() -> Transform2D:
        return Transform2D()

    def translated(var self, translate: SIMD[DType.float32, 2]) -> Transform2D:
        self.translate = translate
        return self^

    def scaled(var self, s: Float32) -> Transform2D:
        self.scale = SIMD[DType.float32, 2](s, s)
        return self^

    def scaled_xy(var self, scale: SIMD[DType.float32, 2]) -> Transform2D:
        self.scale = scale
        return self^

    def rotated(var self, radians: Float32) -> Transform2D:
        self.rotate = radians
        return self^

    def rotated_deg(var self, degrees: Float32) -> Transform2D:
        self.rotate = degrees * RADS_PER_DEG
        return self^

    def skewed(var self, skew: SIMD[DType.float32, 2]) -> Transform2D:
        self.skew = skew
        return self^

    def with_pivot(var self, pivot: SIMD[DType.float32, 2]) -> Transform2D:
        self.pivot = pivot
        return self^

    def to_affine(self) -> Affine2:
        """Composes this decomposed transform into a column-major 2x3 Affine2.

        Non-finite components fall back to identity values (0.0 for translation, rotation, skew and
        pivot; 1.0 for scale).
        """
        var tx = finite_or(self.translate[0], 0.0)
        var ty = finite_or(self.translate[1], 0.0)
        var sx = finite_or(self.scale[0], 1.0)
        var sy = finite_or(self.scale[1], 1.0)
        var rot = finite_or(self.rotate, 0.0)
        var px = finite_or(self.pivot[0], 0.0)
        var py = finite_or(self.pivot[1], 0.0)
        var kx = finite_or(self.skew[0], 0.0)
        var ky = finite_or(self.skew[1], 0.0)

        var a: Float32
        var b: Float32
        var c: Float32
        var d: Float32
        if kx == 0.0 and ky == 0.0:
            var sc = libm_sin_cos(rot)
            var s = sc[0]
            var co = sc[1]
            a = co * sx
            b = s * sx
            c = -s * sy
            d = co * sy
        else:
            var m = Affine2.rotate(rot).concat(Affine2.skew(kx, ky)).concat(Affine2.scale(sx, sy))
            a = m.m[0]
            b = m.m[1]
            c = m.m[2]
            d = m.m[3]
        var ox = px + tx - (a * px + c * py)
        var oy = py + ty - (b * px + d * py)
        return Affine2(a, b, c, d, ox, oy)


def transform2d_from_motion(t: Transform) -> Transform2D:
    """`From<rune_motion::Transform>`: skew and pivot are zero."""
    return Transform2D(
        SIMD[DType.float32, 2](t.translate.x, t.translate.y),
        SIMD[DType.float32, 2](t.scale.x, t.scale.y),
        t.rotate,
        SIMD[DType.float32, 2](0.0, 0.0),
        SIMD[DType.float32, 2](0.0, 0.0),
    )
