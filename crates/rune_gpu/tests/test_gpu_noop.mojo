# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/noop/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# (also the `submit_iter_drop_tests` module at the end of noop/mod.rs)
from std.testing import assert_equal, assert_true, assert_false, assert_raises, TestSuite

from rune_core.gpu_adapter_info import Backend
from rune_gpu.gpu_health import poll, removed
from rune_gpu.gpu_flags import Backends, BufferUsages, TextureUsages
from rune_gpu.gpu_format import Extent3d, TextureAspect, TextureDimension, TextureFormat
from rune_gpu.gpu_limits import Limits
from rune_gpu.gpu_noop import *
from rune_gpu.gpu_surface import CompositeAlphaMode, PresentMode, SurfaceConfiguration, SurfaceStatus
from rune_gpu.gpu_texture import (
    ImageSubresourceRange,
    TexelCopyBufferInfo,
    TexelCopyBufferLayout,
    TexelCopyTextureInfo,
    TextureDescriptor,
    TextureViewDescriptor,
)
from rune_gpu.gpu_types import (
    BufferDescriptor,
    DeviceDescriptor,
    DeviceKeySource,
    DeviceLostReason,
    ErrorFilter,
    InstanceDescriptor,
    MapMode,
    NativeOrNoop,
    Origin3d,
    PollError,
    PollStatus,
    PollType,
    RequestAdapterOptions,
    SubmissionIndex,
    selects_noop,
)


def enabled_instance(mut keys: DeviceKeySource) -> NoopInstance:
    var desc = InstanceDescriptor.new_without_display_handle()
    desc.backends = Backends.NOOP
    desc.backend_options.noop.enable = True
    return NoopInstance(keys, desc)


def open_adapter(instance: NoopInstance) raises -> NoopAdapter:
    var r = instance.request_adapter(RequestAdapterOptions())
    assert_true(r.ok)
    return r.adapter.copy()


def open_device(mut keys: DeviceKeySource) raises -> NoopDevice:
    var instance = enabled_instance(keys)
    return open_adapter(instance).request_device(keys, DeviceDescriptor())


def bytes(*vals: Int) -> List[UInt8]:
    var l = List[UInt8]()
    for v in vals:
        l.append(UInt8(v))
    return l^


def filled(n: Int, v: Int) -> List[UInt8]:
    return List[UInt8](length=n, fill=UInt8(v))


def e3(w: UInt32, h: UInt32, d: UInt32) -> Extent3d:
    return Extent3d(w, h, d)


def tex2d(
    dev: NoopDevice, w: UInt32, h: UInt32, layers: UInt32, mips: UInt32, format: TextureFormat, usage: TextureUsages
) -> TextureDescriptor:
    return TextureDescriptor("t", e3(w, h, layers), mips, 1, TextureDimension.D2, format, usage)


def buf(label: String, size: UInt64, usage: BufferUsages, mapped: Bool = False) -> BufferDescriptor:
    return BufferDescriptor(label, size, usage, mapped)


def whole(texture: Int) -> TexelCopyTextureInfo:
    return TexelCopyTextureInfo.whole(texture)


def at(texture: Int, mip: UInt32, x: UInt32, y: UInt32) -> TexelCopyTextureInfo:
    return TexelCopyTextureInfo(texture, mip, Origin3d(x, y, 0), TextureAspect.All)


def layout(offset: UInt64, bpr: Int, rpi: Int) -> TexelCopyBufferLayout:
    var l = TexelCopyBufferLayout()
    l.offset = offset
    if bpr >= 0:
        l.bytes_per_row = Optional[UInt32](UInt32(bpr))
    if rpi >= 0:
        l.rows_per_image = Optional[UInt32](UInt32(rpi))
    return l


def submit1(mut dev: NoopDevice, mut enc: NoopCommandEncoder) -> SubmissionIndex:
    var batch = List[NoopCommandBuffer]()
    batch.append(enc.finish(dev))
    return NoopQueue().submit(dev, batch^)


def poll_ok(mut dev: NoopDevice, kind: PollType) raises:
    var r = dev.poll(kind)
    assert_true(r.ok)


def read_all(dev: NoopDevice, id: Int) raises -> List[UInt8]:
    return dev.get_mapped_range(dev.buffer_slice_all(id))


