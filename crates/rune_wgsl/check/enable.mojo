# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/check/enable.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Validation for WGSL `enable` directives."""

from rune_wgsl.lexer import WgslError
from rune_wgsl.lib import WgslCapabilities


def validate_enables(
    enables: List[String], caps: WgslCapabilities
) raises WgslError -> Bool:
    """Validates module-level `enable` extensions against `caps`.

    Returns True when `dual_source_blending` is enabled.
    """
    var dual_enabled = False
    for ext in enables:
        if ext == "dual_source_blending":
            if not caps.contains(WgslCapabilities.dual_source_blending()):
                raise WgslError.msg(
                    "shader requires `enable dual_source_blending;` capability"
                )
            dual_enabled = True
        elif ext == "f16" or ext == "clip_distances":
            pass
        elif ext == "subgroups" or ext == "subgroups_f16":
            raise WgslError.msg(
                "unsupported WGSL enable extension '"
                + ext
                + "': subgroup extensions and built-ins are not yet implemented in"
                " `rune-wgsl`; use portable `var<workgroup>` reductions, precompiled"
                " backend shaders (`create_shader_metallib`, `create_shader_spv`, or"
                " `create_shader_dxbc`), or `rune_gpu::wgsl_hooks` if custom subgroup"
                " operations are needed"
            )
        else:
            raise WgslError.msg(
                "unsupported WGSL enable extension '" + ext + "'"
            )
    return dual_enabled
