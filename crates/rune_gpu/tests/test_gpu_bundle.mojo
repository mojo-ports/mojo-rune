# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/bundle_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# `descriptor_and_bundle_traits` only checks `Clone/Debug/Send/Sync` bounds at compile time and the
# `Weak` handle liveness asserts of `replays_all_commands_in_order_and_retains_handles` need `Arc`;
# both are replaced by the structural checks below. The public-facade function (not a `#[test]`) is
# exercised against the noop device in `test_noop_render_pass_execute_bundles`.
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_gpu.gpu_bundle import *
from rune_gpu.gpu_bundle_check import *
from rune_gpu.gpu_error_hub import ErrorHub
from rune_gpu.gpu_flags import Backends, Features, TextureUsages
from rune_gpu.gpu_format import Extent3d, TextureDimension, TextureFormat
from rune_gpu.gpu_limits import Limits
from rune_gpu.gpu_noop import NoopDevice, NoopInstance
from rune_gpu.gpu_texture import TextureDescriptor, TextureViewDescriptor
from rune_gpu.gpu_types import (
    DeviceDescriptor,
    DeviceKey,
    DeviceKeySource,
    ErrorFilter,
    InstanceDescriptor,
    NO_HANDLE,
    RequestAdapterOptions,
)

comptime TEST_DEVICE = DeviceKey(1)
comptime OTHER_DEVICE = DeviceKey(2)


def fmt1(f: TextureFormat) -> List[Optional[TextureFormat]]:
    var l = List[Optional[TextureFormat]]()
    l.append(Optional[TextureFormat](f.copy()))
    return l^


def default_context() -> PassContext:
    return PassContext(fmt1(TextureFormat.Rgba8Unorm()), None, 1, None, True, True)


def r(a: Int, b: Int) -> Range32:
    return Range32(UInt32(a), UInt32(b))


# -- the mock pass: events are strings, matching the Rust `Event` enum one to one ----------------
struct MockPass(Copyable, BundleTarget):
    var target: Optional[Tuple[DeviceKey, PassContext]]
    var events: List[String]

    def __init__(out self, device: DeviceKey, var context: PassContext):
        self.target = Optional[Tuple[DeviceKey, PassContext]]((device, context^))
        self.events = List[String]()

    def __init__(out self):
        self.target = Optional[Tuple[DeviceKey, PassContext]]((TEST_DEVICE, default_context()))
        self.events = List[String]()

    def __init__(out self, closed: Bool):
        self.target = None
        self.events = List[String]()

    def set_pipeline(mut self, pipeline: Int):
        self.events.append("Pipeline(" + String(pipeline) + ")")

    def set_bind_group(mut self, index: UInt32, group: Int, offsets: List[UInt32]):
        var s = String("BindGroup(") + String(index) + ", "
        s += "None" if group == NO_HANDLE else "Some(" + String(group) + ")"
        s += ", ["
        for i in range(len(offsets)):
            if i != 0:
                s += ", "
            s += String(offsets[i])
        s += "])"
        self.events.append(s)

    def set_vertex_buffer(mut self, slot: UInt32, slice: OwnedSlice):
        self.events.append(
            "VertexBuffer(" + String(slot) + ", " + String(slice.buffer) + ", " + String(slice.offset) + ", " + String(slice.size) + ")"
        )

    def set_index_buffer(mut self, slice: OwnedSlice, format: IndexFormat):
        var f = "Uint16" if format == IndexFormat.Uint16 else "Uint32"
        self.events.append(
            "IndexBuffer(" + String(slice.buffer) + ", " + String(slice.offset) + ", " + String(slice.size) + ", " + f + ")"
        )

    def set_immediates(mut self, offset: UInt32, data: List[UInt8]):
        var s = String("Immediates(") + String(offset) + ", ["
        for i in range(len(data)):
            if i != 0:
                s += ", "
            s += String(data[i])
        s += "])"
        self.events.append(s)

    def draw(mut self, vertices: Range32, instances: Range32):
        self.events.append(
            "Draw(" + String(vertices.start) + ".." + String(vertices.end) + ", " + String(instances.start) + ".." + String(instances.end) + ")"
        )

    def draw_indexed(mut self, indices: Range32, base_vertex: Int32, instances: Range32):
        self.events.append(
            "DrawIndexed(" + String(indices.start) + ".." + String(indices.end) + ", " + String(base_vertex) + ", " + String(instances.start) + ".." + String(instances.end) + ")"
        )

    def draw_indirect(mut self, buffer: Int, offset: UInt64):
        self.events.append("DrawIndirect(" + String(buffer) + ", " + String(offset) + ")")

    def draw_indexed_indirect(mut self, buffer: Int, offset: UInt64):
        self.events.append("DrawIndexedIndirect(" + String(buffer) + ", " + String(offset) + ")")

    def push_debug_group(mut self, label: String):
        self.events.append("PushDebug(" + label + ")")

    def pop_debug_group(mut self):
        self.events.append("PopDebug")

    def insert_debug_marker(mut self, label: String):
        self.events.append("Marker(" + label + ")")

    def bundle_target(self) -> Optional[Tuple[DeviceKey, PassContext]]:
        return self.target.copy()

    def reset_bundle_state(mut self):
        self.events.append("Reset")

    def report_validation(mut self, message: String):
        self.events.append("Error(" + message + ")")

    def is_error(self, i: Int) -> Bool:
        return self.events[i].startswith("Error(")


