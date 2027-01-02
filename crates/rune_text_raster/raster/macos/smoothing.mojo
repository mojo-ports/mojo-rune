# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/macos/smoothing.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CoreGraphics-style outline smoothing, dilation, hinting and alpha-mask rendering."""

from std.collections import Dict, Optional
from std.math import floor, fma, inf, isfinite, pi, round, sqrt, tan
from rune_core.color import Color
from rune_font.cff import CffScratch
from rune_font.glyf import GlyphScratch
from rune_font.outline import OutlineSink
from rune_font.outline_glyph import outline_glyph
from rune_font.sfnt import FontRef
from rune_svg.aaa.raster import (
    Scratch as MaskScratch,
    fill_style,
    mask_opts,
    render_vec,
    source_commands,
)
from rune_svg.geom import (
    CMD_CLOSE,
    CMD_CURVE_TO,
    CMD_LINE_TO,
    CMD_MOVE_TO,
    CMD_QUAD_TO,
    FILL_NON_ZERO,
    FORMAT_ALPHA,
    ORIGIN_BOTTOM_LEFT,
    Command,
    Placement,
    Point as SvgPoint,
)
from rune_text_raster.atlas.mod import Atlas, Rasterized
from rune_text_raster.raster.macos.flatten import flatten_into
from rune_text_raster.raster.macos.hint import (
    HintMetrics,
    HintTransform,
    autohint,
    eligible,
    truetype_metrics,
)
from rune_text_raster.raster.macos.mod import Cmd, f32p, lerp, split
from rune_text_raster.raster.macos.overlap import (
    normalize_path,
    resolve_path,
)
from rune_text_types.tt_raster import ApplePipeline, FontSmoothing
from rune_text_types.tt_span import ColorSpan, Span

comptime MAX_FACES: Int = 256
comptime MAX_SCRATCH_BYTES: Int = 512 << 10


union PipelineState(Copyable, ImplicitlyCopyable):
    case Deferred()
    case Resolved(ApplePipeline)

    @staticmethod
    def from_mode(
        mode: FontSmoothing, respect_user_smoothing: Bool
    ) -> PipelineState:
        if respect_user_smoothing and mode == FontSmoothing.On:
            return PipelineState.Deferred()
        return PipelineState.Resolved(mode.pipeline_with_user_smoothing(True))


struct SmoothingScratch(Movable):
    var glyph: GlyphScratch
    var path_a: List[Cmd]
    var path_b: List[Cmd]
    var segs: List[Tuple[Tuple[Float64, Float64], Cmd]]
    var cmds: List[Command]
    var raster: MaskScratch
    var mask_buf: List[UInt8]

    def __init__(out self):
        self.glyph = GlyphScratch()
        self.path_a = List[Cmd]()
        self.path_b = List[Cmd]()
        self.segs = List[Tuple[Tuple[Float64, Float64], Cmd]]()
        self.cmds = List[Command]()
        self.raster = MaskScratch()
        self.mask_buf = List[UInt8]()

    def heap_bytes(self) -> Int:
        return (
            len(self.path_a) * 56
            + len(self.path_b) * 56
            + len(self.segs) * 64
            + len(self.cmds) * 40
            + len(self.mask_buf)
            + len(self.glyph.points) * 12
        )

    def release(mut self):
        self.glyph = GlyphScratch()
        self.path_a = List[Cmd]()
        self.path_b = List[Cmd]()
        self.segs = List[Tuple[Tuple[Float64, Float64], Cmd]]()
        self.cmds = List[Command]()
        self.raster = MaskScratch()
        self.mask_buf = List[UInt8]()

    def finish_call(mut self):
        var used_bytes = self.heap_bytes()
        self.path_a.clear()
        self.path_b.clear()
        self.segs.clear()
        self.cmds.clear()
        self.raster.clear()
        self.mask_buf.clear()
        if used_bytes > MAX_SCRATCH_BYTES:
            self.release()


struct Job(Movable):
    var font: FontRef
    var key: Tuple[UInt64, UInt32, UInt64]
    var coords: List[Int16]
    var glyph: UInt16
    var ppem: Float32
    var phase_x: Float32
    var shift_y: Float32
    var radius: Float64
    var skew: UInt8

    def __init__(
        out self,
        var font: FontRef,
        key: Tuple[UInt64, UInt32, UInt64],
        var coords: List[Int16],
        glyph: UInt16,
        ppem: Float32,
        phase_x: Float32,
        shift_y: Float32,
        radius: Float64,
        skew: UInt8,
    ):
        self.font = font^
        self.key = key
        self.coords = coords^
        self.glyph = glyph
        self.ppem = ppem
        self.phase_x = phase_x
        self.shift_y = shift_y
        self.radius = radius
        self.skew = skew


