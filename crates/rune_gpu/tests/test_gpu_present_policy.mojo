# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/present_policy_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_core.gpu_adapter_info import AdapterInfo, Backend, DeviceType
from rune_gpu.gpu_present_policy import *
from rune_gpu.gpu_types import Dx12SwapchainKind


def adapter(
    backend: Backend, device_type: DeviceType, vendor: UInt32, device: UInt32, name: String, driver: String
) -> AdapterInfo:
    var i = AdapterInfo(device_type, backend)
    i.name = name
    i.vendor = vendor
    i.device = device
    i.driver = driver
    return i^


def _ver(v: Optional[InlineVersion], a: Int, b: Int, c: Int, d: Int) -> Bool:
    if not v:
        return False
    return v.value() == InlineVersion(UInt16(a), UInt16(b), UInt16(c), UInt16(d))


def _opt_str_eq(a: Optional[String], b: String) -> Bool:
    return Bool(a) and a.value() == b


def test_parse_dx12_driver_version_accepts_four_part_versions_and_rejects_malformed() raises:
    assert_true(_ver(parse_dx12_driver_version("20.19.15.5126"), 20, 19, 15, 5126))
    assert_true(_ver(parse_dx12_driver_version("  32.0.101.6078\r\n"), 32, 0, 101, 6078))
    assert_true(_ver(parse_dx12_driver_version("0.0.0.0"), 0, 0, 0, 0))
    assert_true(_ver(parse_dx12_driver_version("65535.65535.65535.65535"), 65535, 65535, 65535, 65535))
    var bad: List[String] = [
        "", "   ", "20", "20.19.15", "20.19.15.5126.1", "20.19..5126", "+20.19.15.5126", "-1.0.0.0",
        "65536.0.0.0", "20.19.15.5126-beta", "Mesa 20.3.4",
    ]
    for b in bad:
        assert_false(Bool(parse_dx12_driver_version(b)), String("expected None for ") + b)


def test_legacy_intel_driver_classifier_targets_pre_dch_only() raises:
    assert_equal(MIN_INTEL_DX12_PARTIAL_PRESENT_MAJOR, 26)
    var legacy: List[String] = [
        "1.0.0.0", "10.18.15.4248", "20.19.15.4531", "20.19.15.5126", "20.19.15.5171", "21.0.0.0",
        "21.20.16.4550", "25.20.100.6519", "25.99.99.9999",
    ]
    for l in legacy:
        assert_true(is_legacy_intel_dx12_driver(l), l)
    var safe: List[String] = [
        "", "0.0.0.0", "Mesa 20.3.4", "26.0.0.0", "26.20.100.8141", "27.20.100.9664", "30.0.101.1660",
        "31.0.101.5590", "32.0.101.6078",
    ]
    for s in safe:
        assert_false(is_legacy_intel_dx12_driver(s), s)


def test_haswell_device_id_table_matches_gen7_5_and_excludes_newer_generations() raises:
    var hsw: List[UInt32] = [
        0x0402, 0x0412, 0x0416, 0x041A, 0x041E, 0x0426, 0x0A06, 0x0A16, 0x0A1E, 0x0A26, 0x0A2E,
        0x0C12, 0x0C26, 0x0D12, 0x0D22, 0x0D26,
    ]
    for h in hsw:
        assert_true(is_intel_haswell_device_id(h))
    var newer: List[UInt32] = [
        0x1616, 0x1912, 0x1916, 0x5912, 0x3E92, 0x9BC5, 0x8A52, 0x9A49, 0x46A6, 0xA7A0, 0x7D55,
        0x56A0, 0xE20B, 0x64A0,
    ]
    for n in newer:
        assert_false(is_intel_haswell_device_id(n))
    # Full table check: exactly the 60 upstream ids match.
    var count = 0
    for id in range(0x10000):
        if is_intel_haswell_device_id(UInt32(id)):
            count += 1
    assert_equal(count, 60)


