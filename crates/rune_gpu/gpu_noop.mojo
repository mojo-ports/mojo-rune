# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/noop/mod.rs
# (also noop/resources.rs, noop/command.rs, noop/texture.rs and noop/dispatch.rs)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure headless `noop` GPU backend: `Vec<u8>` buffers, lazily allocated texture mips, recorded
command buffers executed in submission order, and the deferred submission callback queue.

Design (see the DESIGN CHOICE in gpu_types.mojo): every resource handle is an `Int` index into an
arena owned by `NoopDevice`; `release_*` replaces `Drop` and keeps the live counters honest.
`NoopQueue` is a stateless marker whose methods take the device. Callbacks are `Int` tokens:
a fired map or work-done callback appends a `FiredCallback` to `NoopDevice.fired` (drain with
`take_fired`). Mapped views are copies: `get_mapped_range` returns bytes, `get_mapped_range_mut`
a `MappedViewMut` that commits through `drop_view_mut` (the Rust `Drop`).

Deviations: `allocated_capacity` / `allocated_mip_capacity` report allocated length (Mojo `List`
capacity is not exposed identically); `try_reserve_exact` failure is any request over `Int.max`
bytes; the `Mutex`/atomics and the `submit` iterator guard drop disappear (single thread); the
render-bundle pass target is added by the bundle port.
"""

from rune_core.gpu_adapter_info import (
    AdapterInfo,
    Backend,
    DeviceType,
    MAXIMUM_SUBGROUP_MAX_SIZE,
    MINIMUM_SUBGROUP_MIN_SIZE,
)
from rune_gpu.gpu_error_hub import ErrorHub
from rune_gpu.gpu_flags import Backends, BufferUsages, Features, TextureUsages
from rune_gpu.gpu_format import (
    TextureAspect,
    Extent3d,
    TextureDimension,
    TextureFormat,
    TextureFormatFeatures,
    TextureViewDimension,
)
from rune_gpu.gpu_health import PollOutcome, PollTarget
from rune_gpu.gpu_limits import Limits
from rune_gpu.gpu_surface import (
    CompositeAlphaMode,
    DisplayHdrInfo,
    SurfaceCapabilities,
    SurfaceConfiguration,
    SurfaceStatus,
)
from rune_gpu.gpu_texture import (
    ImageSubresourceRange,
    TexelCopyBufferInfo,
    TexelCopyBufferLayout,
    TexelCopyTextureInfo,
    TextureDescriptor,
    TextureViewDescriptor,
)
from rune_gpu.gpu_bundle_check import PassContext
from rune_gpu.gpu_types import (
    COPY_BUFFER_ALIGNMENT,
    BufferDescriptor,
    DeviceDescriptor,
    DeviceKey,
    DeviceKeySource,
    ErrorFilter,
    GpuError,
    InstanceDescriptor,
    InternalCounters,
    MapMode,
    NO_HANDLE,
    Origin3d,
    PollError,
    PollStatus,
    PollType,
    PresentationTimestamp,
    RequestAdapterError,
    RequestAdapterOptions,
    SubmissionIndex,
)
from rune_gpu.gpu_types import NoopBackendOptions


# -- checked arithmetic ---------------------------------------------------------------------
def cmul(a: UInt64, b: UInt64) -> Optional[UInt64]:
    var r = UInt128(a) * UInt128(b)
    if r > UInt128(UInt64.max):
        return None
    return Optional[UInt64](UInt64(r))


def cadd(a: UInt64, b: UInt64) -> Optional[UInt64]:
    var r = UInt128(a) + UInt128(b)
    if r > UInt128(UInt64.max):
        return None
    return Optional[UInt64](UInt64(r))


def to_int(v: UInt64) -> Int:
    """Only called on values already bounded by an allocated length."""
    return Int(v)


# -- buffers --------------------------------------------------------------------------------
enum MapKind(Copyable, ImplicitlyCopyable, Equatable):
    case Unmapped
    case Pending
    case Mapped


struct BufState(Copyable):
    var data: List[UInt8]
    var size: UInt64
    var usage: BufferUsages
    var valid: Bool
    var map_gen: UInt64
    var map_kind: MapKind
    var st_gen: UInt64
    var st_mode: MapMode
    var st_start: UInt64
    var st_end: UInt64
    var destroyed: Bool
    var released: Bool

    def __init__(out self, size: UInt64, usage: BufferUsages):
        self.data = List[UInt8]()
        self.size = size
        self.usage = usage
        self.valid = False
        self.map_gen = 0
        self.map_kind = MapKind.Unmapped
        self.st_gen = 0
        self.st_mode = MapMode.Read
        self.st_start = 0
        self.st_end = 0
        self.destroyed = False
        self.released = False


@fieldwise_init
struct BufferSlice(Copyable, ImplicitlyCopyable):
    var buffer: Int
    var offset: UInt64
    var size: UInt64


def resolve_bounds(start: Optional[UInt64], end: Optional[UInt64], total: UInt64) raises -> Tuple[UInt64, UInt64]:
    """`resolve_bounds` for half-open `start..end` ranges (`None` = unbounded)."""
    var s: UInt64 = 0
    var e = total
    if start:
        s = start.value()
    if end:
        e = end.value()
    if not (s <= e and e <= total):
        raise Error(
            String("buffer slice ") + String(s) + ".." + String(e) + " out of bounds for buffer of size " + String(total)
        )
    return (s, e)


struct MappedViewMut(Copyable):
    var buffer: Int
    var generation: UInt64
    var offset: Int
    var bytes: List[UInt8]

    def __init__(out self, buffer: Int, generation: UInt64, offset: Int, var bytes: List[UInt8]):
        self.buffer = buffer
        self.generation = generation
        self.offset = offset
        self.bytes = bytes^


struct QueueWriteView(Copyable):
    """`NoopQueueWriteBufferView`: committed by `drop_write_view`."""
    var buffer: Int
    var offset: UInt64
    var bytes: List[UInt8]

    def __init__(out self, buffer: Int, offset: UInt64, size: Int):
        self.buffer = buffer
        self.offset = offset
        self.bytes = List[UInt8](length=size, fill=0)


# -- textures -------------------------------------------------------------------------------
enum CopyKind(Copyable, ImplicitlyCopyable, Equatable):
    case Ok
    case Empty
    case Skip
    case Validation
    case Oom


struct CopyErr(Copyable, ImplicitlyCopyable):
    var kind: CopyKind
    var msg: String

    def __init__(out self):
        self.kind = CopyKind.Ok
        self.msg = String("")

    def __init__(out self, kind: CopyKind, msg: String = ""):
        self.kind = kind
        self.msg = msg

    def is_ok(self) -> Bool:
        return self.kind == CopyKind.Ok


struct TexState(Copyable):
    var size: Extent3d
    var mip_level_count: UInt32
    var sample_count: UInt32
    var dimension: TextureDimension
    var format: TextureFormat
    var usage: TextureUsages
    var mips: List[List[UInt8]]
    var destroyed: Bool
    var released: Bool

    def __init__(out self, desc: TextureDescriptor):
        self.size = desc.size
        self.mip_level_count = max(desc.mip_level_count, UInt32(1))
        self.sample_count = max(desc.sample_count, UInt32(1))
        self.dimension = desc.dimension
        self.format = desc.format.copy()
        self.usage = desc.usage
        self.mips = List[List[UInt8]]()
        if desc.format.block_copy_size(None):
            for _ in range(min(self.mip_level_count, UInt32(32))):
                self.mips.append(List[UInt8]())
        self.destroyed = False
        self.released = False


struct ViewState(Copyable):
    var texture: Int
    var format: TextureFormat
    var dimension: TextureViewDimension
    var base_mip: UInt32
    var mip_count: UInt32
    var base_layer: UInt32
    var layer_count: UInt32
    var released: Bool

    def __init__(
        out self,
        texture: Int,
        format: TextureFormat,
        dimension: TextureViewDimension,
        base_mip: UInt32,
        mip_count: UInt32,
        base_layer: UInt32,
        layer_count: UInt32,
    ):
        self.texture = texture
        self.format = format.copy()
        self.dimension = dimension
        self.base_mip = base_mip
        self.mip_count = mip_count
        self.base_layer = base_layer
        self.layer_count = layer_count
        self.released = False


@fieldwise_init
struct MipLayout(Copyable, ImplicitlyCopyable):
    var block_w: UInt32
    var block_h: UInt32
    var block_bytes: UInt64
    var extent: Extent3d
    var row_bytes: UInt64
    var slice_bytes: UInt64
    var total_bytes: UInt64


@fieldwise_init
struct Region(Copyable, ImplicitlyCopyable):
    var bx: UInt64
    var by: UInt64
    var z0: UInt64
    var copy_row_bytes: UInt64
    var height_blocks: UInt64
    var depth: UInt64


@fieldwise_init
struct BufLayout(Copyable, ImplicitlyCopyable):
    var offset: UInt64
    var row_stride: UInt64
    var slice_stride: UInt64


struct MipLayoutR(Copyable):
    var err: CopyErr
    var ml: MipLayout

    def __init__(out self, err: CopyErr):
        self.err = err
        self.ml = MipLayout(1, 1, 1, Extent3d(), 0, 0, 0)

    def __init__(out self, ml: MipLayout):
        self.err = CopyErr()
        self.ml = ml


struct RegionR(Copyable):
    var err: CopyErr
    var reg: Region

    def __init__(out self, err: CopyErr):
        self.err = err
        self.reg = Region(0, 0, 0, 0, 0, 0)

    def __init__(out self, reg: Region):
        self.err = CopyErr()
        self.reg = reg


struct BufLayoutR(Copyable):
    var err: CopyErr
    var bl: BufLayout

    def __init__(out self, err: CopyErr):
        self.err = err
        self.bl = BufLayout(0, 0, 0)

    def __init__(out self, bl: BufLayout):
        self.err = CopyErr()
        self.bl = bl


struct PackR(Copyable):
    var err: CopyErr
    var bytes: List[UInt8]

    def __init__(out self, err: CopyErr):
        self.err = err
        self.bytes = List[UInt8]()

    def __init__(out self, var bytes: List[UInt8]):
        self.err = CopyErr()
        self.bytes = bytes^


def next_multiple(v: UInt32, m: UInt32) -> Optional[UInt32]:
    var r = ((UInt64(v) + UInt64(m) - 1) // UInt64(m)) * UInt64(m)
    if r > UInt64(UInt32.max):
        return None
    return Optional[UInt32](UInt32(r))


def make_region(ml: MipLayout, origin: Origin3d, size: Extent3d) -> RegionR:
    if origin.x % ml.block_w != 0 or origin.y % ml.block_h != 0:
        return RegionR(CopyErr(CopyKind.Validation, "copy origin must be aligned to format block dimensions"))
    if size.width % ml.block_w != 0 or size.height % ml.block_h != 0:
        return RegionR(CopyErr(CopyKind.Validation, "copy size must be aligned to format block dimensions"))
    if size.width == 0 or size.height == 0 or size.depth_or_array_layers == 0:
        return RegionR(CopyErr(CopyKind.Empty))
    var end_x = UInt64(origin.x) + UInt64(size.width)
    var end_y = UInt64(origin.y) + UInt64(size.height)
    var end_z = UInt64(origin.z) + UInt64(size.depth_or_array_layers)
    if end_x > UInt64(UInt32.max) or end_y > UInt64(UInt32.max) or end_z > UInt64(UInt32.max):
        return RegionR(CopyErr(CopyKind.Skip))
    var pw = next_multiple(ml.extent.width, ml.block_w)
    var ph = next_multiple(ml.extent.height, ml.block_h)
    if not pw or not ph:
        return RegionR(CopyErr(CopyKind.Skip))
    if end_x > UInt64(pw.value()) or end_y > UInt64(ph.value()) or end_z > UInt64(ml.extent.depth_or_array_layers):
        return RegionR(CopyErr(CopyKind.Skip))
    var bx = UInt64(origin.x // ml.block_w)
    var by = UInt64(origin.y // ml.block_h)
    var z0 = UInt64(origin.z)
    var width_blocks = UInt64(size.width // ml.block_w)
    var height_blocks = UInt64(size.height // ml.block_h)
    var depth = UInt64(size.depth_or_array_layers)
    var crb = cmul(width_blocks, ml.block_bytes)
    if not crb:
        return RegionR(CopyErr(CopyKind.Skip))
    var row_end_a = cmul(bx, ml.block_bytes)
    if not row_end_a:
        return RegionR(CopyErr(CopyKind.Skip))
    var row_end = cadd(row_end_a.value(), crb.value())
    if not row_end:
        return RegionR(CopyErr(CopyKind.Skip))
    if row_end.value() > ml.row_bytes:
        return RegionR(CopyErr(CopyKind.Skip))
    return RegionR(Region(bx, by, z0, crb.value(), height_blocks, depth))


def row_offset(ml: MipLayout, bx: UInt64, by: UInt64, z: UInt64) -> Optional[UInt64]:
    var a = cmul(z, ml.slice_bytes)
    var b = cmul(by, ml.row_bytes)
    var c = cmul(bx, ml.block_bytes)
    if not a or not b or not c:
        return None
    var ab = cadd(a.value(), b.value())
    if not ab:
        return None
    return cadd(ab.value(), c.value())


def make_buffer_layout(layout: TexelCopyBufferLayout, reg: Region) -> BufLayoutR:
    var offset = layout.offset
    var row_stride: UInt64
    if layout.bytes_per_row:
        var bpr = UInt64(layout.bytes_per_row.value())
        if bpr < reg.copy_row_bytes:
            return BufLayoutR(CopyErr(CopyKind.Validation, "bytes_per_row is smaller than the copied row width"))
        row_stride = bpr
    elif reg.height_blocks == 1 and reg.depth == 1:
        row_stride = reg.copy_row_bytes
    else:
        return BufLayoutR(CopyErr(CopyKind.Validation, "bytes_per_row is required when copying multiple rows or images"))
    var rows_per_image: UInt64
    if layout.rows_per_image:
        var rpi = UInt64(layout.rows_per_image.value())
        if rpi < reg.height_blocks:
            return BufLayoutR(
                CopyErr(CopyKind.Validation, "rows_per_image is smaller than the copied image height in blocks")
            )
        rows_per_image = rpi
    elif reg.depth == 1:
        rows_per_image = reg.height_blocks
    else:
        return BufLayoutR(
            CopyErr(CopyKind.Validation, "rows_per_image is required when copying multiple layers or depth slices")
        )
    var slice_stride = cmul(row_stride, rows_per_image)
    if not slice_stride:
        return BufLayoutR(CopyErr(CopyKind.Skip))
    return BufLayoutR(BufLayout(offset, row_stride, slice_stride.value()))


def check_buf_len(bl: BufLayout, reg: Region, buf_len: Int) -> Bool:
    var last_slice = cmul(reg.depth - 1, bl.slice_stride)
    var last_row = cmul(reg.height_blocks - 1, bl.row_stride)
    if not last_slice or not last_row:
        return False
    var e1 = cadd(bl.offset, last_slice.value())
    if not e1:
        return False
    var e2 = cadd(e1.value(), last_row.value())
    if not e2:
        return False
    var e3 = cadd(e2.value(), reg.copy_row_bytes)
    if not e3:
        return False
    return e3.value() <= UInt64(buf_len)


def alloc_staging(reg: Region) -> CopyErr:
    var t1 = cmul(reg.copy_row_bytes, reg.height_blocks)
    if not t1:
        return CopyErr(CopyKind.Oom, "staging copy size exceeds host address space")
    var t2 = cmul(t1.value(), reg.depth)
    if not t2:
        return CopyErr(CopyKind.Oom, "staging copy size exceeds host address space")
    if t2.value() > UInt64(Int.max):
        return CopyErr(CopyKind.Oom, String("failed to allocate ") + String(t2.value()) + "-byte copy staging buffer")
    return CopyErr()


def pack_tex_rows(src: List[UInt8], ml: MipLayout, reg: Region) -> PackR:
    var e = alloc_staging(reg)
    if not e.is_ok():
        return PackR(e)
    var out = List[UInt8]()
    for dz in range(reg.depth):
        for dy in range(reg.height_blocks):
            var off = row_offset(ml, reg.bx, reg.by + dy, reg.z0 + dz)
            if not off:
                return PackR(CopyErr(CopyKind.Skip))
            var end = cadd(off.value(), reg.copy_row_bytes)
            if not end or end.value() > UInt64(len(src)):
                return PackR(CopyErr(CopyKind.Skip))
            for i in range(Int(off.value()), Int(end.value())):
                out.append(src[i])
    return PackR(out^)


def pack_buf_rows(src: List[UInt8], bl: BufLayout, reg: Region) -> PackR:
    if not check_buf_len(bl, reg, len(src)):
        return PackR(CopyErr(CopyKind.Skip))
    var e = alloc_staging(reg)
    if not e.is_ok():
        return PackR(e)
    var out = List[UInt8]()
    for dz in range(reg.depth):
        for dy in range(reg.height_blocks):
            var off = Int(bl.offset + dz * bl.slice_stride + dy * bl.row_stride)
            for i in range(off, off + Int(reg.copy_row_bytes)):
                out.append(src[i])
    return PackR(out^)


def unpack_tex_rows(mut dst: List[UInt8], ml: MipLayout, reg: Region, packed: List[UInt8]):
    var cursor = 0
    for dz in range(reg.depth):
        for dy in range(reg.height_blocks):
            var off_o = row_offset(ml, reg.bx, reg.by + dy, reg.z0 + dz)
            if not off_o:
                return
            var end_o = cadd(off_o.value(), reg.copy_row_bytes)
            if not end_o or end_o.value() > UInt64(len(dst)):
                return
            var src_end = cursor + Int(reg.copy_row_bytes)
            if src_end > len(packed):
                return
            var off = Int(off_o.value())
            for k in range(Int(reg.copy_row_bytes)):
                dst[off + k] = packed[cursor + k]
            cursor = src_end


def zero_tex_rows(mut dst: List[UInt8], ml: MipLayout, reg: Region):
    for dz in range(reg.depth):
        for dy in range(reg.height_blocks):
            var off_o = row_offset(ml, reg.bx, reg.by + dy, reg.z0 + dz)
            if not off_o:
                return
            var end_o = cadd(off_o.value(), reg.copy_row_bytes)
            if end_o and end_o.value() <= UInt64(len(dst)):
                for i in range(Int(off_o.value()), Int(end_o.value())):
                    dst[i] = 0


def ensure_allocated(mut data: List[UInt8], total: UInt64) -> CopyErr:
    if UInt64(len(data)) < total:
        if total > UInt64(Int.max):
            return CopyErr(CopyKind.Oom, String("failed to allocate ") + String(total) + "-byte mip plane")
        data.resize(Int(total), 0)
    return CopyErr()


# -- callbacks, commands --------------------------------------------------------------------
@fieldwise_init
struct FiredCallback(Copyable, ImplicitlyCopyable):
    """A drained map or work-done callback (`ok` is false for a map error)."""
    var token: Int
    var is_map: Bool
    var ok: Bool


struct PendingCb(Copyable):
    var at: UInt64
    var is_map: Bool
    var token: Int
    var buffer: Int
    var expected_gen: UInt64
    var mode: MapMode
    var start: UInt64
    var end: UInt64
    var fail: Bool

    def __init__(out self, at: UInt64, is_map: Bool, token: Int):
        self.at = at
        self.is_map = is_map
        self.token = token
        self.buffer = NO_HANDLE
        self.expected_gen = 0
        self.mode = MapMode.Read
        self.start = 0
        self.end = 0
        self.fail = False


enum OpKind(Copyable, ImplicitlyCopyable, Equatable):
    case CopyBuffer
    case CopyBufferToTexture
    case CopyTextureToBuffer
    case CopyTextureToTexture
    case ClearBuffer
    case ClearTexture
    case MapOnSubmit


struct RecordedOp(Copyable):
    var kind: OpKind
    var src: Int
    var dst: Int
    var src_offset: UInt64
    var dst_offset: UInt64
    var size: UInt64
    var layout: TexelCopyBufferLayout
    var src_mip: UInt32
    var dst_mip: UInt32
    var src_origin: Origin3d
    var dst_origin: Origin3d
    var extent: Extent3d
    var range: ImageSubresourceRange
    var mode: MapMode
    var token: Int

    def __init__(out self, kind: OpKind):
        self.kind = kind
        self.src = NO_HANDLE
        self.dst = NO_HANDLE
        self.src_offset = 0
        self.dst_offset = 0
        self.size = 0
        self.layout = TexelCopyBufferLayout()
        self.src_mip = 0
        self.dst_mip = 0
        self.src_origin = Origin3d()
        self.dst_origin = Origin3d()
        self.extent = Extent3d()
        self.range = ImageSubresourceRange(
            TextureAspect.All, 0, None, 0, None
        )
        self.mode = MapMode.Read
        self.token = 0


struct NoopCommandBuffer(Copyable):
    var ops: List[RecordedOp]
    var work_done: List[Int]
    var pass_count: Int
    var draw_count: Int

    def __init__(out self):
        self.ops = List[RecordedOp]()
        self.work_done = List[Int]()
        self.pass_count = 0
        self.draw_count = 0


struct NoopRenderPass(Copyable):
    """`acquired` is false when another pass was already active (a validation error was reported)."""
    var acquired: Bool
    var color_views: List[Int]
    var pipeline: Int
    var bind_groups: List[Int]
    var draws: Int
    var has_target: Bool  # `bundle_target.is_some()`: `acquired`
    var context: PassContext

    def __init__(out self, acquired: Bool, var color_views: List[Int], var context: PassContext):
        self.acquired = acquired
        self.color_views = color_views^
        self.pipeline = NO_HANDLE
        self.bind_groups = List[Int]()
        self.draws = 0
        self.has_target = acquired
        self.context = context^

    def set_pipeline(mut self, pipeline: Int):
        self.pipeline = pipeline

    def set_bind_group(mut self, index: Int, bind_group: Int):
        while len(self.bind_groups) <= index:
            self.bind_groups.append(NO_HANDLE)
        self.bind_groups[index] = bind_group

    def draw(mut self, vertex_count: UInt32, instance_count: UInt32):
        self.draws += 1


struct NoopComputePass(Copyable):
    var acquired: Bool

    def __init__(out self, acquired: Bool):
        self.acquired = acquired

    def set_bind_group(mut self, index: Int, bind_group: Int):
        pass


struct NoopCommandEncoder(Copyable):
    var id: UInt64
    var active_pass: Bool
    var ops: List[RecordedOp]
    var work_done: List[Int]
    var pass_count: Int
    var draw_count: Int

    def __init__(out self, id: UInt64):
        self.id = id
        self.active_pass = False
        self.ops = List[RecordedOp]()
        self.work_done = List[Int]()
        self.pass_count = 0
        self.draw_count = 0

    def ensure_unlocked(self, mut dev: NoopDevice, op: String) -> Bool:
        if self.active_pass:
            dev.hub.report_validation(
                String("CommandEncoder::") + op + ": cannot encode while a render or compute pass is still active"
            )
            return False
        return True

    def copy_buffer_to_buffer(
        mut self,
        mut dev: NoopDevice,
        source: Int,
        source_offset: UInt64,
        destination: Int,
        destination_offset: UInt64,
        copy_size: Optional[UInt64],
    ):
        if not self.ensure_unlocked(dev, "copy_buffer_to_buffer"):
            return
        var size: UInt64
        if copy_size:
            size = copy_size.value()
        else:
            var s = dev.buffers[source].size
            size = s - source_offset if s > source_offset else 0
        var op = RecordedOp(OpKind.CopyBuffer)
        op.src = source
        op.src_offset = source_offset
        op.dst = destination
        op.dst_offset = destination_offset
        op.size = size
        self.ops.append(op^)

    def copy_buffer_to_texture(
        mut self,
        mut dev: NoopDevice,
        source: TexelCopyBufferInfo,
        destination: TexelCopyTextureInfo,
        copy_size: Extent3d,
    ):
        if not self.ensure_unlocked(dev, "copy_buffer_to_texture"):
            return
        var op = RecordedOp(OpKind.CopyBufferToTexture)
        op.src = source.buffer
        op.layout = source.layout
        op.dst = destination.texture
        op.dst_mip = destination.mip_level
        op.dst_origin = destination.origin
        op.extent = copy_size
        self.ops.append(op^)

    def copy_texture_to_buffer(
        mut self,
        mut dev: NoopDevice,
        source: TexelCopyTextureInfo,
        destination: TexelCopyBufferInfo,
        copy_size: Extent3d,
    ):
        if not self.ensure_unlocked(dev, "copy_texture_to_buffer"):
            return
        var op = RecordedOp(OpKind.CopyTextureToBuffer)
        op.src = source.texture
        op.src_mip = source.mip_level
        op.src_origin = source.origin
        op.dst = destination.buffer
        op.layout = destination.layout
        op.extent = copy_size
        self.ops.append(op^)

    def copy_texture_to_texture(
        mut self,
        mut dev: NoopDevice,
        source: TexelCopyTextureInfo,
        destination: TexelCopyTextureInfo,
        copy_size: Extent3d,
    ):
        if not self.ensure_unlocked(dev, "copy_texture_to_texture"):
            return
        var op = RecordedOp(OpKind.CopyTextureToTexture)
        op.src = source.texture
        op.src_mip = source.mip_level
        op.src_origin = source.origin
        op.dst = destination.texture
        op.dst_mip = destination.mip_level
        op.dst_origin = destination.origin
        op.extent = copy_size
        self.ops.append(op^)

    def clear_buffer(mut self, mut dev: NoopDevice, buffer: Int, offset: UInt64, size: Optional[UInt64]):
        if not self.ensure_unlocked(dev, "clear_buffer"):
            return
        var len: UInt64
        if size:
            len = size.value()
        else:
            var s = dev.buffers[buffer].size
            len = s - offset if s > offset else 0
        var op = RecordedOp(OpKind.ClearBuffer)
        op.dst = buffer
        op.dst_offset = offset
        op.size = len
        self.ops.append(op^)

    def clear_texture(mut self, mut dev: NoopDevice, texture: Int, range: ImageSubresourceRange):
        if not self.ensure_unlocked(dev, "clear_texture"):
            return
        var op = RecordedOp(OpKind.ClearTexture)
        op.dst = texture
        op.range = range
        self.ops.append(op^)

    def map_buffer_on_submit(
        mut self, mut dev: NoopDevice, buffer: Int, mode: MapMode, start: UInt64, end: UInt64, token: Int
    ) raises:
        _ = resolve_bounds(Optional[UInt64](start), Optional[UInt64](end), dev.buffers[buffer].size)
        var op = RecordedOp(OpKind.MapOnSubmit)
        op.dst = buffer
        op.mode = mode
        op.src_offset = start
        op.size = end
        op.token = token
        self.ops.append(op^)

    def on_submitted_work_done(mut self, token: Int):
        self.work_done.append(token)

    def begin_render_pass(mut self, mut dev: NoopDevice, var color_views: List[Int]) -> NoopRenderPass:
        var acquired = not self.active_pass
        if acquired:
            self.active_pass = True
        else:
            dev.hub.report_validation(
                "CommandEncoder::begin_render_pass: another pass is already active on this encoder"
            )
        var colors = List[Optional[Tuple[TextureFormat, UInt32]]]()
        for i in range(len(color_views)):
            ref v = dev.views[color_views[i]]
            colors.append(
                Optional[Tuple[TextureFormat, UInt32]]((v.format.copy(), dev.textures[v.texture].sample_count))
            )
        var context = PassContext.from_attachments(len(color_views), colors, None, None)
        return NoopRenderPass(acquired, color_views^, context^)

    def end_render_pass(mut self, var pass_: NoopRenderPass):
        """`Drop` of `NoopRenderPass`."""
        if pass_.acquired:
            self.active_pass = False
            self.pass_count += 1
            self.draw_count += pass_.draws

    def begin_compute_pass(mut self, mut dev: NoopDevice) -> NoopComputePass:
        var acquired = not self.active_pass
        if acquired:
            self.active_pass = True
        else:
            dev.hub.report_validation(
                "CommandEncoder::begin_compute_pass: another pass is already active on this encoder"
            )
        return NoopComputePass(acquired)

    def end_compute_pass(mut self, pass_: NoopComputePass):
        if pass_.acquired:
            self.active_pass = False

    def finish(mut self, mut dev: NoopDevice) -> NoopCommandBuffer:
        var cb = NoopCommandBuffer()
        if not self.ensure_unlocked(dev, "finish"):
            return cb^
        cb.pass_count = self.pass_count
        cb.draw_count = self.draw_count
        cb.ops = self.ops.copy()
        cb.work_done = self.work_done.copy()
        return cb^



# -- mipmap cache storage (logic in gpu_mipmap_cache.mojo) ----------------------------------
struct DownsampleCore(Copyable):
    var id: UInt64
    var shader: Int
    var sampler: Int
    var bind_group_layout: Int
    var pipeline_layout: Int

    def __init__(out self, id: UInt64, shader: Int, sampler: Int, bgl: Int, layout: Int):
        self.id = id
        self.shader = shader
        self.sampler = sampler
        self.bind_group_layout = bgl
        self.pipeline_layout = layout


struct DownsampleCache(Copyable):
    var core: DownsampleCore
    var pipelines: List[Tuple[TextureFormat, Int]]

    def __init__(out self, var core: DownsampleCore):
        self.core = core^
        self.pipelines = List[Tuple[TextureFormat, Int]]()


struct DeviceMipmapCache(Copyable):
    var destroyed: Bool
    var epoch: UInt64
    var entry: Optional[DownsampleCache]
    var next_cache_id: UInt64

    def __init__(out self):
        self.destroyed = False
        self.epoch = 0
        self.entry = None
        self.next_cache_id = 1


# -- device ---------------------------------------------------------------------------------
struct NoopDevice(Copyable, PollTarget):
    var key: DeviceKey
    var hub: ErrorHub
    var features: Features
    var limits: Limits
    var adapter_info: AdapterInfo
    var buffers: List[BufState]
    var textures: List[TexState]
    var views: List[ViewState]
    var samplers: List[Bool]
    var bind_group_layouts: List[Bool]
    var bind_groups: List[Bool]
    var pipeline_layouts: List[Bool]
    var shader_modules: List[Bool]
    var render_pipelines: List[TextureFormat]
    var render_pipeline_live: List[Bool]
    var compute_pipelines: List[Bool]
    var query_sets: List[Bool]
    var n_buffers: Int
    var n_textures: Int
    var n_texture_views: Int
    var n_samplers: Int
    var n_bind_group_layouts: Int
    var n_bind_groups: Int
    var n_pipeline_layouts: Int
    var n_shader_modules: Int
    var n_render_pipelines: Int
    var n_compute_pipelines: Int
    var n_query_sets: Int
    var next_encoder_id: UInt64
    var next_submission: UInt64
    var last_submission: UInt64
    var pending: List[PendingCb]
    var fired: List[FiredCallback]
    var mipmap_cache: DeviceMipmapCache

    def __init__(
        out self,
        key: DeviceKey,
        features: Features,
        var limits: Limits,
        var adapter_info: AdapterInfo,
    ):
        self.key = key
        self.hub = ErrorHub()
        self.features = features
        self.limits = limits^
        self.adapter_info = adapter_info^
        self.buffers = List[BufState]()
        self.textures = List[TexState]()
        self.views = List[ViewState]()
        self.samplers = List[Bool]()
        self.bind_group_layouts = List[Bool]()
        self.bind_groups = List[Bool]()
        self.pipeline_layouts = List[Bool]()
        self.shader_modules = List[Bool]()
        self.render_pipelines = List[TextureFormat]()
        self.render_pipeline_live = List[Bool]()
        self.compute_pipelines = List[Bool]()
        self.query_sets = List[Bool]()
        self.n_buffers = 0
        self.n_textures = 0
        self.n_texture_views = 0
        self.n_samplers = 0
        self.n_bind_group_layouts = 0
        self.n_bind_groups = 0
        self.n_pipeline_layouts = 0
        self.n_shader_modules = 0
        self.n_render_pipelines = 0
        self.n_compute_pipelines = 0
        self.n_query_sets = 0
        self.next_encoder_id = 1
        self.next_submission = 0
        self.last_submission = 0
        self.pending = List[PendingCb]()
        self.fired = List[FiredCallback]()
        self.mipmap_cache = DeviceMipmapCache()

    # --- status ---
    def is_lost(self) -> Bool:
        return self.hub.is_lost()

    def error_gen(self) -> UInt64:
        return self.hub.error_gen()

    def push_error_scope(mut self, filter: ErrorFilter) -> UInt64:
        return self.hub.push_error_scope(filter)

    def pop_error_scope(mut self, id: UInt64) raises -> Optional[GpuError]:
        return self.hub.pop_error_scope(id)

    def take_fired(mut self) -> List[FiredCallback]:
        var out = self.fired.copy()
        self.fired = List[FiredCallback]()
        return out^

    def current_submission(self) -> UInt64:
        return self.last_submission

    # --- callbacks ---
    def enqueue_callback_at(mut self, var cb: PendingCb):
        var at = cb.at
        var n = len(self.pending)
        if n > 0 and self.pending[n - 1].at > at:
            var pos = 0
            var i = n - 1
            while i >= 0:
                if self.pending[i].at <= at:
                    pos = i + 1
                    break
                i -= 1
            self.pending.insert(pos, cb^)
        else:
            self.pending.append(cb^)

    def drain_callbacks_through(mut self, target: UInt64):
        var drained = List[PendingCb]()
        while len(self.pending) > 0 and self.pending[0].at <= target:
            drained.append(self.pending.pop(0))
        for i in range(len(drained)):
            ref cb = drained[i]
            if cb.is_map:
                var ok = self._complete_map(cb)
                self.fired.append(FiredCallback(cb.token, True, ok))
            else:
                self.fired.append(FiredCallback(cb.token, False, True))

    def _complete_map(mut self, cb: PendingCb) -> Bool:
        if cb.fail:
            return False
        ref b = self.buffers[cb.buffer]
        if (
            b.map_kind == MapKind.Pending
            and b.st_gen == cb.expected_gen
            and b.map_gen == cb.expected_gen
            and not b.destroyed
            and not self.hub.is_lost()
        ):
            b.map_kind = MapKind.Mapped
            b.st_gen = cb.expected_gen
            b.st_mode = cb.mode
            b.st_start = cb.start
            b.st_end = cb.end
            return True
        return False

    def destroy(mut self):
        self.hub.destroy()
        self.destroy_mipmap_cache()

    def destroy_mipmap_cache(mut self):
        self.mipmap_cache.destroyed = True
        self.mipmap_cache.epoch += 1
        self.take_cache_entry()

    def take_cache_entry(mut self):
        """Drops the cached entry, releasing its handles."""
        if self.mipmap_cache.entry:
            var e = self.mipmap_cache.entry.take()
            self.release_cache_entry(e)

    def release_cache_entry(mut self, e: DownsampleCache):
        self.release_shader_module(e.core.shader)
        self.release_sampler(e.core.sampler)
        self.release_bind_group_layout(e.core.bind_group_layout)
        self.release_pipeline_layout(e.core.pipeline_layout)
        for i in range(len(e.pipelines)):
            self.release_render_pipeline(e.pipelines[i][1])

    # --- PollTarget ---
    def is_removed(mut self) -> Bool:
        return self.hub.is_lost()

    def do_poll(mut self, kind: PollType) raises -> PollOutcome:
        return self.poll(kind)

    def poll(mut self, kind: PollType) -> PollOutcome:
        _ = self.hub.fire_pending_destroy_on_poll()
        var last = self.last_submission
        var target: UInt64
        var status: PollStatus
        if kind.is_wait_kind:
            if kind.submission_index:
                var idx = kind.submission_index.value()
                if idx.index > last:
                    return PollOutcome(PollError.WrongSubmissionIndex(idx.index, last))
                target = idx.index
            else:
                target = last
            status = PollStatus.WaitSucceeded
        else:
            target = last
            status = PollStatus.QueueEmpty
        self.drain_callbacks_through(target)
        return PollOutcome(status)

    def get_internal_counters(self) -> InternalCounters:
        var c = InternalCounters()
        c.hal.buffers.set(self.n_buffers)
        c.hal.textures.set(self.n_textures)
        c.hal.texture_views.set(self.n_texture_views)
        c.hal.bind_groups.set(self.n_bind_groups)
        c.hal.bind_group_layouts.set(self.n_bind_group_layouts)
        c.hal.render_pipelines.set(self.n_render_pipelines)
        c.hal.compute_pipelines.set(self.n_compute_pipelines)
        c.hal.pipeline_layouts.set(self.n_pipeline_layouts)
        c.hal.samplers.set(self.n_samplers)
        c.hal.shader_modules.set(self.n_shader_modules)
        c.hal.query_sets.set(self.n_query_sets)
        return c^

    # --- buffers ---
    def create_buffer(mut self, desc: BufferDescriptor) -> Int:
        var name = desc.label.copy()
        if name.byte_length() == 0:
            name = "buffer"
        var maxsz = self.limits.max_buffer_size
        var verr = Optional[String]()
        if desc.usage.is_empty():
            verr = Optional[String](name + ": buffer usage must not be empty")
        elif not BufferUsages.all().contains(desc.usage):
            verr = Optional[String](name + ": buffer usage contains unknown flags")
        elif desc.usage.contains(BufferUsages.MAP_READ | BufferUsages.MAP_WRITE):
            verr = Optional[String](name + ": buffer usage must not combine MAP_READ and MAP_WRITE")
        elif desc.size > maxsz:
            verr = Optional[String](
                name + ": buffer size " + String(desc.size) + " exceeds max_buffer_size (" + String(maxsz) + ")"
            )
        elif desc.mapped_at_creation and desc.size % COPY_BUFFER_ALIGNMENT != 0:
            verr = Optional[String](
                name + ": mapped_at_creation buffer size " + String(desc.size) + " must be a multiple of " + String(COPY_BUFFER_ALIGNMENT)
            )
        var st = BufState(desc.size, desc.usage)
        if verr:
            self.hub.report_validation(verr.value())
        elif desc.size > UInt64(Int.max):
            self.hub.report_oom(String("NoopBuffer: failed to allocate ") + String(desc.size) + " bytes")
        else:
            st.data = List[UInt8](length=Int(desc.size), fill=0)
            st.valid = True
        if st.valid and desc.mapped_at_creation:
            st.map_kind = MapKind.Mapped
            st.st_gen = 1
            st.st_mode = MapMode.Write
            st.st_start = 0
            st.st_end = desc.size
            st.map_gen = 1
        self.buffers.append(st^)
        self.n_buffers += 1
        return len(self.buffers) - 1

    def release_buffer(mut self, id: Int):
        if self.buffers[id].released:
            return
        self.buffers[id].released = True
        self.buffers[id].destroyed = True
        self.buffers[id].data = List[UInt8]()
        self.n_buffers -= 1

    def buffer_is_valid(self, id: Int) -> Bool:
        return self.buffers[id].valid

    def buffer_slice(self, id: Int, start: Optional[UInt64], end: Optional[UInt64]) raises -> BufferSlice:
        var r = resolve_bounds(start, end, self.buffers[id].size)
        return BufferSlice(id, r[0], r[1] - r[0])

    def buffer_slice_all(self, id: Int) -> BufferSlice:
        return BufferSlice(id, 0, self.buffers[id].size)

    def allocated_capacity(self, id: Int) -> Int:
        return len(self.buffers[id].data)

    def unmap(mut self, id: Int):
        ref b = self.buffers[id]
        b.map_gen += 1
        b.map_kind = MapKind.Unmapped

    def buffer_destroy(mut self, id: Int):
        ref b = self.buffers[id]
        b.destroyed = True
        b.map_gen += 1
        b.map_kind = MapKind.Unmapped
        b.data = List[UInt8]()

    def write_bytes(mut self, id: Int, offset: UInt64, src: List[UInt8]):
        ref b = self.buffers[id]
        if b.destroyed or len(src) == 0:
            return
        var end = cadd(offset, UInt64(len(src)))
        if not end:
            return
        if end.value() <= UInt64(len(b.data)):
            var s = Int(offset)
            for i in range(len(src)):
                b.data[s + i] = src[i]

    def clear_bytes(mut self, id: Int, offset: UInt64, size: UInt64):
        ref b = self.buffers[id]
        if b.destroyed or size == 0:
            return
        var end = cadd(offset, size)
        if not end:
            return
        if end.value() <= UInt64(len(b.data)):
            for i in range(Int(offset), Int(end.value())):
                b.data[i] = 0

    def map_async(mut self, slice: BufferSlice, mode: MapMode, token: Int):
        self.map_async_at(slice, self.current_submission(), mode, token)

    def map_async_at(mut self, slice: BufferSlice, at: UInt64, mode: MapMode, token: Int):
        var cb = PendingCb(at, True, token)
        cb.buffer = slice.buffer
        cb.mode = mode
        var start = slice.offset
        var end_o = cadd(slice.offset, slice.size)
        var end = UInt64.max if not end_o else end_o.value()
        cb.start = start
        cb.end = end
        var invalid = (
            not self.buffers[slice.buffer].valid
            or self.buffers[slice.buffer].destroyed
            or self.hub.is_destroyed_or_lost()
            or end > self.buffers[slice.buffer].size
        )
        if invalid:
            cb.fail = True
            self.enqueue_callback_at(cb^)
            return
        if self.buffers[slice.buffer].map_kind != MapKind.Unmapped:
            cb.fail = True
            self.enqueue_callback_at(cb^)
            return
        ref b = self.buffers[slice.buffer]
        b.map_gen += 1
        var generation = b.map_gen
        b.map_kind = MapKind.Pending
        b.st_gen = generation
        b.st_mode = mode
        b.st_start = start
        b.st_end = end
        cb.expected_gen = generation
        self.enqueue_callback_at(cb^)

    def get_mapped_range(self, slice: BufferSlice) raises -> List[UInt8]:
        var end_o = cadd(slice.offset, slice.size)
        if not end_o:
            raise Error("buffer range overflow")
        var end = end_o.value()
        ref b = self.buffers[slice.buffer]
        if not (b.map_kind == MapKind.Mapped and slice.offset >= b.st_start and end <= b.st_end):
            raise Error("buffer is not mapped for requested range")
        if end > UInt64(len(b.data)):
            raise Error("mapped range out of bounds")
        var out = List[UInt8]()
        for i in range(Int(slice.offset), Int(end)):
            out.append(b.data[i])
        return out^

    def get_mapped_range_mut(self, slice: BufferSlice) raises -> MappedViewMut:
        var end_o = cadd(slice.offset, slice.size)
        if not end_o:
            raise Error("buffer range overflow")
        var end = end_o.value()
        ref b = self.buffers[slice.buffer]
        if not (
            b.map_kind == MapKind.Mapped
            and b.st_mode == MapMode.Write
            and slice.offset >= b.st_start
            and end <= b.st_end
        ):
            raise Error("buffer is not write-mapped for requested range")
        if end > UInt64(len(b.data)):
            raise Error("mapped range out of bounds")
        var bytes = List[UInt8]()
        for i in range(Int(slice.offset), Int(end)):
            bytes.append(b.data[i])
        return MappedViewMut(slice.buffer, b.st_gen, Int(slice.offset), bytes^)

    def drop_view_mut(mut self, view: MappedViewMut):
        """`Drop for NoopBufferViewMut`."""
        ref b = self.buffers[view.buffer]
        if b.destroyed or b.map_gen != view.generation:
            return
        var end = view.offset + len(view.bytes)
        var s64 = UInt64(view.offset)
        var e64 = UInt64(end)
        var active = (
            b.map_kind == MapKind.Mapped
            and b.st_gen == view.generation
            and b.st_mode == MapMode.Write
            and s64 >= b.st_start
            and e64 <= b.st_end
        )
        if not active:
            return
        if end <= len(b.data):
            for i in range(len(view.bytes)):
                b.data[view.offset + i] = view.bytes[i]

    def create_buffer_init(mut self, label: String, contents: List[UInt8], usage: BufferUsages) raises -> Int:
        var len_ = UInt64(len(contents))
        var padded = (len_ + 3) & ~UInt64(3)
        var id = self.create_buffer(BufferDescriptor(label, padded, usage, True))
        if not self.buffers[id].valid:
            return id
        if padded > 0:
            try:
                var view = self.get_mapped_range_mut(BufferSlice(id, 0, padded))
                for i in range(len(contents)):
                    view.bytes[i] = contents[i]
                for i in range(len(contents), len(view.bytes)):
                    view.bytes[i] = 0
                self.drop_view_mut(view)
            except:
                pass
        self.unmap(id)
        return id

    # --- queue helpers ---
    def write_buffer_with(self, buffer: Int, offset: UInt64, size: UInt64) -> Optional[QueueWriteView]:
        if not self.buffers[buffer].valid or self.buffers[buffer].destroyed:
            return None
        if size > UInt64(Int.max):
            return None
        var end = cadd(offset, size)
        if not end or end.value() > self.buffers[buffer].size:
            return None
        return Optional[QueueWriteView](QueueWriteView(buffer, offset, Int(size)))

    def drop_write_view(mut self, view: QueueWriteView):
        self.write_bytes(view.buffer, view.offset, view.bytes)

    # --- textures ---
    def create_texture(mut self, desc: TextureDescriptor) -> Int:
        self.textures.append(TexState(desc))
        self.n_textures += 1
        return len(self.textures) - 1

    def release_texture(mut self, id: Int):
        if self.textures[id].released:
            return
        self.textures[id].released = True
        self.textures[id].destroyed = True
        self.n_textures -= 1

    def texture_destroy(mut self, id: Int):
        ref t = self.textures[id]
        t.destroyed = True
        for i in range(len(t.mips)):
            t.mips[i] = List[UInt8]()

    def allocated_mip_capacity(self, id: Int) -> Int:
        var n = 0
        for i in range(len(self.textures[id].mips)):
            n += len(self.textures[id].mips[i])
        return n

    def create_view(mut self, texture: Int, desc: TextureViewDescriptor) -> Int:
        ref t = self.textures[texture]
        var format = desc.format.value().copy() if desc.format else t.format.copy()
        var dimension: TextureViewDimension
        if desc.dimension:
            dimension = desc.dimension.value()
        else:
            match t.dimension:
                case TextureDimension.D1:
                    dimension = TextureViewDimension.D1
                case TextureDimension.D2:
                    if t.size.depth_or_array_layers > 1:
                        dimension = TextureViewDimension.D2Array
                    else:
                        dimension = TextureViewDimension.D2
                case TextureDimension.D3:
                    dimension = TextureViewDimension.D3
        var mips = desc.mip_level_count.or_else(t.mip_level_count - desc.base_mip_level if t.mip_level_count > desc.base_mip_level else 0)
        var layers = desc.array_layer_count.or_else(
            t.size.depth_or_array_layers - desc.base_array_layer if t.size.depth_or_array_layers > desc.base_array_layer else 0
        )
        self.views.append(ViewState(texture, format, dimension, desc.base_mip_level, mips, desc.base_array_layer, layers))
        self.n_texture_views += 1
        return len(self.views) - 1

    def release_view(mut self, id: Int):
        if self.views[id].released:
            return
        self.views[id].released = True
        self.n_texture_views -= 1

    def mip_layout(self, tex: Int, mip: UInt32) -> MipLayoutR:
        ref t = self.textures[tex]
        if t.destroyed or mip >= t.mip_level_count or mip >= 32:
            return MipLayoutR(CopyErr(CopyKind.Skip))
        var bcs = t.format.block_copy_size(None)
        if not bcs:
            return MipLayoutR(CopyErr(CopyKind.Skip))
        var block_bytes = UInt64(bcs.value())
        var bd = t.format.block_dimensions()
        var block_w = bd[0]
        var block_h = bd[1]
        if block_w == 0 or block_h == 0 or block_bytes == 0:
            return MipLayoutR(CopyErr(CopyKind.Skip))
        var extent = t.size.mip_level_size(mip, t.dimension)
        var wb = (UInt64(extent.width) + UInt64(block_w) - 1) // UInt64(block_w)
        var hb = (UInt64(extent.height) + UInt64(block_h) - 1) // UInt64(block_h)
        var depth = UInt64(extent.depth_or_array_layers)
        var overflow = CopyErr(CopyKind.Oom, "mip plane size exceeds host address space")
        var row_bytes = cmul(wb, block_bytes)
        if not row_bytes:
            return MipLayoutR(overflow)
        var slice_bytes = cmul(row_bytes.value(), hb)
        if not slice_bytes:
            return MipLayoutR(overflow)
        var total = cmul(slice_bytes.value(), depth)
        if not total:
            return MipLayoutR(overflow)
        return MipLayoutR(
            MipLayout(block_w, block_h, block_bytes, extent, row_bytes.value(), slice_bytes.value(), total.value())
        )

    def write_texels_inner(
        mut self,
        tex: Int,
        mip: UInt32,
        origin: Origin3d,
        data: List[UInt8],
        layout: TexelCopyBufferLayout,
        size: Extent3d,
    ) -> CopyErr:
        var mlr = self.mip_layout(tex, mip)
        if not mlr.err.is_ok():
            return mlr.err
        var rr = make_region(mlr.ml, origin, size)
        if not rr.err.is_ok():
            return rr.err
        var blr = make_buffer_layout(layout, rr.reg)
        if not blr.err.is_ok():
            return blr.err
        if not check_buf_len(blr.bl, rr.reg, len(data)):
            return CopyErr(CopyKind.Skip)
        if Int(mip) >= len(self.textures[tex].mips):
            return CopyErr(CopyKind.Skip)
        if self.textures[tex].destroyed:
            return CopyErr(CopyKind.Skip)
        var ml = mlr.ml
        var reg = rr.reg
        var bl = blr.bl
        ref plane = self.textures[tex].mips[Int(mip)]
        var ae = ensure_allocated(plane, ml.total_bytes)
        if not ae.is_ok():
            return ae
        for dz in range(reg.depth):
            for dy in range(reg.height_blocks):
                var src_off = Int(bl.offset + dz * bl.slice_stride + dy * bl.row_stride)
                var dst_o = row_offset(ml, reg.bx, reg.by + dy, reg.z0 + dz)
                if not dst_o:
                    return CopyErr(CopyKind.Skip)
                var dst_end = cadd(dst_o.value(), reg.copy_row_bytes)
                if not dst_end:
                    return CopyErr(CopyKind.Skip)
                if dst_end.value() <= UInt64(len(plane)):
                    var d = Int(dst_o.value())
                    for k in range(Int(reg.copy_row_bytes)):
                        plane[d + k] = data[src_off + k]
        return CopyErr()

    def report_copy_error(mut self, op: String, err: CopyErr):
        if err.kind == CopyKind.Validation:
            self.hub.report_validation(String("NoopTexture::") + op + ": " + err.msg)
        elif err.kind == CopyKind.Oom:
            self.hub.report_oom(String("NoopTexture::") + op + ": " + err.msg)

    def write_texels(
        mut self,
        tex: Int,
        mip: UInt32,
        origin: Origin3d,
        data: List[UInt8],
        layout: TexelCopyBufferLayout,
        size: Extent3d,
    ):
        var e = self.write_texels_inner(tex, mip, origin, data, layout, size)
        self.report_copy_error("write_texture", e)

    def copy_from_buffer(
        mut self, tex: Int, src: Int, layout: TexelCopyBufferLayout, mip: UInt32, origin: Origin3d, size: Extent3d
    ) -> CopyErr:
        if not self.buffers[src].valid or self.buffers[src].destroyed:
            return CopyErr(CopyKind.Skip)
        var mlr = self.mip_layout(tex, mip)
        if not mlr.err.is_ok():
            return mlr.err
        var rr = make_region(mlr.ml, origin, size)
        if not rr.err.is_ok():
            return rr.err
        var blr = make_buffer_layout(layout, rr.reg)
        if not blr.err.is_ok():
            return blr.err
        var packed = pack_buf_rows(self.buffers[src].data, blr.bl, rr.reg)
        if not packed.err.is_ok():
            return packed.err
        if Int(mip) >= len(self.textures[tex].mips):
            return CopyErr(CopyKind.Skip)
        if self.textures[tex].destroyed:
            return CopyErr(CopyKind.Skip)
        ref plane = self.textures[tex].mips[Int(mip)]
        var ae = ensure_allocated(plane, mlr.ml.total_bytes)
        if not ae.is_ok():
            return ae
        unpack_tex_rows(plane, mlr.ml, rr.reg, packed.bytes)
        return CopyErr()

    def copy_to_buffer(
        mut self, tex: Int, mip: UInt32, origin: Origin3d, dst: Int, layout: TexelCopyBufferLayout, size: Extent3d
    ) -> CopyErr:
        if not self.buffers[dst].valid or self.buffers[dst].destroyed:
            return CopyErr(CopyKind.Skip)
        var mlr = self.mip_layout(tex, mip)
        if not mlr.err.is_ok():
            return mlr.err
        var rr = make_region(mlr.ml, origin, size)
        if not rr.err.is_ok():
            return rr.err
        var blr = make_buffer_layout(layout, rr.reg)
        if not blr.err.is_ok():
            return blr.err
        if Int(mip) >= len(self.textures[tex].mips):
            return CopyErr(CopyKind.Skip)
        if self.textures[tex].destroyed:
            return CopyErr(CopyKind.Skip)
        var have_data = len(self.textures[tex].mips[Int(mip)]) > 0
        var packed = PackR(List[UInt8]())
        if have_data:
            packed = pack_tex_rows(self.textures[tex].mips[Int(mip)], mlr.ml, rr.reg)
            if not packed.err.is_ok():
                return packed.err
        ref dstb = self.buffers[dst]
        if dstb.destroyed or not check_buf_len(blr.bl, rr.reg, len(dstb.data)):
            return CopyErr(CopyKind.Skip)
        var cursor = 0
        var reg = rr.reg
        var bl = blr.bl
        for dz in range(reg.depth):
            for dy in range(reg.height_blocks):
                var off = Int(bl.offset + dz * bl.slice_stride + dy * bl.row_stride)
                for k in range(Int(reg.copy_row_bytes)):
                    if have_data:
                        dstb.data[off + k] = packed.bytes[cursor + k]
                    else:
                        dstb.data[off + k] = 0
                if have_data:
                    cursor += Int(reg.copy_row_bytes)
        return CopyErr()

    def copy_to_texture(
        mut self,
        src: Int,
        src_mip: UInt32,
        src_origin: Origin3d,
        dst: Int,
        dst_mip: UInt32,
        dst_origin: Origin3d,
        size: Extent3d,
    ) -> CopyErr:
        var smr = self.mip_layout(src, src_mip)
        if not smr.err.is_ok():
            return smr.err
        var dmr = self.mip_layout(dst, dst_mip)
        if not dmr.err.is_ok():
            return dmr.err
        var sreg = make_region(smr.ml, src_origin, size)
        if not sreg.err.is_ok():
            return sreg.err
        var dreg = make_region(dmr.ml, dst_origin, size)
        if not dreg.err.is_ok():
            return dreg.err
        if (
            sreg.reg.copy_row_bytes != dreg.reg.copy_row_bytes
            or sreg.reg.height_blocks != dreg.reg.height_blocks
            or sreg.reg.depth != dreg.reg.depth
        ):
            return CopyErr(CopyKind.Skip)
        if Int(src_mip) >= len(self.textures[src].mips) or Int(dst_mip) >= len(self.textures[dst].mips):
            return CopyErr(CopyKind.Skip)
        if self.textures[src].destroyed:
            return CopyErr(CopyKind.Skip)
        var have = len(self.textures[src].mips[Int(src_mip)]) > 0
        var packed = PackR(List[UInt8]())
        if have:
            packed = pack_tex_rows(self.textures[src].mips[Int(src_mip)], smr.ml, sreg.reg)
            if not packed.err.is_ok():
                return packed.err
        if self.textures[dst].destroyed:
            return CopyErr(CopyKind.Skip)
        ref dplane = self.textures[dst].mips[Int(dst_mip)]
        if have:
            var ae = ensure_allocated(dplane, dmr.ml.total_bytes)
            if not ae.is_ok():
                return ae
            unpack_tex_rows(dplane, dmr.ml, dreg.reg, packed.bytes)
        elif len(dplane) > 0:
            zero_tex_rows(dplane, dmr.ml, dreg.reg)
        return CopyErr()

    def clear_subresources(mut self, tex: Int, range_: ImageSubresourceRange):
        if self.textures[tex].destroyed:
            return
        var mips = range_.mip_range(self.textures[tex].mip_level_count)
        var mip_end = min(mips[1], UInt32(len(self.textures[tex].mips)))
        for mip in range(mips[0], mip_end):
            var mlr = self.mip_layout(tex, mip)
            if not mlr.err.is_ok():
                continue
            ref plane = self.textures[tex].mips[Int(mip)]
            if self.textures[tex].destroyed or len(plane) == 0:
                continue
            if self.textures[tex].dimension == TextureDimension.D3:
                for i in range(len(plane)):
                    plane[i] = 0
                continue
            var ml = mlr.ml
            var layers = range_.layer_range(ml.extent.depth_or_array_layers)
            var layer_end = min(layers[1], ml.extent.depth_or_array_layers)
            if layers[0] == 0 and layer_end == ml.extent.depth_or_array_layers:
                for i in range(len(plane)):
                    plane[i] = 0
                continue
            for layer in range(layers[0], layer_end):
                var off = cmul(UInt64(layer), ml.slice_bytes)
                if not off:
                    break
                var end = cadd(off.value(), ml.slice_bytes)
                if not end:
                    break
                if end.value() <= UInt64(len(plane)):
                    for i in range(Int(off.value()), Int(end.value())):
                        plane[i] = 0

    # --- misc resources ---
    def create_sampler(mut self) -> Int:
        self.samplers.append(True)
        self.n_samplers += 1
        return len(self.samplers) - 1

    def release_sampler(mut self, id: Int):
        if self.samplers[id]:
            self.samplers[id] = False
            self.n_samplers -= 1

    def create_bind_group_layout(mut self) -> Int:
        self.bind_group_layouts.append(True)
        self.n_bind_group_layouts += 1
        return len(self.bind_group_layouts) - 1

    def release_bind_group_layout(mut self, id: Int):
        if self.bind_group_layouts[id]:
            self.bind_group_layouts[id] = False
            self.n_bind_group_layouts -= 1

    def create_bind_group(mut self) -> Int:
        self.bind_groups.append(True)
        self.n_bind_groups += 1
        return len(self.bind_groups) - 1

    def release_bind_group(mut self, id: Int):
        if self.bind_groups[id]:
            self.bind_groups[id] = False
            self.n_bind_groups -= 1

    def create_pipeline_layout(mut self) -> Int:
        self.pipeline_layouts.append(True)
        self.n_pipeline_layouts += 1
        return len(self.pipeline_layouts) - 1

    def release_pipeline_layout(mut self, id: Int):
        if self.pipeline_layouts[id]:
            self.pipeline_layouts[id] = False
            self.n_pipeline_layouts -= 1

    def create_shader_module(mut self) -> Int:
        self.shader_modules.append(True)
        self.n_shader_modules += 1
        return len(self.shader_modules) - 1

    def release_shader_module(mut self, id: Int):
        if self.shader_modules[id]:
            self.shader_modules[id] = False
            self.n_shader_modules -= 1

    def create_render_pipeline(mut self, target_format: TextureFormat) -> Int:
        self.render_pipelines.append(target_format.copy())
        self.render_pipeline_live.append(True)
        self.n_render_pipelines += 1
        return len(self.render_pipelines) - 1

    def release_render_pipeline(mut self, id: Int):
        if self.render_pipeline_live[id]:
            self.render_pipeline_live[id] = False
            self.n_render_pipelines -= 1

    def create_compute_pipeline(mut self) -> Int:
        self.compute_pipelines.append(True)
        self.n_compute_pipelines += 1
        return len(self.compute_pipelines) - 1

    def create_query_set(mut self) -> Int:
        self.query_sets.append(True)
        self.n_query_sets += 1
        return len(self.query_sets) - 1

    def create_command_encoder(mut self) -> NoopCommandEncoder:
        var id = self.next_encoder_id
        self.next_encoder_id += 1
        return NoopCommandEncoder(id)


# -- queue ----------------------------------------------------------------------------------
struct NoopQueue(Copyable, ImplicitlyCopyable):
    def __init__(out self):
        pass

    def write_buffer(self, mut dev: NoopDevice, buffer: Int, offset: UInt64, data: List[UInt8]):
        dev.write_bytes(buffer, offset, data)

    def write_texture(
        self,
        mut dev: NoopDevice,
        texture: TexelCopyTextureInfo,
        data: List[UInt8],
        layout: TexelCopyBufferLayout,
        size: Extent3d,
    ):
        dev.write_texels(texture.texture, texture.mip_level, texture.origin, data, layout, size)

    def submit(self, mut dev: NoopDevice, var batch: List[NoopCommandBuffer]) -> SubmissionIndex:
        if len(batch) == 0:
            return SubmissionIndex.new(dev.last_submission)
        dev.next_submission += 1
        var idx = dev.next_submission
        var deferred_maps = List[RecordedOp]()
        var work_done = List[Int]()
        var deferred_errors = List[Tuple[String, CopyErr]]()
        for c in range(len(batch)):
            ref cb = batch[c]
            for o in range(len(cb.ops)):
                ref op = cb.ops[o]
                if op.kind == OpKind.CopyBuffer:
                    if (
                        not dev.buffers[op.src].valid
                        or not dev.buffers[op.dst].valid
                        or dev.buffers[op.src].destroyed
                        or dev.buffers[op.dst].destroyed
                    ):
                        continue
                    var end = cadd(op.src_offset, op.size)
                    if end and end.value() <= UInt64(len(dev.buffers[op.src].data)):
                        var bytes = List[UInt8]()
                        for i in range(Int(op.src_offset), Int(end.value())):
                            bytes.append(dev.buffers[op.src].data[i])
                        dev.write_bytes(op.dst, op.dst_offset, bytes)
                elif op.kind == OpKind.CopyBufferToTexture:
                    var e = dev.copy_from_buffer(op.dst, op.src, op.layout, op.dst_mip, op.dst_origin, op.extent)
                    if not e.is_ok():
                        deferred_errors.append(("copy_buffer_to_texture", e))
                elif op.kind == OpKind.CopyTextureToBuffer:
                    var e = dev.copy_to_buffer(op.src, op.src_mip, op.src_origin, op.dst, op.layout, op.extent)
                    if not e.is_ok():
                        deferred_errors.append(("copy_texture_to_buffer", e))
                elif op.kind == OpKind.CopyTextureToTexture:
                    var e = dev.copy_to_texture(
                        op.src, op.src_mip, op.src_origin, op.dst, op.dst_mip, op.dst_origin, op.extent
                    )
                    if not e.is_ok():
                        deferred_errors.append(("copy_texture_to_texture", e))
                elif op.kind == OpKind.ClearBuffer:
                    dev.clear_bytes(op.dst, op.dst_offset, op.size)
                elif op.kind == OpKind.ClearTexture:
                    dev.clear_subresources(op.dst, op.range)
                else:
                    deferred_maps.append(op.copy())
            for w in range(len(cb.work_done)):
                work_done.append(cb.work_done[w])
        for m in range(len(deferred_maps)):
            ref op = deferred_maps[m]
            dev.map_async_at(BufferSlice(op.dst, op.src_offset, op.size - op.src_offset), idx, op.mode, op.token)
        for w in range(len(work_done)):
            dev.enqueue_callback_at(PendingCb(idx, False, work_done[w]))
        dev.last_submission = idx
        for i in range(len(deferred_errors)):
            dev.report_copy_error(deferred_errors[i][0], deferred_errors[i][1])
        return SubmissionIndex.new(idx)

    def on_submitted_work_done(self, mut dev: NoopDevice, token: Int):
        dev.enqueue_callback_at(PendingCb(dev.current_submission(), False, token))

    def get_timestamp_period(self) -> Float32:
        return 1.0


# -- instance, adapter, surface -------------------------------------------------------------
struct NoopSurface(Copyable, ImplicitlyCopyable):
    var id: Int

    def __init__(out self, id: Int):
        self.id = id

    def get_capabilities(self) -> SurfaceCapabilities:
        var c = SurfaceCapabilities()
        c.alpha_modes = List[CompositeAlphaMode]()
        c.usages = TextureUsages.empty()
        return c^

    def configure(self, mut dev: NoopDevice, config: SurfaceConfiguration):
        """Refuses configuration with a validation error on a live device; silent on a destroyed or
        lost device so the later poll delivers `DeviceLostReason::Destroyed`."""
        if dev.hub.is_destroyed_or_lost():
            return
        dev.hub.report_validation("In Surface::configure: noop surface does not support presentation")

    def get_current_texture(self) -> SurfaceStatus:
        return SurfaceStatus.Validation

    def display_hdr_info(self) -> DisplayHdrInfo:
        return DisplayHdrInfo()


struct NoopAdapter(Copyable):
    var info: AdapterInfo
    var features: Features
    var limits: Limits

    def __init__(out self, opts: NoopBackendOptions):
        var di = opts.device_type.value() if opts.device_type else DeviceType.Cpu
        self.info = AdapterInfo(di, Backend.Noop)
        self.info.name = "Rune Noop Adapter"
        self.info.driver = "noop"
        self.info.subgroup_min_size = opts.subgroup_min_size.or_else(MINIMUM_SUBGROUP_MIN_SIZE)
        self.info.subgroup_max_size = opts.subgroup_max_size.or_else(MAXIMUM_SUBGROUP_MAX_SIZE)
        self.features = opts.features.or_else(Features.empty())
        if opts.limits:
            self.limits = opts.limits.value().copy()
        else:
            self.limits = Limits.defaults()

    def is_surface_supported(self, surface: NoopSurface) -> Bool:
        return False

    def get_texture_format_features(self, format: TextureFormat) -> TextureFormatFeatures:
        return format.guaranteed_format_features(self.features)

    def get_presentation_timestamp(self) -> PresentationTimestamp:
        return PresentationTimestamp.INVALID_TIMESTAMP

    def request_device(self, mut keys: DeviceKeySource, desc: DeviceDescriptor) -> NoopDevice:
        return NoopDevice(keys.next(), desc.required_features, desc.required_limits.copy(), self.info.copy())


struct AdapterResult(Copyable):
    var ok: Bool
    var adapter: NoopAdapter
    var err: RequestAdapterError

    def __init__(out self, var adapter: NoopAdapter):
        self.ok = True
        self.adapter = adapter^
        self.err = RequestAdapterError.EnvNotSet()

    def __init__(out self, var err: RequestAdapterError, opts: NoopBackendOptions):
        self.ok = False
        self.adapter = NoopAdapter(opts)
        self.err = err^


struct NoopInstance(Copyable):
    var id: DeviceKey
    var enabled: Bool
    var options: NoopBackendOptions
    var next_surface: Int

    def __init__(out self, mut keys: DeviceKeySource, desc: InstanceDescriptor):
        """Under `test-gpu-noop`: enabled iff `noop.enable` or `backends == NOOP`."""
        self.id = keys.next()
        self.enabled = desc.backend_options.noop.enable or desc.backends == Backends.NOOP
        self.options = desc.backend_options.noop.copy()
        self.next_surface = 0

    def enumerate_adapters(self, backends: Backends) -> List[NoopAdapter]:
        var out = List[NoopAdapter]()
        if self.enabled and backends.contains(Backends.NOOP):
            out.append(NoopAdapter(self.options))
        return out^

    def request_adapter(self, options: RequestAdapterOptions) -> AdapterResult:
        if not self.enabled:
            return AdapterResult(
                RequestAdapterError.NotFound(
                    Backends.empty(),
                    Backends.NOOP,
                    Backends.NOOP,
                    Backends.empty(),
                    Backends.empty(),
                    Backends.empty(),
                ),
                self.options,
            )
        return AdapterResult(NoopAdapter(self.options))

    def create_surface(mut self) -> NoopSurface:
        self.next_surface += 1
        return NoopSurface(self.next_surface)

    def poll_all(self, force_wait: Bool) -> Bool:
        return True
