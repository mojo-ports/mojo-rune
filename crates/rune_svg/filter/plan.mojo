# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/mod.rs (filter IR).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compiled filter graph IR: `FilterInput`, `ColorInterp`, `FilterPrimKind`, `FilterPrim` and
`FilterPlan` (Rust `compile/mod.rs`, step 69.4).

Deviations:
- Rust enums with payloads become structs with a `kind` id (`FI_*`, `CI_*`, `FPK_*`). A
  `FilterPrimKind` carries every payload field; fields a kind does not use keep their defaults.
- `ColorMatrixOp` and `CompositeOp` are the structs from `filter/ops.mojo`; `BlendMode` is a
  `BM_*` id from `blit_stub`; `Units` is a `UNITS_*` id from `compile_defs`.
- `Option<[f32; 4]>` fields are `Optional[SIMD[DType.float32, 4]]`.
- The module sits under `filter/` (not `compile_ir.mojo`) so that the filter modules can import it
  without an import cycle; `compile_ir.mojo` is expected to import it when filters are compiled.
"""

from rune_svg.blit.pixmap import Pixmap
from rune_svg.blit_stub import BM_NORMAL
from rune_svg.compile_defs import UNITS_OBJECT_BBOX, UNITS_USER_SPACE
from rune_svg.compile_ir import DrawCmd
from rune_svg.filter.ops import CM_MATRIX, CO_OVER, ColorMatrixOp, CompositeOp, identity_color_matrix
from rune_svg.geom import Transform

comptime FI_SOURCE_GRAPHIC: Int = 0
comptime FI_SOURCE_ALPHA: Int = 1
comptime FI_NAMED: Int = 2
comptime FI_PREVIOUS: Int = 3

comptime CI_LINEAR_RGB: Int = 0
comptime CI_SRGB: Int = 1

comptime FPK_GAUSSIAN_BLUR: Int = 0
comptime FPK_DROP_SHADOW: Int = 1
comptime FPK_OFFSET: Int = 2
comptime FPK_FLOOD: Int = 3
comptime FPK_COLOR_MATRIX: Int = 4
comptime FPK_BLEND: Int = 5
comptime FPK_COMPOSITE: Int = 6
comptime FPK_MERGE: Int = 7
comptime FPK_IMAGE: Int = 8

comptime Rgba8 = SIMD[DType.uint8, 4]
comptime Rect4 = SIMD[DType.float32, 4]


struct FilterInput(Copyable, ImplicitlyCopyable, Movable, Equatable):
    """Input buffer selector: `kind` is one of the `FI_*` ids; `name` is set only for `FI_NAMED`."""

    var kind: Int
    var name: String

    def __init__(out self, kind: Int, name: String = ""):
        self.kind = kind
        self.name = name

    def __eq__(self, other: Self) -> Bool:
        return self.kind == other.kind and self.name == other.name

    def __ne__(self, other: Self) -> Bool:
        return not self == other


struct ColorInterp(Copyable, ImplicitlyCopyable, Movable, Equatable):
    """Filter color interpolation space: one of the `CI_*` ids (Rust default: linearRGB)."""

    var kind: Int

    def __init__(out self, kind: Int):
        self.kind = kind

    def __eq__(self, other: Self) -> Bool:
        return self.kind == other.kind

    def __ne__(self, other: Self) -> Bool:
        return self.kind != other.kind


struct FilterPrimKind(Copyable, Movable):
    """One primitive's operation. `kind` is an `FPK_*` id; see the constructors for the fields each
    kind reads."""

    var kind: Int
    var input: FilterInput
    var in2: FilterInput
    var std_x: Float32
    var std_y: Float32
    var dx: Float32
    var dy: Float32
    var color: Rgba8
    var cm: ColorMatrixOp
    var mode: Int
    var op: CompositeOp
    var inputs: List[FilterInput]
    var pixmap: Optional[Pixmap]
    var cmds: List[DrawCmd]

    def __init__(out self, kind: Int):
        self.kind = kind
        self.input = FilterInput(FI_SOURCE_GRAPHIC)
        self.in2 = FilterInput(FI_SOURCE_GRAPHIC)
        self.std_x = 0.0
        self.std_y = 0.0
        self.dx = 0.0
        self.dy = 0.0
        self.color = Rgba8(0, 0, 0, 255)
        self.cm = ColorMatrixOp(CM_MATRIX, identity_color_matrix(), 0.0)
        self.mode = BM_NORMAL
        self.op = CompositeOp(CO_OVER, 0.0, 0.0, 0.0, 0.0)
        self.inputs = List[FilterInput]()
        self.pixmap = None
        self.cmds = List[DrawCmd]()

    @staticmethod
    def gaussian_blur(input: FilterInput, std_x: Float32, std_y: Float32) -> FilterPrimKind:
        var k = FilterPrimKind(FPK_GAUSSIAN_BLUR)
        k.input = input
        k.std_x = std_x
        k.std_y = std_y
        return k^

    @staticmethod
    def drop_shadow(
        input: FilterInput, dx: Float32, dy: Float32, std_x: Float32, std_y: Float32, color: Rgba8
    ) -> FilterPrimKind:
        var k = FilterPrimKind(FPK_DROP_SHADOW)
        k.input = input
        k.dx = dx
        k.dy = dy
        k.std_x = std_x
        k.std_y = std_y
        k.color = color
        return k^

    @staticmethod
    def offset(input: FilterInput, dx: Float32, dy: Float32) -> FilterPrimKind:
        var k = FilterPrimKind(FPK_OFFSET)
        k.input = input
        k.dx = dx
        k.dy = dy
        return k^

    @staticmethod
    def flood(color: Rgba8) -> FilterPrimKind:
        var k = FilterPrimKind(FPK_FLOOD)
        k.color = color
        return k^

    @staticmethod
    def color_matrix(input: FilterInput, var op: ColorMatrixOp) -> FilterPrimKind:
        var k = FilterPrimKind(FPK_COLOR_MATRIX)
        k.input = input
        k.cm = op^
        return k^

    @staticmethod
    def blend(in1: FilterInput, in2: FilterInput, mode: Int) -> FilterPrimKind:
        var k = FilterPrimKind(FPK_BLEND)
        k.input = in1
        k.in2 = in2
        k.mode = mode
        return k^

    @staticmethod
    def composite(in1: FilterInput, in2: FilterInput, op: CompositeOp) -> FilterPrimKind:
        var k = FilterPrimKind(FPK_COMPOSITE)
        k.input = in1
        k.in2 = in2
        k.op = op
        return k^

    @staticmethod
    def merge(var inputs: List[FilterInput]) -> FilterPrimKind:
        var k = FilterPrimKind(FPK_MERGE)
        k.inputs = inputs^
        return k^

    @staticmethod
    def image(var pixmap: Optional[Pixmap], var cmds: List[DrawCmd]) -> FilterPrimKind:
        var k = FilterPrimKind(FPK_IMAGE)
        k.pixmap = pixmap^
        k.cmds = cmds^
        return k^

    def prim_inputs(self) -> List[FilterInput]:
        """Rust `for_each_prim_input`: the inputs this primitive reads, in visit order."""
        var out = List[FilterInput]()
        if (
            self.kind == FPK_GAUSSIAN_BLUR
            or self.kind == FPK_DROP_SHADOW
            or self.kind == FPK_OFFSET
            or self.kind == FPK_COLOR_MATRIX
        ):
            out.append(self.input)
        elif self.kind == FPK_BLEND or self.kind == FPK_COMPOSITE:
            out.append(self.input)
            out.append(self.in2)
        elif self.kind == FPK_MERGE:
            for i in range(len(self.inputs)):
                out.append(self.inputs[i])
        return out^


@fieldwise_init
struct FilterPrim(Copyable, Movable):
    """One primitive inside a `FilterPlan`."""

    var kind: FilterPrimKind
    var result: Optional[String]
    var interp: ColorInterp


@fieldwise_init
struct FilterPlan(Copyable, Movable):
    """Compiled `<filter>` graph. `region_user` is `[x0, y0, x1, y1]` in user space;
    `primitive_units` is a `UNITS_*` id."""

    var region_user: Optional[Rect4]
    var owner_ctm: Transform
    var primitive_units: Int
    var owner_bbox: Optional[Rect4]
    var prims: List[FilterPrim]
