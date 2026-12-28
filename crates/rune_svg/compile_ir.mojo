# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/mod.rs (IR types).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compilation IR: paints, fill and stroke styles, clip and mask plans, flat draw commands, and the
compiled document and icon plan.

Rust Box/Vec trees become arenas: ClipPlan, MaskPlan, PatternPlan and GradientDef values live in
`Arena` lists and refer to each other by index (-1 for None). DrawCmd::DrawImage is produced only
when SvgOptions.decode_rasters is set (Rust raster_decode callback); filters are refused at compile
time (step 69).
"""

from rune_svg.aaa_stub import RULE_NONZERO
from rune_svg.blit.pixmap import Pixmap
from rune_svg.blit_stub import BM_NORMAL
from rune_svg.compile_defs import GradientDef
from rune_svg.geom import CAP_BUTT, JOIN_MITER, Transform
from rune_svg.limits import CompileBudget
from rune_svg.path_data import PathBuf
from rune_svg.xml_mod import PreserveAspectRatio, ViewBox

comptime NONE_IDX: Int = -1

# Paint kinds (Rust Paint).
comptime PK_CURRENT: Int = 0
comptime PK_SOLID: Int = 1
comptime PK_GRADIENT: Int = 2
comptime PK_PATTERN: Int = 3

# Draw command kinds (Rust DrawCmd without DrawImage).
comptime CMD_PUSH_LAYER: Int = 0
comptime CMD_POP_LAYER: Int = 1
comptime CMD_DRAW_PATH: Int = 2
comptime CMD_DRAW_IMAGE: Int = 3


@fieldwise_init
struct Paint(Copyable, ImplicitlyCopyable, Movable):
    var kind: Int
    var color: SIMD[DType.uint8, 4]
    var idx: Int


@fieldwise_init
struct FillStyle(Copyable, ImplicitlyCopyable, Movable):
    var paint: Paint
    var opacity: Float32
    var rule: Int


@fieldwise_init
struct StrokeStyle(Copyable, Movable):
    var paint: Paint
    var opacity: Float32
    var width: Float32
    var cap: Int
    var join: Int
    var miter_limit: Float32
    var dasharray: List[Float32]
    var dashoffset: Float32
    var non_scaling: Bool


@fieldwise_init
struct ClipShape(Copyable, Movable):
    var path: PathBuf
    var ctm: Transform
    var rule: Int
    var child_clip: Int


@fieldwise_init
struct ClipPlan(Copyable, Movable):
    var shapes: List[ClipShape]
    var units: Int
    var clip_tf: Transform
    var owner_ctm: Transform
    var has_owner_bbox: Bool
    var owner_bbox: SIMD[DType.float32, 4]
    var parent_clip: Int


@fieldwise_init
struct MaskPlan(Copyable, Movable):
    var mask_type: Int
    var has_rect_user: Bool
    var rect_user: SIMD[DType.float32, 4]
    var owner_ctm: Transform
    var cmds: List[DrawCmd]
    var parent_mask: Int


@fieldwise_init
struct PatternPlan(Copyable, Movable):
    var tile_rect: SIMD[DType.float32, 4]
    var pattern_tf: Transform
    var cmds: List[DrawCmd]


struct Arena(Copyable, Movable):
    """Owns every gradient, pattern, clip and mask plan; DrawCmd and plans refer to them by index."""

    var gradients: List[GradientDef]
    var patterns: List[PatternPlan]
    var clips: List[ClipPlan]
    var masks: List[MaskPlan]

    def __init__(out self):
        self.gradients = List[GradientDef]()
        self.patterns = List[PatternPlan]()
        self.clips = List[ClipPlan]()
        self.masks = List[MaskPlan]()


@fieldwise_init
struct DrawCmd(Copyable, Movable):
    """One flat command. Fields not used by a kind keep their defaults (see empty_cmd)."""

    var kind: Int
    # CMD_PUSH_LAYER
    var opacity: Float32
    var blend_mode: Int
    var has_rect_clip: Bool
    var rect_clip: SIMD[DType.float32, 4]
    var rect_clip_tf: Transform
    var clip: Int
    var mask: Int
    var has_layer_bbox_root: Bool
    var layer_bbox_root: SIMD[DType.float32, 4]
    # CMD_DRAW_PATH
    var path: PathBuf
    var ctm: Transform
    var has_fill: Bool
    var fill: FillStyle
    var has_stroke: Bool
    var stroke: StrokeStyle
    var stroke_first: Bool
    var crisp_edges: Bool
    var object_bbox: SIMD[DType.float32, 4]
    # CMD_DRAW_IMAGE (uses ctm and opacity above)
    var image: Optional[Pixmap]
    var image_dst: SIMD[DType.float32, 4]
    var image_par: PreserveAspectRatio


def empty_cmd(kind: Int) -> DrawCmd:
    var fill = FillStyle(Paint(PK_SOLID, SIMD[DType.uint8, 4](0), NONE_IDX), 1.0, RULE_NONZERO)
    var stroke = StrokeStyle(
        Paint(PK_SOLID, SIMD[DType.uint8, 4](0), NONE_IDX),
        1.0,
        1.0,
        CAP_BUTT,
        JOIN_MITER,
        4.0,
        List[Float32](),
        0.0,
        False,
    )
    return DrawCmd(
        kind,
        1.0,
        BM_NORMAL,
        False,
        SIMD[DType.float32, 4](0.0),
        Transform.identity(),
        NONE_IDX,
        NONE_IDX,
        False,
        SIMD[DType.float32, 4](0.0),
        PathBuf(),
        Transform.identity(),
        False,
        fill,
        False,
        stroke^,
        False,
        False,
        SIMD[DType.float32, 4](0.0),
        Optional[Pixmap](),
        SIMD[DType.float32, 4](0.0),
        PreserveAspectRatio.default(),
    )


struct CompiledSvg(Copyable, Movable):
    """A compiled SVG document (Rust CompiledSvg)."""

    var intrinsic: SIMD[DType.float32, 2]
    var viewport_size: SIMD[DType.float32, 2]
    var root_vb_tf: Transform
    var has_root_view_box: Bool
    var root_view_box: ViewBox
    var root_par: PreserveAspectRatio
    var default_current_color: SIMD[DType.uint8, 4]
    var default_stroke_scale: Float32
    var cmds: List[DrawCmd]
    var arena: Arena
    var budget_snapshot: CompileBudget

    def __init__(
        out self,
        intrinsic: SIMD[DType.float32, 2],
        viewport_size: SIMD[DType.float32, 2],
        root_vb_tf: Transform,
        has_root_view_box: Bool,
        root_view_box: ViewBox,
        root_par: PreserveAspectRatio,
        default_current_color: SIMD[DType.uint8, 4],
        default_stroke_scale: Float32,
        var cmds: List[DrawCmd],
        var arena: Arena,
        budget_snapshot: CompileBudget,
    ):
        self.intrinsic = intrinsic
        self.viewport_size = viewport_size
        self.root_vb_tf = root_vb_tf
        self.has_root_view_box = has_root_view_box
        self.root_view_box = root_view_box
        self.root_par = root_par
        self.default_current_color = default_current_color
        self.default_stroke_scale = default_stroke_scale
        self.cmds = cmds^
        self.arena = arena^
        self.budget_snapshot = budget_snapshot


struct IconPlan(Copyable, Movable):
    """Compiled icon plan (Rust IconPlan)."""

    var compiled: CompiledSvg
    var px: UInt32
    var current_color: SIMD[DType.uint8, 4]
    var stroke_scale: Float32

    def __init__(
        out self,
        var compiled: CompiledSvg,
        px: UInt32,
        current_color: SIMD[DType.uint8, 4],
        stroke_scale: Float32,
    ):
        self.compiled = compiled^
        self.px = px
        self.current_color = current_color
        self.stroke_scale = stroke_scale