def _luminance_bucket(r: Float32, g: Float32, b: Float32) -> UInt8:
    var y = fma(
        Float64(b), 0.0722, fma(Float64(r), 0.2126, Float64(g) * 0.7152)
    )
    return UInt8(Int(floor(y * 4.0 + 0.5)).clamp(0, 4))


def color_bucket(color: Color) -> UInt8:
    return _luminance_bucket(color.r, color.g, color.b)


def radius_for_bucket(ppem: Float64, bucket: UInt8) -> Float64:
    var q = Float64(min(bucket, UInt8(4))) * 0.25
    return min(
        ppem * fma(q, 0.010000000000000002, 0.0058),
        Float64(Float32(0.3)),
    )


struct Smoothing(Movable):
    var pipeline_state: PipelineState
    var inks: List[UInt8]
    var metrics: Dict[Tuple[UInt64, UInt32, UInt64], Optional[HintMetrics]]
    var scratch: SmoothingScratch

    def __init__(out self):
        self.pipeline_state = PipelineState.from_mode(
            FontSmoothing.default(), True
        )
        self.inks = List[UInt8]()
        self.metrics = Dict[
            Tuple[UInt64, UInt32, UInt64], Optional[HintMetrics]
        ]()
        self.scratch = SmoothingScratch()

    def pipeline(self) -> ApplePipeline:
        match self.pipeline_state:
            case PipelineState.Resolved(pipeline):
                return pipeline
            case PipelineState.Deferred():
                return FontSmoothing.On.pipeline()

    def resolve(mut self) -> ApplePipeline:
        match self.pipeline_state:
            case PipelineState.Resolved(pipeline):
                return pipeline
            case PipelineState.Deferred():
                var pipeline = FontSmoothing.On.pipeline()
                self.pipeline_state = PipelineState.Resolved(pipeline)
                return pipeline

    def state(self) -> PipelineState:
        return self.pipeline_state

    def set_state(mut self, state: PipelineState):
        self.pipeline_state = state

    def set_pipeline(mut self, pipeline: ApplePipeline):
        self.pipeline_state = PipelineState.Resolved(pipeline)

    def key(mut self) -> UInt8:
        return self.resolve().bits()

    def set_inks(mut self, element: Color, spans: List[Span]):
        var base = color_bucket(element)
        self.inks.clear()
        self.inks.append(base)
        for span in spans:
            if span.color:
                self.inks.append(color_bucket(span.color.value()))
            else:
                self.inks.append(base)

    def set_color_inks(mut self, element: Color, spans: List[ColorSpan]):
        var base = color_bucket(element)
        self.inks.clear()
        self.inks.append(base)
        for span in spans:
            self.inks.append(color_bucket(span.color))

    def bucket(self, ink: UInt32) -> UInt8:
        if ink < UInt32(len(self.inks)):
            return self.inks[Int(ink)]
        if len(self.inks) > 0:
            return self.inks[0]
        return 0

    def radius(mut self, ink: UInt32, ppem: Float32) -> Float64:
        if not self.resolve().dilate:
            return 0.0
        return radius_for_bucket(Float64(ppem), self.bucket(ink))

    def trim(mut self):
        self.scratch.release()

    def release(mut self):
        self.inks = List[UInt8]()
        self.metrics = Dict[
            Tuple[UInt64, UInt32, UInt64], Optional[HintMetrics]
        ]()
        self.scratch.release()

    def face_metrics(
        mut self,
        font: FontRef,
        key: Tuple[UInt64, UInt32, UInt64],
        coords: List[Int16],
    ) -> Optional[HintMetrics]:
        if key in self.metrics:
            try:
                return self.metrics[key]
            except:
                return None
        var value = truetype_metrics(font, coords.copy())
        if len(self.metrics) >= MAX_FACES:
            self.metrics = Dict[
                Tuple[UInt64, UInt32, UInt64], Optional[HintMetrics]
            ]()
        self.metrics[key] = value
        return value

    def hint(
        mut self,
        font: FontRef,
        key: Tuple[UInt64, UInt32, UInt64],
        coords: List[Int16],
        ppem: Float64,
        radius: Float64,
    ) -> Optional[HintTransform]:
        var pipeline = self.resolve()
        if not pipeline.hint or not eligible(ppem):
            return None
        var metrics = self.face_metrics(font, key, coords)
        if not metrics:
            return None
        return autohint(
            metrics.value(), ppem, radius if pipeline.dilate else 0.0
        )

    def hint_readonly(
        self,
        pipeline: ApplePipeline,
        font: FontRef,
        key: Tuple[UInt64, UInt32, UInt64],
        coords: List[Int16],
        ppem: Float64,
        radius: Float64,
    ) -> Optional[HintTransform]:
        if not pipeline.hint or not eligible(ppem):
            return None
        var metrics: Optional[HintMetrics]
        if key in self.metrics:
            try:
                metrics = self.metrics[key]
            except:
                return None
        else:
            metrics = truetype_metrics(font, coords.copy())
        if not metrics:
            return None
        return autohint(
            metrics.value(), ppem, radius if pipeline.dilate else 0.0
        )

    def mask(mut self, job: Job) -> Optional[Tuple[List[UInt8], Placement]]:
        var placement = self.rasterize_into_scratch(job)
        if not placement:
            self.scratch.finish_call()
            return None
        var bytes = self.scratch.mask_buf.copy()
        var out = Optional[Tuple[List[UInt8], Placement]](
            (bytes^, placement.value())
        )
        self.scratch.finish_call()
        return out^

    def rasterize(mut self, mut atlas: Atlas, job: Job) -> Rasterized:
        var placement = self.rasterize_into_scratch(job)
        if (
            not placement
            or placement.value().width == 0
            or placement.value().height == 0
        ):
            self.scratch.finish_call()
            return Rasterized.Empty()
        var has_ink = False
        for byte in self.scratch.mask_buf:
            if byte != 0:
                has_ink = True
                break
        if not has_ink:
            self.scratch.finish_call()
            return Rasterized.Empty()
        var at = placement.value()
        var bytes = self.scratch.mask_buf.copy()
        var glyph = atlas.put(
            at.width, at.height, bytes, Int(at.left), Int(at.top)
        )
        self.scratch.finish_call()
        if not glyph:
            return Rasterized.Unplaced()
        return Rasterized.Placed(glyph.take())

    def rasterize_into_scratch(mut self, job: Job) -> Optional[Placement]:
        var pipeline = self.resolve()
        if (
            not isfinite(Float64(job.phase_x))
            or not isfinite(Float64(job.shift_y))
            or not isfinite(job.radius)
        ):
            return None
        if not design_outline_into(
            job.font.copy(),
            job.coords.copy(),
            job.glyph,
            Float64(job.ppem),
            self.scratch.glyph,
            self.scratch.path_a,
        ):
            return None
        if job.skew != 0:
            var t = tan(Float64(job.skew) * (pi / 180.0))
            _map_path(self.scratch.path_a, t, False, 0.0)
        var metrics: Optional[HintMetrics] = None
        if pipeline.hint and job.skew == 0 and eligible(Float64(job.ppem)):
            metrics = self.face_metrics(
                job.font.copy(), job.key, job.coords.copy()
            )
        var cell_acc = prepare_outline_inner(
            self.scratch,
            pipeline,
            Float64(job.ppem),
            job.radius,
            (Float64(job.phase_x), 0.0),
            metrics,
        )
        if job.shift_y != 0.0:
            _map_path(self.scratch.path_a, 0.0, True, -Float64(job.shift_y))
        if len(self.scratch.path_a) == 0:
            return None
        var placement = mask_with_cmds_into(
            self.scratch.path_a,
            self.scratch.cmds,
            self.scratch.raster,
            self.scratch.mask_buf,
            cell_acc,
        )
        return Optional[Placement](placement)


