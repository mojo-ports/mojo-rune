# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/present_policy.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Adapter-specific presentation safeguards for legacy Windows DX12 drivers and software WARP.

Deviations: `rune_core::env::var` is the explicit `Optional[String]` argument of the `*_with`
functions (the wrappers read the process environment through `gpu_str.env_var`);
`cfg!(target_os = "android"/"ios")` is false here; `is_software_rasterizer` uses the non-wasm
branch (`pick::is_software_info`, which lives in `gpu_software` to avoid an import cycle).
"""

from rune_core.gpu_adapter_info import AdapterInfo, Backend, DeviceType
from rune_gpu.gpu_software import is_software_info
from rune_gpu.gpu_str import (
    contains_ascii_ignore_case,
    env_var,
    eq_ignore_ascii_case,
    has_ascii_word_ignore_case,
)
from rune_gpu.gpu_types import Dx12SwapchainKind

comptime INTEL_VENDOR_ID: UInt32 = 0x8086
comptime NVIDIA_VENDOR_ID: UInt32 = 0x10DE
comptime WARP_VENDOR_ID: UInt32 = 0x1414
comptime WARP_DEVICE_ID: UInt32 = 0x008C
comptime MIN_INTEL_DX12_PARTIAL_PRESENT_MAJOR: UInt16 = 26
comptime MIN_WINDOWS_DX12_PARTIAL_PRESENT_BUILD: UInt32 = 19041
comptime MIN_INTEL_DX12_GPU_GLYPH_FILL_MAJOR: UInt16 = 27
comptime MIN_INTEL_DX12_SUB4BYTE_T2T_COPY_MAJOR: UInt16 = 31
comptime DX12_CPU_GLYPH_FILL_ENV = "RUNE_DX12_CPU_GLYPH_FILL"
comptime OUTLINE_GLIDE_ENV = "RUNE_OUTLINE_GLIDE"
comptime CPU_FIRST_ENV = "RUNE_CPU_FIRST"
comptime QUALCOMM_VENDOR_ID: UInt32 = 0x5143
comptime ARM_VENDOR_ID: UInt32 = 0x13B5
comptime IMAGINATION_VENDOR_ID: UInt32 = 0x1010
comptime MIN_MACOS_INTEL_CPU_FALLBACK_MAJOR: UInt32 = 13


def _in(v: UInt32, lo: UInt32, hi: UInt32) -> Bool:
    return v >= lo and v <= hi


def is_nvidia_kepler_device_id(device_id: UInt32) -> Bool:
    return (
        _in(device_id, 0x0FC0, 0x0FFF)
        or _in(device_id, 0x1000, 0x103F)
        or _in(device_id, 0x1180, 0x11BF)
        or _in(device_id, 0x11C0, 0x11FF)
        or _in(device_id, 0x1280, 0x12BF)
    )


def is_nvidia_kepler_nvk(info: AdapterInfo) -> Bool:
    return (
        info.backend == Backend.Vulkan
        and info.vendor == NVIDIA_VENDOR_ID
        and is_nvidia_kepler_device_id(info.device)
        and (
            eq_ignore_ascii_case(info.driver, "nvk")
            or has_ascii_word_ignore_case(info.name, "nvk")
            or has_ascii_word_ignore_case(info.driver_info, "nvk")
        )
    )


def _all_digits(b: Span[Byte, _]) -> Bool:
    for c in b:
        if c < 48 or c > 57:
            return False
    return True


def parse_dx12_driver_version(driver: String) -> Optional[InlineVersion]:
    """Returns the four `u16` components, or `None`."""
    var trimmed = String(driver.strip())
    var parts = trimmed.split(".")
    if len(parts) != 4:
        return None
    var out = InlineVersion(0, 0, 0, 0)
    for k in range(4):
        var part = String(parts[k])
        var pb = part.as_bytes()
        if len(pb) == 0 or not _all_digits(pb):
            return None
        var v: UInt64 = 0
        for c in pb:
            v = v * 10 + UInt64(c - 48)
            if v > 65535:
                return None
        out.set(k, UInt16(v))
    return Optional[InlineVersion](out)


@fieldwise_init
struct InlineVersion(Copyable, ImplicitlyCopyable, Equatable):
    """`[u16; 4]`."""
    var a: UInt16
    var b: UInt16
    var c: UInt16
    var d: UInt16

    def set(mut self, i: Int, v: UInt16):
        if i == 0:
            self.a = v
        elif i == 1:
            self.b = v
        elif i == 2:
            self.c = v
        else:
            self.d = v

    def major(self) -> UInt16:
        return self.a


def dx12_driver_version(info: AdapterInfo) -> Optional[InlineVersion]:
    var from_driver = parse_dx12_driver_version(info.driver)
    if from_driver and from_driver.value().major() >= 1:
        return from_driver
    var from_info = parse_dx12_driver_version(info.driver_info)
    if from_info and from_info.value().major() >= 1:
        return from_info
    if from_driver:
        return from_driver
    return from_info


def is_legacy_intel_dx12_driver(driver: String) -> Bool:
    var v = parse_dx12_driver_version(driver)
    if not v:
        return False
    var m = v.value().major()
    return m >= 1 and m < MIN_INTEL_DX12_PARTIAL_PRESENT_MAJOR


def is_intel_haswell_device_id(device_id: UInt32) -> Bool:
    if device_id > 0xFFFF:
        return False
    var hi = device_id & 0xFF00
    if hi != 0x0400 and hi != 0x0A00 and hi != 0x0C00 and hi != 0x0D00:
        return False
    var lo = device_id & 0xFF
    # Gen7.5 low bytes: x2 x6 xA xB xE for the three groups 0x0?, 0x1?, 0x2?
    var base = lo & 0x0F
    var grp = lo >> 4
    if grp > 2:
        return False
    return base == 0x2 or base == 0x6 or base == 0xA or base == 0xB or base == 0xE


def is_dx12_warp(info: AdapterInfo) -> Bool:
    return info.backend == Backend.Dx12 and (
        info.device_type == DeviceType.Cpu
        or (info.vendor == WARP_VENDOR_ID and info.device == WARP_DEVICE_ID)
    )


def is_legacy_intel_dx12(info: AdapterInfo) -> Bool:
    if not (info.backend == Backend.Dx12 and info.vendor == INTEL_VENDOR_ID):
        return False
    if is_intel_haswell_device_id(info.device):
        return True
    var v = dx12_driver_version(info)
    if v:
        var m = v.value().major()
        return m >= 1 and m < MIN_INTEL_DX12_PARTIAL_PRESENT_MAJOR
    return False


def _is_pre_27_or_haswell_intel_dx12(info: AdapterInfo) -> Bool:
    if not (info.backend == Backend.Dx12 and info.vendor == INTEL_VENDOR_ID):
        return False
    var v = dx12_driver_version(info)
    if v:
        var m = v.value().major()
        if m >= 1 and m < MIN_INTEL_DX12_GPU_GLYPH_FILL_MAJOR:
            return True
    return is_intel_haswell_device_id(info.device)


def dx12_disables_sub4byte_t2t_copy(info: AdapterInfo) -> Bool:
    if not (info.backend == Backend.Dx12 and info.vendor == INTEL_VENDOR_ID):
        return False
    if is_legacy_intel_igpu_device_id(info.device):
        return True
    var v = dx12_driver_version(info)
    if v:
        var m = v.value().major()
        return m >= 1 and m < MIN_INTEL_DX12_SUB4BYTE_T2T_COPY_MAJOR
    return False


def dx12_uses_cpu_glyph_atlas_fills_with(info: AdapterInfo, env_override: Optional[Bool]) -> Bool:
    if info.backend != Backend.Dx12:
        return False
    if env_override:
        return env_override.value()
    return _is_pre_27_or_haswell_intel_dx12(info)


def dx12_uses_cpu_glyph_atlas_fills(info: AdapterInfo) -> Bool:
    return dx12_uses_cpu_glyph_atlas_fills_with(info, parse_bool_override(env_var(DX12_CPU_GLYPH_FILL_ENV)))


def dx12_disables_compact_glyphs(info: AdapterInfo) -> Bool:
    return _is_pre_27_or_haswell_intel_dx12(info)


def whole_frames_reason_for_build(info: AdapterInfo, build: Optional[UInt32]) -> Optional[String]:
    if is_dx12_warp(info):
        return Optional[String]("dx12 warp")
    if is_legacy_intel_dx12(info):
        return Optional[String]("legacy intel dx12")
    if info.backend == Backend.Dx12 and build and build.value() < MIN_WINDOWS_DX12_PARTIAL_PRESENT_BUILD:
        return Optional[String]("win10 pre-2004 dx12")
    return None


def whole_frames_reason(info: AdapterInfo) -> Optional[String]:
    return whole_frames_reason_for_build(info, None)


def forces_whole_frames(info: AdapterInfo) -> Bool:
    return Bool(whole_frames_reason(info))


def warp_handover_prefers_hwnd(env_override: Optional[Dx12SwapchainKind]) -> Bool:
    if env_override and env_override.value() == Dx12SwapchainKind.DxgiFromVisual:
        return False
    return True


def dx12_handover_swapchain_kind(info: AdapterInfo, env_override: Optional[Dx12SwapchainKind]) -> Dx12SwapchainKind:
    if env_override:
        return env_override.value()
    if is_dx12_warp(info):
        return Dx12SwapchainKind.DxgiFromHwnd
    return Dx12SwapchainKind.DxgiFromVisual


def is_legacy_intel_igpu_device_id(device_id: UInt32) -> Bool:
    return (
        is_intel_haswell_device_id(device_id)
        or _in(device_id, 0x0150, 0x016F)
        or _in(device_id, 0x1600, 0x16FF)
        or _in(device_id, 0x22B0, 0x22B3)
        or _in(device_id, 0x1900, 0x19FF)
        or _in(device_id, 0x5A84, 0x5A85)
        or _in(device_id, 0x5900, 0x59FF)
        or _in(device_id, 0x3E90, 0x3EFF)
        or _in(device_id, 0x9B00, 0x9BFF)
        or _in(device_id, 0x3184, 0x3185)
        or device_id == 0x87C0
        or device_id == 0x87CA
        or _in(device_id, 0x8A50, 0x8A7F)
        or _in(device_id, 0x4540, 0x457F)
        or _in(device_id, 0x4E50, 0x4E7F)
    )


def is_low_fill_rate_intel_igpu(info: AdapterInfo) -> Bool:
    if info.vendor != INTEL_VENDOR_ID or info.device_type != DeviceType.IntegratedGpu:
        return False
    return not (
        has_ascii_word_ignore_case(info.name, "arc")
        or has_ascii_word_ignore_case(info.name, "xe2")
        or has_ascii_word_ignore_case(info.name, "xe3")
    )


def _software_rasterizer_substrings() -> List[String]:
    return [
        "swiftshader",
        "llvmpipe",
        "lavapipe",
        "softpipe",
        "swrast",
        "microsoft basic render",
        "mesa offscreen",
        "software renderer",
        "software rasterizer",
    ]


def has_software_rasterizer_name(text: String) -> Bool:
    if len(text.as_bytes()) == 0:
        return False
    for tok in _software_rasterizer_substrings():
        if contains_ascii_ignore_case(text, tok):
            return True
    return has_ascii_word_ignore_case(text, "warp")


def parse_bool_override(raw: Optional[String]) -> Optional[Bool]:
    if not raw:
        return None
    var t = String(raw.value().strip())
    if (
        eq_ignore_ascii_case(t, "1")
        or eq_ignore_ascii_case(t, "true")
        or eq_ignore_ascii_case(t, "on")
        or eq_ignore_ascii_case(t, "yes")
    ):
        return Optional[Bool](True)
    if (
        eq_ignore_ascii_case(t, "0")
        or eq_ignore_ascii_case(t, "false")
        or eq_ignore_ascii_case(t, "off")
        or eq_ignore_ascii_case(t, "no")
    ):
        return Optional[Bool](False)
    return None


def parse_outline_glide_override(raw: Optional[String]) -> Optional[Bool]:
    return parse_bool_override(raw)


def is_mobile_gpu(info: AdapterInfo) -> Bool:
    return (
        info.vendor == QUALCOMM_VENDOR_ID
        or info.vendor == ARM_VENDOR_ID
        or info.vendor == IMAGINATION_VENDOR_ID
        or contains_ascii_ignore_case(info.name, "adreno")
        or has_ascii_word_ignore_case(info.name, "mali")
        or has_ascii_word_ignore_case(info.name, "immortalis")
        or contains_ascii_ignore_case(info.name, "powervr")
        or contains_ascii_ignore_case(info.name, "xclipse")
    )


def should_prefer_cpu_for_macos_gpu(
    macos_major: UInt32, adapter_name: String, is_apple_silicon: Bool, has_metal3: Bool
) -> Bool:
    _ = has_metal3
    return (
        macos_major >= MIN_MACOS_INTEL_CPU_FALLBACK_MAJOR
        and not is_apple_silicon
        and not has_ascii_word_ignore_case(adapter_name, "amd")
        and not has_ascii_word_ignore_case(adapter_name, "radeon")
        and has_ascii_word_ignore_case(adapter_name, "intel")
    )


def parse_macos_intel_defer_override(raw: Optional[String]) -> Optional[Bool]:
    if not raw:
        return None
    var t = String(raw.value().strip())
    if eq_ignore_ascii_case(t, "auto"):
        return Optional[Bool](True)
    if (
        t == "0"
        or eq_ignore_ascii_case(t, "off")
        or eq_ignore_ascii_case(t, "gpu")
        or eq_ignore_ascii_case(t, "prefer-gpu")
        or eq_ignore_ascii_case(t, "only")
    ):
        return Optional[Bool](False)
    return None


def defer_macos_intel_for(default_defer: Bool, env_val: Optional[String]) -> Bool:
    var o = parse_macos_intel_defer_override(env_val)
    if o:
        return o.value()
    return default_defer


@fieldwise_init
struct MetalCandidate(Copyable, ImplicitlyCopyable):
    """`(unified_memory, deferred)`."""
    var unified: Bool
    var deferred: Bool


def pick_preferred_macos_metal_index(
    candidates: List[MetalCandidate], prefer_integrated: Bool, defer_intel: Bool
) -> Optional[Int]:
    if defer_intel:
        for i in range(len(candidates)):
            if not candidates[i].deferred and candidates[i].unified == prefer_integrated:
                return Optional[Int](i)
        for i in range(len(candidates)):
            if not candidates[i].deferred:
                return Optional[Int](i)
    for i in range(len(candidates)):
        if candidates[i].unified == prefer_integrated:
            return Optional[Int](i)
    if len(candidates) != 0:
        return Optional[Int](0)
    return None


def is_software_rasterizer(info: AdapterInfo) -> Bool:
    var named = has_software_rasterizer_name(info.name) or has_software_rasterizer_name(info.driver)
    return named or is_software_info(info)


def outline_gliding_for_adapter_with(info: AdapterInfo, env_override: Optional[Bool]) -> Bool:
    if env_override:
        return env_override.value()
    return (
        not is_software_rasterizer(info)
        and not is_low_fill_rate_intel_igpu(info)
        and not is_mobile_gpu(info)
    )


def outline_gliding_for_adapter(info: AdapterInfo) -> Bool:
    return outline_gliding_for_adapter_with(info, parse_outline_glide_override(env_var(OUTLINE_GLIDE_ENV)))