def test_surface_refuses_configure_and_reports_validation_error() raises:
    var keys = DeviceKeySource()
    var instance = enabled_instance(keys)
    var adapter = open_adapter(instance)
    var dev = adapter.request_device(keys, DeviceDescriptor())
    var surface = instance.create_surface()
    var caps = surface.get_capabilities()
    assert_equal(len(caps.formats), 0)
    assert_false(adapter.is_surface_supported(surface))
    var scope = dev.push_error_scope(ErrorFilter.Validation)
    var config = SurfaceConfiguration(
        TextureUsages.RENDER_ATTACHMENT, TextureFormat.Bgra8UnormSrgb(), 200, 80,
        PresentMode.AutoVsync, 2, CompositeAlphaMode.PreMultiplied,
    )
    surface.configure(dev, config)
    var err = dev.pop_error_scope(scope)
    assert_true(Bool(err))
    assert_true(err.value().display().startswith("Validation Error: In Surface::configure"))
    assert_true(surface.get_current_texture() == SurfaceStatus.Validation)


def test_destroy_defers_device_lost_until_poll_matching_gpu_surface_tests() raises:
    var keys = DeviceKeySource()
    var instance = enabled_instance(keys)
    var dev = open_adapter(instance).request_device(keys, DeviceDescriptor())
    dev.hub.set_device_lost_callback(7)
    dev.destroy()
    assert_false(dev.is_lost())
    assert_equal(len(dev.hub.take_lost()), 0)
    var surface = instance.create_surface()
    var scope = dev.push_error_scope(ErrorFilter.Validation)
    surface.configure(
        dev,
        SurfaceConfiguration(
            TextureUsages.RENDER_ATTACHMENT, TextureFormat.Bgra8Unorm(), 64, 64,
            PresentMode.Fifo, 2, CompositeAlphaMode.Opaque,
        ),
    )
    assert_false(Bool(dev.pop_error_scope(scope)))
    poll_ok(dev, PollType.poll())
    assert_true(dev.is_lost())
    var lost = dev.hub.take_lost()
    assert_equal(len(lost), 1)
    assert_equal(lost[0].token, 7)
    assert_true(lost[0].reason == DeviceLostReason.Destroyed)


def test_buffer_write_copy_clear_and_readback_roundtrip() raises:
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    var q = NoopQueue()
    var src = dev.create_buffer_init("src", bytes(1, 2, 3, 4, 5, 6, 7, 8), BufferUsages.COPY_SRC | BufferUsages.COPY_DST)
    var dst = dev.create_buffer(buf("dst", 16, BufferUsages.COPY_DST | BufferUsages.MAP_READ))
    q.write_buffer(dev, src, 4, bytes(9, 10, 11, 12))
    var enc = dev.create_command_encoder()
    enc.copy_buffer_to_buffer(dev, src, 0, dst, 0, Optional[UInt64](8))
    enc.clear_buffer(dev, dst, 8, Optional[UInt64](8))
    enc.map_buffer_on_submit(dev, dst, MapMode.Read, 0, 16, 1)
    _ = submit1(dev, enc)
    assert_equal(len(dev.take_fired()), 0)
    poll_ok(dev, PollType.wait_indefinitely())
    var fired = dev.take_fired()
    assert_equal(len(fired), 1)
    assert_true(fired[0].is_map and fired[0].ok)
    var view = read_all(dev, dst)
    var want = bytes(1, 2, 3, 4, 9, 10, 11, 12, 0, 0, 0, 0, 0, 0, 0, 0)
    assert_equal(len(view), 16)
    for i in range(16):
        assert_equal(view[i], want[i])
    dev.unmap(dst)


def test_separate_instances_produce_distinct_device_keys_and_live_counters() raises:
    var keys = DeviceKeySource()
    var d1 = open_device(keys)
    var d2 = open_device(keys)
    assert_true(d1.key != d2.key)
    var tex = dev_tex16(d1)
    assert_equal(d1.textures[tex].size.width, 16)
    assert_equal(d1.textures[tex].size.height, 16)
    var view = d1.create_view(tex, TextureViewDescriptor())
    assert_equal(d1.n_textures, 1)
    assert_equal(d1.n_texture_views, 1)
    d1.release_view(view)
    assert_equal(d1.n_texture_views, 0)