struct _DesignPen(Movable, OutlineSink):
    var scale: Float64
    var path: List[Cmd]

    def __init__(out self, scale: Float64, var path: List[Cmd]):
        self.scale = scale
        self.path = path^

    def _point(self, x: Float32, y: Float32) -> Tuple[Float64, Float64]:
        return (Float64(x) * self.scale, Float64(y) * self.scale)

    def move_to(mut self, x: Float32, y: Float32):
        self.path.append(Cmd.Move(self._point(x, y)))

    def line_to(mut self, x: Float32, y: Float32):
        self.path.append(Cmd.Line(self._point(x, y)))

    def quad_to(mut self, cx: Float32, cy: Float32, x: Float32, y: Float32):
        self.path.append(Cmd.Quad(self._point(cx, cy), self._point(x, y)))

    def curve_to(
        mut self,
        c1x: Float32,
        c1y: Float32,
        c2x: Float32,
        c2y: Float32,
        x: Float32,
        y: Float32,
    ):
        self.path.append(
            Cmd.Cubic(
                self._point(c1x, c1y), self._point(c2x, c2y), self._point(x, y)
            )
        )

    def close(mut self):
        self.path.append(Cmd.Close())


def design_outline_into(
    font: FontRef,
    coords: List[Int16],
    glyph: UInt16,
    ppem: Float64,
    mut glyph_scratch: GlyphScratch,
    mut out: List[Cmd],
) -> Bool:
    out.clear()
    if not isfinite(ppem) or ppem <= 0.0:
        return False
    var upem: UInt16
    try:
        upem = font.head().units_per_em
    except:
        return False
    if upem == 0:
        return False
    var pen = _DesignPen(ppem / Float64(upem), out.copy())
    var cff = CffScratch()
    try:
        _ = outline_glyph(font, glyph, coords, glyph_scratch, cff, pen)
        out.clear()
        for cmd in pen.path:
            out.append(cmd)
        return True
    except:
        out.clear()
        return False


