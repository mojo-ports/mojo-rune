# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/diagram.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resolved geometry, paint-class and budget contract for opt-in analytic diagram path fills.

Also carries crates/rune-shape/src/diagram/budget.rs (PathBudget, DiagramPathTransform,
PathFallbackReason, PathBackendChoice) and diagram/svg.rs (`write_svg_path_data`).

Deviations: `Arc` sharing (`ptr_eq`, `retained_bytes`, `heap_bytes`) is not ported; the
`impl Shape` builders (`fill_diagram_path*`) are not ported because `Shape`/`Op` are not part
of this port; `PathBudget`'s `Hash` impl is not ported (no HashMap use here).
"""
from std.math import ceil, cos, isfinite, sin, sqrt
from rune_alloc.alloc_hash import FxHasher
from rune_shape.stroke_core import FillRule, fmin32, fmax32
from rune_shape.shape_gradient import F2, F4, rotate_point, TOLERANCE

comptime DEFAULT_DIAGRAM_PATH_TOLERANCE: Float32 = 0.02
comptime MAX_RECORD_OFFSET_TEXELS = 65535
comptime KAPPA: Float32 = 0.5522848
comptime UNIFORM_SCALE_REL_EPS: Float32 = 1.0e-4

# PathCommand kinds.
comptime CMD_MOVE = 0
comptime CMD_LINE = 1
comptime CMD_QUAD = 2
comptime CMD_CUBIC = 3
comptime CMD_CLOSE = 4

# DiagramPaintKind.
comptime PAINT_SOLID = 0
comptime PAINT_GRADIENT = 1
comptime PAINT_PATTERN = 2

# PathFallbackReason (declaration order of upstream's enum; -1 means "none").
comptime FB_NONE = -1
comptime FB_EMPTY_PATH = 0
comptime FB_NON_FINITE_GEOMETRY = 1
comptime FB_UNSUPPORTED_FILL_RULE = 2
comptime FB_OPEN_CONTOUR = 3
comptime FB_STROKED_PATH = 4
comptime FB_UNSUPPORTED_PAINT = 5
comptime FB_UNSUPPORTED_CLIP_OR_MASK = 6
comptime FB_ALIASED_FILL_REQUESTED = 7
comptime FB_NON_UNIFORM_OR_PROJECTIVE = 8
comptime FB_SELF_INTERSECTING = 9
comptime FB_TOTAL_CURVE_BUDGET = 10
comptime FB_BAND_CURVE_BUDGET = 11
comptime FB_PROJECTED_AREA_BUDGET = 12
comptime FB_RECORD_OFFSET_OVERFLOW = 13
comptime FB_OUTLINE_STORE_CAPACITY = 14
comptime FB_OUTLINES_UNAVAILABLE = 15

# DiagramPathTransform kinds.
comptime XF_UNIFORM = 0
comptime XF_NON_UNIFORM = 1
comptime XF_ROTATED = 2
comptime XF_PROJECTIVE = 3


def canonical_f32_bits(v: Float32) -> UInt32:
    if v == 0.0:
        return 0
    if v != v:
        return 0x7FC00000
    return UInt32(v.to_bits())


def segments(length: Float32) -> Int:
    var s = ceil(sqrt(length / TOLERANCE) * 0.5)
    if s < 1.0:
        s = 1.0
    if s > 256.0:
        s = 256.0
    return Int(s)


def dist(a: F2, b: F2) -> Float32:
    var dx = b[0] - a[0]
    var dy = b[1] - a[1]
    return sqrt(dx * dx + dy * dy)


def _fin(p: F2) -> Bool:
    return isfinite(p[0]) and isfinite(p[1])


struct PathCommand(Copyable, ImplicitlyCopyable):
    var kind: Int
    var p0: F2
    var p1: F2
    var p2: F2

    def __init__(out self, kind: Int, p0: F2, p1: F2, p2: F2):
        self.kind = kind
        self.p0 = p0
        self.p1 = p1
        self.p2 = p2

    @staticmethod
    def move_to(p: F2) -> PathCommand:
        return PathCommand(CMD_MOVE, p, F2(0.0, 0.0), F2(0.0, 0.0))

    @staticmethod
    def line_to(p: F2) -> PathCommand:
        return PathCommand(CMD_LINE, p, F2(0.0, 0.0), F2(0.0, 0.0))

    @staticmethod
    def quad_to(c: F2, p: F2) -> PathCommand:
        return PathCommand(CMD_QUAD, c, p, F2(0.0, 0.0))

    @staticmethod
    def cubic_to(c1: F2, c2: F2, p: F2) -> PathCommand:
        return PathCommand(CMD_CUBIC, c1, c2, p)

    @staticmethod
    def close() -> PathCommand:
        return PathCommand(CMD_CLOSE, F2(0.0, 0.0), F2(0.0, 0.0), F2(0.0, 0.0))

    def point_count(self) -> Int:
        if self.kind == CMD_MOVE or self.kind == CMD_LINE:
            return 1
        if self.kind == CMD_QUAD:
            return 2
        if self.kind == CMD_CUBIC:
            return 3
        return 0

    def point(self, i: Int) -> F2:
        if i == 0:
            return self.p0
        if i == 1:
            return self.p1
        return self.p2

    def is_finite(self) -> Bool:
        var n = self.point_count()
        for i in range(n):
            if not _fin(self.point(i)):
                return False
        return True

    def translate(self, delta: F2) -> PathCommand:
        return PathCommand(self.kind, self.p0 + delta, self.p1 + delta, self.p2 + delta) if self.kind != CMD_CLOSE else self

    def rotate(self, pivot: F2, s: Float32, c: Float32) -> PathCommand:
        if self.kind == CMD_CLOSE:
            return self
        var n = self.point_count()
        var q0 = rotate_point(self.p0, pivot, s, c)
        var q1 = self.p1
        var q2 = self.p2
        if n >= 2:
            q1 = rotate_point(self.p1, pivot, s, c)
        if n >= 3:
            q2 = rotate_point(self.p2, pivot, s, c)
        return PathCommand(self.kind, q0, q1, q2)

    def hash_canonical(self, mut h: FxHasher):
        h.write_u8(UInt8(self.kind))
        for i in range(self.point_count()):
            var p = self.point(i)
            h.write_u32(canonical_f32_bits(p[0]))
            h.write_u32(canonical_f32_bits(p[1]))

    def __eq__(self, o: PathCommand) -> Bool:
        if self.kind != o.kind:
            return False
        for i in range(self.point_count()):
            var a = self.point(i)
            var b = o.point(i)
            if a[0] != b[0] or a[1] != b[1]:
                return False
        return True


@fieldwise_init
struct DiagramPathKey(Copyable, ImplicitlyCopyable):
    var fill_rule: FillRule
    var contour_hash: UInt64
    var tolerance_bits: UInt32


@fieldwise_init
struct PathBudget(Copyable, ImplicitlyCopyable):
    var max_curves_per_band: Int
    var max_total_curves: Int
    var max_projected_area_px: Float32
    var max_record_texels: Int
    var min_store_headroom_texels: Int

    @staticmethod
    def default() -> PathBudget:
        return PathBudget(24, 256, 512.0 * 512.0, 4096, 65536)

    def effective_max_record_texels(self) -> Int:
        if self.max_record_texels < MAX_RECORD_OFFSET_TEXELS:
            return self.max_record_texels
        return MAX_RECORD_OFFSET_TEXELS

    def __eq__(self, o: PathBudget) -> Bool:
        return (
            self.max_curves_per_band == o.max_curves_per_band and self.max_total_curves == o.max_total_curves
            and self.max_projected_area_px == o.max_projected_area_px
            and self.max_record_texels == o.max_record_texels
            and self.min_store_headroom_texels == o.min_store_headroom_texels
        )


@fieldwise_init
struct DiagramPathTransform(Copyable, ImplicitlyCopyable):
    var kind: Int
    var scale: Float32
    var scale_x: Float32
    var scale_y: Float32

    @staticmethod
    def uniform(scale: Float32) -> DiagramPathTransform:
        return DiagramPathTransform(XF_UNIFORM, scale, 0.0, 0.0)

    @staticmethod
    def projective() -> DiagramPathTransform:
        return DiagramPathTransform(XF_PROJECTIVE, 0.0, 0.0, 0.0)

    @staticmethod
    def from_scale_and_turn(kx: Float32, ky: Float32, rotated: Bool) -> DiagramPathTransform:
        if rotated:
            return DiagramPathTransform(XF_ROTATED, 0.0, 0.0, 0.0)
        if not isfinite(kx) or not isfinite(ky) or kx <= 0.0 or ky <= 0.0:
            return DiagramPathTransform(XF_NON_UNIFORM, 0.0, kx, ky)
        var max_k = fmax32(kx, ky)
        if abs(kx - ky) <= UNIFORM_SCALE_REL_EPS * fmax32(max_k, 1.0):
            return DiagramPathTransform(XF_UNIFORM, (kx + ky) * 0.5, 0.0, 0.0)
        return DiagramPathTransform(XF_NON_UNIFORM, 0.0, kx, ky)

    def uniform_scale(self) -> Optional[Float32]:
        if self.kind == XF_UNIFORM and isfinite(self.scale) and self.scale > 0.0:
            return Optional[Float32](self.scale)
        return None


@fieldwise_init
struct PathBackendChoice(Copyable, ImplicitlyCopyable):
    """`reason == FB_NONE` means AnalyticFill; otherwise FallbackTriangulated(reason)."""
    var reason: Int

    def is_analytic(self) -> Bool:
        return self.reason == FB_NONE

    def fallback_reason(self) -> Int:
        return self.reason


@fieldwise_init
struct Preflight(Copyable, ImplicitlyCopyable):
    """`Result<f32, PathFallbackReason>`: `reason == FB_NONE` is Ok(scale)."""
    var reason: Int
    var scale: Float32


struct DiagramPathSpec(Copyable):
    var commands: List[PathCommand]
    var fill_rule: FillRule
    var tolerance: Float32
    var contour_hash: UInt64
    var has_bounds: Bool
    var bounds_v: F4
    var finite: Bool
    var stroked: Bool
    var paint_kind: Int
    var has_clip_or_mask: Bool
    var anti_alias: Bool

    def __init__(out self, var commands: List[PathCommand]):
        self.fill_rule = FillRule.NonZero
        self.tolerance = DEFAULT_DIAGRAM_PATH_TOLERANCE
        self.contour_hash = 0
        self.has_bounds = False
        self.bounds_v = F4(0.0, 0.0, 0.0, 0.0)
        self.finite = True
        self.stroked = False
        self.paint_kind = PAINT_SOLID
        self.has_clip_or_mask = False
        self.anti_alias = True
        self.commands = commands^
        self._rehash()

    def _rehash(mut self):
        var hasher = FxHasher()
        hasher.write_usize(len(self.commands))
        var fin = True
        var have = False
        var b = F4(0.0, 0.0, 0.0, 0.0)
        for i in range(len(self.commands)):
            var cmd = self.commands[i]
            cmd.hash_canonical(hasher)
            if not cmd.is_finite():
                fin = False
                continue
            for k in range(cmd.point_count()):
                var p = cmd.point(k)
                if have:
                    b = F4(fmin32(b[0], p[0]), fmin32(b[1], p[1]), fmax32(b[2], p[0]), fmax32(b[3], p[1]))
                else:
                    b = F4(p[0], p[1], p[0], p[1])
                    have = True
        self.contour_hash = hasher.finish()
        self.finite = fin
        self.has_bounds = fin and have
        self.bounds_v = b if self.has_bounds else F4(0.0, 0.0, 0.0, 0.0)

    @staticmethod
    def polygon(points: List[F2]) -> DiagramPathSpec:
        var cmds = List[PathCommand]()
        if len(points) == 0:
            return DiagramPathSpec(cmds^)
        cmds.append(PathCommand.move_to(points[0]))
        for i in range(1, len(points)):
            cmds.append(PathCommand.line_to(points[i]))
        cmds.append(PathCommand.close())
        return DiagramPathSpec(cmds^)

    @staticmethod
    def rounded_rect(rect: F4, radius: Float32) -> DiagramPathSpec:
        var x = rect[0]
        var y = rect[1]
        var w = rect[2]
        var h = rect[3]
        var cmds = List[PathCommand]()
        if not (isfinite(x) and isfinite(y) and isfinite(w) and isfinite(h) and isfinite(radius)):
            var nan = Float32(0.0) / Float32(0.0)
            cmds.append(PathCommand.move_to(F2(nan, nan)))
            return DiagramPathSpec(cmds^)
        if w <= 0.0 or h <= 0.0:
            return DiagramPathSpec(cmds^)
        var lim = fmin32(w * 0.5, h * 0.5)
        var r = radius
        if r < 0.0:
            r = 0.0
        if r > lim:
            r = lim
        var x1 = x + w
        var y1 = y + h
        if r < 1.0e-3:
            var pts = List[F2]()
            pts.append(F2(x, y))
            pts.append(F2(x1, y))
            pts.append(F2(x1, y1))
            pts.append(F2(x, y1))
            return DiagramPathSpec.polygon(pts)
        var k = r * KAPPA
        var has_h = (w - 2.0 * r) > 1.0e-4
        var has_v = (h - 2.0 * r) > 1.0e-4
        cmds.append(PathCommand.move_to(F2(x + r, y)))
        if has_h:
            cmds.append(PathCommand.line_to(F2(x1 - r, y)))
        cmds.append(PathCommand.cubic_to(F2(x1 - r + k, y), F2(x1, y + r - k), F2(x1, y + r)))
        if has_v:
            cmds.append(PathCommand.line_to(F2(x1, y1 - r)))
        cmds.append(PathCommand.cubic_to(F2(x1, y1 - r + k), F2(x1 - r + k, y1), F2(x1 - r, y1)))
        if has_h:
            cmds.append(PathCommand.line_to(F2(x + r, y1)))
        cmds.append(PathCommand.cubic_to(F2(x + r - k, y1), F2(x, y1 - r + k), F2(x, y1 - r)))
        if has_v:
            cmds.append(PathCommand.line_to(F2(x, y + r)))
        cmds.append(PathCommand.cubic_to(F2(x, y + r - k), F2(x + r - k, y), F2(x + r, y)))
        cmds.append(PathCommand.close())
        return DiagramPathSpec(cmds^)

    @staticmethod
    def ellipse(center: F2, rx: Float32, ry: Float32) -> DiagramPathSpec:
        var cx = center[0]
        var cy = center[1]
        var cmds = List[PathCommand]()
        if not (isfinite(cx) and isfinite(cy) and isfinite(rx) and isfinite(ry)):
            var nan = Float32(0.0) / Float32(0.0)
            cmds.append(PathCommand.move_to(F2(nan, nan)))
            return DiagramPathSpec(cmds^)
        if rx <= 0.0 or ry <= 0.0:
            return DiagramPathSpec(cmds^)
        var kx = rx * KAPPA
        var ky = ry * KAPPA
        cmds.append(PathCommand.move_to(F2(cx, cy - ry)))
        cmds.append(PathCommand.cubic_to(F2(cx + kx, cy - ry), F2(cx + rx, cy - ky), F2(cx + rx, cy)))
        cmds.append(PathCommand.cubic_to(F2(cx + rx, cy + ky), F2(cx + kx, cy + ry), F2(cx, cy + ry)))
        cmds.append(PathCommand.cubic_to(F2(cx - kx, cy + ry), F2(cx - rx, cy + ky), F2(cx - rx, cy)))
        cmds.append(PathCommand.cubic_to(F2(cx - rx, cy - ky), F2(cx - kx, cy - ry), F2(cx, cy - ry)))
        cmds.append(PathCommand.close())
        return DiagramPathSpec(cmds^)

    def _with_commands(self, var commands: List[PathCommand]) -> DiagramPathSpec:
        var s = DiagramPathSpec(commands^)
        s.fill_rule = self.fill_rule
        s.tolerance = self.tolerance
        s.stroked = self.stroked
        s.paint_kind = self.paint_kind
        s.has_clip_or_mask = self.has_clip_or_mask
        s.anti_alias = self.anti_alias
        return s^

    def with_fill_rule(self, fill_rule: FillRule) -> DiagramPathSpec:
        var s = self.copy()
        s.fill_rule = fill_rule
        return s^

    def with_tolerance(self, tolerance: Float32) -> DiagramPathSpec:
        var s = self.copy()
        s.tolerance = tolerance
        return s^

    def with_stroked(self, stroked: Bool) -> DiagramPathSpec:
        var s = self.copy()
        s.stroked = stroked
        return s^

    def with_paint_kind(self, paint_kind: Int) -> DiagramPathSpec:
        var s = self.copy()
        s.paint_kind = paint_kind
        return s^

    def with_clip_or_mask(self, v: Bool) -> DiagramPathSpec:
        var s = self.copy()
        s.has_clip_or_mask = v
        return s^

    def with_anti_alias(self, v: Bool) -> DiagramPathSpec:
        var s = self.copy()
        s.anti_alias = v
        return s^

    def translated(self, delta: F2) -> DiagramPathSpec:
        if delta[0] == 0.0 and delta[1] == 0.0:
            return self.copy()
        var cmds = List[PathCommand]()
        for i in range(len(self.commands)):
            cmds.append(self.commands[i].translate(delta))
        return self._with_commands(cmds^)

    def rotated(self, radians: Float32, pivot: F2) -> DiagramPathSpec:
        if not isfinite(radians) or abs(radians) <= 1.0e-6 or not isfinite(pivot[0]) or not isfinite(pivot[1]):
            return self.copy()
        var s = sin(radians)
        var c = cos(radians)
        var cmds = List[PathCommand]()
        for i in range(len(self.commands)):
            cmds.append(self.commands[i].rotate(pivot, s, c))
        return self._with_commands(cmds^)

    def retained_bytes(self) -> Int:
        """Owned bytes of the command buffer (capacity times the command size)."""
        return self.commands.capacity() * 40

    def key(self) -> DiagramPathKey:
        return DiagramPathKey(self.fill_rule, self.contour_hash, canonical_f32_bits(self.tolerance))

    def __eq__(self, o: DiagramPathSpec) -> Bool:
        if (
            self.contour_hash != o.contour_hash or self.fill_rule != o.fill_rule
            or canonical_f32_bits(self.tolerance) != canonical_f32_bits(o.tolerance)
            or self.stroked != o.stroked or self.paint_kind != o.paint_kind
            or self.has_clip_or_mask != o.has_clip_or_mask or self.anti_alias != o.anti_alias
            or len(self.commands) != len(o.commands)
        ):
            return False
        for i in range(len(self.commands)):
            if not (self.commands[i] == o.commands[i]):
                return False
        return True

    @staticmethod
    def projected_quad_area_px(bbox: F4, scale: Float32) -> Float32:
        var w = Float64(fmax32(bbox[2] - bbox[0], 0.0)) * Float64(scale) + 2.0
        var h = Float64(fmax32(bbox[3] - bbox[1], 0.0)) * Float64(scale) + 2.0
        return Float32(w * h)

    def classify_preflight(self, transform: DiagramPathTransform, budget: PathBudget) -> Preflight:
        if self.stroked:
            return Preflight(FB_STROKED_PATH, 0.0)
        if self.paint_kind != PAINT_SOLID:
            return Preflight(FB_UNSUPPORTED_PAINT, 0.0)
        if self.has_clip_or_mask:
            return Preflight(FB_UNSUPPORTED_CLIP_OR_MASK, 0.0)
        if not self.anti_alias:
            return Preflight(FB_ALIASED_FILL_REQUESTED, 0.0)
        if self.fill_rule != FillRule.NonZero:
            return Preflight(FB_UNSUPPORTED_FILL_RULE, 0.0)
        var sc = transform.uniform_scale()
        if not sc:
            return Preflight(FB_NON_UNIFORM_OR_PROJECTIVE, 0.0)
        var scale = sc.value()
        if not self.finite or not isfinite(self.tolerance) or self.tolerance <= 0.0:
            return Preflight(FB_NON_FINITE_GEOMETRY, 0.0)
        if len(self.commands) == 0:
            return Preflight(FB_EMPTY_PATH, 0.0)
        var open = False
        var has_seg = False
        var any_seg = False
        for i in range(len(self.commands)):
            var k = self.commands[i].kind
            if k == CMD_MOVE:
                if open and has_seg:
                    return Preflight(FB_OPEN_CONTOUR, 0.0)
                open = True
                has_seg = False
            elif k == CMD_CLOSE:
                open = False
                has_seg = False
            else:
                if not open:
                    return Preflight(FB_OPEN_CONTOUR, 0.0)
                has_seg = True
                any_seg = True
        if open and has_seg:
            return Preflight(FB_OPEN_CONTOUR, 0.0)
        if not any_seg:
            return Preflight(FB_EMPTY_PATH, 0.0)
        if not self.has_bounds:
            return Preflight(FB_EMPTY_PATH, 0.0)
        var bounds = self.bounds_v
        if bounds[2] <= bounds[0] or bounds[3] <= bounds[1]:
            return Preflight(FB_EMPTY_PATH, 0.0)
        var max_area = budget.max_projected_area_px
        if not isfinite(max_area) or max_area <= 0.0 or not isfinite(DiagramPathSpec.projected_quad_area_px(bounds, scale)):
            return Preflight(FB_PROJECTED_AREA_BUDGET, 0.0)
        return Preflight(FB_NONE, scale)

    def flatten_contours(self) -> List[List[F2]]:
        var contours = List[List[F2]]()
        var cur = F2(0.0, 0.0)
        var start = F2(0.0, 0.0)
        var has_open = False
        for ci in range(len(self.commands)):
            var cmd = self.commands[ci]
            if not cmd.is_finite():
                continue
            var k = cmd.kind
            if k == CMD_MOVE:
                var p = cmd.p0
                if len(contours) > 0 and len(contours[len(contours) - 1]) == 1 and has_open:
                    contours[len(contours) - 1][0] = p
                else:
                    var c = List[F2]()
                    c.append(p)
                    contours.append(c^)
                cur = p
                start = p
                has_open = True
            elif k == CMD_CLOSE:
                var n = len(contours)
                if n > 0 and len(contours[n - 1]) > 1:
                    var last = contours[n - 1][len(contours[n - 1]) - 1]
                    if last[0] == start[0] and last[1] == start[1]:
                        _ = contours[n - 1].pop()
                cur = start
                has_open = False
            else:
                if not has_open:
                    var c = List[F2]()
                    c.append(cur)
                    contours.append(c^)
                    start = cur
                    has_open = True
                var n = len(contours)
                if k == CMD_LINE:
                    contours[n - 1].append(cmd.p0)
                    cur = cmd.p0
                elif k == CMD_QUAD:
                    var ctrl = cmd.p0
                    var p = cmd.p1
                    var a = cur
                    var cnt = segments(dist(cur, ctrl) + dist(ctrl, p))
                    for i in range(1, cnt + 1):
                        var t = Float32(i) / Float32(cnt)
                        var u = 1.0 - Float32(i) / Float32(cnt)
                        contours[n - 1].append(F2(
                            u * u * a[0] + 2.0 * u * t * ctrl[0] + t * t * p[0],
                            u * u * a[1] + 2.0 * u * t * ctrl[1] + t * t * p[1],
                        ))
                    cur = p
                else:
                    var c1 = cmd.p0
                    var c2 = cmd.p1
                    var p = cmd.p2
                    var a = cur
                    var cnt = segments(dist(cur, c1) + dist(c1, c2) + dist(c2, p))
                    for i in range(1, cnt + 1):
                        var t = Float32(i) / Float32(cnt)
                        var u = 1.0 - Float32(i) / Float32(cnt)
                        var b0 = u * u * u
                        var b1 = 3.0 * u * u * t
                        var b2 = 3.0 * u * t * t
                        var b3 = t * t * t
                        contours[n - 1].append(F2(
                            b0 * a[0] + b1 * c1[0] + b2 * c2[0] + b3 * p[0],
                            b0 * a[1] + b1 * c1[1] + b2 * c2[1] + b3 * p[1],
                        ))
                    cur = p
        var out = List[List[F2]]()
        for i in range(len(contours)):
            if len(contours[i]) >= 3:
                out.append(contours[i].copy())
        return out^

    def write_svg_path_data(self, mut out: String, offset: F2):
        if not self.finite or not isfinite(offset[0]) or not isfinite(offset[1]) or len(self.commands) == 0:
            return
        var seen_move = False
        for i in range(len(self.commands)):
            var cmd = self.commands[i]
            if cmd.kind == CMD_MOVE:
                seen_move = True
            elif not seen_move:
                return
            for k in range(cmd.point_count()):
                var p = cmd.point(k)
                if not (isfinite(p[0] + offset[0]) and isfinite(p[1] + offset[1])):
                    return
        for i in range(len(self.commands)):
            var cmd = self.commands[i]
            if cmd.kind == CMD_MOVE:
                out += "M"
            elif cmd.kind == CMD_LINE:
                out += "L"
            elif cmd.kind == CMD_QUAD:
                out += "Q"
            elif cmd.kind == CMD_CUBIC:
                out += "C"
            else:
                out += "Z"
                continue
            for k in range(cmd.point_count()):
                if k > 0:
                    out += " "
                var p = cmd.point(k)
                out += fmt_svg_num(p[0] + offset[0])
                out += ","
                out += fmt_svg_num(p[1] + offset[1])


def fmt3(v: Float32) -> String:
    """Exactly Rust's `format!("{v:.3}")` for finite `v` (round-half-even on the exact value)."""
    var neg = (v.to_bits() >> 31) != 0
    var a = abs(Float64(v))
    var digits = List[Int]()  # decimal digits of floor(round(a*1000)), most significant first
    if a < 8388608.0:
        var x = a * 1000.0  # exact: 24-bit mantissa * 1000 fits in 53 bits
        var f = Float64(Int(x))
        var diff = x - f
        var n = Int(f)
        if diff > 0.5 or (diff == 0.5 and (n & 1) == 1):
            n += 1
        if n == 0:
            digits.append(0)
        while n > 0:
            digits.insert(0, n % 10)
            n //= 10
    else:
        # Integer-valued: mantissa * 2^e exactly, in decimal via repeated doubling.
        var bits = UInt32(v.to_bits()) & 0x7FFFFFFF
        var exp = Int(bits >> 23) - 127 - 23
        var m = Int(bits & 0x7FFFFF) | 0x800000
        var rev = List[Int]()  # least significant first
        while m > 0:
            rev.append(m % 10)
            m //= 10
        for _ in range(exp):
            var carry = 0
            for i in range(len(rev)):
                var t = rev[i] * 2 + carry
                rev[i] = t % 10
                carry = t // 10
            if carry > 0:
                rev.append(carry)
        for i in range(len(rev) - 1, -1, -1):
            digits.append(rev[i])
        for _ in range(3):
            digits.append(0)
    while len(digits) < 4:
        digits.insert(0, 0)
    var s = String("-") if neg else String("")
    var nd = len(digits)
    for i in range(nd - 3):
        s += String(digits[i])
    s += "."
    for i in range(nd - 3, nd):
        s += String(digits[i])
    return s^


def fmt_svg_num(v_in: Float32) -> String:
    var v = Float32(0.0) if v_in == 0.0 else v_in
    var s = fmt3(v)
    var b = s.as_bytes()
    var end = len(b)
    while end > 0 and b[end - 1] == 48:
        end -= 1
    if end > 0 and b[end - 1] == 46:
        end -= 1
    var r = String("")
    for i in range(end):
        r += chr(Int(b[i]))
    if r == "-0":
        return String("0")
    return r^