def test_whole_frames_policy_catches_haswell_and_warp_while_leaving_modern_hardware_untouched() raises:
    var hd4600 = adapter(Backend.Dx12, DeviceType.IntegratedGpu, INTEL_VENDOR_ID, 0x0412, "Intel(R) HD Graphics 4600", "20.19.15.5126")
    assert_true(is_legacy_intel_dx12(hd4600))
    assert_false(is_dx12_warp(hd4600))
    assert_true(_opt_str_eq(whole_frames_reason(hd4600), "legacy intel dx12"))
    assert_true(forces_whole_frames(hd4600))
    var unk = adapter(Backend.Dx12, DeviceType.IntegratedGpu, INTEL_VENDOR_ID, 0x0416, "Intel(R) HD Graphics 4600", "0.0.0.0")
    assert_true(_opt_str_eq(whole_frames_reason(unk), "legacy intel dx12"))
    var bw = adapter(Backend.Dx12, DeviceType.IntegratedGpu, INTEL_VENDOR_ID, 0x1616, "Intel(R) HD Graphics 5500", "20.19.15.5171")
    assert_true(_opt_str_eq(whole_frames_reason(bw), "legacy intel dx12"))
    var warp = adapter(Backend.Dx12, DeviceType.Cpu, 0x1414, 0x008C, "Microsoft Basic Render Driver", "10.0.19041.3636")
    assert_true(is_dx12_warp(warp))
    assert_false(is_legacy_intel_dx12(warp))
    assert_true(_opt_str_eq(whole_frames_reason(warp), "dx12 warp"))
    assert_true(forces_whole_frames(warp))
    var wh = adapter(Backend.Dx12, DeviceType.Other, 0x1414, 0x008C, "Microsoft Basic Render Driver", "10.0.22621.1")
    assert_true(_opt_str_eq(whole_frames_reason(wh), "dx12 warp"))
    var sk = adapter(Backend.Dx12, DeviceType.IntegratedGpu, INTEL_VENDOR_ID, 0x1916, "Intel(R) HD Graphics 520", "21.20.16.4550")
    assert_true(_opt_str_eq(whole_frames_reason(sk), "legacy intel dx12"))

    var u = List[AdapterInfo]()
    u.append(adapter(Backend.Dx12, DeviceType.IntegratedGpu, INTEL_VENDOR_ID, 0x1912, "Intel(R) HD Graphics 530", "26.20.100.8141"))
    u.append(adapter(Backend.Dx12, DeviceType.IntegratedGpu, INTEL_VENDOR_ID, 0x9A49, "Intel(R) Iris(R) Xe Graphics", "31.0.101.5590"))
    u.append(adapter(Backend.Dx12, DeviceType.IntegratedGpu, INTEL_VENDOR_ID, 0x9A49, "Intel(R) Iris(R) Xe Graphics", "0.0.0.0"))
    u.append(adapter(Backend.Dx12, DeviceType.DiscreteGpu, INTEL_VENDOR_ID, 0x56A0, "Intel(R) Arc(TM) A770 Graphics", "32.0.101.6078"))
    u.append(adapter(Backend.Dx12, DeviceType.DiscreteGpu, 0x10DE, 0x2684, "NVIDIA GeForce RTX 4090", "32.0.15.6636"))
    u.append(adapter(Backend.Dx12, DeviceType.DiscreteGpu, 0x10DE, 0x1B80, "NVIDIA GeForce GTX 1080", "20.0.0.0"))
    u.append(adapter(Backend.Dx12, DeviceType.DiscreteGpu, 0x1002, 0x744C, "AMD Radeon RX 7900 XTX", "32.0.11037.4004"))
    u.append(adapter(Backend.Dx12, DeviceType.IntegratedGpu, 0x1002, 0x13C0, "AMD Radeon(TM) Graphics", "31.0.24002.92"))
    u.append(adapter(Backend.Vulkan, DeviceType.IntegratedGpu, INTEL_VENDOR_ID, 0x0412, "Intel(R) HD Graphics 4600", "20.19.15.5126"))
    u.append(adapter(Backend.Vulkan, DeviceType.Cpu, 0x10005, 0x0000, "llvmpipe", "24.0.0"))
    u.append(adapter(Backend.Metal, DeviceType.IntegratedGpu, 0x106B, 0x0000, "Apple M4", ""))
    for info in u:
        assert_false(Bool(whole_frames_reason(info)), info.name)
        assert_false(forces_whole_frames(info))


def test_warp_handover_prefers_hwnd_unless_visual_is_explicitly_requested() raises:
    assert_true(warp_handover_prefers_hwnd(None))
    assert_true(warp_handover_prefers_hwnd(Optional[Dx12SwapchainKind](Dx12SwapchainKind.DxgiFromHwnd)))
    assert_false(warp_handover_prefers_hwnd(Optional[Dx12SwapchainKind](Dx12SwapchainKind.DxgiFromVisual)))
    var hwnd = Optional[Dx12SwapchainKind](Dx12SwapchainKind.DxgiFromHwnd)
    var vis = Optional[Dx12SwapchainKind](Dx12SwapchainKind.DxgiFromVisual)
    var warp = adapter(Backend.Dx12, DeviceType.Cpu, 0x1414, 0x008C, "Microsoft Basic Render Driver", "10.0.19041.3636")
    assert_true(dx12_handover_swapchain_kind(warp, None) == Dx12SwapchainKind.DxgiFromHwnd)
    assert_true(dx12_handover_swapchain_kind(warp, hwnd) == Dx12SwapchainKind.DxgiFromHwnd)
    assert_true(dx12_handover_swapchain_kind(warp, vis) == Dx12SwapchainKind.DxgiFromVisual)
    var hws = List[AdapterInfo]()
    hws.append(adapter(Backend.Dx12, DeviceType.IntegratedGpu, INTEL_VENDOR_ID, 0x9A49, "Intel(R) Iris(R) Xe Graphics", "31.0.101.5590"))
    hws.append(adapter(Backend.Dx12, DeviceType.IntegratedGpu, INTEL_VENDOR_ID, 0x0412, "Intel(R) HD Graphics 4600", "20.19.15.5126"))
    hws.append(adapter(Backend.Dx12, DeviceType.DiscreteGpu, 0x10DE, 0x2684, "NVIDIA GeForce RTX 4090", "32.0.15.6636"))
    hws.append(adapter(Backend.Dx12, DeviceType.DiscreteGpu, 0x1002, 0x744C, "AMD Radeon RX 7900 XTX", "32.0.11037.4004"))
    hws.append(adapter(Backend.Vulkan, DeviceType.Cpu, 0x10005, 0x0000, "llvmpipe", "24.0.0"))
    for hw in hws:
        assert_true(dx12_handover_swapchain_kind(hw, None) == Dx12SwapchainKind.DxgiFromVisual)
        assert_true(dx12_handover_swapchain_kind(hw, hwnd) == Dx12SwapchainKind.DxgiFromHwnd)
        assert_true(dx12_handover_swapchain_kind(hw, vis) == Dx12SwapchainKind.DxgiFromVisual)