def dev_tex16(mut dev: NoopDevice) -> Int:
    return dev.create_texture(tex2d(dev, 16, 16, 1, 1, TextureFormat.Rgba8Unorm(), TextureUsages.TEXTURE_BINDING))


def test_native_or_noop_dispatch_selects_without_heap_vtable() raises:
    var desc = InstanceDescriptor.new_without_display_handle()
    desc.backends = Backends.VULKAN
    assert_false(selects_noop(desc))
    desc.backends = Backends.NOOP
    desc.backend_options.noop.enable = True
    assert_true(selects_noop(desc))
    var handle = NativeOrNoop[UInt32, Int].Noop(5)
    assert_true(handle.is_noop())
    assert_false(handle.is_native())


def test_map_unmap_remap_stale_callback_does_not_clobber_new_mapping() raises:
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    var b = dev.create_buffer(buf("gen", 16, BufferUsages.MAP_READ | BufferUsages.COPY_DST))
    dev.map_async(dev.buffer_slice_all(b), MapMode.Read, 1)
    dev.unmap(b)
    dev.map_async(dev.buffer_slice_all(b), MapMode.Read, 2)
    poll_ok(dev, PollType.poll())
    var fired = dev.take_fired()
    assert_equal(len(fired), 2)
    assert_equal(fired[0].token, 1)
    assert_false(fired[0].ok)
    assert_equal(fired[1].token, 2)
    assert_true(fired[1].ok)
    _ = read_all(dev, b)
    dev.unmap(b)


def test_buffer_slice_out_of_bounds_panics_instead_of_clamping() raises:
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    var b = dev.create_buffer(buf("small", 16, BufferUsages.COPY_SRC))
    with assert_raises(contains="out of bounds"):
        _ = dev.buffer_slice(b, Optional[UInt64](0), Optional[UInt64](32))


def test_oversized_buffer_reports_oom_instead_of_allocating_zero_bytes() raises:
    var keys = DeviceKeySource()
    var instance = enabled_instance(keys)
    var adapter = open_adapter(instance)
    var d = DeviceDescriptor()
    d.required_limits.max_buffer_size = UInt64.max
    var dev = adapter.request_device(keys, d)
    var scope = dev.push_error_scope(ErrorFilter.OutOfMemory)
    _ = dev.create_buffer(buf("huge", UInt64.max, BufferUsages.COPY_DST))
    assert_true(Bool(dev.pop_error_scope(scope)))


def test_render_and_compute_pass_bind_group_ergonomics_and_forget_lifetime() raises:
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    _ = dev.create_bind_group_layout()
    var bg = dev.create_bind_group()
    var enc = dev.create_command_encoder()
    var rp = enc.begin_render_pass(dev, List[Int]())
    rp.set_bind_group(0, bg)
    rp.set_bind_group(0, NO_HANDLE)
    enc.end_render_pass(rp^)
    var cp = enc.begin_compute_pass(dev)
    cp.set_bind_group(0, bg)
    cp.set_bind_group(0, NO_HANDLE)
    enc.end_compute_pass(cp)
    var cb = enc.finish(dev)
    assert_equal(len(cb.ops), 0)
    assert_equal(len(dev.hub.take_uncaptured()), 0)


def test_create_buffer_rejects_invalid_size_usage_and_alignment_with_validation() raises:
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    var mx = dev.limits.max_buffer_size
    var labels = List[String]()
    var sizes = List[UInt64]()
    var usages = List[BufferUsages]()
    var mapped = List[Bool]()
    labels.append("over_max")
    sizes.append(mx + 4)
    usages.append(BufferUsages.COPY_DST)
    mapped.append(False)
    labels.append("empty_usage")
    sizes.append(16)
    usages.append(BufferUsages.empty())
    mapped.append(False)
    labels.append("unknown_bits")
    sizes.append(16)
    usages.append(BufferUsages.from_bits_retain(UInt64(1) << 31))
    mapped.append(False)
    labels.append("rw_map")
    sizes.append(16)
    usages.append(BufferUsages.MAP_READ | BufferUsages.MAP_WRITE)
    mapped.append(False)
    labels.append("unaligned_mapped")
    sizes.append(6)
    usages.append(BufferUsages.COPY_DST)
    mapped.append(True)
    for i in range(len(labels)):
        var scope = dev.push_error_scope(ErrorFilter.Validation)
        var b = dev.create_buffer(BufferDescriptor(labels[i], sizes[i], usages[i], mapped[i]))
        assert_true(Bool(dev.pop_error_scope(scope)))
        var failed = False
        try:
            _ = dev.get_mapped_range(dev.buffer_slice_all(b))
        except:
            failed = True
        assert_true(failed)


