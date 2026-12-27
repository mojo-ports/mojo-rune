# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/adapter_info.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure-data GPU adapter identity types (`Backend`, `DeviceType`, `AdapterInfo`).

rune-gpu re-exports these from rune-core (`types/mod.rs`), so they live in gpu/ until a core
adapter_info port exists. `Backend` and `DeviceType` carry explicit numeric codes through
`as_u8()` / `from_u8()` for hashing and bit shifts (`Backends::from`); everything else uses `match`.
"""

comptime MINIMUM_SUBGROUP_MIN_SIZE: UInt32 = 4
comptime MAXIMUM_SUBGROUP_MAX_SIZE: UInt32 = 128


enum Backend(Copyable, ImplicitlyCopyable, Equatable):
    case Noop
    case Vulkan
    case Metal
    case Dx12
    case Gl
    case BrowserWebGpu

    @staticmethod
    def all() -> List[Backend]:
        """`Backend::ALL`."""
        var l = List[Backend]()
        l.append(Backend.Noop)
        l.append(Backend.Vulkan)
        l.append(Backend.Metal)
        l.append(Backend.Dx12)
        l.append(Backend.Gl)
        l.append(Backend.BrowserWebGpu)
        return l^

    def as_u8(self) -> UInt8:
        match self:
            case Backend.Noop:
                return 0
            case Backend.Vulkan:
                return 1
            case Backend.Metal:
                return 2
            case Backend.Dx12:
                return 3
            case Backend.Gl:
                return 4
            case Backend.BrowserWebGpu:
                return 5

    def to_str(self) -> String:
        match self:
            case Backend.Noop:
                return "noop"
            case Backend.Vulkan:
                return "vulkan"
            case Backend.Metal:
                return "metal"
            case Backend.Dx12:
                return "dx12"
            case Backend.Gl:
                return "gl"
            case Backend.BrowserWebGpu:
                return "webgpu"

    def debug(self) -> String:
        """Rust `{:?}` text of the variant."""
        match self:
            case Backend.Noop:
                return "Noop"
            case Backend.Vulkan:
                return "Vulkan"
            case Backend.Metal:
                return "Metal"
            case Backend.Dx12:
                return "Dx12"
            case Backend.Gl:
                return "Gl"
            case Backend.BrowserWebGpu:
                return "BrowserWebGpu"


enum DeviceType(Copyable, ImplicitlyCopyable, Equatable):
    case Other
    case IntegratedGpu
    case DiscreteGpu
    case VirtualGpu
    case Cpu

    def as_u8(self) -> UInt8:
        match self:
            case DeviceType.Other:
                return 0
            case DeviceType.IntegratedGpu:
                return 1
            case DeviceType.DiscreteGpu:
                return 2
            case DeviceType.VirtualGpu:
                return 3
            case DeviceType.Cpu:
                return 4

    def debug(self) -> String:
        match self:
            case DeviceType.Other:
                return "Other"
            case DeviceType.IntegratedGpu:
                return "IntegratedGpu"
            case DeviceType.DiscreteGpu:
                return "DiscreteGpu"
            case DeviceType.VirtualGpu:
                return "VirtualGpu"
            case DeviceType.Cpu:
                return "Cpu"


struct AdapterInfo(Copyable, Equatable):
    var name: String
    var vendor: UInt32
    var device: UInt32
    var device_type: DeviceType
    var device_pci_bus_id: String
    var driver: String
    var driver_info: String
    var backend: Backend
    var subgroup_min_size: UInt32
    var subgroup_max_size: UInt32
    var transient_saves_memory: Optional[Bool]

    def __init__(out self, device_type: DeviceType, backend: Backend):
        """`AdapterInfo::new`."""
        self.name = String("")
        self.vendor = 0
        self.device = 0
        self.device_type = device_type
        self.device_pci_bus_id = String("")
        self.driver = String("")
        self.driver_info = String("")
        self.backend = backend
        self.subgroup_min_size = MINIMUM_SUBGROUP_MIN_SIZE
        self.subgroup_max_size = MAXIMUM_SUBGROUP_MAX_SIZE
        self.transient_saves_memory = None

    def __eq__(self, o: AdapterInfo) -> Bool:
        return (
            self.name == o.name
            and self.vendor == o.vendor
            and self.device == o.device
            and self.device_type == o.device_type
            and self.device_pci_bus_id == o.device_pci_bus_id
            and self.driver == o.driver
            and self.driver_info == o.driver_info
            and self.backend == o.backend
            and self.subgroup_min_size == o.subgroup_min_size
            and self.subgroup_max_size == o.subgroup_max_size
            and self.transient_saves_memory == o.transient_saves_memory
        )

    def __ne__(self, o: AdapterInfo) -> Bool:
        return not (self == o)