def test_outline_gliding_disables_legacy_intel_igpus_and_software_adapters_while_preserving_fast_gpus() raises:
    var low = List[AdapterInfo]()
    var D = Backend.Dx12
    var IG = DeviceType.IntegratedGpu
    var I = INTEL_VENDOR_ID
    low.append(adapter(D, IG, I, 0x5912, "Intel(R) HD Graphics 630", "30.0.101.1660"))
    low.append(adapter(D, IG, I, 0, "Intel(R) HD Graphics 630", ""))
    low.append(adapter(D, IG, I, 0x3EA0, "Intel(R) UHD Graphics 620", "30.0.101.1660"))
    low.append(adapter(D, IG, I, 0x3E92, "Intel(R) UHD Graphics 630", "31.0.101.2111"))
    low.append(adapter(D, IG, I, 0x9BC5, "Intel(R) UHD Graphics 630", "31.0.101.2111"))
    low.append(adapter(D, IG, I, 0, "Intel(R) UHD Graphics 630", ""))
    low.append(adapter(D, IG, I, 0, "Intel(R) UHD Graphics P630", ""))
    low.append(adapter(D, IG, I, 0x4680, "Intel(R) UHD Graphics 770", "32.0.101.6078"))
    low.append(adapter(D, IG, I, 0, "Intel(R) UHD Graphics 770", ""))
    low.append(adapter(D, IG, I, 0x4C8A, "Intel(R) UHD Graphics 750", "32.0.101.6078"))
    low.append(adapter(D, IG, I, 0x4682, "Intel(R) UHD Graphics 730", "32.0.101.6078"))
    low.append(adapter(D, IG, I, 0x4693, "Intel(R) UHD Graphics 710", "32.0.101.6078"))
    low.append(adapter(D, IG, I, 0, "Intel(R) UHD Graphics", ""))
    low.append(adapter(D, IG, I, 0x9A49, "Intel(R) Iris(R) Xe Graphics", "31.0.101.5590"))
    low.append(adapter(D, IG, I, 0x46A6, "Intel(R) Iris(R) Xe Graphics", "31.0.101.5590"))
    low.append(adapter(D, IG, I, 0, "Intel(R) Graphics", ""))
    low.append(adapter(D, IG, I, 0x0412, "Intel(R) HD Graphics 4600", "20.19.15.5126"))
    low.append(adapter(D, IG, I, 0x1912, "Intel(R) HD Graphics 530", "27.20.100.9664"))
    low.append(adapter(D, IG, I, 0x8A52, "Intel(R) Iris(R) Plus Graphics", "31.0.101.2111"))
    low.append(adapter(D, IG, I, 0, "Intel(R) Iris(R) Pro Graphics 580", ""))
    low.append(adapter(Backend.Vulkan, IG, I, 0x591B, "Intel Graphics", "Mesa 24.0.0"))
    low.append(adapter(D, DeviceType.Cpu, 0x1414, 0x008C, "Microsoft Basic Render Driver", "10.0.19041.3636"))
    low.append(adapter(Backend.Vulkan, DeviceType.Cpu, 0x10005, 0x0000, "llvmpipe (LLVM 17.0.6, 256 bits)", "24.0.0"))
    low.append(adapter(Backend.Gl, DeviceType.Other, 0, 0, "Google SwiftShader", ""))
    low.append(adapter(Backend.Gl, DeviceType.Other, 0, 0, "llvmpipe (LLVM 17.0.6, 256 bits)", ""))
    low.append(adapter(Backend.Vulkan, DeviceType.Other, 0, 0, "lavapipe", ""))
    low.append(adapter(Backend.Gl, DeviceType.Other, 0, 0, "softpipe", ""))
    low.append(adapter(Backend.Gl, DeviceType.Other, 0, 0, "ANGLE (Microsoft, Microsoft Basic Render, D3D11)", ""))
    low.append(adapter(Backend.Gl, DeviceType.Other, 0, 0, "ANGLE (Microsoft, Direct3D11 WARP, D3D11)", ""))
    low.append(adapter(Backend.Gl, DeviceType.Other, 0, 0, "Apple Software Renderer", ""))
    for info in low:
        if info.vendor == INTEL_VENDOR_ID and info.device_type == DeviceType.IntegratedGpu:
            assert_true(is_low_fill_rate_intel_igpu(info), info.name)
        assert_false(outline_gliding_for_adapter_with(info, None), info.name)
        assert_true(outline_gliding_for_adapter_with(info, Optional[Bool](True)), info.name)
        assert_false(outline_gliding_for_adapter_with(info, Optional[Bool](False)), info.name)

    var fast = List[AdapterInfo]()
    fast.append(adapter(Backend.Metal, IG, 0x106B, 0, "Apple M1 Max", ""))
    fast.append(adapter(Backend.Metal, IG, 0x106B, 0, "Apple M4", ""))
    fast.append(adapter(D, DeviceType.DiscreteGpu, 0x10DE, 0x2684, "NVIDIA GeForce RTX 4090", "32.0.15.6636"))
    fast.append(adapter(D, DeviceType.DiscreteGpu, 0x1002, 0x744C, "AMD Radeon RX 7900 XTX", "32.0.11037.4004"))
    fast.append(adapter(D, IG, 0x1002, 0x13C0, "AMD Radeon(TM) Graphics", "31.0.24002.92"))
    fast.append(adapter(D, DeviceType.DiscreteGpu, I, 0x56A0, "Intel(R) Arc(TM) A770 Graphics", "32.0.101.6078"))
    fast.append(adapter(D, IG, I, 0x7D55, "Intel(R) Arc(TM) Graphics", "32.0.101.6078"))
    fast.append(adapter(D, IG, I, 0x64A0, "Intel(R) Arc(TM) 140V GPU", "32.0.101.6078"))
    fast.append(adapter(D, IG, I, 0x64A0, "Intel(R) Graphics (Xe2)", "32.0.101.6078"))
    fast.append(adapter(D, IG, I, 0x64A0, "Intel(R) Xe2 Graphics", "32.0.101.6078"))
    fast.append(adapter(D, IG, I, 0xB080, "Intel(R) Xe3 Graphics", "32.0.101.6078"))
    for info in fast:
        assert_false(is_low_fill_rate_intel_igpu(info), info.name)
        assert_true(outline_gliding_for_adapter_with(info, None), info.name)
        assert_false(outline_gliding_for_adapter_with(info, Optional[Bool](False)), info.name)
        assert_true(outline_gliding_for_adapter_with(info, Optional[Bool](True)), info.name)