def valid_desc() -> RenderBundleEncoderDescriptor:
    var d = RenderBundleEncoderDescriptor()
    d.label = Optional[String]("test-bundle")
    d.color_formats = fmt1(TextureFormat.Rgba8Unorm())
    d.sample_count = 1
    return d^


def new_recorder_on(
    device_key: DeviceKey, desc: RenderBundleEncoderDescriptor, features: Features, has_hub: Bool, mut hub: ErrorHub
) -> Recorder:
    return Recorder(device_key, desc, features, Limits.defaults(), has_hub, hub)


def new_recorder(desc: RenderBundleEncoderDescriptor, features: Features, has_hub: Bool, mut hub: ErrorHub) -> Recorder:
    return new_recorder_on(TEST_DEVICE, desc, features, has_hub, hub)


def no_offsets() -> List[UInt32]:
    return List[UInt32]()


def offs(*v: Int) -> List[UInt32]:
    var l = List[UInt32]()
    for x in v:
        l.append(UInt32(x))
    return l^


def bytes(*v: Int) -> List[UInt8]:
    var l = List[UInt8]()
    for x in v:
        l.append(UInt8(x))
    return l^


def u32l(*v: Int) -> List[UInt32]:
    var l = List[UInt32]()
    for x in v:
        l.append(UInt32(x))
    return l^


def intl(*v: Int) -> List[Int]:
    var l = List[Int]()
    for x in v:
        l.append(x)
    return l^


def one(var b: BundleState) -> List[BundleState]:
    var l = List[BundleState]()
    l.append(b^)
    return l^


def finish_plain(mut rec: Recorder, mut hub: ErrorHub) -> BundleState:
    return rec.finish(RenderBundleDescriptor(), hub)


def is_invalid(b: BundleState) -> Bool:
    var c = b.copy()
    match c:
        case BundleState.Invalid(_):
            return True
        case BundleState.Valid(_):
            return False


