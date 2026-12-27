# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/wgsl_hooks.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure-data hook table decoupling GPU backends from `rune-wgsl`.

Deviations: the process-wide `OnceLock` static becomes an explicit `WgslHooks` registry value
(Mojo 1.3 has no global variables); the type-erased `Box<dyn Any>` parsed module is `ParsedWgsl`
(an integer `id` the installed hooks interpret, plus a `kind` tag so a hook can reject a foreign
representation like the Rust `downcast_ref`); `Result<T, String>` is a `ok`/`err` struct per
response type; `&[(&str, f64)]` constants are `List[Constant]`. The hook table fields are thin
function pointers, as in Rust.
"""


@fieldwise_init
struct ParsedWgsl(Copyable):
    var kind: String
    var id: Int


enum HookShaderStage(Copyable, ImplicitlyCopyable, Equatable):
    case Vertex
    case Fragment
    case Compute

    def debug(self) -> String:
        match self:
            case HookShaderStage.Vertex:
                return "Vertex"
            case HookShaderStage.Fragment:
                return "Fragment"
            case HookShaderStage.Compute:
                return "Compute"


@fieldwise_init
struct Constant(Copyable, Equatable):
    var name: String
    var value: Float64


@fieldwise_init
struct ExternalTexture(Copyable, ImplicitlyCopyable, Equatable):
    var planes: SIMD[DType.uint8, 4]  # the `[u8; 3]` plane slots in lanes 0..2, `u8` in lane 3


struct MslBindEntry(Copyable, Equatable):
    var group: UInt32
    var binding: UInt32
    var buffer: Optional[UInt8]
    var texture: Optional[UInt8]
    var sampler: Optional[UInt8]
    var external_texture: Optional[ExternalTexture]
    var mutable: Bool

    def __init__(out self):
        """`Default::default()`."""
        self.group = 0
        self.binding = 0
        self.buffer = None
        self.texture = None
        self.sampler = None
        self.external_texture = None
        self.mutable = False


struct MslEmitRequest(Copyable):
    var stage: HookShaderStage
    var entry_point: Optional[String]
    var constants: List[Constant]
    var bindings: List[MslBindEntry]
    var immediates_buffer: Optional[UInt8]
    var sizes_buffer: Optional[UInt8]

    def __init__(out self, stage: HookShaderStage):
        self.stage = stage
        self.entry_point = None
        self.constants = List[Constant]()
        self.bindings = List[MslBindEntry]()
        self.immediates_buffer = None
        self.sizes_buffer = None


struct MslEmitResponse(Copyable):
    var source: String
    var function: String
    var sized_bindings: List[Tuple[UInt32, UInt32]]
    var workgroup: SIMD[DType.uint32, 4]  # lanes 0..2
    var workgroup_memory: List[UInt32]

    def __init__(out self):
        self.source = String("")
        self.function = String("")
        self.sized_bindings = List[Tuple[UInt32, UInt32]]()
        self.workgroup = SIMD[DType.uint32, 4](0)
        self.workgroup_memory = List[UInt32]()


@fieldwise_init
struct ResourceMapEntry(Copyable, Equatable):
    var src_group: UInt32
    var src_binding: UInt32
    var dst_space: UInt32
    var dst_register: UInt32


@fieldwise_init
struct SamplerIndexBuffer(Copyable, Equatable):
    var group: UInt32
    var space: UInt32
    var register: UInt32


@fieldwise_init
struct Register(Copyable, ImplicitlyCopyable, Equatable):
    var space: UInt32
    var register: UInt32


struct HlslEmitRequest(Copyable):
    var source: String
    var entry_point: Optional[String]
    var resource_map: List[ResourceMapEntry]
    var sampler_index_buffers: List[SamplerIndexBuffer]
    var immediates_register: Optional[Register]
    var special_constants_register: Optional[Register]
    var constants: List[Constant]

    def __init__(out self, source: String):
        self.source = source
        self.entry_point = None
        self.resource_map = List[ResourceMapEntry]()
        self.sampler_index_buffers = List[SamplerIndexBuffer]()
        self.immediates_register = None
        self.special_constants_register = None
        self.constants = List[Constant]()


@fieldwise_init
struct HlslEmitResponse(Copyable, Equatable):
    var source: String


struct SpvEmitRequest(Copyable):
    var source: String
    var constants: List[Constant]
    var entry_point: Optional[String]
    var shader_f16: Bool

    def __init__(out self, source: String):
        self.source = source
        self.constants = List[Constant]()
        self.entry_point = None
        self.shader_f16 = False


@fieldwise_init
struct SpvEmitResponse(Copyable, Equatable):
    var words: List[UInt32]


struct SpvStageEmitRequest(Copyable):
    var stage: HookShaderStage
    var entry_point: Optional[String]
    var constants: List[Constant]
    var shader_f16: Bool

    def __init__(out self, stage: HookShaderStage):
        self.stage = stage
        self.entry_point = None
        self.constants = List[Constant]()
        self.shader_f16 = False


@fieldwise_init
struct SpvStageEmitResponse(Copyable, Equatable):
    var words: List[UInt32]
    var entry_point: String


# `Result<T, String>` for each hook output.
struct ParseResult(Copyable):
    var ok: Bool
    var value: ParsedWgsl
    var err: String

    def __init__(out self, var value: ParsedWgsl):
        self.ok = True
        self.value = value^
        self.err = String("")

    def __init__(out self, err: String):
        self.ok = False
        self.value = ParsedWgsl("", -1)
        self.err = err


struct MslResult(Copyable):
    var ok: Bool
    var value: MslEmitResponse
    var err: String

    def __init__(out self, var value: MslEmitResponse):
        self.ok = True
        self.value = value^
        self.err = String("")

    def __init__(out self, err: String):
        self.ok = False
        self.value = MslEmitResponse()
        self.err = err


struct HlslResult(Copyable):
    var ok: Bool
    var value: HlslEmitResponse
    var err: String

    def __init__(out self, var value: HlslEmitResponse):
        self.ok = True
        self.value = value^
        self.err = String("")

    def __init__(out self, err: String):
        self.ok = False
        self.value = HlslEmitResponse("")
        self.err = err


struct SpvResult(Copyable):
    var ok: Bool
    var value: SpvEmitResponse
    var err: String

    def __init__(out self, var value: SpvEmitResponse):
        self.ok = True
        self.value = value^
        self.err = String("")

    def __init__(out self, err: String):
        self.ok = False
        self.value = SpvEmitResponse(List[UInt32]())
        self.err = err


struct SpvStageResult(Copyable):
    var ok: Bool
    var value: SpvStageEmitResponse
    var err: String

    def __init__(out self, var value: SpvStageEmitResponse):
        self.ok = True
        self.value = value^
        self.err = String("")

    def __init__(out self, err: String):
        self.ok = False
        self.value = SpvStageEmitResponse(List[UInt32](), "")
        self.err = err


@fieldwise_init
struct WgslHookTable(Copyable, ImplicitlyCopyable):
    var parse_msl: def(String, String) thin -> ParseResult
    var emit_msl: def(ParsedWgsl, MslEmitRequest) thin -> MslResult
    var emit_hlsl: def(HlslEmitRequest) thin -> HlslResult
    var emit_spv: def(SpvEmitRequest) thin -> SpvResult
    var parse_spv: def(String, String, Bool) thin -> ParseResult
    var emit_spv_stage: def(ParsedWgsl, SpvStageEmitRequest) thin -> SpvStageResult


struct WgslHooks(Copyable):
    """The `static WGSL_HOOKS: OnceLock<WgslHookTable>`: first registration wins."""
    var table: Optional[WgslHookTable]

    def __init__(out self):
        self.table = None

    def install_wgsl_hooks(mut self, table: WgslHookTable) -> Bool:
        if self.table:
            return False
        self.table = Optional[WgslHookTable](table)
        return True

    def get(self) -> Optional[WgslHookTable]:
        return self.table

    def wgsl_hooks(self) -> Optional[WgslHookTable]:
        return self.get()