def test_parse_outline_glide_override_handles_explicit_values_and_ignores_unknown() raises:
    assert_equal(OUTLINE_GLIDE_ENV, "RUNE_OUTLINE_GLIDE")
    var truthy: List[String] = ["1", "true", "TRUE", "on", "ON", "yes", "  1  "]
    for t in truthy:
        var r = parse_outline_glide_override(Optional[String](t))
        assert_true(Bool(r) and r.value(), t)
    var falsy: List[String] = ["0", "false", "FALSE", "off", "OFF", "no", "  0  "]
    for f in falsy:
        var r = parse_outline_glide_override(Optional[String](f))
        assert_true(Bool(r) and not r.value(), f)
    assert_false(Bool(parse_outline_glide_override(None)))
    var ign: List[String] = ["", "   ", "auto", "2"]
    for g in ign:
        assert_false(Bool(parse_outline_glide_override(Optional[String](g))), g)


def test_outline_gliding_disables_mobile_gpus_by_default_and_honors_override() raises:
    var m = List[AdapterInfo]()
    var IG = DeviceType.IntegratedGpu
    m.append(adapter(Backend.Vulkan, IG, QUALCOMM_VENDOR_ID, 0x07010000, "Adreno (TM) 710", "512.744.0"))
    m.append(adapter(Backend.Gl, IG, 0, 0, "Adreno (TM) 750", ""))
    m.append(adapter(Backend.Vulkan, IG, QUALCOMM_VENDOR_ID, 0, "Unknown Mobile GPU", ""))
    m.append(adapter(Backend.Vulkan, IG, ARM_VENDOR_ID, 0x92020010, "Mali-G78", "r38p1"))
    m.append(adapter(Backend.Gl, IG, 0, 0, "ARM Mali-G610 MC6", ""))
    m.append(adapter(Backend.Vulkan, IG, ARM_VENDOR_ID, 0, "Immortalis-G715", "r44p0"))
    m.append(adapter(Backend.Vulkan, IG, IMAGINATION_VENDOR_ID, 0, "PowerVR BXM-8-256", ""))
    m.append(adapter(Backend.Vulkan, IG, 0x144D, 0, "Samsung Xclipse 940", ""))
    for info in m:
        assert_true(is_mobile_gpu(info), info.name)
        assert_false(outline_gliding_for_adapter_with(info, None), info.name)
        assert_true(outline_gliding_for_adapter_with(info, Optional[Bool](True)), info.name)
        assert_false(outline_gliding_for_adapter_with(info, Optional[Bool](False)), info.name)
    var d = List[AdapterInfo]()
    d.append(adapter(Backend.Metal, IG, 0x106B, 0, "Apple M4", ""))
    d.append(adapter(Backend.Dx12, DeviceType.DiscreteGpu, 0x10DE, 0x2684, "NVIDIA GeForce RTX 4090", ""))
    d.append(adapter(Backend.Vulkan, DeviceType.DiscreteGpu, 0x1002, 0x744C, "AMD Radeon RX 7900 XTX", ""))
    for x in d:
        assert_false(is_mobile_gpu(x), x.name)