def test_work_done_orders_after_map_drops_unsubmitted_and_poll_respects_index() raises:
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    var enc_drop = dev.create_command_encoder()
    enc_drop.on_submitted_work_done(99)
    _ = enc_drop.finish(dev)
    poll_ok(dev, PollType.wait_indefinitely())
    assert_equal(len(dev.take_fired()), 0)

    var b1 = dev.create_buffer(buf("", 16, BufferUsages.MAP_READ | BufferUsages.COPY_DST))
    var b2 = dev.create_buffer(buf("", 16, BufferUsages.MAP_READ | BufferUsages.COPY_DST))
    var enc1 = dev.create_command_encoder()
    enc1.on_submitted_work_done(11)  # done_1
    enc1.map_buffer_on_submit(dev, b1, MapMode.Read, 0, 16, 12)  # map_1
    var s1 = submit1(dev, enc1)
    var enc2 = dev.create_command_encoder()
    enc2.on_submitted_work_done(21)  # done_2
    enc2.map_buffer_on_submit(dev, b2, MapMode.Read, 0, 16, 22)  # map_2
    var s2 = submit1(dev, enc2)

    poll_ok(dev, PollType.wait_for(s1))
    var f = dev.take_fired()
    assert_equal(len(f), 2)
    assert_equal(f[0].token, 12)
    assert_equal(f[1].token, 11)

    var bad = dev.poll(PollType.wait_for(SubmissionIndex.new(s2.index + 1)))
    assert_false(bad.ok)
    assert_true(bad.err == PollError.WrongSubmissionIndex(s2.index + 1, s2.index))

    poll_ok(dev, PollType.wait_for(s2))
    f = dev.take_fired()
    assert_equal(len(f), 2)
    assert_equal(f[0].token, 22)
    assert_equal(f[1].token, 21)
    dev.unmap(b1)
    dev.unmap(b2)


def px_eq(view: List[UInt8], x: Int, y: Int, a: Int, b: Int, c: Int, d: Int) -> Bool:
    var o = y * 256 + x * 4
    return view[o] == UInt8(a) and view[o + 1] == UInt8(b) and view[o + 2] == UInt8(c) and view[o + 3] == UInt8(d)


