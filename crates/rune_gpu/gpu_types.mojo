# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/types/mod.rs, types/counters.rs, types/options.rs and types/descriptors.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Standalone wgpu-types compatible data types of rune-gpu (core, options, descriptors, counters).

DESIGN CHOICE: how the backend-neutral API works without trait objects or closures (Mojo 1.3 has
neither). rune-gpu's facade (`Instance`, `Adapter`, `Device`, `Queue`, `CommandEncoder`, ...) is
shaped like wgpu, with one concrete type per backend behind an enum (`NativeOrNoop`) and `Arc`
handles. The port keeps that shape but replaces the three Rust mechanisms:

1. Resource handles. A backend owns arenas (parallel `List`s) of its resources and hands out
   `Int` handles (`BufferId`, `TextureId`, ... are plain `Int` indices, `-1` means "none").
   There are no reference-counted handles, so Rust's drop-based live counters become explicit
   `release_*` calls and `destroy()`.
2. Backend neutrality. The in-scope backend is the noop one (`gpu_noop.mojo`), so the neutral
   algorithms (mipmap generation in `gpu_mipmap.mojo`, render bundles in `gpu_bundle.mojo`)
   operate directly on `NoopDevice`/`NoopCommandEncoder`/`NoopRenderPass`: there is no
   `GpuDevice` trait yet. Where a neutral algorithm needs a *pluggable* target the Rust code
   already has a trait (`BundleTarget`, ported as a trait with generic `replay_bundles[T]`), and the
   health/pick/cache strategies are traits too (`PollTarget`, `PickSource`, `CacheDriver`,
   `ScopeDriver`). Native Metal/Vulkan/DX12/WebGPU backends (later steps) provide their own
   structs implementing those traits, and may add a device trait then. `NativeOrNoop` (a `union`)
   is kept for code that must hold either kind.
3. Closures and callbacks. A callback becomes a numeric token plus an event log: registering
   gives an `Int` token, firing appends a record (`DeviceEvent`) to a list the owner drains
   (`take_events()`). Strategy-style callbacks (`enumerate`, `request`, ...) are traits
   implemented by a small state struct (`PickSource`, `PollTarget`, `CacheDriver`). Where Rust
   stores a plain `fn` pointer (the WGSL hook table) a struct stores `def(...) thin -> ...`.