def _flags(info: AdapterInfo) -> Tuple[Bool, Bool, Bool, Bool]:
    return (
        forces_whole_frames(info),
        dx12_disables_sub4byte_t2t_copy(info),
        dx12_uses_cpu_glyph_atlas_fills_with(info, None),
        dx12_disables_compact_glyphs(info),
    )


def _is(t: Tuple[Bool, Bool, Bool, Bool], a: Bool, b: Bool, c: Bool, d: Bool) -> Bool:
    return t[0] == a and t[1] == b and t[2] == c and t[3] == d


def test_legacy_intel_dx12_glyph_atlas_and_compact_policies_match_driver_and_device_matrix() raises:
    assert_equal(DX12_CPU_GLYPH_FILL_ENV, "RUNE_DX12_CPU_GLYPH_FILL")
    var IG = DeviceType.IntegratedGpu
    var D = Backend.Dx12
    var I = INTEL_VENDOR_ID
    var hd520_old = adapter(D, IG, I, 0x1916, "Intel(R) HD Graphics 520", "21.20.16.4550")
    assert_true(_is(_flags(hd520_old), True, True, True, True))
    assert_false(dx12_uses_cpu_glyph_atlas_fills_with(hd520_old, Optional[Bool](False)))
    assert_true(dx12_uses_cpu_glyph_atlas_fills_with(hd520_old, Optional[Bool](True)))
    var hsw = adapter(D, IG, I, 0x0412, "Intel(R) HD Graphics 4600", "0.0.0.0")
    assert_true(_is(_flags(hsw), True, True, True, True))
    var dch = adapter(D, IG, I, 0x1916, "Intel(R) HD Graphics 520", "26.20.100.8141")
    assert_true(_is(_flags(dch), False, True, True, True))
    var m31 = adapter(D, IG, I, 0x1916, "Intel(R) HD Graphics 520", "31.0.101.2125")
    assert_true(_is(_flags(m31), False, True, False, False))
    var arc = adapter(D, DeviceType.DiscreteGpu, I, 0x56A0, "Intel(R) Arc(TM) A770 Graphics", "32.0.101.6078")
    var xe2 = adapter(D, IG, I, 0x64A0, "Intel(R) Arc(TM) 140V GPU", "32.0.101.6078")
    var xe2u = adapter(D, IG, I, 0x64A0, "Intel(R) Arc(TM) 140V GPU", "0.0.0.0")
    var r780 = adapter(D, IG, 0x1002, 0x15BF, "AMD Radeon(TM) 780M Graphics", "21.20.16.4550")
    assert_true(_is(_flags(arc), False, False, False, False))
    assert_true(_is(_flags(xe2), False, False, False, False))
    assert_true(_is(_flags(xe2u), False, False, False, False))
    assert_true(_is(_flags(r780), False, False, False, False))
    assert_true(dx12_uses_cpu_glyph_atlas_fills_with(arc, Optional[Bool](True)))
    var vk = adapter(Backend.Vulkan, IG, I, 0x1916, "Intel(R) HD Graphics 520", "21.20.16.4550")
    assert_true(_is(_flags(vk), False, False, False, False))
    assert_false(dx12_uses_cpu_glyph_atlas_fills_with(vk, Optional[Bool](True)))


def _direct(device_type: DeviceType, device: UInt32, name: String, driver: String, driver_info: String) -> AdapterInfo:
    var i = AdapterInfo(device_type, Backend.Dx12)
    i.name = name
    i.vendor = INTEL_VENDOR_ID
    i.device = device
    i.driver = driver
    i.driver_info = driver_info
    return i^


