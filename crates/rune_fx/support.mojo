# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/src/support.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Whether a device can run rune-fx. Every effect reads its instances from a storage buffer in the
# vertex and fragment stages and its per-layer tables from a second one in the fragment stage
# (`shaders/common.wgsl`). Check before `FxRenderer::new`.
#
# Deviation: Rust's `Result<(), FxUnsupported>` is `Optional[FxUnsupported]` here (None = supported),
# and `Display` is `fx_unsupported_message`.

from rune_gpu.gpu_limits import Limits


# Storage buffers the fragment stage binds (instances and per-layer tables).
comptime FRAGMENT_STORAGE_BUFFERS: UInt32 = 2


@fieldwise_init
struct FxUnsupported(Copyable, ImplicitlyCopyable, Equatable):
    """Why a device can't run rune-fx.

    Rust variant `StorageBuffers { needed, allowed }`: the device allows fewer storage buffers
    per shader stage than rune-fx binds.
    """

    var needed: UInt32
    var allowed: UInt32


def fx_unsupported_message(e: FxUnsupported) -> String:
    """Display text for an `FxUnsupported` (the Rust `Display` impl)."""
    return (
        "rune-fx binds "
        + String(e.needed)
        + " storage buffers per shader stage, but the device allows "
        + String(e.allowed)
        + " (max_storage_buffers_per_shader_stage)"
    )


def fx_support(limits: Limits) -> Optional[FxUnsupported]:
    """Checks a device's limits against what rune-fx binds.

    `FxRenderer::supported` calls this with a live device. Returns None when the device is supported.
    """
    var allowed = limits.max_storage_buffers_per_shader_stage
    if allowed < FRAGMENT_STORAGE_BUFFERS:
        return Optional[FxUnsupported](FxUnsupported(FRAGMENT_STORAGE_BUFFERS, allowed))
    return None
