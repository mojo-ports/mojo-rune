# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/renderer_kind.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Active renderer (`RendererKind`), settled render tier (`RenderTier`) and blur policy (`BlurPolicy`)."""

from rune_core.adapter_info import Backend


enum RendererKind(Copyable, ImplicitlyCopyable, Equatable):
    """Which rendering backend presents a window or overlay. Gpu is the default."""

    case Gpu
    case Cpu

    def is_gpu(self) -> Bool:
        return self == RendererKind.Gpu

    def is_cpu(self) -> Bool:
        return self == RendererKind.Cpu

    def to_u8(self) -> UInt8:
        if self == RendererKind.Gpu:
            return 0
        return 1


enum RenderTier(Copyable, ImplicitlyCopyable, Equatable):
    """Settled rendering tier backing a window or overlay."""

    case HardwareGpu
    case SoftwareCpu
    case SoftwareGpu

    def is_hardware(self) -> Bool:
        return self == RenderTier.HardwareGpu

    def is_software(self) -> Bool:
        return self == RenderTier.SoftwareCpu or self == RenderTier.SoftwareGpu

    def is_cpu(self) -> Bool:
        return self == RenderTier.SoftwareCpu

    def is_software_gpu(self) -> Bool:
        return self == RenderTier.SoftwareGpu

    @staticmethod
    def for_gpu(software_adapter: Bool) -> RenderTier:
        """Classify an attached GPU surface from whether its adapter is a software rasterizer."""
        if software_adapter:
            return RenderTier.SoftwareGpu
        return RenderTier.HardwareGpu

    def to_u8(self) -> UInt8:
        if self == RenderTier.HardwareGpu:
            return 1
        if self == RenderTier.SoftwareCpu:
            return 2
        return 3

    @staticmethod
    def encode_opt(tier: Optional[RenderTier]) -> UInt8:
        """0 for None, otherwise `to_u8`."""
        if tier:
            return tier.value().to_u8()
        return 0


enum BlurPolicy(Copyable, ImplicitlyCopyable, Equatable):
    """When multi-pass blur effects are emitted. Always is the default."""

    case Always
    case Auto
    case Disabled

    def allows(
        self,
        renderer_kind: RendererKind,
        render_tier: Optional[RenderTier],
        backend: Optional[Backend],
        reduced_transparency: Bool,
    ) -> Bool:
        """Whether blur passes are allowed for this backend, tier, adapter backend and Reduce Transparency."""
        if self == BlurPolicy.Always:
            return True
        if self == BlurPolicy.Disabled:
            return False
        var hardware_tier = True
        if render_tier:
            hardware_tier = not render_tier.value().is_software()
        var gl = False
        if backend:
            gl = backend.value() == Backend.Gl
        return (
            not reduced_transparency
            and not renderer_kind.is_cpu()
            and hardware_tier
            and not gl
        )