def test_texture_subrect_b2t_t2t_self_copy_and_t2b_preserves_neighbors_and_zeros() raises:
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    var q = NoopQueue()
    var tex = dev.create_texture(
        tex2d(dev, 4, 4, 1, 1, TextureFormat.Rgba8Unorm(), TextureUsages.COPY_DST | TextureUsages.COPY_SRC)
    )
    var up = dev.create_buffer(buf("up", 512, BufferUsages.COPY_SRC, True))
    var v = dev.get_mapped_range_mut(dev.buffer_slice_all(up))
    var a = bytes(1, 2, 3, 255, 4, 5, 6, 255)
    var b = bytes(7, 8, 9, 255, 10, 11, 12, 255)
    for i in range(8):
        v.bytes[i] = a[i]
        v.bytes[256 + i] = b[i]
    dev.drop_view_mut(v)
    dev.unmap(up)
    var rb = dev.create_buffer(buf("rb", 256 * 4, BufferUsages.COPY_DST | BufferUsages.MAP_READ))
    var sub = e3(2, 2, 1)
    var enc = dev.create_command_encoder()
    enc.copy_buffer_to_texture(dev, TexelCopyBufferInfo(up, layout(0, 256, 2)), at(tex, 0, 1, 1), sub)
    enc.copy_texture_to_texture(dev, at(tex, 0, 1, 1), at(tex, 0, 2, 2), sub)
    enc.copy_texture_to_buffer(dev, whole(tex), TexelCopyBufferInfo(rb, layout(0, 256, 4)), e3(4, 4, 1))
    enc.map_buffer_on_submit(dev, rb, MapMode.Read, 0, 1024, 1)
    _ = submit1(dev, enc)
    poll_ok(dev, PollType.wait_indefinitely())
    var fired = dev.take_fired()
    assert_true(fired[0].ok)
    var view = read_all(dev, rb)
    assert_true(px_eq(view, 0, 0, 0, 0, 0, 0))
    assert_true(px_eq(view, 1, 1, 1, 2, 3, 255))
    assert_true(px_eq(view, 2, 1, 4, 5, 6, 255))
    assert_true(px_eq(view, 1, 2, 7, 8, 9, 255))
    assert_true(px_eq(view, 2, 2, 1, 2, 3, 255))
    assert_true(px_eq(view, 3, 2, 4, 5, 6, 255))
    assert_true(px_eq(view, 2, 3, 7, 8, 9, 255))
    assert_true(px_eq(view, 3, 3, 10, 11, 12, 255))
    assert_true(px_eq(view, 3, 0, 0, 0, 0, 0))
    dev.unmap(rb)

    var huge = dev.create_texture(tex2d(dev, 65536, 65536, 1, 1, TextureFormat.Rgba8Unorm(), TextureUsages.COPY_SRC))
    q.write_buffer(dev, rb, 0, bytes(0xFF, 0xFF, 0xFF, 0xFF))
    var enc2 = dev.create_command_encoder()
    enc2.copy_texture_to_buffer(dev, whole(huge), TexelCopyBufferInfo(rb, TexelCopyBufferLayout()), e3(1, 1, 1))
    enc2.map_buffer_on_submit(dev, rb, MapMode.Read, 0, 4, 2)
    _ = submit1(dev, enc2)
    poll_ok(dev, PollType.wait_indefinitely())
    _ = dev.take_fired()
    var four = dev.get_mapped_range(dev.buffer_slice(rb, Optional[UInt64](0), Optional[UInt64](4)))
    for i in range(4):
        assert_equal(four[i], 0)
    dev.unmap(rb)


def test_create_buffer_init_invalid_usage_reports_validation_without_panicking() raises:
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    var scope = dev.push_error_scope(ErrorFilter.Validation)
    var b = dev.create_buffer_init("bad_init", bytes(1, 2, 3, 4), BufferUsages.empty())
    assert_true(Bool(dev.pop_error_scope(scope)))
    var failed = False
    try:
        _ = dev.get_mapped_range(dev.buffer_slice_all(b))
    except:
        failed = True
    assert_true(failed)


def test_texture_copy_validation_rejects_unaligned_compressed_missing_strides_and_reports_oom() raises:
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    var q = NoopQueue()
    var bc1 = dev.create_texture(tex2d(dev, 8, 8, 1, 1, TextureFormat.Bc1RgbaUnorm(), TextureUsages.COPY_DST))
    var block = filled(8, 0)
    var s1 = dev.push_error_scope(ErrorFilter.Validation)
    q.write_texture(dev, at(bc1, 0, 2, 0), block, TexelCopyBufferLayout(), e3(4, 4, 1))
    assert_true(Bool(dev.pop_error_scope(s1)))
    var s2 = dev.push_error_scope(ErrorFilter.Validation)
    q.write_texture(dev, whole(bc1), block, TexelCopyBufferLayout(), e3(2, 4, 1))
    assert_true(Bool(dev.pop_error_scope(s2)))

    var arr = dev.create_texture(tex2d(dev, 2, 2, 2, 1, TextureFormat.Rgba8Unorm(), TextureUsages.COPY_DST))
    var data = filled(32, 0)
    var s3 = dev.push_error_scope(ErrorFilter.Validation)
    q.write_texture(dev, whole(arr), data, layout(0, 8, -1), e3(2, 2, 2))
    assert_true(Bool(dev.pop_error_scope(s3)))
    var s4 = dev.push_error_scope(ErrorFilter.Validation)
    q.write_texture(dev, whole(arr), filled(16, 0), layout(0, -1, -1), e3(2, 2, 1))
    assert_true(Bool(dev.pop_error_scope(s4)))

    var huge = dev.create_texture(
        tex2d(dev, UInt32(1) << 31, UInt32(1) << 30, 1, 1, TextureFormat.Rgba8Unorm(), TextureUsages.COPY_DST)
    )
    var s5 = dev.push_error_scope(ErrorFilter.OutOfMemory)
    q.write_texture(dev, whole(huge), bytes(1, 2, 3, 4), TexelCopyBufferLayout(), e3(1, 1, 1))
    assert_true(Bool(dev.pop_error_scope(s5)))


