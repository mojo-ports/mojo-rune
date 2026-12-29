# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/icon/anim/parse.rs (types, lines 22-218),
# icon/dash.rs (DashArray and the MAX_DASH_* consts), icon/convex.rs (El) and icon/anim/eval.rs (CompiledAnim::estimated_bytes)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Data types of the monochrome SMIL icon compiler: the caps, AttrKind, TransformKind, CalcMode,
KeyVal, TrackValues, Track, PaintProps, BaseGeom, Op and CompiledAnim, with DashArray, convex El
and CompiledAnim.estimated_bytes.

Deviations:
- `Box<[T]>` and `[f32; N]` become `List[T]`. DashArray keeps 32 entries (`MAX_DASH_ARRAY`).
  `KeyVal`'s `[f32; 3]` becomes three fields v0, v1 and v2.
- Enums with payloads become a tag `Int` plus the payload fields. Constants: `ATTR_*` (AttrKind,
  with `transform_kind` for `ATTR_TRANSFORM`), `TK_*`, `CALC_*`, `OP_*`, `GEOM_*` and `EL_*`.
- Option fields become `Optional`. Cap, Join and Fill are the rune_svg `CAP_*`, `JOIN_*` and
  `FILL_*` constants.
- Rust `size_of` values are comptime `SIZE_*` constants, printed by the Rust golden driver.
- The caps come from rune_core.svg_limits.SvgLimits (MAX_ATTRS_PER_TAG is private upstream and is
  copied as-is). Dash resolution scales (MIN/MAX_DASH_RES_SCALE) stay with the dash stroker.