def test_direct_dx12_driver_info_adapter_shape_matches_wgpu_driver_shape() raises:
    var IG = DeviceType.IntegratedGpu
    var hd520_direct = _direct(IG, 0x1916, "Intel(R) HD Graphics 520", "", "21.20.16.4550")
    var hd520_wgpu = adapter(Backend.Dx12, IG, INTEL_VENDOR_ID, 0x1916, "Intel(R) HD Graphics 520", "21.20.16.4550")
    assert_true(_ver(dx12_driver_version(hd520_direct), 21, 20, 16, 4550))
    assert_true(_is(_flags(hd520_direct), True, True, True, True))
    assert_true(_flags(hd520_direct) == _flags(hd520_wgpu))
    assert_true(_opt_str_eq(whole_frames_reason(hd520_direct), "legacy intel dx12"))
    var xe2z = _direct(IG, 0x64A0, "Intel(R) Arc(TM) 140V GPU", "", "0.0.0.0")
    assert_true(_ver(dx12_driver_version(xe2z), 0, 0, 0, 0))
    assert_true(_is(_flags(xe2z), False, False, False, False))
    var h31 = _direct(IG, 0x1916, "Intel(R) HD Graphics 520", "", "31.0.101.2125")
    assert_true(_ver(dx12_driver_version(h31), 31, 0, 101, 2125))
    assert_true(_is(_flags(h31), False, True, False, False))
    var h26 = _direct(IG, 0x1916, "Intel(R) HD Graphics 520", "", "26.20.100.8141")
    assert_true(_is(_flags(h26), False, True, True, True))
    var zd = _direct(IG, 0x1916, "Intel(R) HD Graphics 520", "0.0.0.0", "21.20.16.4550")
    assert_true(_ver(dx12_driver_version(zd), 21, 20, 16, 4550))
    assert_true(_is(_flags(zd), True, True, True, True))
    var arc = _direct(DeviceType.DiscreteGpu, 0x56A0, "Intel(R) Arc(TM) A770 Graphics", "", "32.0.101.6078")
    var xe2 = _direct(IG, 0x64A0, "Intel(R) Arc(TM) 140V GPU", "", "32.0.101.6078")
    assert_true(_is(_flags(arc), False, False, False, False))
    assert_true(_is(_flags(xe2), False, False, False, False))


def test_whole_frames_reason_for_build_guards_win10_pre_2004_dx12() raises:
    assert_equal(MIN_WINDOWS_DX12_PARTIAL_PRESENT_BUILD, 19041)
    var gtx = adapter(Backend.Dx12, DeviceType.DiscreteGpu, 0x10DE, 0x1B81, "NVIDIA GeForce GTX 1070", "32.0.15.6636")
    var xe = adapter(Backend.Dx12, DeviceType.IntegratedGpu, INTEL_VENDOR_ID, 0x9A49, "Intel(R) Iris(R) Xe Graphics", "31.0.101.5590")
    var both = List[AdapterInfo]()
    both.append(gtx.copy())
    both.append(xe.copy())
    for info in both:
        assert_false(Bool(whole_frames_reason_for_build(info, None)))
        for b in [18362, 18363, 19040]:
            assert_true(_opt_str_eq(whole_frames_reason_for_build(info, Optional[UInt32](UInt32(b))), "win10 pre-2004 dx12"))
        assert_false(Bool(whole_frames_reason_for_build(info, Optional[UInt32](19041))))
        assert_false(Bool(whole_frames_reason_for_build(info, Optional[UInt32](22621))))
    var bs = List[Backend]()
    bs.append(Backend.Vulkan)
    bs.append(Backend.Metal)
    bs.append(Backend.Gl)
    bs.append(Backend.BrowserWebGpu)
    bs.append(Backend.Noop)
    for b in bs:
        var n = adapter(b, DeviceType.DiscreteGpu, 0x10DE, 0x1B81, "NVIDIA GeForce GTX 1070", "32.0.15.6636")
        assert_false(Bool(whole_frames_reason_for_build(n, Optional[UInt32](18363))))
    var warp = adapter(Backend.Dx12, DeviceType.Cpu, 0x1414, 0x008C, "Microsoft Basic Render Driver", "10.0.18362.1")
    var li = adapter(Backend.Dx12, DeviceType.IntegratedGpu, INTEL_VENDOR_ID, 0x0412, "Intel(R) HD Graphics 4600", "20.19.15.5126")
    assert_true(_opt_str_eq(whole_frames_reason_for_build(warp, Optional[UInt32](18363)), "dx12 warp"))
    assert_true(_opt_str_eq(whole_frames_reason_for_build(li, Optional[UInt32](18363)), "legacy intel dx12"))


