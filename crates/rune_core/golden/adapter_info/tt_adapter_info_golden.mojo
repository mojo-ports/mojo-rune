# Golden driver: prints the same lines as golden/adapter_info/main.rs.
from rune_core.adapter_info import (
    AdapterInfo, Backend, DeviceType, MAXIMUM_SUBGROUP_MAX_SIZE, MINIMUM_SUBGROUP_MIN_SIZE,
)


def device_index(d: DeviceType) -> Int:
    match d:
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


def backend_index(b: Backend) -> Int:
    match b:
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


def transient_text(info: AdapterInfo) -> String:
    if not info.has_transient_saves_memory:
        return "None"
    if info.transient_saves_memory:
        return "Some(true)"
    return "Some(false)"


def main() raises:
    print("consts", MINIMUM_SUBGROUP_MIN_SIZE, MAXIMUM_SUBGROUP_MAX_SIZE)
    var all = List[Backend]()
    all.append(Backend.Noop)
    all.append(Backend.Vulkan)
    all.append(Backend.Metal)
    all.append(Backend.Dx12)
    all.append(Backend.Gl)
    all.append(Backend.BrowserWebGpu)
    for b in all:
        print("backend", backend_index(b), b.to_str())
    var devices = List[DeviceType]()
    devices.append(DeviceType.Other)
    devices.append(DeviceType.IntegratedGpu)
    devices.append(DeviceType.DiscreteGpu)
    devices.append(DeviceType.VirtualGpu)
    devices.append(DeviceType.Cpu)
    for d in devices:
        print("device", device_index(d))
    var info = AdapterInfo(DeviceType.DiscreteGpu, Backend.Metal)
    print(
        "default device=" + String(device_index(info.device_type))
        + " backend=" + info.backend.to_str()
        + " min=" + String(info.subgroup_min_size)
        + " max=" + String(info.subgroup_max_size)
        + " transient=" + transient_text(info)
    )
    info.name = "Apple M3"
    info.vendor = 0x106B
    info.device = 0x1234
    info.device_pci_bus_id = "0000:01:00.0"
    info.driver = "metal"
    info.driver_info = "rev 2"
    info.has_transient_saves_memory = True
    info.transient_saves_memory = True
    print(
        "set name=" + info.name + " vendor=" + String(info.vendor) + " device=" + String(info.device)
        + " pci=" + info.device_pci_bus_id + " driver=" + info.driver + " info=" + info.driver_info
        + " transient=" + transient_text(info)
    )
    info.transient_saves_memory = False
    var copy = info.copy()
    var eq = "true" if info == copy else "false"
    print("transient=" + transient_text(info) + " eq=" + eq)