def mask_with_cmds_into(
    path: List[Cmd],
    mut cmds: List[Command],
    mut raster: MaskScratch,
    mut out: List[UInt8],
    cell_acc: Bool,
) -> Placement:
    cmds.clear()
    for cmd in path:
        match cmd:
            case Cmd.Move(point):
                cmds.append(
                    Command(
                        CMD_MOVE_TO,
                        SvgPoint(Float32(point[0]), Float32(point[1])),
                        SvgPoint.zero(),
                        SvgPoint.zero(),
                    )
                )
            case Cmd.Line(point):
                cmds.append(
                    Command(
                        CMD_LINE_TO,
                        SvgPoint(Float32(point[0]), Float32(point[1])),
                        SvgPoint.zero(),
                        SvgPoint.zero(),
                    )
                )
            case Cmd.Quad(a, b):
                cmds.append(
                    Command(
                        CMD_QUAD_TO,
                        SvgPoint(Float32(a[0]), Float32(a[1])),
                        SvgPoint(Float32(b[0]), Float32(b[1])),
                        SvgPoint.zero(),
                    )
                )
            case Cmd.Cubic(a, b, c):
                cmds.append(
                    Command(
                        CMD_CURVE_TO,
                        SvgPoint(Float32(a[0]), Float32(a[1])),
                        SvgPoint(Float32(b[0]), Float32(b[1])),
                        SvgPoint(Float32(c[0]), Float32(c[1])),
                    )
                )
            case Cmd.Close():
                cmds.append(
                    Command(
                        CMD_CLOSE,
                        SvgPoint.zero(),
                        SvgPoint.zero(),
                        SvgPoint.zero(),
                    )
                )
    var opts = mask_opts(fill_style(FILL_NON_ZERO))
    opts.format = FORMAT_ALPHA
    opts.origin = ORIGIN_BOTTOM_LEFT
    opts.cell_accumulation = cell_acc
    var source = source_commands(cmds.copy())
    return render_vec(source, opts, raster, out)


def _map_path(mut path: List[Cmd], x_skew: Float64, shift_y: Bool, dy: Float64):
    for i in range(len(path)):
        match path[i]:
            case Cmd.Move(point):
                path[i] = Cmd.Move(
                    (
                        point[0] + point[1] * x_skew,
                        point[1] + (dy if shift_y else 0.0),
                    )
                )
            case Cmd.Line(point):
                path[i] = Cmd.Line(
                    (
                        point[0] + point[1] * x_skew,
                        point[1] + (dy if shift_y else 0.0),
                    )
                )
            case Cmd.Quad(a, b):
                path[i] = Cmd.Quad(
                    (a[0] + a[1] * x_skew, a[1] + (dy if shift_y else 0.0)),
                    (b[0] + b[1] * x_skew, b[1] + (dy if shift_y else 0.0)),
                )
            case Cmd.Cubic(a, b, c):
                path[i] = Cmd.Cubic(
                    (a[0] + a[1] * x_skew, a[1] + (dy if shift_y else 0.0)),
                    (b[0] + b[1] * x_skew, b[1] + (dy if shift_y else 0.0)),
                    (c[0] + c[1] * x_skew, c[1] + (dy if shift_y else 0.0)),
                )
            case Cmd.Close():
                pass


