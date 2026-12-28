# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/adapter_info.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure-data GPU adapter identity types shared between rune-core, rune-gpu and rune."""

comptime MINIMUM_SUBGROUP_MIN_SIZE: UInt32 = 4
comptime MAXIMUM_SUBGROUP_MAX_SIZE: UInt32 = 128


enum Backend(Copyable, ImplicitlyCopyable, Equatable):
    case Noop
    case Vulkan
    case Metal
    case Dx12
    case Gl
    case BrowserWebGpu

    def to_str(self) -> String:
        """Short lowercase identifier for logs, telemetry and configuration."""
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


enum DeviceType(Copyable, ImplicitlyCopyable, Equatable):
    case Other
    case IntegratedGpu
    case DiscreteGpu
    case VirtualGpu
    case Cpu


struct AdapterInfo(Copyable, Movable, Equatable):
    """Identifying metadata for an enumerated or active GPU adapter."""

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
    var has_transient_saves_memory: Bool
    var transient_saves_memory: Bool

    def __init__(out self, device_type: DeviceType, backend: Backend):
        self.name = ""
        self.vendor = 0
        self.device = 0
        self.device_type = device_type
        self.device_pci_bus_id = ""
        self.driver = ""
        self.driver_info = ""
        self.backend = backend
        self.subgroup_min_size = MINIMUM_SUBGROUP_MIN_SIZE
        self.subgroup_max_size = MAXIMUM_SUBGROUP_MAX_SIZE
        self.has_transient_saves_memory = False
        self.transient_saves_memory = False

    def __eq__(self, other: Self) -> Bool:
        return (
            self.name == other.name
            and self.vendor == other.vendor
            and self.device == other.device
            and self.device_type == other.device_type
            and self.device_pci_bus_id == other.device_pci_bus_id
            and self.driver == other.driver
            and self.driver_info == other.driver_info
            and self.backend == other.backend
            and self.subgroup_min_size == other.subgroup_min_size
            and self.subgroup_max_size == other.subgroup_max_size
            and self.has_transient_saves_memory == other.has_transient_saves_memory
            and self.transient_saves_memory == other.transient_saves_memory
        )