def events_equal(a: List[String], b: List[String]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def test_replays_all_commands_in_order_and_retains_handles() raises:
    var hub = ErrorHub()
    var scope = hub.push_error_scope(ErrorFilter.Validation)
    var rec = new_recorder(valid_desc(), Features.empty(), True, hub)
    rec.push_debug_group("outer")
    rec.set_pipeline(1)
    rec.set_bind_group(0, 2, offs(64, 128))
    rec.set_bind_group(1, NO_HANDLE, no_offsets())
    rec.set_vertex_buffer(0, 3, 16, 48)
    rec.set_vertex_buffer(1, 3, 0, 0)
    rec.set_immediates(0, bytes(1, 2, 3, 4))
    rec.set_immediates(4, bytes(5, 6, 7, 8, 9, 10, 11, 12))
    rec.insert_debug_marker("pre-draw")
    rec.draw(r(0, 6), r(0, 2))
    rec.set_index_buffer(4, 8, 24, IndexFormat.Uint16)
    rec.draw_indexed(r(3, 9), -1, r(1, 4))
    rec.draw_indirect(5, 32)
    rec.draw_indexed_indirect(5, 64)
    rec.pop_debug_group()
    var bundle = rec.finish(RenderBundleDescriptor(Optional[String]("done")), hub)
    assert_false(Bool(hub.pop_error_scope(scope)))

    var expected = List[String]()
    expected.append("Reset")
    expected.append("PushDebug(outer)")
    expected.append("Pipeline(1)")
    expected.append("BindGroup(0, Some(2), [64, 128])")
    expected.append("BindGroup(1, None, [])")
    expected.append("VertexBuffer(0, 3, 16, 48)")
    expected.append("VertexBuffer(1, 3, 0, 0)")
    expected.append("Immediates(0, [1, 2, 3, 4])")
    expected.append("Immediates(4, [5, 6, 7, 8, 9, 10, 11, 12])")
    expected.append("Marker(pre-draw)")
    expected.append("Draw(0..6, 0..2)")
    expected.append("IndexBuffer(4, 8, 24, Uint16)")
    expected.append("DrawIndexed(3..9, -1, 1..4)")
    expected.append("DrawIndirect(5, 32)")
    expected.append("DrawIndexedIndirect(5, 64)")
    expected.append("PopDebug")
    expected.append("Reset")
    var pass1 = MockPass()
    replay_bundles(pass1, one(bundle.copy()))
    assert_true(events_equal(pass1.events, expected))
    var pass2 = MockPass()
    replay_bundles(pass2, one(bundle.copy()))
    assert_true(events_equal(pass2.events, expected))


def test_empty_list_and_multiple_bundles_isolate_state_without_redundant_resets() raises:
    var hub = ErrorHub()
    var pass_ = MockPass()
    replay_bundles(pass_, List[BundleState]())
    assert_equal(len(pass_.events), 0)

    var re = new_recorder(valid_desc(), Features.empty(), False, hub)
    var empty = finish_plain(re, hub)
    var r1 = new_recorder(valid_desc(), Features.empty(), False, hub)
    r1.set_pipeline(10)
    r1.draw(r(0, 3), r(0, 1))
    var b1 = r1.finish(RenderBundleDescriptor(), hub)
    var r2 = new_recorder(valid_desc(), Features.empty(), False, hub)
    r2.set_pipeline(20)
    r2.draw(r(0, 6), r(0, 1))
    var b2 = r2.finish(RenderBundleDescriptor(), hub)

    var all3 = List[BundleState]()
    all3.append(b1^)
    all3.append(empty.copy())
    all3.append(b2^)
    replay_bundles(pass_, all3)
    var want = List[String]()
    want.append("Reset")
    want.append("Pipeline(10)")
    want.append("Draw(0..3, 0..1)")
    want.append("Reset")
    want.append("Pipeline(20)")
    want.append("Draw(0..6, 0..1)")
    want.append("Reset")
    assert_true(events_equal(pass_.events, want))

    var only_empty = MockPass()
    replay_bundles(only_empty, one(empty^))
    assert_equal(len(only_empty.events), 1)
    assert_equal(only_empty.events[0], "Reset")


def with_fmts(var d: RenderBundleEncoderDescriptor, var f: List[Optional[TextureFormat]]) -> RenderBundleEncoderDescriptor:
    d.color_formats = f^
    return d^


def with_ds(var d: RenderBundleEncoderDescriptor, f: TextureFormat, dro: Bool, sro: Bool) -> RenderBundleEncoderDescriptor:
    d.depth_stencil = Optional[RenderBundleDepthStencil](RenderBundleDepthStencil(f.copy(), dro, sro))
    return d^


def test_descriptor_validation_accepts_valid_and_rejects_invalid_configs() raises:
    var limits = Limits.defaults()
    for sc in u32l(1, 2, 4, 8):
        var d = valid_desc()
        d.sample_count = sc
        assert_true(validate_encoder_descriptor(d, Features.empty(), limits).ok)
    var sparse = RenderBundleEncoderDescriptor()
    var cf = List[Optional[TextureFormat]]()
    cf.append(None)
    cf.append(Optional[TextureFormat](TextureFormat.Bgra8UnormSrgb()))
    sparse.color_formats = cf^
    sparse.depth_stencil = Optional[RenderBundleDepthStencil](
        RenderBundleDepthStencil(TextureFormat.Depth24PlusStencil8(), True, False)
    )
    sparse.sample_count = 4
    sparse.multiview = Optional[UInt32](2)
    assert_true(validate_encoder_descriptor(sparse, Features.MULTIVIEW, limits).ok)

    var depth_only = RenderBundleEncoderDescriptor()
    depth_only.depth_stencil = Optional[RenderBundleDepthStencil](
        RenderBundleDepthStencil(TextureFormat.Depth32Float(), False, True)
    )
    depth_only.sample_count = 1
    assert_true(validate_encoder_descriptor(depth_only, Features.empty(), limits).ok)

    var nine = List[Optional[TextureFormat]]()
    for _ in range(9):
        nine.append(Optional[TextureFormat](TextureFormat.Rgba8Unorm()))
    var bad = List[RenderBundleEncoderDescriptor]()
    var b0 = valid_desc()
    b0.sample_count = 0
    bad.append(b0^)
    var b1 = valid_desc()
    b1.sample_count = 3
    bad.append(b1^)
    var b2 = RenderBundleEncoderDescriptor()
    var none_only = List[Optional[TextureFormat]]()
    none_only.append(None)
    b2.color_formats = none_only^
    b2.sample_count = 1
    bad.append(b2^)
    bad.append(with_fmts(valid_desc(), fmt1(TextureFormat.Depth32Float())))
    bad.append(with_ds(valid_desc(), TextureFormat.Rgba8Unorm(), False, False))
    var b5 = valid_desc()
    b5.multiview = Optional[UInt32](2)
    bad.append(b5^)
    bad.append(with_fmts(valid_desc(), nine.copy()))
    for i in range(len(bad)):
        assert_false(validate_encoder_descriptor(bad[i], Features.empty(), limits).ok)

    var five = List[Optional[TextureFormat]]()
    for _ in range(5):
        five.append(Optional[TextureFormat](TextureFormat.Rgba8Unorm()))
    var tight = Limits.defaults()
    tight.max_color_attachments = 4
    assert_false(validate_encoder_descriptor(with_fmts(valid_desc(), five^), Features.empty(), tight).ok)


def test_validation_errors_report_once_and_skip_replay() raises:
    var hub = ErrorHub()
    var create_scope = hub.push_error_scope(ErrorFilter.Validation)
    var rec = new_recorder(RenderBundleEncoderDescriptor(), Features.empty(), True, hub)
    assert_true(Bool(hub.pop_error_scope(create_scope)))
    var finish_scope = hub.push_error_scope(ErrorFilter.Validation)
    var invalid_desc_bundle = rec.finish(RenderBundleDescriptor(), hub)
    assert_false(Bool(hub.pop_error_scope(finish_scope)))

    var scope = hub.push_error_scope(ErrorFilter.Validation)
    var r0 = new_recorder(valid_desc(), Features.empty(), True, hub)
    r0.draw(r(0, 3), r(0, 1))
    r0.set_pipeline(1)
    r0.draw(r(0, 3), r(0, 1))
    var b_no_pipe = r0.finish(RenderBundleDescriptor(Optional[String]("no-pipe")), hub)
    assert_true(Bool(hub.pop_error_scope(scope)))

    var r_ind = new_recorder(valid_desc(), Features.empty(), False, hub)
    r_ind.draw_indirect(2, 0)
    assert_true(is_invalid(finish_plain(r_ind, hub)))

    var scope2 = hub.push_error_scope(ErrorFilter.Validation)
    var r_idx = new_recorder(valid_desc(), Features.empty(), True, hub)
    r_idx.set_pipeline(1)
    r_idx.draw_indexed(r(0, 3), 0, r(0, 1))
    var b_no_idx = r_idx.finish(RenderBundleDescriptor(), hub)
    assert_true(Bool(hub.pop_error_scope(scope2)))

    var r_idx_ind = new_recorder(valid_desc(), Features.empty(), False, hub)
    r_idx_ind.set_pipeline(1)
    r_idx_ind.draw_indexed_indirect(2, 0)
    assert_true(is_invalid(finish_plain(r_idx_ind, hub)))

    var offsets = u32l(2, 0, Int(UInt32.max) - 3)
    var lens = intl(4, 3, 4)
    for i in range(3):
        var rr = new_recorder(valid_desc(), Features.empty(), False, hub)
        var data = List[UInt8](length=lens[i], fill=0)
        rr.set_immediates(offsets[i], data)
        assert_true(is_invalid(finish_plain(rr, hub)))

    var r_pop = new_recorder(valid_desc(), Features.empty(), False, hub)
    r_pop.pop_debug_group()
    assert_true(is_invalid(finish_plain(r_pop, hub)))
    var r_open = new_recorder(valid_desc(), Features.empty(), False, hub)
    r_open.push_debug_group("unclosed")
    assert_true(is_invalid(finish_plain(r_open, hub)))

    var pass_ = MockPass()
    var three = List[BundleState]()
    three.append(invalid_desc_bundle^)
    three.append(b_no_pipe^)
    three.append(b_no_idx^)
    replay_bundles(pass_, three)
    assert_equal(len(pass_.events), 4)
    assert_equal(pass_.events[0], "Reset")
    assert_true(pass_.is_error(1) and pass_.is_error(2) and pass_.is_error(3))


def draw_bundle(
    device: DeviceKey, desc: RenderBundleEncoderDescriptor, features: Features, pipe_id: Int
) -> BundleState:
    var hub = ErrorHub()
    var rec = new_recorder_on(device, desc, features, False, hub)
    rec.set_pipeline(pipe_id)
    rec.draw(r(0, 3), r(0, 1))
    return rec.finish(RenderBundleDescriptor(), hub)


def empty_bundle(device: DeviceKey, desc: RenderBundleEncoderDescriptor) -> BundleState:
    var hub = ErrorHub()
    var rec = new_recorder_on(device, desc, Features.empty(), False, hub)
    return rec.finish(RenderBundleDescriptor(), hub)


def test_incompatible_device_format_sample_count_depth_stencil_and_multiview_skip_replay() raises:
    var base_ctx = default_context()
    var matching = draw_bundle(TEST_DEVICE, valid_desc(), Features.empty(), 1)
    var wrong_device = draw_bundle(OTHER_DEVICE, valid_desc(), Features.empty(), 2)
    var empty_wrong_device = empty_bundle(OTHER_DEVICE, valid_desc())
    var bgra = with_fmts(valid_desc(), fmt1(TextureFormat.Bgra8Unorm()))
    var wrong_color = draw_bundle(TEST_DEVICE, bgra, Features.empty(), 3)
    var empty_wrong_color = empty_bundle(TEST_DEVICE, bgra)
    var tr = fmt1(TextureFormat.Rgba8Unorm())
    tr.append(None)
    var trailing_none = draw_bundle(TEST_DEVICE, with_fmts(valid_desc(), tr^), Features.empty(), 4)
    var ld = List[Optional[TextureFormat]]()
    ld.append(None)
    ld.append(Optional[TextureFormat](TextureFormat.Rgba8Unorm()))
    var leading_none = draw_bundle(TEST_DEVICE, with_fmts(valid_desc(), ld^), Features.empty(), 5)
    var s4 = valid_desc()
    s4.sample_count = 4
    var wrong_samples = draw_bundle(TEST_DEVICE, s4, Features.empty(), 6)
    var extra_depth = draw_bundle(
        TEST_DEVICE, with_ds(valid_desc(), TextureFormat.Depth32Float(), False, True), Features.empty(), 7
    )
    var mv = valid_desc()
    mv.multiview = Optional[UInt32](2)
    var with_multiview = draw_bundle(TEST_DEVICE, mv, Features.MULTIVIEW, 8)

    var bundles = List[BundleState]()
    var needles = List[String]()
    bundles.append(wrong_device.copy())
    needles.append("different device")
    bundles.append(empty_wrong_device^)
    needles.append("different device")
    bundles.append(wrong_color.copy())
    needles.append("color formats")
    bundles.append(empty_wrong_color^)
    needles.append("color formats")
    bundles.append(trailing_none^)
    needles.append("color formats")
    bundles.append(leading_none^)
    needles.append("color formats")
    bundles.append(wrong_samples^)
    needles.append("sample_count")
    bundles.append(extra_depth^)
    needles.append("depth-stencil format")
    bundles.append(with_multiview^)
    needles.append("multiview")
    for i in range(len(bundles)):
        var pass_ = MockPass(TEST_DEVICE, base_ctx.copy())
        replay_bundles(pass_, one(bundles[i].copy()))
        assert_equal(len(pass_.events), 2)
        assert_equal(pass_.events[0], "Reset")
        assert_true(pass_.is_error(1))
        assert_true(needles[i] in pass_.events[1])

    var pass2 = MockPass(TEST_DEVICE, base_ctx.copy())
    var both = List[BundleState]()
    both.append(wrong_color^)
    both.append(matching.copy())
    replay_bundles(pass2, both)
    assert_equal(len(pass2.events), 5)
    assert_equal(pass2.events[0], "Reset")
    assert_true(pass2.is_error(1) and "color formats" in pass2.events[1])
    assert_equal(pass2.events[2], "Pipeline(1)")
    assert_equal(pass2.events[3], "Draw(0..3, 0..1)")
    assert_equal(pass2.events[4], "Reset")

    var closed = MockPass(True)
    var pair = List[BundleState]()
    pair.append(wrong_device^)
    pair.append(matching^)
    replay_bundles(closed, pair)
    assert_equal(len(closed.events), 0)


def ds_bundle(format: TextureFormat, dro: Bool, sro: Bool) -> BundleState:
    return draw_bundle(TEST_DEVICE, with_ds(valid_desc(), format, dro, sro), Features.empty(), 1)


def check_compat(pass_ctx: PassContext, bundle: BundleState, ok: Bool) raises:
    var pass_ = MockPass(TEST_DEVICE, pass_ctx.copy())
    replay_bundles(pass_, one(bundle.copy()))
    var has_err = False
    var has_draw = False
    for i in range(len(pass_.events)):
        if pass_.events[i].startswith("Error("):
            has_err = True
        if pass_.events[i].startswith("Draw("):
            has_draw = True
    assert_equal((not has_err), ok)
    assert_equal(has_draw, ok)


def test_depth_stencil_read_only_and_aspect_normalization_compatibility() raises:
    var d24s8 = TextureFormat.Depth24PlusStencil8()
    var d32 = TextureFormat.Depth32Float()
    var s8 = TextureFormat.Stencil8()
    var color = fmt1(TextureFormat.Rgba8Unorm())
    var ds = Optional[TextureFormat](d24s8.copy())
    var ro_depth_pass = PassContext(color, ds, 1, None, True, False)
    var ro_stencil_pass = PassContext(color, ds, 1, None, False, True)
    var rw_pass = PassContext(color, ds, 1, None, False, False)

    check_compat(ro_depth_pass, ds_bundle(d24s8, False, False), False)
    check_compat(ro_depth_pass, ds_bundle(d24s8, True, False), True)
    check_compat(ro_stencil_pass, ds_bundle(d24s8, False, False), False)
    check_compat(ro_stencil_pass, ds_bundle(d24s8, False, True), True)
    check_compat(rw_pass, ds_bundle(d24s8, False, False), True)
    check_compat(rw_pass, ds_bundle(d24s8, True, True), True)

    var no_ds = draw_bundle(TEST_DEVICE, valid_desc(), Features.empty(), 2)
    check_compat(rw_pass, no_ds, False)
    check_compat(rw_pass, ds_bundle(d32, False, True), False)

    var one_color = List[Optional[Tuple[TextureFormat, UInt32]]]()
    one_color.append(Optional[Tuple[TextureFormat, UInt32]]((TextureFormat.Rgba8Unorm(), UInt32(1))))
    var d32_pass = PassContext.from_attachments(
        1, one_color.copy(), Optional[Tuple[TextureFormat, UInt32, Bool, Bool]]((d32.copy(), UInt32(1), True, False)), None
    )
    check_compat(d32_pass, ds_bundle(d32, False, False), True)
    var s8_pass = PassContext.from_attachments(
        1, one_color.copy(), Optional[Tuple[TextureFormat, UInt32, Bool, Bool]]((s8.copy(), UInt32(1), False, True)), None
    )
    check_compat(s8_pass, ds_bundle(s8, False, False), True)

    var holes = List[Optional[Tuple[TextureFormat, UInt32]]]()
    holes.append(None)
    holes.append(None)
    var hole_ctx = PassContext.from_attachments(
        2, holes, Optional[Tuple[TextureFormat, UInt32, Bool, Bool]]((d32.copy(), UInt32(4), False, False)),
        Optional[UInt32](2),
    )
    var hc = hole_ctx.color_formats()
    assert_true(len(hc) == 2 and (not hc[0]) and (not hc[1]))
    assert_true(Bool(hole_ctx.depth_stencil) and hole_ctx.depth_stencil.value() == d32)
    assert_equal(hole_ctx.sample_count, 4)
    assert_true(Bool(hole_ctx.multiview) and hole_ctx.multiview.value() == 2)
    assert_true(hole_ctx.depth_read_only)
    assert_true(hole_ctx.stencil_read_only)


struct StrictPass(Copyable, BundleTarget):
    var has_pipeline: Bool
    var has_index: Bool
    var bind_groups: UInt32
    var vertex_buffers: UInt32
    var has_immediates: Bool
    var draws: Int
    var errors: List[String]

    def __init__(out self):
        self.has_pipeline = False
        self.has_index = False
        self.bind_groups = 0
        self.vertex_buffers = 0
        self.has_immediates = False
        self.draws = 0
        self.errors = List[String]()

    def try_draw(mut self, indexed: Bool):
        if not self.has_pipeline:
            self.errors.append("no render pipeline bound")
            return
        if indexed and not self.has_index:
            self.errors.append("no index buffer bound")
            return
        self.draws += 1

    def set_pipeline(mut self, pipeline: Int):
        self.has_pipeline = True

    def set_bind_group(mut self, index: UInt32, group: Int, offsets: List[UInt32]):
        if group != NO_HANDLE:
            self.bind_groups |= UInt32(1) << index
        else:
            self.bind_groups &= ~(UInt32(1) << index)

    def set_vertex_buffer(mut self, slot: UInt32, slice: OwnedSlice):
        self.vertex_buffers |= UInt32(1) << slot

    def set_index_buffer(mut self, slice: OwnedSlice, format: IndexFormat):
        self.has_index = True

    def set_immediates(mut self, offset: UInt32, data: List[UInt8]):
        self.has_immediates = True

    def draw(mut self, vertices: Range32, instances: Range32):
        self.try_draw(False)

    def draw_indexed(mut self, indices: Range32, base_vertex: Int32, instances: Range32):
        self.try_draw(True)

    def draw_indirect(mut self, buffer: Int, offset: UInt64):
        self.try_draw(False)

    def draw_indexed_indirect(mut self, buffer: Int, offset: UInt64):
        self.try_draw(True)

    def push_debug_group(mut self, label: String):
        pass

    def pop_debug_group(mut self):
        pass

    def insert_debug_marker(mut self, label: String):
        pass

    def bundle_target(self) -> Optional[Tuple[DeviceKey, PassContext]]:
        return Optional[Tuple[DeviceKey, PassContext]]((TEST_DEVICE, default_context()))

    def reset_bundle_state(mut self):
        self.has_pipeline = False
        self.has_index = False
        self.bind_groups = 0
        self.vertex_buffers = 0
        self.has_immediates = False

    def report_validation(mut self, message: String):
        self.errors.append(message)


def test_inherited_binding_rejection_after_reset() raises:
    var slice = OwnedSlice(3, 0, 16)
    var pass_ = StrictPass()
    pass_.set_pipeline(1)
    pass_.set_bind_group(0, 2, no_offsets())
    pass_.set_vertex_buffer(0, slice)
    pass_.set_index_buffer(slice, IndexFormat.Uint16)
    pass_.set_immediates(0, bytes(1, 2, 3, 4))

    var bundle = draw_bundle(TEST_DEVICE, valid_desc(), Features.empty(), 10)
    replay_bundles(pass_, one(bundle^))
    assert_equal(pass_.draws, 1)
    assert_equal(len(pass_.errors), 0)
    assert_true((not pass_.has_pipeline) and (not pass_.has_index) and (not pass_.has_immediates))
    assert_true(pass_.bind_groups == 0 and pass_.vertex_buffers == 0)

    pass_.draw(r(0, 3), r(0, 1))
    pass_.draw_indexed(r(0, 3), 0, r(0, 1))
    pass_.draw_indirect(3, 0)
    pass_.draw_indexed_indirect(3, 0)
    assert_equal(pass_.draws, 1)
    assert_equal(len(pass_.errors), 4)

    pass_.set_pipeline(1)
    pass_.draw_indexed(r(0, 3), 0, r(0, 1))
    pass_.draw_indexed_indirect(3, 0)
    assert_equal(pass_.draws, 1)
    assert_equal(len(pass_.errors), 6)
    assert_true("index buffer" in pass_.errors[4])
    assert_true("index buffer" in pass_.errors[5])

    pass_.set_index_buffer(slice, IndexFormat.Uint16)
    pass_.draw_indexed(r(0, 3), 0, r(0, 1))
    pass_.draw_indexed_indirect(3, 0)
    assert_equal(pass_.draws, 3)
    assert_equal(len(pass_.errors), 6)


def open_noop(mut keys: DeviceKeySource) raises -> NoopDevice:
    var desc = InstanceDescriptor.new_without_display_handle()
    desc.backends = Backends.NOOP
    desc.backend_options.noop.enable = True
    var instance = NoopInstance(keys, desc)
    var a = instance.request_adapter(RequestAdapterOptions())
    return a.adapter.request_device(keys, DeviceDescriptor())


def test_noop_render_pass_execute_bundles() raises:
    """The `assert_public_facade_api_compiles` flow on the noop device."""
    var keys = DeviceKeySource()
    var dev = open_noop(keys)
    var tex = dev.create_texture(
        TextureDescriptor(
            "t", Extent3d(4, 4, 1), 1, 1, TextureDimension.D2, TextureFormat.Rgba8Unorm(), TextureUsages.RENDER_ATTACHMENT
        )
    )
    var view = dev.create_view(tex, TextureViewDescriptor())
    var pipeline = dev.create_render_pipeline(TextureFormat.Rgba8Unorm())
    var bg = dev.create_bind_group()
    var desc = RenderBundleEncoderDescriptor()
    desc.label = Optional[String]("facade")
    desc.color_formats = fmt1(TextureFormat.Rgba8Unorm())
    desc.sample_count = 1
    var enc = create_render_bundle_encoder(dev, desc)
    enc.push_debug_group("g")
    enc.set_pipeline(pipeline)
    enc.set_bind_group(0, bg, no_offsets())
    enc.set_bind_group(2, NO_HANDLE, no_offsets())
    enc.insert_debug_marker("m")
    enc.draw(r(0, 3), r(0, 1))
    enc.pop_debug_group()
    var bundle = enc.finish(RenderBundleDescriptor(), dev.hub)

    var bad_desc = RenderBundleEncoderDescriptor()
    bad_desc.color_formats = fmt1(TextureFormat.Bgra8Unorm())
    bad_desc.sample_count = 1
    var other = create_render_bundle_encoder(dev, bad_desc)
    var mismatched = other.finish(RenderBundleDescriptor(), dev.hub)

    var cenc = dev.create_command_encoder()
    var views = List[Int]()
    views.append(view)
    var pass_ = cenc.begin_render_pass(dev, views^)
    var scope = dev.push_error_scope(ErrorFilter.Validation)
    var list = List[BundleState]()
    list.append(bundle.copy())
    list.append(bundle.copy())
    execute_bundles(dev, pass_, list)
    assert_false(Bool(dev.pop_error_scope(scope)))
    assert_equal(pass_.draws, 2)
    execute_bundles(dev, pass_, List[BundleState]())

    var scope2 = dev.push_error_scope(ErrorFilter.Validation)
    var bad = List[BundleState]()
    bad.append(mismatched^)
    execute_bundles(dev, pass_, bad)
    var err = dev.pop_error_scope(scope2)
    assert_true(Bool(err))
    assert_true("color formats" in err.value().display())
    cenc.end_render_pass(pass_^)
    assert_equal(cenc.draw_count, 2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