def test_concurrent_submits_order_callbacks_and_publish_monotonically() raises:
    """The Rust test submits from four threads; the port is single-threaded, so it runs the same
    body four times in a row and checks the same ordering and index properties."""
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    var bufs = List[Int]()
    for _ in range(4):
        bufs.append(dev.create_buffer(buf("", 16, BufferUsages.MAP_READ | BufferUsages.COPY_DST)))
    var indices = List[UInt64]()
    var log = List[FiredCallback]()
    for id in range(4):
        var enc = dev.create_command_encoder()
        enc.on_submitted_work_done(id * 10 + 1)  # done
        enc.map_buffer_on_submit(dev, bufs[id], MapMode.Read, 0, 16, id * 10)  # map
        var sub = submit1(dev, enc)
        indices.append(sub.index)
        poll_ok(dev, PollType.wait_for(sub))
        var f = dev.take_fired()
        for k in range(len(f)):
            log.append(f[k])
    for b in bufs:
        dev.unmap(b)
    for i in range(4):
        assert_equal(indices[i], UInt64(i + 1))
    assert_equal(len(log), 8)
    for id in range(4):
        var map_pos = -1
        var done_pos = -1
        for k in range(len(log)):
            if log[k].token == id * 10:
                map_pos = k
            if log[k].token == id * 10 + 1:
                done_pos = k
        assert_true(map_pos >= 0 and map_pos < done_pos)


def bc1_error_setup(mut dev: NoopDevice) -> Tuple[Int, Int]:
    var bc1 = dev.create_texture(tex2d(dev, 8, 8, 1, 1, TextureFormat.Bc1RgbaUnorm(), TextureUsages.COPY_DST))
    var src = dev.create_buffer(buf("bc1_src", 16, BufferUsages.COPY_SRC))
    return (bc1, src)


def test_uncaptured_submit_error_handler_can_reenter_submit_without_deadlocking() raises:
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    dev.hub.on_uncaptured_error(5)
    var pair = bc1_error_setup(dev)
    var enc = dev.create_command_encoder()
    enc.copy_buffer_to_texture(
        dev, TexelCopyBufferInfo(pair[1], TexelCopyBufferLayout()), at(pair[0], 0, 2, 0), e3(4, 4, 1)
    )
    var idx = submit1(dev, enc)
    assert_equal(idx.index, 1)
    # The handler runs after the submit state is published: it re-enters `submit` from the drained log.
    var errs = dev.hub.take_uncaptured()
    assert_equal(len(errs), 1)
    var nested = dev.create_command_encoder()
    var nested_idx = submit1(dev, nested)
    assert_true(nested_idx.index >= 1)


def test_stale_mutable_view_drop_after_unmap_does_not_clobber_buffer() raises:
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    var q = NoopQueue()
    var b = dev.create_buffer(
        buf("stale_view", 16, BufferUsages.MAP_WRITE | BufferUsages.COPY_SRC | BufferUsages.COPY_DST, True)
    )
    var readback = dev.create_buffer(buf("stale_view_rb", 16, BufferUsages.COPY_DST | BufferUsages.MAP_READ))

    var stale_unmap = dev.get_mapped_range_mut(dev.buffer_slice(b, Optional[UInt64](0), Optional[UInt64](8)))
    for i in range(8):
        stale_unmap.bytes[i] = 0xAA
    dev.unmap(b)
    q.write_buffer(dev, b, 0, filled(16, 0x11))
    dev.drop_view_mut(stale_unmap)
    var got = read_buf(dev, b, readback)
    for i in range(16):
        assert_equal(got[i], 0x11)

    dev.map_async(dev.buffer_slice(b, Optional[UInt64](0), Optional[UInt64](8)), MapMode.Write, 1)
    poll_ok(dev, PollType.wait_indefinitely())
    assert_true(dev.take_fired()[0].ok)
    var stale_remap = dev.get_mapped_range_mut(dev.buffer_slice(b, Optional[UInt64](0), Optional[UInt64](8)))
    for i in range(8):
        stale_remap.bytes[i] = 0xBB
    dev.unmap(b)

    dev.map_async(dev.buffer_slice(b, Optional[UInt64](0), Optional[UInt64](8)), MapMode.Write, 2)
    poll_ok(dev, PollType.wait_indefinitely())
    assert_true(dev.take_fired()[0].ok)
    var fresh = dev.get_mapped_range_mut(dev.buffer_slice(b, Optional[UInt64](0), Optional[UInt64](8)))
    for i in range(8):
        fresh.bytes[i] = 0x22
    dev.drop_view_mut(fresh)
    dev.drop_view_mut(stale_remap)
    dev.unmap(b)
    var got2 = read_buf(dev, b, readback)
    for i in range(8):
        assert_equal(got2[i], 0x22)
        assert_equal(got2[8 + i], 0x11)


