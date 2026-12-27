# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/fallback.rs and pick.rs (software-adapter predicates)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Software-adapter predicates (`fallback::is_software_adapter*`, `pick::is_software_info`).

Mojo has no circular imports, but Rust's present_policy -> pick -> fallback -> present_policy cycle
needs these three; they live here and `gpu_fallback`/`gpu_pick` re-export them under the Rust names.
"""

from rune_core.gpu_adapter_info import AdapterInfo, Backend, DeviceType
from rune_gpu.gpu_str import contains_ascii_ignore_case, contains_ignore_case


def _software_gl_tokens() -> List[String]:
    return ["llvmpipe", "lavapipe", "softpipe", "swrast", "swiftshader", "mesa offscreen", "software rasterizer"]


def is_software_adapter_fields(backend: Backend, device_type: DeviceType, name: String) -> Bool:
    if device_type == DeviceType.Cpu:
        return True
    if backend == Backend.Gl:
        for token in _software_gl_tokens():
            if contains_ascii_ignore_case(name, token):
                return True
        return False
    return False


def is_software_adapter(info: AdapterInfo) -> Bool:
    return is_software_adapter_fields(info.backend, info.device_type, info.name)


def _known_software_drivers() -> List[String]:
    return [
        "llvmpipe",
        "lavapipe",
        "softpipe",
        "swrast",
        "swiftshader",
        "microsoft basic render driver",
        "mesa offscreen",
        "software rasterizer",
    ]


def is_software_driver_name(text: String) -> Bool:
    if len(text.as_bytes()) == 0:
        return False
    for token in _known_software_drivers():
        if contains_ignore_case(text, token):
            return True
    return False


def _is_dx12_warp(info: AdapterInfo) -> Bool:
    return info.backend == Backend.Dx12 and (
        info.device_type == DeviceType.Cpu or (info.vendor == 0x1414 and info.device == 0x008C)
    )


def is_software_info(info: AdapterInfo) -> Bool:
    return (
        is_software_adapter(info)
        or _is_dx12_warp(info)
        or is_software_driver_name(info.name)
        or is_software_driver_name(info.driver)
    )