Not ported (later parts):
- `PaintProps::from_attrs`, `may_be_animated`, `AttrKind` lookups from names (70.5 and 70.6).
- `CompiledAnim` methods other than `estimated_bytes` (duration, state_at, render_into).
"""

from rune_core.svg_limits import SvgLimits
from rune_svg.geom import (
    Transform,
    CAP_BUTT,
    CAP_SQUARE,
    CAP_ROUND,
    JOIN_BEVEL,
    JOIN_MITER,
    JOIN_ROUND,
    FILL_NON_ZERO,
    FILL_EVEN_ODD,
)
from rune_text_raster.icon.convex.geom import V

# The caps (SvgLimits, parse.rs lines 25-53).
comptime MAX_SVG_BYTES: Int = Int(SvgLimits.MAX_SVG_BYTES)
comptime MAX_DEPTH: Int = Int(SvgLimits.MAX_DEPTH)
comptime MAX_ELEMENTS: Int = Int(SvgLimits.MAX_ELEMENTS)
comptime MAX_SHAPES: Int = Int(SvgLimits.MAX_SHAPES)
comptime MAX_LAYERS: Int = Int(SvgLimits.MAX_LAYERS)
comptime MAX_ANIMATIONS: Int = Int(SvgLimits.MAX_ANIMATIONS)
comptime MAX_ATTRS_PER_TAG: Int = Int(SvgLimits.MAX_ATTRS_PER_TAG)
comptime MAX_PATH_BYTES: Int = Int(SvgLimits.MAX_PATH_BYTES)
comptime MAX_PATH_COMMANDS: Int = Int(SvgLimits.MAX_PATH_COMMANDS)
comptime MAX_POINTS_NUMBERS: Int = Int(SvgLimits.MAX_POINTS_NUMBERS)
comptime MAX_KEYFRAMES: Int = Int(SvgLimits.MAX_KEYFRAMES)
comptime MAX_TRANSFORM_OPS: Int = Int(SvgLimits.MAX_TRANSFORM_OPS)
comptime MIN_VIEW_DIM: Float32 = SvgLimits.MIN_VIEW_DIM
comptime MIN_DUR_SECS: Float32 = SvgLimits.MIN_DUR_SECS
comptime MAX_CLOCK_SECS: Float32 = SvgLimits.MAX_CLOCK_SECS
comptime MAX_REPEAT_COUNT: Float32 = SvgLimits.MAX_REPEAT_COUNT
comptime MAX_COORD: Float32 = SvgLimits.MAX_COORD
comptime MAX_STROKE_WIDTH: Float32 = SvgLimits.MAX_STROKE_WIDTH
comptime MAX_SCALE: Float32 = SvgLimits.MAX_SCALE
comptime MAX_SKEW_DEG: Float32 = SvgLimits.MAX_SKEW_DEG
comptime MIN_SPLINE_Y: Float32 = SvgLimits.MIN_SPLINE_Y
comptime MAX_SPLINE_Y: Float32 = SvgLimits.MAX_SPLINE_Y

# The dash consts (dash.rs lines 14-24).
comptime MAX_DASH_ARRAY: Int = 32
comptime MAX_DASH_VAL: Float32 = 65_536.0
comptime MAX_DASH_SEGMENTS: Int = 2048
comptime MAX_DASH_SUBDIVISIONS: Int = 8192

# Rust size_of values, printed by golden/shared_anim_parse_types/rust/main.rs (x86-64 and arm64 agree).
comptime SIZE_COMPILED_ANIM: Int = 56
comptime SIZE_OP: Int = 256
comptime SIZE_TRACK: Int = 88
comptime SIZE_EL: Int = 28
comptime SIZE_KEYVAL: Int = 16
comptime SIZE_DASH: Int = 132
comptime SIZE_SPLINE: Int = 16
comptime SIZE_F32: Int = 4

# AttrKind tags (parse.rs lines 56-77).
comptime ATTR_R: Int = 0
comptime ATTR_CX: Int = 1
comptime ATTR_CY: Int = 2
comptime ATTR_RX: Int = 3
comptime ATTR_RY: Int = 4
comptime ATTR_X: Int = 5
comptime ATTR_Y: Int = 6
comptime ATTR_WIDTH: Int = 7
comptime ATTR_HEIGHT: Int = 8
comptime ATTR_X1: Int = 9
comptime ATTR_Y1: Int = 10
comptime ATTR_X2: Int = 11
comptime ATTR_Y2: Int = 12
comptime ATTR_OPACITY: Int = 13
comptime ATTR_FILL_OPACITY: Int = 14
comptime ATTR_STROKE_OPACITY: Int = 15
comptime ATTR_STROKE_WIDTH: Int = 16
comptime ATTR_STROKE_DASHOFFSET: Int = 17
comptime ATTR_STROKE_DASHARRAY: Int = 18
comptime ATTR_TRANSFORM: Int = 19

# TransformKind (parse.rs lines 79-85).
comptime TK_TRANSLATE: Int = 0
comptime TK_SCALE: Int = 1
comptime TK_ROTATE: Int = 2
comptime TK_SKEW_X: Int = 3
comptime TK_SKEW_Y: Int = 4

# CalcMode (parse.rs lines 87-92).
comptime CALC_LINEAR: Int = 0
comptime CALC_DISCRETE: Int = 1
comptime CALC_SPLINE: Int = 2
comptime CALC_PACED: Int = 3

# Op tags (parse.rs lines 152-172).
comptime OP_PUSH_GROUP: Int = 0
comptime OP_POP_GROUP: Int = 1
comptime OP_DRAW_SHAPE: Int = 2

# BaseGeom tags (parse.rs lines 144-150).
comptime GEOM_CIRCLE: Int = 0
comptime GEOM_ELLIPSE: Int = 1
comptime GEOM_RECT: Int = 2
comptime GEOM_LINE: Int = 3
comptime GEOM_PATH: Int = 4

# El tags (convex.rs lines 170-178).
comptime EL_MOVE: Int = 0
comptime EL_LINE: Int = 1
comptime EL_QUAD: Int = 2
comptime EL_CUBIC: Int = 3
comptime EL_CONIC: Int = 4
comptime EL_CLOSE: Int = 5


struct DashArray(Copyable, Movable):
    """Normalized SVG `stroke-dasharray`: `len == 0` means `none`. `vals` always has MAX_DASH_ARRAY entries."""

    var vals: List[Float32]
    var len: Int

    def __init__(out self, var vals: List[Float32], len: Int):
        self.vals = vals^
        self.len = len

    def __init__(out self, *, copy: Self):
        self.vals = copy.vals.copy()
        self.len = copy.len

    @staticmethod
    def zeros(len: Int) -> DashArray:
        var vals = List[Float32](capacity=MAX_DASH_ARRAY)
        for _ in range(MAX_DASH_ARRAY):
            vals.append(0.0)
        return DashArray(vals^, len)

    @staticmethod
    def none() -> DashArray:
        return DashArray.zeros(0)

    def is_none(self) -> Bool:
        return self.len == 0

    def as_slice(self) -> List[Float32]:
        var out = List[Float32](capacity=self.len)
        for i in range(self.len):
            out.append(self.vals[i])
        return out^


@fieldwise_init
struct AttrKind(Copyable, ImplicitlyCopyable):
    """A SMIL target attribute. `transform_kind` is set only when `tag == ATTR_TRANSFORM`."""

    var tag: Int
    var transform_kind: Int

    @staticmethod
    def plain(tag: Int) -> AttrKind:
        return AttrKind(tag, 0)

    @staticmethod
    def transform(kind: Int) -> AttrKind:
        return AttrKind(ATTR_TRANSFORM, kind)


@fieldwise_init
struct KeyVal(Copyable, ImplicitlyCopyable):
    var v0: Float32
    var v1: Float32
    var v2: Float32
    var len: Int

    @staticmethod
    def scalar(x: Float32) -> KeyVal:
        return KeyVal(x, 0.0, 0.0, 1)


struct TrackValues(Movable):
    """Scalar keyframes (`is_dash` False, `scalars` used) or dash keyframes (`is_dash` True, `dashes` used)."""

    var is_dash: Bool
    var scalars: List[KeyVal]
    var dashes: List[DashArray]

    def __init__(out self, var scalars: List[KeyVal], var dashes: List[DashArray], is_dash: Bool):
        self.is_dash = is_dash
        self.scalars = scalars^
        self.dashes = dashes^

    def len(self) -> Int:
        if self.is_dash:
            return len(self.dashes)
        return len(self.scalars)


@fieldwise_init
struct Spline(Copyable, ImplicitlyCopyable):
    """One key spline `(x1, y1, x2, y2)`."""

    var x1: Float32
    var y1: Float32
    var x2: Float32
    var y2: Float32


struct Track(Movable):
    """A validated SMIL track. `dur` is None for a one-shot `<set>`. `repeat` is None for indefinite."""

    var target: Int
    var attr: AttrKind
    var begin: Float32
    var dur: Optional[Float32]
    var repeat: Optional[Float32]
    var freeze: Bool
    var additive_sum: Bool
    var is_set: Bool
    var calc_mode: Int
    var values: TrackValues
    var key_times: List[Float32]
    var key_splines: List[Spline]

    def __init__(
        out self,
        target: Int,
        attr: AttrKind,
        begin: Float32,
        dur: Optional[Float32],
        repeat: Optional[Float32],
        freeze: Bool,
        additive_sum: Bool,
        is_set: Bool,
        calc_mode: Int,
        var values: TrackValues,
        var key_times: List[Float32],
        var key_splines: List[Spline],
    ):
        self.target = target
        self.attr = attr
        self.begin = begin
        self.dur = dur
        self.repeat = repeat
        self.freeze = freeze
        self.additive_sum = additive_sum
        self.is_set = is_set
        self.calc_mode = calc_mode
        self.values = values^
        self.key_times = key_times^
        self.key_splines = key_splines^


struct PaintProps(Movable):
    """Inherited paint state. Fill and stroke are `Optional[Bool]`, fill_rule, cap and join are
    the rune_svg FILL_*, CAP_* and JOIN_* constants. `from_attrs` is not ported (70.5)."""

    var fill: Optional[Bool]
    var stroke: Optional[Bool]
    var stroke_width: Optional[Float32]
    var fill_rule: Optional[Int]
    var cap: Optional[Int]
    var join: Optional[Int]
    var miter_limit: Optional[Float32]
    var fill_opacity: Optional[Float32]
    var stroke_opacity: Optional[Float32]
    var stroke_dasharray: Optional[DashArray]
    var stroke_dashoffset: Optional[Float32]

    def __init__(
        out self,
        fill: Optional[Bool],
        stroke: Optional[Bool],
        stroke_width: Optional[Float32],
        fill_rule: Optional[Int],
        cap: Optional[Int],
        join: Optional[Int],
        miter_limit: Optional[Float32],
        fill_opacity: Optional[Float32],
        stroke_opacity: Optional[Float32],
        var stroke_dasharray: Optional[DashArray],
        stroke_dashoffset: Optional[Float32],
    ):
        self.fill = fill
        self.stroke = stroke
        self.stroke_width = stroke_width
        self.fill_rule = fill_rule
        self.cap = cap
        self.join = join
        self.miter_limit = miter_limit
        self.fill_opacity = fill_opacity
        self.stroke_opacity = stroke_opacity
        self.stroke_dasharray = stroke_dasharray^
        self.stroke_dashoffset = stroke_dashoffset


@fieldwise_init
struct El(Copyable, ImplicitlyCopyable):
    """A path element as Skia keeps it. `kind` is an `EL_*` tag. `p0`, `p1`, `p2` hold the points
    a kind uses (unused ones are zero) and `w` is the conic weight."""

    var kind: Int
    var p0: V
    var p1: V
    var p2: V
    var w: Float32

    @staticmethod
    def move_to(p: V) -> El:
        return El(EL_MOVE, p, V(0.0, 0.0), V(0.0, 0.0), 0.0)

    @staticmethod
    def line_to(p: V) -> El:
        return El(EL_LINE, p, V(0.0, 0.0), V(0.0, 0.0), 0.0)

    @staticmethod
    def quad_to(a: V, b: V) -> El:
        return El(EL_QUAD, a, b, V(0.0, 0.0), 0.0)

    @staticmethod
    def cubic_to(a: V, b: V, c: V) -> El:
        return El(EL_CUBIC, a, b, c, 0.0)

    @staticmethod
    def conic_to(a: V, b: V, w: Float32) -> El:
        return El(EL_CONIC, a, b, V(0.0, 0.0), w)

    @staticmethod
    def close() -> El:
        return El(EL_CLOSE, V(0.0, 0.0), V(0.0, 0.0), V(0.0, 0.0), 0.0)


struct BaseGeom(Movable):
    """A base shape. `kind` is a `GEOM_*` tag. Each kind reads only its own fields: Circle (cx, cy,
    r), Ellipse (cx, cy, rx, ry), Rect (x, y, w, h, rect_rx, rect_ry), Line (x1, y1, x2, y2) and
    Path (els)."""

    var kind: Int
    var cx: Float32
    var cy: Float32
    var r: Float32
    var rx: Float32
    var ry: Float32
    var x: Float32
    var y: Float32
    var w: Float32
    var h: Float32
    var rect_rx: Optional[Float32]
    var rect_ry: Optional[Float32]
    var x1: Float32
    var y1: Float32
    var x2: Float32
    var y2: Float32
    var els: List[El]

    def __init__(out self):
        self.kind = GEOM_LINE
        self.cx = 0.0
        self.cy = 0.0
        self.r = 0.0
        self.rx = 0.0
        self.ry = 0.0
        self.x = 0.0
        self.y = 0.0
        self.w = 0.0
        self.h = 0.0
        self.rect_rx = None
        self.rect_ry = None
        self.x1 = 0.0
        self.y1 = 0.0
        self.x2 = 0.0
        self.y2 = 0.0
        self.els = List[El]()

    @staticmethod
    def circle(cx: Float32, cy: Float32, r: Float32) -> BaseGeom:
        var g = BaseGeom()
        g.kind = GEOM_CIRCLE
        g.cx = cx
        g.cy = cy
        g.r = r
        return g^

    @staticmethod
    def ellipse(cx: Float32, cy: Float32, rx: Float32, ry: Float32) -> BaseGeom:
        var g = BaseGeom()
        g.kind = GEOM_ELLIPSE
        g.cx = cx
        g.cy = cy
        g.rx = rx
        g.ry = ry
        return g^

    @staticmethod
    def rect(x: Float32, y: Float32, w: Float32, h: Float32, rect_rx: Optional[Float32], rect_ry: Optional[Float32]) -> BaseGeom:
        var g = BaseGeom()
        g.kind = GEOM_RECT
        g.x = x
        g.y = y
        g.w = w
        g.h = h
        g.rect_rx = rect_rx
        g.rect_ry = rect_ry
        return g^

    @staticmethod
    def line(x1: Float32, y1: Float32, x2: Float32, y2: Float32) -> BaseGeom:
        var g = BaseGeom()
        g.kind = GEOM_LINE
        g.x1 = x1
        g.y1 = y1
        g.x2 = x2
        g.y2 = y2
        return g^

    @staticmethod
    def path(var els: List[El]) -> BaseGeom:
        var g = BaseGeom()
        g.kind = GEOM_PATH
        g.els = els^
        return g^


struct Op(Movable):
    """One step of the flat op stream. `kind` is an `OP_*` tag. OP_PUSH_GROUP reads node_id,
    transform, opacity, display_none, paint and has_opacity_anim. OP_DRAW_SHAPE reads node_id,
    geom, transform, opacity, display_none, paint, path_length and non_scaling_stroke. OP_POP_GROUP
    reads nothing."""

    var kind: Int
    var node_id: Int
    var transform: Transform
    var opacity: Float32
    var display_none: Bool
    var paint: PaintProps
    var has_opacity_anim: Bool
    var geom: BaseGeom
    var path_length: Optional[Float32]
    var non_scaling_stroke: Bool

    @staticmethod
    def push_group(
        node_id: Int,
        transform: Transform,
        opacity: Float32,
        display_none: Bool,
        var paint: PaintProps,
        has_opacity_anim: Bool,
    ) -> Op:
        return Op(
            OP_PUSH_GROUP,
            node_id,
            transform,
            opacity,
            display_none,
            paint^,
            has_opacity_anim,
            BaseGeom(),
            None,
            False,
        )

    @staticmethod
    def pop_group() -> Op:
        return Op(
            OP_POP_GROUP,
            0,
            Transform.identity(),
            1.0,
            False,
            PaintProps(None, None, None, None, None, None, None, None, None, None, None),
            False,
            BaseGeom(),
            None,
            False,
        )

    @staticmethod
    def draw_shape(
        node_id: Int,
        var geom: BaseGeom,
        transform: Transform,
        opacity: Float32,
        display_none: Bool,
        var paint: PaintProps,
        path_length: Optional[Float32],
        non_scaling_stroke: Bool,
    ) -> Op:
        return Op(
            OP_DRAW_SHAPE,
            node_id,
            transform,
            opacity,
            display_none,
            paint^,
            False,
            geom^,
            path_length,
            non_scaling_stroke,
        )

    def __init__(
        out self,
        kind: Int,
        node_id: Int,
        transform: Transform,
        opacity: Float32,
        display_none: Bool,
        var paint: PaintProps,
        has_opacity_anim: Bool,
        var geom: BaseGeom,
        path_length: Optional[Float32],
        non_scaling_stroke: Bool,
    ):
        self.kind = kind
        self.node_id = node_id
        self.transform = transform
        self.opacity = opacity
        self.display_none = display_none
        self.paint = paint^
        self.has_opacity_anim = has_opacity_anim
        self.geom = geom^
        self.path_length = path_length
        self.non_scaling_stroke = non_scaling_stroke


struct CompiledAnim(Movable):
    """A compiled monochrome animated icon: flat op stream and validated SMIL tracks.
    `view_box` has 4 entries."""

    var view_box: List[Float32]
    var ops: List[Op]
    var tracks: List[Track]
    var node_count: Int
    var has_indefinite: Bool

    def __init__(
        out self,
        var view_box: List[Float32],
        var ops: List[Op],
        var tracks: List[Track],
        node_count: Int,
        has_indefinite: Bool,
    ):
        self.view_box = view_box^
        self.ops = ops^
        self.tracks = tracks^
        self.node_count = node_count
        self.has_indefinite = has_indefinite

    def estimated_bytes(self) -> Int:
        """Deterministic footprint (struct and decoded AST heap payloads), eval.rs `estimated_bytes`."""
        var total = SIZE_COMPILED_ANIM + len(self.ops) * SIZE_OP + len(self.tracks) * SIZE_TRACK
        for i in range(len(self.ops)):
            if self.ops[i].kind == OP_DRAW_SHAPE and self.ops[i].geom.kind == GEOM_PATH:
                total += len(self.ops[i].geom.els) * SIZE_EL
        for i in range(len(self.tracks)):
            if self.tracks[i].values.is_dash:
                total += len(self.tracks[i].values.dashes) * SIZE_DASH
            else:
                total += len(self.tracks[i].values.scalars) * SIZE_KEYVAL
            total += len(self.tracks[i].key_times) * SIZE_F32
            total += len(self.tracks[i].key_splines) * SIZE_SPLINE
        return total
