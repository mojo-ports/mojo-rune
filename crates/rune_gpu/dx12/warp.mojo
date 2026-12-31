"""Step W1: WARP adapter and D3D12 device (`CreateDXGIFactory1`, `EnumWarpAdapter`, `D3D12CreateDevice`).

Sequence: `CreateDXGIFactory1(IID_IDXGIFactory4)`, then `IDXGIFactory4::EnumWarpAdapter` (slot 27),
then `IDXGIAdapter1::GetDesc1` (slot 10) to read the vendor and device IDs and the software flag,
then `D3D12CreateDevice(adapter, D3D_FEATURE_LEVEL_11_0, IID_ID3D12Device)`.
The factory is released after the adapter is enumerated; the adapter is released after the device
exists (the device does not keep it).

Check: the code compiles and calls on macOS (compile only). The runtime check needs a Windows
run and is UNTESTED ON WINDOWS; off Windows `open_warp_device` returns "not run" with hr -1.
"""

from rune_gpu.dx12.loader import (
    Dx12Lib,
    D3D_FEATURE_LEVEL_11_0,
    c1,
    c2,
    create_factory1,
    d3d12_create_device,
    hr_text,
    new_guid,
    r32,
    r64,
    release,
    zeroed,
)
from rune_gpu.gpu_pick import WARP_VENDOR_ID, WARP_DEVICE_ID

comptime DXGI_ADAPTER_FLAG_SOFTWARE: UInt32 = 2
comptime SLOT_ENUM_WARP_ADAPTER = 27  # IDXGIFactory4
comptime SLOT_GET_DESC1 = 10  # IDXGIAdapter1
comptime DXGI_ADAPTER_DESC1_SIZE = 320  # 308 used; padded
comptime DESC1_VENDOR_OFFSET = 256
comptime DESC1_DEVICE_OFFSET = 260
comptime DESC1_FLAGS_OFFSET = 304


def iid_idxgi_factory4() -> Int:
    """IID_IDXGIFactory4 {1bc6ea02-ef36-464f-bf0c-21ca39e5168a}."""
    return new_guid(0x1BC6EA02, 0xEF36, 0x464F, 0xBF0C21CA39E5168A)


def iid_idxgi_adapter1() -> Int:
    """IID_IDXGIAdapter1 {29038f61-3839-4626-91fd-086879011a05}."""
    return new_guid(0x29038F61, 0x3839, 0x4626, 0x91FD086879011A05)


def iid_id3d12_device() -> Int:
    """IID_ID3D12Device {189819f1-1db6-4b57-be54-1821339b85f7}."""
    return new_guid(0x189819F1, 0x1DB6, 0x4B57, 0xBE541821339B85F7)


struct WarpDevice(Movable):
    """Result of W1. `device` is an `ID3D12Device*` (0 when not created)."""

    var hr_factory: Int32
    var hr_enum: Int32
    var hr_desc: Int32
    var hr_device: Int32
    var device: Int
    var vendor: UInt32
    var device_id: UInt32
    var software: Bool

    def __init__(out self):
        self.hr_factory = -1
        self.hr_enum = -1
        self.hr_desc = -1
        self.hr_device = -1
        self.device = 0
        self.vendor = 0
        self.device_id = 0
        self.software = False

    def is_warp(self) -> Bool:
        """True when the enumerated adapter is the WARP software rasterizer (vendor 0x1414, device 0x8C)."""
        return (
            self.device != 0
            and self.software
            and self.vendor == WARP_VENDOR_ID
            and self.device_id == WARP_DEVICE_ID
        )


def open_warp_device(lib: Dx12Lib) -> WarpDevice:
    """W1: create the factory, enumerate WARP, read its description, create the D3D12 device."""
    var out = WarpDevice()
    if not lib.ok():
        return out^

    var factory_slot = zeroed(8)
    var riid4 = iid_idxgi_factory4()
    out.hr_factory = create_factory1(lib, riid4, factory_slot)
    if out.hr_factory != 0 or r64(factory_slot) == 0:
        return out^
    var factory = r64(factory_slot)

    var adapter_slot = zeroed(8)
    var riid_adapter = iid_idxgi_adapter1()
    out.hr_enum = c2(factory, SLOT_ENUM_WARP_ADAPTER, riid_adapter, adapter_slot)
    release(factory)
    if out.hr_enum != 0 or r64(adapter_slot) == 0:
        return out^
    var adapter = r64(adapter_slot)

    var desc = zeroed(DXGI_ADAPTER_DESC1_SIZE)
    out.hr_desc = c1(adapter, SLOT_GET_DESC1, desc)
    if out.hr_desc == 0:
        out.vendor = r32(desc + DESC1_VENDOR_OFFSET)
        out.device_id = r32(desc + DESC1_DEVICE_OFFSET)
        out.software = (r32(desc + DESC1_FLAGS_OFFSET) & DXGI_ADAPTER_FLAG_SOFTWARE) != 0

    var device_slot = zeroed(8)
    var riid_device = iid_id3d12_device()
    out.hr_device = d3d12_create_device(lib, adapter, D3D_FEATURE_LEVEL_11_0, riid_device, device_slot)
    if out.hr_device == 0:
        out.device = r64(device_slot)
    release(adapter)
    return out^


def w1_status(w: WarpDevice) -> String:
    """One line for logs: the HRESULTs of each W1 call and what was found."""
    return (
        "factory=" + hr_text(w.hr_factory)
        + " enum=" + hr_text(w.hr_enum)
        + " desc=" + hr_text(w.hr_desc)
        + " device=" + hr_text(w.hr_device)
        + " vendor=" + String(Int(w.vendor))
        + " device_id=" + String(Int(w.device_id))
        + " software=" + String(w.software)
    )