def prepare_outline_inner(
    mut scratch: SmoothingScratch,
    pipeline: ApplePipeline,
    ppem: Float64,
    radius: Float64,
    phase: Tuple[Float64, Float64],
    metrics: Optional[HintMetrics],
) -> Bool:
    for i in range(len(scratch.path_a)):
        match scratch.path_a[i]:
            case Cmd.Move(p):
                scratch.path_a[i] = Cmd.Move((p[0] + phase[0], p[1] + phase[1]))
            case Cmd.Line(p):
                scratch.path_a[i] = Cmd.Line((p[0] + phase[0], p[1] + phase[1]))
            case Cmd.Quad(a, b):
                scratch.path_a[i] = Cmd.Quad(
                    (a[0] + phase[0], a[1] + phase[1]),
                    (b[0] + phase[0], b[1] + phase[1]),
                )
            case Cmd.Cubic(a, b, c):
                scratch.path_a[i] = Cmd.Cubic(
                    (a[0] + phase[0], a[1] + phase[1]),
                    (b[0] + phase[0], b[1] + phase[1]),
                    (c[0] + phase[0], c[1] + phase[1]),
                )
            case Cmd.Close():
                pass
    var plain = False
    if pipeline.dilate:
        var cleaned = List[Cmd]()
        plain = resolve_path(scratch.path_a, False, cleaned)
        scratch.path_a = cleaned^
    if pipeline.dilate:
        dilate_into(scratch, radius, radius)
    if pipeline.hint and phase[1] == 0.0 and metrics:
        var transform = autohint(
            metrics.value(), ppem, radius if pipeline.dilate else 0.0
        )
        if transform:
            _apply_hint(scratch.path_a, transform.value())
    if pipeline.flatten:
        flatten_into(scratch.path_a, scratch.path_b)
        scratch.path_a.clear()
        for cmd in scratch.path_b:
            scratch.path_a.append(cmd)
        scratch.path_b.clear()
    if plain:
        return True
    var resolved = List[Cmd]()
    var safe = resolve_path(scratch.path_a, True, resolved)
    scratch.path_a = resolved^
    return plain or safe


def _apply_hint(mut path: List[Cmd], transform: HintTransform):
    for i in range(len(path)):
        match path[i]:
            case Cmd.Move(p):
                path[i] = Cmd.Move((p[0], transform.apply(p[1])))
            case Cmd.Line(p):
                path[i] = Cmd.Line((p[0], transform.apply(p[1])))
            case Cmd.Quad(a, b):
                path[i] = Cmd.Quad(
                    (a[0], transform.apply(a[1])), (b[0], transform.apply(b[1]))
                )
            case Cmd.Cubic(a, b, c):
                path[i] = Cmd.Cubic(
                    (a[0], transform.apply(a[1])),
                    (b[0], transform.apply(b[1])),
                    (c[0], transform.apply(c[1])),
                )
            case Cmd.Close():
                pass


def prepare_outline(
    path: List[Cmd],
    pipeline: ApplePipeline,
    ppem: Float64,
    radius: Float64,
    phase: Tuple[Float64, Float64],
    metrics: Optional[HintMetrics],
) -> List[Cmd]:
    var scratch = SmoothingScratch()
    scratch.path_a = path.copy()
    _ = prepare_outline_inner(scratch, pipeline, ppem, radius, phase, metrics)
    return scratch.path_a.copy()


def mask(path: List[Cmd]) -> Tuple[List[UInt8], Placement]:
    var scratch = SmoothingScratch()
    var placement = mask_with_cmds_into(
        path, scratch.cmds, scratch.raster, scratch.mask_buf, True
    )
    var bytes = scratch.mask_buf.copy()
    return (bytes^, placement)


