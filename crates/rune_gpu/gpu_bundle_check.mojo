# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/bundle/check.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Render-bundle descriptor validation and render-pass attachment compatibility checks.

`RenderBundleEncoderDescriptor.color_formats` is a `List[Optional[TextureFormat]]` and
`multiview` an `Optional[UInt32]` (a `NonZeroU32`; callers never store zero). `Result<_, String>`
is `CheckResult` (empty `err` means ok).
"""

from rune_gpu.gpu_flags import Features
from rune_gpu.gpu_format import TextureFormat
from rune_gpu.gpu_limits import Limits
from rune_gpu.gpu_types import DeviceKey

comptime MAX_COLOR_ATTACHMENTS = 8


@fieldwise_init
struct RenderBundleDepthStencil(Copyable, Equatable):
    var format: TextureFormat
    var depth_read_only: Bool
    var stencil_read_only: Bool


@fieldwise_init
struct RenderBundleDescriptor(Copyable, Equatable):
    var label: Optional[String]

    def __init__(out self):
        self.label = None


struct RenderBundleEncoderDescriptor(Copyable, Equatable):
    var label: Optional[String]
    var color_formats: List[Optional[TextureFormat]]
    var depth_stencil: Optional[RenderBundleDepthStencil]
    var sample_count: UInt32
    var multiview: Optional[UInt32]

    def __init__(out self):
        """`Default::default()`: no attachments, `sample_count` 0."""
        self.label = None
        self.color_formats = List[Optional[TextureFormat]]()
        self.depth_stencil = None
        self.sample_count = 0
        self.multiview = None


def format_list_debug(formats: List[Optional[TextureFormat]]) -> String:
    var out = String("[")
    for i in range(len(formats)):
        if i != 0:
            out += ", "
        if formats[i]:
            out += String("Some(") + formats[i].value().debug() + ")"
        else:
            out += "None"
    out += "]"
    return out^


def _opt_format_debug(f: Optional[TextureFormat]) -> String:
    if f:
        return String("Some(") + f.value().debug() + ")"
    return "None"


def _opt_u32_debug(v: Optional[UInt32]) -> String:
    if v:
        return String("Some(") + String(v.value()) + ")"
    return "None"


struct PassContext(Copyable, Equatable):
    """Attachment compatibility signature shared by render bundles and render passes."""
    var colors: List[Optional[TextureFormat]]  # `color_len` entries, holes kept
    var depth_stencil: Optional[TextureFormat]
    var sample_count: UInt32
    var multiview: Optional[UInt32]
    var depth_read_only: Bool
    var stencil_read_only: Bool

    def __init__(
        out self,
        color_formats: List[Optional[TextureFormat]],
        depth_stencil: Optional[TextureFormat],
        sample_count: UInt32,
        multiview: Optional[UInt32],
        depth_read_only: Bool,
        stencil_read_only: Bool,
    ):
        """`PassContext::new` (truncates at `MAX_COLOR_ATTACHMENTS`)."""
        self.colors = List[Optional[TextureFormat]]()
        var count = min(len(color_formats), MAX_COLOR_ATTACHMENTS)
        for i in range(count):
            self.colors.append(color_formats[i].copy())
        self.depth_stencil = depth_stencil.copy()
        self.sample_count = sample_count
        self.multiview = multiview
        self.depth_read_only = depth_read_only
        self.stencil_read_only = stencil_read_only

    def __init__(out self):
        """`PassContext::default()`."""
        self.colors = List[Optional[TextureFormat]]()
        self.depth_stencil = None
        self.sample_count = 1
        self.multiview = None
        self.depth_read_only = True
        self.stencil_read_only = True

    @staticmethod
    def from_attachments(
        color_len: Int,
        colors: List[Optional[Tuple[TextureFormat, UInt32]]],
        depth_stencil: Optional[Tuple[TextureFormat, UInt32, Bool, Bool]],
        multiview: Optional[UInt32],
    ) -> PassContext:
        var fmts = List[Optional[TextureFormat]]()
        for _ in range(MAX_COLOR_ATTACHMENTS):
            fmts.append(None)
        var samples = Optional[UInt32]()
        var n = min(len(colors), MAX_COLOR_ATTACHMENTS)
        for i in range(n):
            if colors[i]:
                var c = colors[i].value().copy()
                fmts[i] = Optional[TextureFormat](c[0].copy())
                if not samples:
                    samples = Optional[UInt32](max(c[1], UInt32(1)))
        var ds_fmt = Optional[TextureFormat]()
        var depth_ro = True
        var stencil_ro = True
        if depth_stencil:
            var d = depth_stencil.value().copy()
            if not samples:
                samples = Optional[UInt32](max(d[1], UInt32(1)))
            ds_fmt = Optional[TextureFormat](d[0].copy())
            depth_ro = (not d[0].has_depth_aspect()) or (not d[2])
            stencil_ro = (not d[0].has_stencil_aspect()) or (not d[3])
        var take = List[Optional[TextureFormat]]()
        for i in range(min(color_len, MAX_COLOR_ATTACHMENTS)):
            take.append(fmts[i].copy())
        return PassContext(take, ds_fmt, samples.or_else(UInt32(1)), multiview, depth_ro, stencil_ro)

    def color_formats(self) -> List[Optional[TextureFormat]]:
        return self.colors.copy()


struct CheckResult(Copyable):
    """`Result<T, String>` with `T` carried separately."""
    var ok: Bool
    var err: String
    var context: PassContext

    def __init__(out self, var context: PassContext):
        self.ok = True
        self.err = String("")
        self.context = context^

    def __init__(out self, err: String):
        self.ok = False
        self.err = err
        self.context = PassContext()


def validate_encoder_descriptor(desc: RenderBundleEncoderDescriptor, features: Features, limits: Limits) -> CheckResult:
    if desc.multiview and not features.contains(Features.MULTIVIEW):
        return CheckResult("render bundle multiview requires Features::MULTIVIEW")
    var sc = desc.sample_count
    if not (sc == 1 or sc == 2 or sc == 4 or sc == 8):
        return CheckResult(
            String("unsupported render bundle sample_count ") + String(sc) + " (expected 1, 2, 4, or 8)"
        )
    var max_colors = min(Int(limits.max_color_attachments), MAX_COLOR_ATTACHMENTS)
    if len(desc.color_formats) > max_colors:
        return CheckResult(
            String("render bundle has ")
            + String(len(desc.color_formats))
            + " color attachments, exceeding device limit "
            + String(max_colors)
        )
    var have_attachment = False
    for index in range(len(desc.color_formats)):
        if not desc.color_formats[index]:
            continue
        have_attachment = True
        ref format = desc.color_formats[index].value()
        if not format.has_color_aspect():
            return CheckResult(
                String("color attachment ") + String(index) + " format " + format.debug() + " is not a color format"
            )
    var depth_stencil = Optional[TextureFormat]()
    var depth_ro = True
    var stencil_ro = True
    if desc.depth_stencil:
        have_attachment = True
        ref ds = desc.depth_stencil.value()
        var has_depth = ds.format.has_depth_aspect()
        var has_stencil = ds.format.has_stencil_aspect()
        if not has_depth and not has_stencil:
            return CheckResult(
                String("depth-stencil format ") + ds.format.debug() + " has neither depth nor stencil aspect"
            )
        depth_stencil = Optional[TextureFormat](ds.format.copy())
        depth_ro = (not has_depth) or ds.depth_read_only
        stencil_ro = (not has_stencil) or ds.stencil_read_only
    if not have_attachment:
        return CheckResult("render bundle must specify at least one color or depth-stencil attachment")
    return CheckResult(
        PassContext(desc.color_formats, depth_stencil, desc.sample_count, desc.multiview, depth_ro, stencil_ro)
    )


def check_bundle_target(
    pass_device: DeviceKey, pass_: PassContext, bundle_device: DeviceKey, bundle: PassContext
) -> Optional[String]:
    """`Err(message)` as `Some(message)`."""
    if pass_device != bundle_device:
        return Optional[String]("render bundle belongs to a different device")
    if pass_.colors != bundle.colors:
        return Optional[String](
            String("render bundle color formats ")
            + format_list_debug(bundle.colors)
            + " do not match render pass color formats "
            + format_list_debug(pass_.colors)
        )
    if pass_.depth_stencil != bundle.depth_stencil:
        return Optional[String](
            String("render bundle depth-stencil format ")
            + _opt_format_debug(bundle.depth_stencil)
            + " does not match render pass format "
            + _opt_format_debug(pass_.depth_stencil)
        )
    if pass_.sample_count != bundle.sample_count:
        return Optional[String](
            String("render bundle sample_count ")
            + String(bundle.sample_count)
            + " does not match render pass sample_count "
            + String(pass_.sample_count)
        )
    if pass_.multiview != bundle.multiview:
        return Optional[String](
            String("render bundle multiview ")
            + _opt_u32_debug(bundle.multiview)
            + " does not match render pass multiview "
            + _opt_u32_debug(pass_.multiview)
        )
    if pass_.depth_stencil:
        if pass_.depth_read_only and not bundle.depth_read_only:
            return Optional[String]("render bundle writes depth, but render pass depth attachment is read-only")
        if pass_.stencil_read_only and not bundle.stencil_read_only:
            return Optional[String]("render bundle writes stencil, but render pass stencil attachment is read-only")
    return None