def read_buf(mut dev: NoopDevice, buffer: Int, readback: Int) raises -> List[UInt8]:
    var enc = dev.create_command_encoder()
    enc.copy_buffer_to_buffer(dev, buffer, 0, readback, 0, Optional[UInt64](16))
    enc.map_buffer_on_submit(dev, readback, MapMode.Read, 0, 16, 1000)
    _ = submit1(dev, enc)
    poll_ok(dev, PollType.wait_indefinitely())
    assert_true(dev.take_fired()[0].ok)
    var out = read_all(dev, readback)
    dev.unmap(readback)
    return out^


def test_buffer_and_texture_destroy_reclaim_backing_memory_and_ignore_post_destroy_ops() raises:
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    var q = NoopQueue()
    var b = dev.create_buffer(
        buf("reclaim_buf", 256, BufferUsages.COPY_SRC | BufferUsages.COPY_DST | BufferUsages.MAP_WRITE, True)
    )
    assert_true(dev.allocated_capacity(b) >= 256)
    var v = dev.get_mapped_range_mut(dev.buffer_slice_all(b))
    for i in range(len(v.bytes)):
        v.bytes[i] = 0x55
    dev.drop_view_mut(v)
    var stale = dev.get_mapped_range_mut(dev.buffer_slice(b, Optional[UInt64](0), Optional[UInt64](16)))
    for i in range(16):
        stale.bytes[i] = 0xEE

    var live_buf = dev.create_buffer(
        buf("live_buf", 16, BufferUsages.COPY_SRC | BufferUsages.COPY_DST | BufferUsages.MAP_READ)
    )
    q.write_buffer(dev, live_buf, 0, filled(16, 0x33))

    var tex = dev.create_texture(
        tex2d(dev, 4, 4, 1, 2, TextureFormat.Rgba8Unorm(), TextureUsages.COPY_SRC | TextureUsages.COPY_DST)
    )
    assert_equal(dev.allocated_mip_capacity(tex), 0)
    q.write_texture(dev, whole(tex), filled(64, 0x77), layout(0, 16, 4), e3(4, 4, 1))
    q.write_texture(dev, at(tex, 1, 0, 0), filled(16, 0x88), layout(0, 8, 2), e3(2, 2, 1))
    assert_true(dev.allocated_mip_capacity(tex) >= 80)

    var live_tex = dev.create_texture(
        tex2d(dev, 2, 2, 1, 1, TextureFormat.Rgba8Unorm(), TextureUsages.COPY_SRC | TextureUsages.COPY_DST)
    )
    var sub2 = e3(2, 2, 1)
    var layout2 = layout(0, 8, 2)
    q.write_texture(dev, whole(live_tex), filled(16, 0x44), layout2, sub2)

    dev.buffer_destroy(b)
    dev.texture_destroy(tex)
    assert_equal(dev.allocated_capacity(b), 0)
    assert_equal(dev.allocated_mip_capacity(tex), 0)
    var failed = False
    try:
        _ = dev.get_mapped_range(dev.buffer_slice_all(b))
    except:
        failed = True
    assert_true(failed)
    dev.drop_view_mut(stale)
    assert_equal(dev.allocated_capacity(b), 0)

    assert_false(Bool(dev.write_buffer_with(b, 0, 16)))
    var val_scope = dev.push_error_scope(ErrorFilter.Validation)
    var invalid_buf = dev.create_buffer(buf("invalid_buf", 16, BufferUsages.empty()))
    assert_true(Bool(dev.pop_error_scope(val_scope)))
    assert_false(Bool(dev.write_buffer_with(invalid_buf, 0, 4)))

    var scope = dev.push_error_scope(ErrorFilter.Validation)
    q.write_buffer(dev, b, 0, filled(16, 0x99))
    q.write_texture(dev, whole(tex), filled(64, 0x99), layout(0, 16, 4), e3(4, 4, 1))
    var enc = dev.create_command_encoder()
    enc.copy_buffer_to_buffer(dev, b, 0, live_buf, 0, Optional[UInt64](16))
    enc.copy_buffer_to_buffer(dev, invalid_buf, 0, live_buf, 0, Optional[UInt64](16))
    enc.copy_buffer_to_buffer(dev, live_buf, 0, b, 0, Optional[UInt64](16))
    enc.clear_buffer(dev, b, 0, Optional[UInt64](16))
    enc.copy_buffer_to_texture(dev, TexelCopyBufferInfo(live_buf, layout2), whole(tex), sub2)
    enc.copy_texture_to_buffer(dev, whole(tex), TexelCopyBufferInfo(live_buf, layout2), sub2)
    enc.copy_texture_to_texture(dev, whole(live_tex), whole(tex), sub2)
    enc.copy_texture_to_texture(dev, whole(tex), whole(live_tex), sub2)
    enc.clear_texture(dev, tex, ImageSubresourceRange(TextureAspect.All, 0, None, 0, None))
    _ = submit1(dev, enc)
    assert_false(Bool(dev.pop_error_scope(scope)))

    assert_equal(dev.allocated_capacity(b), 0)
    assert_equal(dev.allocated_mip_capacity(tex), 0)

    dev.map_async(dev.buffer_slice_all(live_buf), MapMode.Read, 1)
    poll_ok(dev, PollType.wait_indefinitely())
    assert_true(dev.take_fired()[0].ok)
    var got = read_all(dev, live_buf)
    for i in range(16):
        assert_equal(got[i], 0x33)
    dev.unmap(live_buf)

    var enc_rb = dev.create_command_encoder()
    enc_rb.copy_texture_to_buffer(dev, whole(live_tex), TexelCopyBufferInfo(live_buf, layout2), sub2)
    enc_rb.map_buffer_on_submit(dev, live_buf, MapMode.Read, 0, 16, 2)
    _ = submit1(dev, enc_rb)
    poll_ok(dev, PollType.wait_indefinitely())
    assert_true(dev.take_fired()[0].ok)
    var got2 = read_all(dev, live_buf)
    for i in range(16):
        assert_equal(got2[i], 0x44)
    dev.unmap(live_buf)