def prepare_mask(
    path: List[Cmd],
    pipeline: ApplePipeline,
    ppem: Float64,
    radius: Float64,
    phase: Tuple[Float64, Float64],
    metrics: Optional[HintMetrics],
) -> Tuple[List[UInt8], Placement]:
    var scratch = SmoothingScratch()
    scratch.path_a = path.copy()
    var cell_acc = prepare_outline_inner(
        scratch, pipeline, ppem, radius, phase, metrics
    )
    var placement = mask_with_cmds_into(
        scratch.path_a, scratch.cmds, scratch.raster, scratch.mask_buf, cell_acc
    )
    var bytes = scratch.mask_buf.copy()
    return (bytes^, placement)


def _roots(
    p: Tuple[
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
    ],
    axis: Int,
) -> Tuple[Optional[Float64], Optional[Float64]]:
    var p0 = p[0][0] if axis == 0 else p[0][1]
    var p1 = p[1][0] if axis == 0 else p[1][1]
    var p2 = p[2][0] if axis == 0 else p[2][1]
    var p3 = p[3][0] if axis == 0 else p[3][1]
    var a = fma(p1 - p2, 3.0, p3 - p0)
    var b = fma(p1, -2.0, p0 + p2)
    var disc = fma(p0 - p1, p3, fma(p2, p2 - p0, (p1 - p2) * p1))
    if disc < 0.0:
        return (None, None)
    if a == 0.0:
        if b == 0.0:
            return (None, None)
        var t = (p0 - p1) * 0.5 / b
        return (
            Optional[Float64](t) if t >= 1e-10 and t <= 0.9999999999 else None,
            None,
        )
    if b == 0.0 and disc == 0.0:
        return (None, None)
    var sign: Float64 = -1.0 if b < 0.0 else 1.0
    var q = -fma(sign, sqrt(disc), b)
    if q == 0.0:
        return (None, None)
    var t0 = q / a
    var t1 = (p[1][1] - p[0][1]) / q
    var ok0 = t0 >= 1e-10 and t0 <= 0.9999999999
    var ok1 = t1 >= 1e-10 and t1 <= 0.9999999999
    if not ok0 and not ok1:
        return (None, None)
    if not ok0:
        return (Optional[Float64](t1), None)
    if not ok1:
        return (Optional[Float64](t0), None)
    if t0 > t1:
        var swap = t0
        t0 = t1
        t1 = swap
    if abs(t1 - t0) < 1e-12:
        return (Optional[Float64](t0), None)
    return (Optional[Float64](t0), Optional[Float64](t1))


def _monotonic_parts(
    p: Tuple[
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
    ],
    axis: Int,
) -> List[
    Tuple[
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
    ]
]:
    var roots = _roots(p, axis)
    var out = List[
        Tuple[
            Tuple[Float64, Float64],
            Tuple[Float64, Float64],
            Tuple[Float64, Float64],
            Tuple[Float64, Float64],
        ]
    ]()
    var prev = 0.0
    var rem = p
    if roots[0]:
        var t = roots[0].value()
        var halves = split(rem, (t - prev) / (1.0 - prev))
        out.append(halves[0])
        rem = halves[1]
        prev = t
    if roots[1]:
        var t = roots[1].value()
        var halves = split(rem, (t - prev) / (1.0 - prev))
        out.append(halves[0])
        rem = halves[1]
    out.append(rem)
    return out^


def _emit(
    mut out: List[Cmd],
    cur: Tuple[Float64, Float64],
    first: Tuple[Float64, Float64],
    started: Bool,
    to: Tuple[Float64, Float64],
    controls: Optional[Tuple[Tuple[Float64, Float64], Tuple[Float64, Float64]]],
    dx: Float32,
    dy: Float32,
) -> Tuple[Tuple[Float64, Float64], Bool]:
    var delta_x = Float32(to[0] - cur[0])
    var delta_y = Float32(to[1] - cur[1])
    var sx: Float32 = (
        Float32(1.0) if delta_y
        > 0.0 else (Float32(-1.0) if delta_y < 0.0 else Float32(0.0))
    ) * dx
    var sy: Float32 = (
        -(
            Float32(1.0) if delta_x
            > 0.0 else (Float32(-1.0) if delta_x < 0.0 else Float32(0.0))
        )
        * dy
    )
    var start = (
        Float64(Float32(Float32(cur[0]) + sx)),
        Float64(Float32(Float32(cur[1]) + sy + dy)),
    )
    out.append(Cmd.Line(start) if started else Cmd.Move(start))
    if controls:
        var a = controls.value()[0]
        var b = controls.value()[1]
        out.append(
            Cmd.Cubic(
                (Float64(sx) + a[0], Float64(sy) + a[1] + Float64(dy)),
                (Float64(sx) + b[0], Float64(sy) + b[1] + Float64(dy)),
                (Float64(sx) + to[0], Float64(sy) + to[1] + Float64(dy)),
            )
        )
    else:
        out.append(
            Cmd.Line((Float64(sx) + to[0], Float64(sy) + to[1] + Float64(dy)))
        )
    _ = first
    return (f32p(to), True)


