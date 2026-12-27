# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/bundle.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Backend-neutral recorded render bundles (`RenderBundleEncoder`, `RenderBundle`, and
`RenderPass::execute_bundles`).

Deviations: pipeline, bind group and buffer handles are `Int` (the noop arena indices), so the
Rust `Recorder<P, G, B>` is the one concrete `Recorder`; a bundle does not keep the underlying
resources alive (no `Arc`), so the Rust test that watches `Weak` handles is ported without those
assertions. `Range<u32>` is `Range32`; `IndexFormat` lives here. The shared `Arc<ErrorHub>` is an
explicit `mut hub: ErrorHub` argument of `Recorder.new` / `finish` plus a `has_hub` flag (an
`Optional` cannot hold a mutable borrow). `RenderBundle` is the `BundleState` value (no `Arc`
identity or `Clone`/`Hash` facade). `BundleTarget` is a trait; `NoopBundleTarget` adapts a
`NoopRenderPass` (the only backend in scope) and collects validation errors, which
`execute_bundles` reports to the device hub afterwards.
"""

from rune_gpu.gpu_bundle_check import *
from rune_gpu.gpu_error_hub import ErrorHub
from rune_gpu.gpu_flags import Features
from rune_gpu.gpu_format import TextureFormat
from rune_gpu.gpu_limits import Limits
from rune_gpu.gpu_noop import NoopDevice, NoopRenderPass
from rune_gpu.gpu_types import IMMEDIATE_DATA_ALIGNMENT, DeviceKey, NO_HANDLE


enum IndexFormat(Copyable, ImplicitlyCopyable, Equatable):
    case Uint16
    case Uint32


@fieldwise_init
struct Range32(Copyable, ImplicitlyCopyable, Equatable):
    var start: UInt32
    var end: UInt32


@fieldwise_init
struct RangeUsize(Copyable, ImplicitlyCopyable, Equatable):
    var start: Int
    var end: Int


@fieldwise_init
struct OwnedSlice(Copyable, Equatable):
    var buffer: Int
    var offset: UInt64
    var size: UInt64


union BundleCmd(Copyable):
    case SetPipeline(Int)
    case SetBindGroup(UInt32, Int, RangeUsize)  # index, group (NO_HANDLE = None), offsets range
    case SetVertexBuffer(UInt32, OwnedSlice)
    case SetIndexBuffer(OwnedSlice, IndexFormat)
    case SetImmediates(UInt32, RangeUsize)
    case Draw(Range32, Range32)
    case DrawIndexed(Range32, Int32, Range32)
    case DrawIndirect(Int, UInt64)
    case DrawIndexedIndirect(Int, UInt64)
    case PushDebugGroup(RangeUsize)
    case PopDebugGroup()
    case InsertDebugMarker(RangeUsize)


struct RecordedBundle(Copyable):
    var device_key: DeviceKey
    var context: PassContext
    var commands: List[BundleCmd]
    var dynamic_offsets: List[UInt32]
    var immediates: List[UInt8]
    var labels: String

    def __init__(
        out self,
        device_key: DeviceKey,
        var context: PassContext,
        var commands: List[BundleCmd],
        var dynamic_offsets: List[UInt32],
        var immediates: List[UInt8],
        var labels: String,
    ):
        self.device_key = device_key
        self.context = context^
        self.commands = commands^
        self.dynamic_offsets = dynamic_offsets^
        self.immediates = immediates^
        self.labels = labels^


union BundleState(Copyable):
    case Valid(RecordedBundle)
    case Invalid(String)


union EncoderError(Copyable):
    case Reported(String)
    case Pending(String)


trait BundleTarget:
    def set_pipeline(mut self, pipeline: Int):
        ...

    def set_bind_group(mut self, index: UInt32, group: Int, offsets: List[UInt32]):
        ...

    def set_vertex_buffer(mut self, slot: UInt32, slice: OwnedSlice):
        ...

    def set_index_buffer(mut self, slice: OwnedSlice, format: IndexFormat):
        ...

    def set_immediates(mut self, offset: UInt32, data: List[UInt8]):
        ...

    def draw(mut self, vertices: Range32, instances: Range32):
        ...

    def draw_indexed(mut self, indices: Range32, base_vertex: Int32, instances: Range32):
        ...

    def draw_indirect(mut self, buffer: Int, offset: UInt64):
        ...

    def draw_indexed_indirect(mut self, buffer: Int, offset: UInt64):
        ...

    def push_debug_group(mut self, label: String):
        ...

    def pop_debug_group(mut self):
        ...

    def insert_debug_marker(mut self, label: String):
        ...

    def bundle_target(self) -> Optional[Tuple[DeviceKey, PassContext]]:
        ...

    def reset_bundle_state(mut self):
        ...

    def report_validation(mut self, message: String):
        ...


struct Recorder(Copyable):
    var device_key: DeviceKey
    var context: PassContext
    var label: Optional[String]
    var has_hub: Bool
    var commands: List[BundleCmd]
    var dynamic_offsets: List[UInt32]
    var immediates: List[UInt8]
    var labels: String
    var has_pipeline: Bool
    var has_index: Bool
    var debug_group_depth: UInt32
    var error: Optional[EncoderError]

    def __init__(
        out self,
        device_key: DeviceKey,
        desc: RenderBundleEncoderDescriptor,
        features: Features,
        limits: Limits,
        has_hub: Bool,
        mut hub: ErrorHub,
    ):
        var checked = validate_encoder_descriptor(desc, features, limits)
        self.device_key = device_key
        self.label = desc.label.copy()
        self.has_hub = has_hub
        self.commands = List[BundleCmd]()
        self.dynamic_offsets = List[UInt32]()
        self.immediates = List[UInt8]()
        self.labels = String("")
        self.has_pipeline = False
        self.has_index = False
        self.debug_group_depth = 0
        if checked.ok:
            self.context = checked.context.copy()
            self.error = None
        else:
            var name = desc.label.or_else(String("render bundle"))
            var full = name + ": " + checked.err
            if has_hub:
                hub.report_validation(full)
            self.context = PassContext()
            self.error = Optional[EncoderError](EncoderError.Reported(full))

    def fail(mut self, message: String):
        if not self.error:
            self.error = Optional[EncoderError](EncoderError.Pending(message))

    def _no_error(self) -> Bool:
        return not self.error

    def push_label(mut self, label: String) -> RangeUsize:
        var start = self.labels.byte_length()
        self.labels += label
        return RangeUsize(start, self.labels.byte_length())

    def check_draw(mut self, call_name: String, indexed: Bool) -> Bool:
        if self.error:
            return False
        if not self.has_pipeline:
            self.fail(call_name + ": no render pipeline bound")
            return False
        if indexed and not self.has_index:
            self.fail(call_name + ": no index buffer bound")
            return False
        return True

    def set_pipeline(mut self, pipeline: Int):
        if self._no_error():
            self.has_pipeline = True
            self.commands.append(BundleCmd.SetPipeline(pipeline))

    def set_bind_group(mut self, index: UInt32, group: Int, offsets: List[UInt32]):
        if self._no_error():
            var start = len(self.dynamic_offsets)
            for o in offsets:
                self.dynamic_offsets.append(o)
            self.commands.append(
                BundleCmd.SetBindGroup(index, group, RangeUsize(start, len(self.dynamic_offsets)))
            )

    def set_vertex_buffer(mut self, slot: UInt32, buffer: Int, offset: UInt64, size: UInt64):
        if self._no_error():
            self.commands.append(BundleCmd.SetVertexBuffer(slot, OwnedSlice(buffer, offset, size)))

    def set_index_buffer(mut self, buffer: Int, offset: UInt64, size: UInt64, format: IndexFormat):
        if self._no_error():
            self.has_index = True
            self.commands.append(BundleCmd.SetIndexBuffer(OwnedSlice(buffer, offset, size), format))

    def set_immediates(mut self, offset: UInt32, data: List[UInt8]):
        if self.error:
            return
        if len(data) > Int(UInt32.max):
            self.fail("RenderBundleEncoder::set_immediates: data length exceeds u32::MAX")
            return
        var length = UInt32(len(data))
        var align = IMMEDIATE_DATA_ALIGNMENT
        if offset % align != 0 or length % align != 0:
            self.fail(
                String("RenderBundleEncoder::set_immediates: offset (")
                + String(offset)
                + ") and length ("
                + String(length)
                + ") must be "
                + String(align)
                + "-byte aligned"
            )
            return
        if UInt64(offset) + UInt64(length) > UInt64(UInt32.max):
            self.fail(
                String("RenderBundleEncoder::set_immediates: range ")
                + String(offset)
                + "..+"
                + String(length)
                + " overflows u32"
            )
            return
        var start = len(self.immediates)
        for b in data:
            self.immediates.append(b)
        self.commands.append(BundleCmd.SetImmediates(offset, RangeUsize(start, len(self.immediates))))

    def draw(mut self, vertices: Range32, instances: Range32):
        if self.check_draw("RenderBundleEncoder::draw", False):
            self.commands.append(BundleCmd.Draw(vertices, instances))

    def draw_indexed(mut self, indices: Range32, base_vertex: Int32, instances: Range32):
        if self.check_draw("RenderBundleEncoder::draw_indexed", True):
            self.commands.append(BundleCmd.DrawIndexed(indices, base_vertex, instances))

    def draw_indirect(mut self, buffer: Int, offset: UInt64):
        if self.check_draw("RenderBundleEncoder::draw_indirect", False):
            self.commands.append(BundleCmd.DrawIndirect(buffer, offset))

    def draw_indexed_indirect(mut self, buffer: Int, offset: UInt64):
        if self.check_draw("RenderBundleEncoder::draw_indexed_indirect", True):
            self.commands.append(BundleCmd.DrawIndexedIndirect(buffer, offset))

    def push_debug_group(mut self, label: String):
        if self.error:
            return
        if self.debug_group_depth == UInt32.max:
            self.fail("RenderBundleEncoder::push_debug_group: debug group nesting overflow")
            return
        self.debug_group_depth += 1
        var r = self.push_label(label)
        self.commands.append(BundleCmd.PushDebugGroup(r))

    def pop_debug_group(mut self):
        if self.error:
            return
        if self.debug_group_depth == 0:
            self.fail("RenderBundleEncoder::pop_debug_group: no active debug group")
            return
        self.debug_group_depth -= 1
        self.commands.append(BundleCmd.PopDebugGroup())

    def insert_debug_marker(mut self, label: String):
        if self._no_error():
            var r = self.push_label(label)
            self.commands.append(BundleCmd.InsertDebugMarker(r))

    def finish(mut self, desc: RenderBundleDescriptor, mut hub: ErrorHub) -> BundleState:
        if (not self.error) and self.debug_group_depth != 0:
            self.error = Optional[EncoderError](
                EncoderError.Pending("render bundle ended with an unclosed debug group (missing pop_debug_group)")
            )
        var name = desc.label.or_else(self.label.or_else(String("render bundle")))
        if self.error:
            var err = self.error.value().copy()
            match err:
                case EncoderError.Reported(msg):
                    return BundleState.Invalid(msg)
                case EncoderError.Pending(msg2):
                    var full = name + ": " + msg2
                    if self.has_hub:
                        hub.report_validation(full)
                    return BundleState.Invalid(full)
        return BundleState.Valid(
            RecordedBundle(
                self.device_key,
                self.context.copy(),
                self.commands.copy(),
                self.dynamic_offsets.copy(),
                self.immediates.copy(),
                self.labels,
            )
        )


def _slice_str(s: String, r: RangeUsize) -> String:
    return String(unsafe_from_utf8=s.as_bytes()[r.start : r.end])


def replay[T: BundleTarget](bundle: RecordedBundle, mut target: T):
    for ci in range(len(bundle.commands)):
        var cmd = bundle.commands[ci].copy()
        match cmd:
            case BundleCmd.SetPipeline(p):
                target.set_pipeline(p)
            case BundleCmd.SetBindGroup(i, g, r):
                var offs = List[UInt32]()
                for k in range(r.start, r.end):
                    offs.append(bundle.dynamic_offsets[k])
                target.set_bind_group(i, g, offs)
            case BundleCmd.SetVertexBuffer(slot, s):
                target.set_vertex_buffer(slot, s)
            case BundleCmd.SetIndexBuffer(s2, fmt):
                target.set_index_buffer(s2, fmt)
            case BundleCmd.SetImmediates(off, r2):
                var data = List[UInt8]()
                for k in range(r2.start, r2.end):
                    data.append(bundle.immediates[k])
                target.set_immediates(off, data)
            case BundleCmd.Draw(v, ins):
                target.draw(v, ins)
            case BundleCmd.DrawIndexed(idx, base, ins2):
                target.draw_indexed(idx, base, ins2)
            case BundleCmd.DrawIndirect(b, off2):
                target.draw_indirect(b, off2)
            case BundleCmd.DrawIndexedIndirect(b2, off3):
                target.draw_indexed_indirect(b2, off3)
            case BundleCmd.PushDebugGroup(r3):
                target.push_debug_group(_slice_str(bundle.labels, r3))
            case BundleCmd.PopDebugGroup():
                target.pop_debug_group()
            case BundleCmd.InsertDebugMarker(r4):
                target.insert_debug_marker(_slice_str(bundle.labels, r4))


def replay_bundles[T: BundleTarget](mut target: T, bundles: List[BundleState]):
    var bt = target.bundle_target()
    if not bt:
        return
    var pair = bt.value().copy()
    var pass_device = pair[0]
    var started = False
    for bi in range(len(bundles)):
        if not started:
            target.reset_bundle_state()
            started = True
        var bundle = bundles[bi].copy()
        match bundle:
            case BundleState.Invalid(reason):
                target.report_validation(
                    String("RenderPass::execute_bundles: invalid render bundle (") + reason + ")"
                )
            case BundleState.Valid(recorded):
                var bad = check_bundle_target(pass_device, pair[1], recorded.device_key, recorded.context)
                if bad:
                    target.report_validation(String("RenderPass::execute_bundles: ") + bad.value())
                elif len(recorded.commands) != 0:
                    replay(recorded, target)
                    target.reset_bundle_state()


# -- the noop backend -----------------------------------------------------------------------
struct NoopBundleTarget(Copyable, BundleTarget):
    """Adapts a `NoopRenderPass`: the noop pass keeps only a pipeline, bind groups and a draw count."""
    var pass_: NoopRenderPass
    var device_key: DeviceKey
    var errors: List[String]

    def __init__(out self, var pass_: NoopRenderPass, device_key: DeviceKey):
        self.pass_ = pass_^
        self.device_key = device_key
        self.errors = List[String]()

    def set_pipeline(mut self, pipeline: Int):
        self.pass_.set_pipeline(pipeline)

    def set_bind_group(mut self, index: UInt32, group: Int, offsets: List[UInt32]):
        self.pass_.set_bind_group(Int(index), group)

    def set_vertex_buffer(mut self, slot: UInt32, slice: OwnedSlice):
        pass

    def set_index_buffer(mut self, slice: OwnedSlice, format: IndexFormat):
        pass

    def set_immediates(mut self, offset: UInt32, data: List[UInt8]):
        pass

    def draw(mut self, vertices: Range32, instances: Range32):
        self.pass_.draw(vertices.end - vertices.start, instances.end - instances.start)

    def draw_indexed(mut self, indices: Range32, base_vertex: Int32, instances: Range32):
        self.pass_.draw(indices.end - indices.start, instances.end - instances.start)

    def draw_indirect(mut self, buffer: Int, offset: UInt64):
        self.pass_.draw(0, 0)

    def draw_indexed_indirect(mut self, buffer: Int, offset: UInt64):
        self.pass_.draw(0, 0)

    def push_debug_group(mut self, label: String):
        pass

    def pop_debug_group(mut self):
        pass

    def insert_debug_marker(mut self, label: String):
        pass

    def bundle_target(self) -> Optional[Tuple[DeviceKey, PassContext]]:
        if self.pass_.has_target:
            return Optional[Tuple[DeviceKey, PassContext]]((self.device_key, self.pass_.context.copy()))
        return None

    def reset_bundle_state(mut self):
        pass

    def report_validation(mut self, message: String):
        self.errors.append(message)


def create_render_bundle_encoder(mut dev: NoopDevice, desc: RenderBundleEncoderDescriptor) -> Recorder:
    return Recorder(dev.key, desc, dev.features, dev.limits, True, dev.hub)


def execute_bundles(mut dev: NoopDevice, mut pass_: NoopRenderPass, bundles: List[BundleState]):
    """`RenderPass::execute_bundles`; validation errors go to the device error hub."""
    var target = NoopBundleTarget(pass_.copy(), dev.key)
    replay_bundles(target, bundles)
    pass_ = target.pass_.copy()
    for i in range(len(target.errors)):
        dev.hub.report_validation(target.errors[i])