def test_nvidia_kepler_nvk_matches_only_kepler_on_mesa_nvk_vulkan() raises:
    var ids: List[UInt32] = [0x0FC0, 0x0FC6, 0x0FFF, 0x1000, 0x1004, 0x102D, 0x103F, 0x1180, 0x11BF, 0x11C0, 0x11FF, 0x1280, 0x128B, 0x12BF]
    for device in ids:
        assert_true(is_nvidia_kepler_device_id(device))
        var v = adapter(Backend.Vulkan, DeviceType.DiscreteGpu, NVIDIA_VENDOR_ID, device, "NVIDIA GeForce GT 640 (NVK GK107)", "Vulkan")
        assert_true(is_nvidia_kepler_nvk(v))
    var by_driver = adapter(Backend.Vulkan, DeviceType.DiscreteGpu, NVIDIA_VENDOR_ID, 0x0FC6, "NVIDIA GeForce GTX 650", "NVK")
    assert_true(is_nvidia_kepler_nvk(by_driver))
    var lower = adapter(Backend.Vulkan, DeviceType.DiscreteGpu, NVIDIA_VENDOR_ID, 0x0FC6, "NVIDIA GeForce GTX 650", "nvk")
    assert_true(is_nvidia_kepler_nvk(lower))
    var by_info = adapter(Backend.Vulkan, DeviceType.DiscreteGpu, NVIDIA_VENDOR_ID, 0x0FC6, "NVIDIA GeForce GTX 650", "Vulkan")
    by_info.driver_info = "Mesa 26.0.1 (NVK)"
    assert_true(is_nvidia_kepler_nvk(by_info))
    var sub = adapter(Backend.Vulkan, DeviceType.DiscreteGpu, NVIDIA_VENDOR_ID, 0x0FC6, "NVIDIA GeForce GTX 650 (NVK2)", "envk")
    assert_false(is_nvidia_kepler_nvk(sub))
    var p470 = adapter(Backend.Vulkan, DeviceType.DiscreteGpu, NVIDIA_VENDOR_ID, 0x0FC6, "NVIDIA GeForce GTX 650", "NVIDIA")
    p470.driver_info = "470.256.02"
    assert_false(is_nvidia_kepler_nvk(p470))
    var pn = adapter(Backend.Vulkan, DeviceType.DiscreteGpu, NVIDIA_VENDOR_ID, 0x0FC6, "NVIDIA GeForce GTX 650", "Vulkan")
    assert_false(is_nvidia_kepler_nvk(pn))
    var bs = List[Backend]()
    bs.append(Backend.Dx12)
    bs.append(Backend.Gl)
    bs.append(Backend.Metal)
    bs.append(Backend.BrowserWebGpu)
    bs.append(Backend.Noop)
    for b in bs:
        assert_false(is_nvidia_kepler_nvk(adapter(b, DeviceType.DiscreteGpu, NVIDIA_VENDOR_ID, 0x0FC6, "NVIDIA GeForce GTX 650 (NVK GK107)", "NVK")))
    var vs: List[UInt32] = [INTEL_VENDOR_ID, 0x1002, 0x10005]
    for v in vs:
        assert_false(is_nvidia_kepler_nvk(adapter(Backend.Vulkan, DeviceType.DiscreteGpu, v, 0x0FC6, "GPU (NVK)", "NVK")))
    var other: List[UInt32] = [0x0FBF, 0x1040, 0x117F, 0x1200, 0x127F, 0x12C0, 0x1340, 0x1380, 0x13C0, 0x1B06, 0x1E04, 0x2206, 0x2684, 0x2C05]
    for device in other:
        assert_false(is_nvidia_kepler_device_id(device))
        assert_false(is_nvidia_kepler_nvk(adapter(Backend.Vulkan, DeviceType.DiscreteGpu, NVIDIA_VENDOR_ID, device, "X (NVK)", "NVK")))


def test_macos_intel_cpu_fallback_matches_only_intel_on_macos_13_plus() raises:
    assert_equal(MIN_MACOS_INTEL_CPU_FALLBACK_MAJOR, 13)
    var tf: List[Bool] = [False, True]
    var lo: List[UInt32] = [0, 10, 11, 12]
    for major in lo:
        for m3 in tf:
            assert_false(should_prefer_cpu_for_macos_gpu(major, "Intel Iris Plus Graphics", False, m3))
            assert_false(should_prefer_cpu_for_macos_gpu(major, "Intel(R) UHD Graphics 630", False, m3))
    var hi: List[UInt32] = [13, 14, 15, 26, 27]
    var names: List[String] = [
        "Intel Iris Plus Graphics", "Intel(R) Iris(TM) Plus Graphics", "Intel(R) UHD Graphics 630",
        "Intel UHD Graphics 630", "Intel(R) Iris(TM) Graphics 550", "Intel(R) HD Graphics 4000",
        "intel uhd graphics 617",
    ]
    for major in hi:
        for name in names:
            for m3 in tf:
                assert_true(should_prefer_cpu_for_macos_gpu(major, name, False, m3), name)
    var hi2: List[UInt32] = [13, 14, 15, 26]
    var stay: List[String] = [
        "AMD Radeon Pro 5300M", "AMD Radeon Pro 5500M", "AMD Radeon Pro 560X", "AMD Radeon RX 580",
        "Apple Paravirtual device", "Scintilla Graphics", "",
    ]
    for major in hi2:
        for m3 in tf:
            for name in stay:
                assert_false(should_prefer_cpu_for_macos_gpu(major, name, False, m3), name)
            assert_false(should_prefer_cpu_for_macos_gpu(major, "Apple M1", True, m3))
            assert_false(should_prefer_cpu_for_macos_gpu(major, "Apple M4 Max", True, m3))
            assert_false(should_prefer_cpu_for_macos_gpu(major, "Intel Iris Plus Graphics", True, m3))


