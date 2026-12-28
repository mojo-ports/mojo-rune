# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/gpu_resources.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fine-grained GPU texture and buffer byte accounting by resource kind.

`GpuResourceUsage` is a plain snapshot of logical GPU bytes and allocation counts per
`GpuResourceKind`, split into textures and buffers. Values are logical backing bytes, never
OS RSS or CPU heap. `kinds` is a `List` of `COUNT` slots indexed by `GpuResourceKind.index()`.
"""

comptime U64_MAX: UInt64 = 0xFFFFFFFFFFFFFFFF
comptime U32_MAX: UInt32 = 0xFFFFFFFF


enum GpuResourceClass(Copyable, ImplicitlyCopyable, Equatable):
    """Coarse GPU allocation class separating textures from buffers."""
    case Texture
    case Buffer

    def as_str(self) -> String:
        """Stable snake_case identifier for logs and diagnostics."""
        match self:
            case GpuResourceClass.Texture:
                return "texture"
            case GpuResourceClass.Buffer:
                return "buffer"


enum GpuResourceKind(Copyable, ImplicitlyCopyable, Equatable):
    """Distinct kinds of GPU textures and buffers owned by a Rune `Renderer`."""
    case LayerTargetsLive
    case LayerTargetsRetained
    case LayerTargetsSpare
    case LayerShaderScratch
    case LayerBlurScratch
    case DamageCopy
    case BackdropCopies
    case BackdropBlurPyramid
    case GlyphAtlas
    case GlyphOutlines
    case ImageAtlas
    case NativeSurfaces
    case InstanceBuffers
    case UniformBuffers
    case StagingBuffers

    comptime COUNT = 15

    def index(self) -> Int:
        """Canonical slot index into `GpuResourceUsage.kinds` (the Rust discriminant)."""
        match self:
            case GpuResourceKind.LayerTargetsLive:
                return 0
            case GpuResourceKind.LayerTargetsRetained:
                return 1
            case GpuResourceKind.LayerTargetsSpare:
                return 2
            case GpuResourceKind.LayerShaderScratch:
                return 3
            case GpuResourceKind.LayerBlurScratch:
                return 4
            case GpuResourceKind.DamageCopy:
                return 5
            case GpuResourceKind.BackdropCopies:
                return 6
            case GpuResourceKind.BackdropBlurPyramid:
                return 7
            case GpuResourceKind.GlyphAtlas:
                return 8
            case GpuResourceKind.GlyphOutlines:
                return 9
            case GpuResourceKind.ImageAtlas:
                return 10
            case GpuResourceKind.NativeSurfaces:
                return 11
            case GpuResourceKind.InstanceBuffers:
                return 12
            case GpuResourceKind.UniformBuffers:
                return 13
            case GpuResourceKind.StagingBuffers:
                return 14

    def as_str(self) -> String:
        """Stable snake_case identifier for logs and metrics."""
        match self:
            case GpuResourceKind.LayerTargetsLive:
                return "layer_targets_live"
            case GpuResourceKind.LayerTargetsRetained:
                return "layer_targets_retained"
            case GpuResourceKind.LayerTargetsSpare:
                return "layer_targets_spare"
            case GpuResourceKind.LayerShaderScratch:
                return "layer_shader_scratch"
            case GpuResourceKind.LayerBlurScratch:
                return "layer_blur_scratch"
            case GpuResourceKind.DamageCopy:
                return "damage_copy"
            case GpuResourceKind.BackdropCopies:
                return "backdrop_copies"
            case GpuResourceKind.BackdropBlurPyramid:
                return "backdrop_blur_pyramid"
            case GpuResourceKind.GlyphAtlas:
                return "glyph_atlas"
            case GpuResourceKind.GlyphOutlines:
                return "glyph_outlines"
            case GpuResourceKind.ImageAtlas:
                return "image_atlas"
            case GpuResourceKind.NativeSurfaces:
                return "native_surfaces"
            case GpuResourceKind.InstanceBuffers:
                return "instance_buffers"
            case GpuResourceKind.UniformBuffers:
                return "uniform_buffers"
            case GpuResourceKind.StagingBuffers:
                return "staging_buffers"

    def class_of(self) -> GpuResourceClass:
        """Whether this kind accounts for GPU textures or GPU buffers (`class()` upstream)."""
        match self:
            case GpuResourceKind.InstanceBuffers:
                return GpuResourceClass.Buffer
            case GpuResourceKind.UniformBuffers:
                return GpuResourceClass.Buffer
            case GpuResourceKind.StagingBuffers:
                return GpuResourceClass.Buffer
            case _:
                return GpuResourceClass.Texture

    def is_texture(self) -> Bool:
        return self.class_of() == GpuResourceClass.Texture

    def is_buffer(self) -> Bool:
        return self.class_of() == GpuResourceClass.Buffer


def all_gpu_resource_kinds() -> List[GpuResourceKind]:
    """Every tracked kind in canonical slot order (`GpuResourceKind::ALL`)."""
    var out = List[GpuResourceKind]()
    out.append(GpuResourceKind.LayerTargetsLive)
    out.append(GpuResourceKind.LayerTargetsRetained)
    out.append(GpuResourceKind.LayerTargetsSpare)
    out.append(GpuResourceKind.LayerShaderScratch)
    out.append(GpuResourceKind.LayerBlurScratch)
    out.append(GpuResourceKind.DamageCopy)
    out.append(GpuResourceKind.BackdropCopies)
    out.append(GpuResourceKind.BackdropBlurPyramid)
    out.append(GpuResourceKind.GlyphAtlas)
    out.append(GpuResourceKind.GlyphOutlines)
    out.append(GpuResourceKind.ImageAtlas)
    out.append(GpuResourceKind.NativeSurfaces)
    out.append(GpuResourceKind.InstanceBuffers)
    out.append(GpuResourceKind.UniformBuffers)
    out.append(GpuResourceKind.StagingBuffers)
    return out^


struct GpuResourceBytes(Copyable, ImplicitlyCopyable, Equatable):
    """Logical GPU byte total and allocation count for one kind or aggregate."""
    var bytes: UInt64
    var count: UInt32

    def __init__(out self):
        self.bytes = 0
        self.count = 0

    def __init__(out self, bytes: UInt64, count: UInt32):
        self.bytes = bytes
        self.count = count

    def add(mut self, bytes: UInt64, count: UInt32):
        """Adds `bytes` and `count` with saturating arithmetic."""
        if self.bytes > U64_MAX - bytes:
            self.bytes = U64_MAX
        else:
            self.bytes += bytes
        if self.count > U32_MAX - count:
            self.count = U32_MAX
        else:
            self.count += count

    def add_assign(mut self, other: GpuResourceBytes):
        self.add(other.bytes, other.count)

    def is_empty(self) -> Bool:
        return self.bytes == 0 and self.count == 0

    def __eq__(self, o: GpuResourceBytes) -> Bool:
        return self.bytes == o.bytes and self.count == o.count


struct GpuResourceUsage(Copyable, Movable):
    """Snapshot of a renderer's GPU texture and buffer bytes broken down by kind."""
    var device_epoch: UInt64
    var window_id: UInt64
    var kinds: List[GpuResourceBytes]

    def __init__(out self, device_epoch: UInt64, window_id: UInt64):
        """Empty snapshot for `(device_epoch, window_id)`."""
        self.device_epoch = device_epoch
        self.window_id = window_id
        self.kinds = List[GpuResourceBytes]()
        for _ in range(GpuResourceKind.COUNT):
            self.kinds.append(GpuResourceBytes())

    def kind(self, kind: GpuResourceKind) -> GpuResourceBytes:
        return self.kinds[kind.index()]

    def bytes(self, kind: GpuResourceKind) -> UInt64:
        return self.kinds[kind.index()].bytes

    def count(self, kind: GpuResourceKind) -> UInt32:
        return self.kinds[kind.index()].count

    def set_kind(mut self, kind: GpuResourceKind, value: GpuResourceBytes):
        """Writes one kind slot (`kind_mut` upstream; Mojo has no mutable references into a List)."""
        self.kinds[kind.index()] = value

    def texture_totals(self) -> GpuResourceBytes:
        var total = GpuResourceBytes()
        for k in all_gpu_resource_kinds():
            if k.is_texture():
                total.add_assign(self.kinds[k.index()])
        return total

    def buffer_totals(self) -> GpuResourceBytes:
        var total = GpuResourceBytes()
        for k in all_gpu_resource_kinds():
            if k.is_buffer():
                total.add_assign(self.kinds[k.index()])
        return total

    def total(self) -> GpuResourceBytes:
        var total = self.texture_totals()
        total.add_assign(self.buffer_totals())
        return total

    def layer_target_totals(self) -> GpuResourceBytes:
        """Sum of live, retained, and spare isolated layer target textures."""
        var total = self.kind(GpuResourceKind.LayerTargetsLive)
        total.add_assign(self.kind(GpuResourceKind.LayerTargetsRetained))
        total.add_assign(self.kind(GpuResourceKind.LayerTargetsSpare))
        return total

    def format_summary(self) -> String:
        """One-line summary: total, texture and buffer totals, then each non-empty kind."""
        var total = self.total()
        var tex = self.texture_totals()
        var buf = self.buffer_totals()
        var out = String("total=") + String(total.bytes) + "B(" + String(total.count) + ")"
        out += " textures=" + String(tex.bytes) + "B(" + String(tex.count) + ")"
        out += " buffers=" + String(buf.bytes) + "B(" + String(buf.count) + ")"
        for k in all_gpu_resource_kinds():
            var v = self.kinds[k.index()]
            if not v.is_empty():
                out += " " + k.as_str() + "=" + String(v.bytes) + "B(" + String(v.count) + ")"
        return out