Also different from Rust (each is repeated where it matters): no process-wide statics (Mojo 1.3
has no global `var`), so `DeviceKey::next()` is `DeviceKeySource.next()` on an explicit source;
Rust panics that tests expect (`should_panic`) become `raises` with the same message; the
`Arc<Mutex<..>>` sharing between threads is dropped (the port is single-threaded); `Option<&str>`
labels are `String` (empty string means "no label" only where the Rust code never distinguishes).
"""

from rune_core.gpu_adapter_info import AdapterInfo, Backend, DeviceType
from rune_gpu.gpu_flags import (
    Backends,
    BufferUsages,
    BufferUses,
    Features,
    InstanceFlags,
    TextureUsages,
    WgslLanguageFeatures,
)
from rune_gpu.gpu_format import (
    Extent3d,
    TextureAspect,
    TextureFormat,
)
from rune_gpu.gpu_limits import Limits

comptime COPY_BYTES_PER_ROW_ALIGNMENT: UInt32 = 256
comptime QUERY_RESOLVE_BUFFER_ALIGNMENT: UInt64 = 256
comptime COPY_BUFFER_ALIGNMENT: UInt64 = 4
comptime MAP_ALIGNMENT: UInt64 = 8
comptime VERTEX_ALIGNMENT: UInt64 = 4
comptime IMMEDIATE_DATA_ALIGNMENT: UInt32 = 4
comptime STORAGE_BINDING_SIZE_ALIGNMENT: UInt32 = 4
comptime QUERY_SET_MAX_QUERIES: UInt32 = 4096
comptime QUERY_SIZE: UInt32 = 8

# Handle types: plain Int indices into backend arenas (see the DESIGN CHOICE above).
comptime BufferId = Int
comptime TextureId = Int
comptime ViewId = Int
comptime SamplerId = Int
comptime BindGroupLayoutId = Int
comptime BindGroupId = Int
comptime PipelineLayoutId = Int
comptime ShaderModuleId = Int
comptime RenderPipelineId = Int
comptime ComputePipelineId = Int
comptime NO_HANDLE = -1
comptime BufferAddress = UInt64
comptime BufferSize = UInt64


@fieldwise_init
struct DeviceKey(Copyable, ImplicitlyCopyable, Equatable):
    """Process-unique non-zero device identity."""
    var value: UInt64

    def as_u64(self) -> UInt64:
        return self.value

    def __eq__(self, o: DeviceKey) -> Bool:
        return self.value == o.value

    def __ne__(self, o: DeviceKey) -> Bool:
        return self.value != o.value


struct DeviceKeySource(Copyable):
    """Replaces the `NEXT_DEVICE_KEY` static: hand one source to everything that makes keys."""
    var next_value: UInt64

    def __init__(out self):
        self.next_value = 1

    def next(mut self) -> DeviceKey:
        var id = self.next_value
        self.next_value += 1
        return DeviceKey(max(id, UInt64(1)))


@fieldwise_init
struct Color(Copyable, ImplicitlyCopyable, Equatable):
    var r: Float64
    var g: Float64
    var b: Float64
    var a: Float64

    comptime TRANSPARENT = Color(0.0, 0.0, 0.0, 0.0)
    comptime BLACK = Color(0.0, 0.0, 0.0, 1.0)
    comptime WHITE = Color(1.0, 1.0, 1.0, 1.0)
    comptime RED = Color(1.0, 0.0, 0.0, 1.0)
    comptime GREEN = Color(0.0, 1.0, 0.0, 1.0)
    comptime BLUE = Color(0.0, 0.0, 1.0, 1.0)

    def __init__(out self):
        self.r = 0.0
        self.g = 0.0
        self.b = 0.0
        self.a = 0.0

    def __eq__(self, o: Color) -> Bool:
        return self.r == o.r and self.g == o.g and self.b == o.b and self.a == o.a


@fieldwise_init
struct Origin3d(Copyable, ImplicitlyCopyable, Equatable):
    var x: UInt32
    var y: UInt32
    var z: UInt32

    comptime ZERO = Origin3d(0, 0, 0)

    def __init__(out self):
        self.x = 0
        self.y = 0
        self.z = 0

    def to_2d(self) -> Origin2d:
        return Origin2d(self.x, self.y)

    def debug(self) -> String:
        return String("(") + String(self.x) + ", " + String(self.y) + ", " + String(self.z) + ")"


@fieldwise_init
struct Origin2d(Copyable, ImplicitlyCopyable, Equatable):
    var x: UInt32
    var y: UInt32

    comptime ZERO = Origin2d(0, 0)

    def to_3d(self, z: UInt32) -> Origin3d:
        return Origin3d(self.x, self.y, z)

    def debug(self) -> String:
        return String("(") + String(self.x) + ", " + String(self.y) + ")"


@fieldwise_init
struct SubmissionIndex(Copyable, ImplicitlyCopyable, Equatable):
    var index: UInt64

    @staticmethod
    def new(index: UInt64) -> SubmissionIndex:
        return SubmissionIndex(index)


struct PollType(Copyable):
    """`PollType`: `Poll`, or `Wait { submission_index, timeout }` (timeout in nanoseconds)."""
    var is_wait_kind: Bool
    var submission_index: Optional[SubmissionIndex]
    var timeout_ns: Optional[UInt64]

    def __init__(out self, is_wait_kind: Bool, submission_index: Optional[SubmissionIndex], timeout_ns: Optional[UInt64]):
        self.is_wait_kind = is_wait_kind
        self.submission_index = submission_index
        self.timeout_ns = timeout_ns

    @staticmethod
    def wait_indefinitely() -> PollType:
        return PollType(True, None, None)

    @staticmethod
    def wait_for(submission_index: SubmissionIndex) -> PollType:
        return PollType(True, Optional[SubmissionIndex](submission_index), None)

    @staticmethod
    def poll() -> PollType:
        return PollType(False, None, None)

    def is_wait(self) -> Bool:
        return self.is_wait_kind


enum PollStatus(Copyable, ImplicitlyCopyable, Equatable):
    case QueueEmpty
    case WaitSucceeded
    case Poll

    def is_queue_empty(self) -> Bool:
        return self == PollStatus.QueueEmpty

    def wait_finished(self) -> Bool:
        return self == PollStatus.WaitSucceeded or self == PollStatus.QueueEmpty

    def debug(self) -> String:
        match self:
            case PollStatus.QueueEmpty:
                return "QueueEmpty"
            case PollStatus.WaitSucceeded:
                return "WaitSucceeded"
            case PollStatus.Poll:
                return "Poll"


union PollError(Copyable, Equatable):
    case Timeout()
    case WrongSubmissionIndex(UInt64, UInt64)

    def display(self) -> String:
        match self:
            case PollError.Timeout():
                return "The requested Wait timed out before the submission was completed."
            case PollError.WrongSubmissionIndex(requested, successful):
                return (
                    String("Tried to wait using a submission index (")
                    + String(requested)
                    + ") that has not been returned by a successful submission (last successful submission: "
                    + String(successful)
                )


@fieldwise_init
struct PresentationTimestamp(Copyable, ImplicitlyCopyable, Equatable):
    var value: UInt128

    comptime INVALID_TIMESTAMP = PresentationTimestamp(UInt128.max)

    def is_invalid(self) -> Bool:
        return self.value == UInt128.max


@fieldwise_init
struct PastPresentationTiming(Copyable, ImplicitlyCopyable, Equatable):
    var present_id: UInt32
    var desired_present_time_ns: UInt64
    var actual_present_time_ns: UInt64
    var earliest_present_time_ns: UInt64
    var present_margin_ns: UInt64

    def __init__(out self):
        self.present_id = 0
        self.desired_present_time_ns = 0
        self.actual_present_time_ns = 0
        self.earliest_present_time_ns = 0
        self.present_margin_ns = 0


enum PowerPreference(Copyable, ImplicitlyCopyable, Equatable):
    case None_
    case LowPower
    case HighPerformance

    @staticmethod
    def from_env_value(value: Optional[String]) -> Optional[PowerPreference]:
        """`PowerPreference::from_env` with the variable value passed in."""
        if not value:
            return None
        var v = value.value().lower()
        if v == "low":
            return Optional[PowerPreference](PowerPreference.LowPower)
        if v == "high":
            return Optional[PowerPreference](PowerPreference.HighPerformance)
        if v == "none":
            return Optional[PowerPreference](PowerPreference.None_)
        return None

    @staticmethod
    def from_env() -> Optional[PowerPreference]:
        from std.os import getenv

        var v = getenv("WGPU_POWER_PREF")
        if len(v.as_bytes()) == 0:
            return None
        return PowerPreference.from_env_value(Optional[String](v))

    def debug(self) -> String:
        match self:
            case PowerPreference.None_:
                return "None"
            case PowerPreference.LowPower:
                return "LowPower"
            case PowerPreference.HighPerformance:
                return "HighPerformance"


@fieldwise_init
struct MemoryHints(Copyable, ImplicitlyCopyable, Equatable):
    """`MemoryHints`: kind 0 Performance, 1 MemoryUsage, 2 Manual { block size range }."""
    var kind: UInt8
    var block_start: UInt64
    var block_end: UInt64

    def __init__(out self):
        self.kind = 0
        self.block_start = 0
        self.block_end = 0


@fieldwise_init
struct ExperimentalFeatures(Copyable, ImplicitlyCopyable, Equatable):
    var enabled: Bool

    @staticmethod
    def disabled() -> ExperimentalFeatures:
        return ExperimentalFeatures(False)

    @staticmethod
    def enabled_unsafe() -> ExperimentalFeatures:
        return ExperimentalFeatures(True)

    def is_enabled(self) -> Bool:
        return self.enabled


@fieldwise_init
struct ShaderRuntimeChecks(Copyable, ImplicitlyCopyable, Equatable):
    var bounds_checks: Bool
    var force_loop_bounding: Bool
    var ray_query_initialization_tracking: Bool
    var task_shader_dispatch_tracking: Bool
    var mesh_shader_primitive_indices_clamp: Bool
    var int_div_checks: Bool

    @staticmethod
    def checked() -> ShaderRuntimeChecks:
        return ShaderRuntimeChecks(True, True, True, True, True, True)

    @staticmethod
    def unchecked() -> ShaderRuntimeChecks:
        return ShaderRuntimeChecks(False, False, False, False, False, False)

    def __init__(out self):
        self = Self.checked()


# -- counters.rs ---------------------------------------------------------------------------
# Rust gates the counters behind the `test-gpu-counters` feature (off by default: read() is 0).
comptime TEST_GPU_COUNTERS = False


struct InternalCounter(Copyable):
    var value: Int

    def __init__(out self):
        self.value = 0

    def read(self) -> Int:
        comptime if TEST_GPU_COUNTERS:
            return self.value
        else:
            return 0

    def take(mut self) -> Int:
        comptime if TEST_GPU_COUNTERS:
            var v = self.value
            self.value = 0
            return v
        else:
            return 0

    def add(mut self, val: Int):
        comptime if TEST_GPU_COUNTERS:
            # Rust fetch_add/fetch_sub on isize wrap on overflow; Mojo `+`/`-` on Int wrap the
            # same way (probed: Int.MAX + 1 == Int.MIN). Mojo 1.3 has no `&+`/`&-` operator.
            self.value = self.value + val

    def sub(mut self, val: Int):
        comptime if TEST_GPU_COUNTERS:
            self.value = self.value - val

    def set(mut self, val: Int):
        comptime if TEST_GPU_COUNTERS:
            self.value = val


struct HalCounters(Copyable):
    var buffers: InternalCounter
    var textures: InternalCounter
    var texture_views: InternalCounter
    var bind_groups: InternalCounter
    var bind_group_layouts: InternalCounter
    var render_pipelines: InternalCounter
    var compute_pipelines: InternalCounter
    var pipeline_layouts: InternalCounter
    var samplers: InternalCounter
    var command_encoders: InternalCounter
    var shader_modules: InternalCounter
    var query_sets: InternalCounter
    var fences: InternalCounter
    var buffer_memory: InternalCounter
    var texture_memory: InternalCounter
    var memory_allocations: InternalCounter

    def __init__(out self):
        self.buffers = InternalCounter()
        self.textures = InternalCounter()
        self.texture_views = InternalCounter()
        self.bind_groups = InternalCounter()
        self.bind_group_layouts = InternalCounter()
        self.render_pipelines = InternalCounter()
        self.compute_pipelines = InternalCounter()
        self.pipeline_layouts = InternalCounter()
        self.samplers = InternalCounter()
        self.command_encoders = InternalCounter()
        self.shader_modules = InternalCounter()
        self.query_sets = InternalCounter()
        self.fences = InternalCounter()
        self.buffer_memory = InternalCounter()
        self.texture_memory = InternalCounter()
        self.memory_allocations = InternalCounter()


struct InternalCounters(Copyable):
    var hal: HalCounters

    def __init__(out self):
        self.hal = HalCounters()


@fieldwise_init
struct AllocationReport(Copyable):
    var name: String
    var offset: UInt64
    var size: UInt64

    def debug(self) -> String:
        var n = String("--") if len(self.name.as_bytes()) == 0 else self.name
        return String('"') + n + '": ' + String(self.size) + " B"


@fieldwise_init
struct MemoryBlockReport(Copyable):
    var size: UInt64
    var allocations_start: Int
    var allocations_end: Int


struct AllocatorReport(Copyable):
    var allocations: List[AllocationReport]
    var blocks: List[MemoryBlockReport]
    var total_allocated_bytes: UInt64
    var total_reserved_bytes: UInt64

    def __init__(out self):
        self.allocations = List[AllocationReport]()
        self.blocks = List[MemoryBlockReport]()
        self.total_allocated_bytes = 0
        self.total_reserved_bytes = 0


# -- options.rs ----------------------------------------------------------------------------
@fieldwise_init
struct MemoryBudgetThresholds(Copyable, ImplicitlyCopyable):
    var for_resource_creation: Optional[UInt8]
    var for_device_loss: Optional[UInt8]

    def __init__(out self):
        self.for_resource_creation = None
        self.for_device_loss = None


enum Dx12SwapchainKind(Copyable, ImplicitlyCopyable, Equatable):
    case DxgiFromHwnd
    case DxgiFromVisual

    @staticmethod
    def parse_env(value: String) -> Optional[Dx12SwapchainKind]:
        var v = value.lower()
        if v == "dxgifromvisual" or v == "visual":
            return Optional[Dx12SwapchainKind](Dx12SwapchainKind.DxgiFromVisual)
        if v == "dxgifromhwnd" or v == "hwnd":
            return Optional[Dx12SwapchainKind](Dx12SwapchainKind.DxgiFromHwnd)
        return None


struct Dx12Compiler(Copyable, Equatable):
    """kind 0 Fxc, 1 DynamicDxc { dxc_path }, 2 StaticDxc, 3 Auto (default)."""
    var kind: UInt8
    var dxc_path: String

    def __init__(out self):
        self.kind = 3
        self.dxc_path = String("")

    def __init__(out self, kind: UInt8, dxc_path: String):
        self.kind = kind
        self.dxc_path = dxc_path

    @staticmethod
    def default_dynamic_dxc() -> Dx12Compiler:
        return Dx12Compiler(1, String("dxcompiler.dll"))

    @staticmethod
    def from_str(value: String) -> Optional[Dx12Compiler]:
        """`FromStr`: `Err` (the message) is `None` here."""
        var v = value.lower()
        if v == "dxc" or v == "dynamicdxc":
            return Optional[Dx12Compiler](Dx12Compiler.default_dynamic_dxc())
        if v == "staticdxc":
            return Optional[Dx12Compiler](Dx12Compiler(2, String("")))
        if v == "fxc":
            return Optional[Dx12Compiler](Dx12Compiler(0, String("")))
        if v == "auto":
            return Optional[Dx12Compiler](Dx12Compiler(3, String("")))
        return None

    def __eq__(self, o: Dx12Compiler) -> Bool:
        return self.kind == o.kind and self.dxc_path == o.dxc_path


enum Dx12UseFrameLatencyWaitableObject(Copyable, ImplicitlyCopyable, Equatable):
    case None_
    case Wait
    case DontWait

    @staticmethod
    def parse_env(value: String) -> Optional[Dx12UseFrameLatencyWaitableObject]:
        var v = value.lower()
        if v == "none":
            return Optional[Dx12UseFrameLatencyWaitableObject](Dx12UseFrameLatencyWaitableObject.None_)
        if v == "wait":
            return Optional[Dx12UseFrameLatencyWaitableObject](Dx12UseFrameLatencyWaitableObject.Wait)
        if v == "dontwait":
            return Optional[Dx12UseFrameLatencyWaitableObject](Dx12UseFrameLatencyWaitableObject.DontWait)
        return None


struct Dx12BackendOptions(Copyable):
    var shader_compiler: Dx12Compiler
    var presentation_system: Dx12SwapchainKind
    var latency_waitable_object: Dx12UseFrameLatencyWaitableObject

    def __init__(out self):
        self.shader_compiler = Dx12Compiler()
        self.presentation_system = Dx12SwapchainKind.DxgiFromHwnd
        self.latency_waitable_object = Dx12UseFrameLatencyWaitableObject.Wait


struct NoopBackendOptions(Copyable):
    var enable: Bool
    var limits: Optional[Limits]
    var features: Optional[Features]
    var device_type: Optional[DeviceType]
    var subgroup_min_size: Optional[UInt32]
    var subgroup_max_size: Optional[UInt32]

    def __init__(out self):
        self.enable = False
        self.limits = None
        self.features = None
        self.device_type = None
        self.subgroup_min_size = None
        self.subgroup_max_size = None

    @staticmethod
    def enabled() -> NoopBackendOptions:
        var o = NoopBackendOptions()
        o.enable = True
        return o^

    @staticmethod
    def enable_from_env_value(value: Optional[String]) -> Optional[Bool]:
        if not value:
            return None
        if value.value() == "1":
            return Optional[Bool](True)
        if value.value() == "0":
            return Optional[Bool](False)
        return None


struct BackendOptions(Copyable):
    var dx12: Dx12BackendOptions
    var noop: NoopBackendOptions

    def __init__(out self):
        self.dx12 = Dx12BackendOptions()
        self.noop = NoopBackendOptions()


struct InstanceDescriptor(Copyable):
    """`display` (a boxed raw display handle) is not modelled: the noop backend ignores it."""
    var backends: Backends
    var flags: InstanceFlags
    var memory_budget_thresholds: MemoryBudgetThresholds
    var backend_options: BackendOptions

    def __init__(out self):
        self.backends = Backends.all()
        self.flags = InstanceFlags.VALIDATION_INDIRECT_CALL
        self.memory_budget_thresholds = MemoryBudgetThresholds()
        self.backend_options = BackendOptions()

    @staticmethod
    def new_without_display_handle() -> InstanceDescriptor:
        return InstanceDescriptor()


@fieldwise_init
struct RequestAdapterOptions(Copyable):
    """`compatible_surface` is a surface handle (`NO_HANDLE` for `None`)."""
    var power_preference: PowerPreference
    var force_fallback_adapter: Bool
    var compatible_surface: Int
    var apply_limit_buckets: Bool

    def __init__(out self):
        self.power_preference = PowerPreference.None_
        self.force_fallback_adapter = False
        self.compatible_surface = NO_HANDLE
        self.apply_limit_buckets = False


union RequestAdapterError(Copyable, Equatable):
    """`NotFound` carries the six `Backends` sets in the Rust field order."""
    case NotFound(Backends, Backends, Backends, Backends, Backends, Backends)
    case EnvNotSet()
    case ProbeFailed(Backend, String)

    def display(self) -> String:
        match self:
            case RequestAdapterError.NotFound(active, requested, supported, no_fallback, no_adapter, incompatible_surface):
                var out = String("No suitable graphics adapter found; ")
                var first = True
                for backend in Backend.all():
                    var bit = Backends.from_backend(backend)
                    var comma = String("") if first else String(", ")
                    first = False
                    var why: String
                    if not requested.contains(bit):
                        why = "not requested"
                    elif not supported.contains(bit):
                        why = "support not compiled in"
                    elif no_adapter.contains(bit):
                        why = "found no adapters"
                    elif incompatible_surface.contains(bit):
                        why = "not compatible with provided surface"
                    elif no_fallback.contains(bit):
                        why = "had no fallback adapters"
                    elif not active.contains(bit):
                        if backend == Backend.Noop:
                            why = "not explicitly enabled"
                        else:
                            why = "drivers/libraries could not be loaded"
                    else:
                        why = "[unknown reason]"
                    out += comma + backend.to_str() + " " + why
                return out^
            case RequestAdapterError.EnvNotSet():
                return "WGPU_ADAPTER_NAME not set"
            case RequestAdapterError.ProbeFailed(backend, message):
                return String("Failed to probe ") + backend.to_str() + " graphics adapters: " + message


# -- descriptors.rs ------------------------------------------------------------------------
struct DeviceDescriptor(Copyable):
    var label: String
    var required_features: Features
    var required_limits: Limits
    var experimental_features: ExperimentalFeatures
    var memory_hints: MemoryHints

    def __init__(out self):
        self.label = String("")
        self.required_features = Features.empty()
        self.required_limits = Limits.defaults()
        self.experimental_features = ExperimentalFeatures.disabled()
        self.memory_hints = MemoryHints()


@fieldwise_init
struct RequestDeviceError(Copyable):
    var message: String

    @staticmethod
    def from_message(message: String) -> RequestDeviceError:
        return RequestDeviceError(message)

    def display(self) -> String:
        return self.message


enum DeviceLostReason(Copyable, ImplicitlyCopyable, Equatable):
    case Unknown
    case Destroyed

    def debug(self) -> String:
        match self:
            case DeviceLostReason.Unknown:
                return "Unknown"
            case DeviceLostReason.Destroyed:
                return "Destroyed"


enum ErrorFilter(Copyable, ImplicitlyCopyable, Equatable):
    case OutOfMemory
    case Validation
    case Internal

    def debug(self) -> String:
        match self:
            case ErrorFilter.OutOfMemory:
                return "OutOfMemory"
            case ErrorFilter.Validation:
                return "Validation"
            case ErrorFilter.Internal:
                return "Internal"


union GpuError(Copyable, Equatable):
    """`Error` (named `GpuError` because `Error` is the Mojo builtin); `source` (a boxed error) is the message text."""
    case OutOfMemory(String)  # source
    case Validation(String, String)  # source, description
    case Internal(String, String)  # source, description

    def filter(self) -> ErrorFilter:
        match self:
            case GpuError.OutOfMemory(_):
                return ErrorFilter.OutOfMemory
            case GpuError.Validation(_, _):
                return ErrorFilter.Validation
            case GpuError.Internal(_, _):
                return ErrorFilter.Internal

    def display(self) -> String:
        match self:
            case GpuError.OutOfMemory(source):
                return String("Out of memory: ") + source
            case GpuError.Validation(_, description):
                return String("Validation Error: ") + description
            case GpuError.Internal(_, description):
                return String("Internal Error: ") + description


enum MapMode(Copyable, ImplicitlyCopyable, Equatable):
    case Read
    case Write


@fieldwise_init
struct BufferDescriptor(Copyable):
    var label: String
    var size: UInt64
    var usage: BufferUsages
    var mapped_at_creation: Bool


enum QueryType(Copyable, ImplicitlyCopyable, Equatable):
    case Occlusion
    case Timestamp


@fieldwise_init
struct QuerySetDescriptor(Copyable):
    var label: String
    var ty: QueryType
    var count: UInt32


@fieldwise_init
struct ShaderModuleDescriptor(Copyable):
    """`ShaderSource::Wgsl` is the only non-dummy source."""
    var label: String
    var wgsl: String


enum CompilationMessageType(Copyable, ImplicitlyCopyable, Equatable):
    case Error
    case Warning
    case Info


@fieldwise_init
struct SourceLocation(Copyable, ImplicitlyCopyable, Equatable):
    var line_number: UInt32
    var line_position: UInt32
    var offset: UInt32
    var length: UInt32


struct CompilationMessage(Copyable):
    var message: String
    var message_type: CompilationMessageType
    var location: Optional[SourceLocation]

    def __init__(out self, message: String, message_type: CompilationMessageType, location: Optional[SourceLocation]):
        self.message = message
        self.message_type = message_type
        self.location = location


struct CompilationInfo(Copyable):
    var messages: List[CompilationMessage]

    def __init__(out self):
        self.messages = List[CompilationMessage]()


@fieldwise_init
struct BufferTransition(Copyable, ImplicitlyCopyable):
    var buffer: BufferId
    var state: BufferUses


@fieldwise_init
struct CommandEncoderDescriptor(Copyable):
    var label: String

    def __init__(out self):
        self.label = String("")


@fieldwise_init
struct CommandBufferDescriptor(Copyable):
    var label: String

    def __init__(out self):
        self.label = String("")


# -- NativeOrNoop (noop/dispatch.rs) -----------------------------------------------------------
union NativeOrNoop[N: Copyable & Deinitable, M: Copyable & Deinitable](Copyable):
    """Either a native-backend value or a noop one (an enum instead of a heap vtable)."""
    case Native(Self.N)
    case Noop(Self.M)

    def is_native(self) -> Bool:
        match self:
            case Self.Native(_):
                return True
            case Self.Noop(_):
                return False

    def is_noop(self) -> Bool:
        return not self.is_native()


def selects_noop(desc: InstanceDescriptor) -> Bool:
    return desc.backend_options.noop.enable and desc.backends.contains(Backends.NOOP)