def test_submit_drops_iterator_before_uncaptured_error_handler() raises:
    """The Rust test checks a `Mutex` guard held by the submit iterator is released before the
    uncaptured-error handler runs. There is no iterator guard here; the equivalent property is
    that the error is only delivered after `submit` returns index 1."""
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    dev.hub.on_uncaptured_error(3)
    var pair = bc1_error_setup(dev)
    var enc = dev.create_command_encoder()
    enc.copy_buffer_to_texture(
        dev, TexelCopyBufferInfo(pair[1], TexelCopyBufferLayout()), at(pair[0], 0, 2, 0), e3(4, 4, 1)
    )
    var idx = submit1(dev, enc)
    assert_equal(idx.index, 1)
    assert_equal(len(dev.hub.take_uncaptured()), 1)


def test_zz_health_removed_and_poll_report_loss_after_destroy_on_noop_device() raises:
    """Port of health_tests.rs removed_and_poll_report_loss_after_destroy_on_noop_device."""
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    assert_false(removed(dev))
    var first = poll(dev, PollType.poll())
    assert_true(first.ok and first.status == PollStatus.QueueEmpty)
    dev.destroy()
    assert_false(removed(dev))
    assert_true(poll(dev, PollType.wait_indefinitely()).is_lost())
    assert_true(removed(dev))
    assert_true(poll(dev, PollType.poll()).is_lost())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