def _c(*pairs: Bool) -> List[MetalCandidate]:
    var l = List[MetalCandidate]()
    var i = 0
    while i + 1 < len(pairs):
        l.append(MetalCandidate(pairs[i], pairs[i + 1]))
        i += 2
    return l^


def _idx(r: Optional[Int], want: Int) -> Bool:
    if want < 0:
        return not Bool(r)
    return Bool(r) and r.value() == want


def test_pick_preferred_macos_metal_index_skips_deferred_intel_when_healthy_gpu_exists() raises:
    var tf: List[Bool] = [False, True]
    for defer_intel in tf:
        assert_true(_idx(pick_preferred_macos_metal_index(_c(), True, defer_intel), -1))
        assert_true(_idx(pick_preferred_macos_metal_index(_c(), False, defer_intel), -1))
        assert_true(_idx(pick_preferred_macos_metal_index(_c(True, False), True, defer_intel), 0))
        assert_true(_idx(pick_preferred_macos_metal_index(_c(True, False), False, defer_intel), 0))
        var hd = _c(True, False, False, False)
        assert_true(_idx(pick_preferred_macos_metal_index(hd, True, defer_intel), 0))
        assert_true(_idx(pick_preferred_macos_metal_index(hd, False, defer_intel), 1))
        assert_true(_idx(pick_preferred_macos_metal_index(_c(True, True), True, defer_intel), 0))
        assert_true(_idx(pick_preferred_macos_metal_index(_c(True, True), False, defer_intel), 0))
        var ad = _c(False, True, True, True)
        assert_true(_idx(pick_preferred_macos_metal_index(ad, True, defer_intel), 1))
        assert_true(_idx(pick_preferred_macos_metal_index(ad, False, defer_intel), 0))
    var dd = _c(True, True, False, False)
    assert_true(_idx(pick_preferred_macos_metal_index(dd, True, True), 1))
    assert_true(_idx(pick_preferred_macos_metal_index(dd, False, True), 1))
    assert_true(_idx(pick_preferred_macos_metal_index(dd, True, False), 0))
    assert_true(_idx(pick_preferred_macos_metal_index(dd, False, False), 1))
    var af = _c(False, False, True, True)
    assert_true(_idx(pick_preferred_macos_metal_index(af, True, True), 0))
    assert_true(_idx(pick_preferred_macos_metal_index(af, False, True), 0))
    assert_true(_idx(pick_preferred_macos_metal_index(af, True, False), 1))
    assert_true(_idx(pick_preferred_macos_metal_index(af, False, False), 0))
    var mx = _c(True, True, False, False, True, False)
    assert_true(_idx(pick_preferred_macos_metal_index(mx, True, True), 2))
    assert_true(_idx(pick_preferred_macos_metal_index(mx, False, True), 1))
    assert_true(_idx(pick_preferred_macos_metal_index(mx, True, False), 0))
    assert_true(_idx(pick_preferred_macos_metal_index(mx, False, False), 1))


def test_macos_intel_defer_override_honors_cpu_first_opt_outs() raises:
    assert_equal(CPU_FIRST_ENV, "RUNE_CPU_FIRST")
    assert_false(Bool(parse_macos_intel_defer_override(None)))
    var unknown: List[String] = ["", "   ", "1", "true", "bogus"]
    for u in unknown:
        assert_false(Bool(parse_macos_intel_defer_override(Optional[String](u))), u)
        assert_true(defer_macos_intel_for(True, Optional[String](u)))
        assert_false(defer_macos_intel_for(False, Optional[String](u)))
    var autos: List[String] = ["auto", "AUTO", " Auto "]
    for a in autos:
        var r = parse_macos_intel_defer_override(Optional[String](a))
        assert_true(Bool(r) and r.value(), a)
        assert_true(defer_macos_intel_for(True, Optional[String](a)))
        assert_true(defer_macos_intel_for(False, Optional[String](a)))
    var outs: List[String] = ["gpu", "GPU", "prefer-gpu", " Prefer-GPU ", "off", "OFF", "0", " 0 ", "only"]
    for o in outs:
        var r = parse_macos_intel_defer_override(Optional[String](o))
        assert_true(Bool(r) and not r.value(), o)
        assert_false(defer_macos_intel_for(True, Optional[String](o)))
        assert_false(defer_macos_intel_for(False, Optional[String](o)))
    assert_true(defer_macos_intel_for(True, None))
    assert_false(defer_macos_intel_for(False, None))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