def _close_contour(
    mut out: List[Cmd],
    cur: Tuple[Float64, Float64],
    first: Tuple[Float64, Float64],
    started: Bool,
    dx: Float32,
    dy: Float32,
) -> Tuple[Tuple[Float64, Float64], Bool]:
    if started:
        var state = _emit(out, cur, first, True, first, None, dx, dy)
        out.append(Cmd.Close())
        return (state[0], False)
    return (cur, False)


def dilate_into(mut scratch: SmoothingScratch, dx: Float64, dy: Float64):
    var normalized = normalize_path(scratch.path_a.copy())
    scratch.path_a = normalized^
    var cur = (0.0, 0.0)
    var first = cur
    var started = False
    scratch.path_b.clear()
    for cmd in scratch.path_a:
        match cmd:
            case Cmd.Move(point):
                var closed = _close_contour(
                    scratch.path_b,
                    cur,
                    first,
                    started,
                    Float32(dx),
                    Float32(dy),
                )
                _ = closed
                cur = f32p(point)
                first = cur
                started = False
            case Cmd.Line(point):
                var state = _emit(
                    scratch.path_b,
                    cur,
                    first,
                    started,
                    point,
                    None,
                    Float32(dx),
                    Float32(dy),
                )
                cur = state[0]
                started = state[1]
            case Cmd.Quad(control, point):
                var qc = (
                    Float64(Float32(2.0 * control[0] / 3.0)),
                    Float64(Float32(2.0 * control[1] / 3.0)),
                )
                var a = (
                    Float64(Float32(Float32(cur[0]) / 3.0 + Float32(qc[0]))),
                    Float64(Float32(Float32(cur[1]) / 3.0 + Float32(qc[1]))),
                )
                var b = (point[0] / 3.0 + qc[0], point[1] / 3.0 + qc[1])
                var parts = _monotonic_parts((f32p(cur), a, b, point), 0)
                for xpart in parts:
                    var yparts = _monotonic_parts(xpart, 1)
                    for part in yparts:
                        var control_pair: Tuple[
                            Tuple[Float64, Float64], Tuple[Float64, Float64]
                        ] = (part[1], part[2])
                        var state = _emit(
                            scratch.path_b,
                            cur,
                            first,
                            started,
                            part[3],
                            Optional[
                                Tuple[
                                    Tuple[Float64, Float64],
                                    Tuple[Float64, Float64],
                                ]
                            ](control_pair),
                            Float32(dx),
                            Float32(dy),
                        )
                        cur = state[0]
                        started = state[1]
            case Cmd.Cubic(a, b, point):
                var parts = _monotonic_parts((f32p(cur), a, b, point), 0)
                for xpart in parts:
                    var yparts = _monotonic_parts(xpart, 1)
                    for part in yparts:
                        var control_pair: Tuple[
                            Tuple[Float64, Float64], Tuple[Float64, Float64]
                        ] = (part[1], part[2])
                        var state = _emit(
                            scratch.path_b,
                            cur,
                            first,
                            started,
                            part[3],
                            Optional[
                                Tuple[
                                    Tuple[Float64, Float64],
                                    Tuple[Float64, Float64],
                                ]
                            ](control_pair),
                            Float32(dx),
                            Float32(dy),
                        )
                        cur = state[0]
                        started = state[1]
            case Cmd.Close():
                var state = _close_contour(
                    scratch.path_b,
                    cur,
                    first,
                    started,
                    Float32(dx),
                    Float32(dy),
                )
                started = state[1]
                cur = first
    var tail = _close_contour(
        scratch.path_b, cur, first, started, Float32(dx), Float32(dy)
    )
    _ = tail
    scratch.path_a.clear()
    for cmd in scratch.path_b:
        scratch.path_a.append(cmd)
    scratch.path_b.clear()
