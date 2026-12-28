# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Crate root: shared WGSL stage and capability flags. Span and WgslError live in rune_wgsl.lexer.

Not ported here yet (they need parser, check, msl, hlsl, spv): parse_and_validate,
parse_and_validate_with_caps, ValidatedModule.enables_f16, struct_layout, compile_to_msl,
compile_to_hlsl, compile_to_spv. Those land with their own parts."""

enum WgslStage(Copyable, ImplicitlyCopyable, Equatable):
    """WGSL shader stage."""

    case Vertex
    case Fragment
    case Compute


@fieldwise_init
struct WgslCapabilities(Copyable, Defaultable, Equatable):
    """Optional WGSL extension capabilities enabled during validation (bit set)."""

    var bits: UInt32

    def __init__(out self):
        self.bits = 0

    @staticmethod
    def dual_source_blending() -> WgslCapabilities:
        return WgslCapabilities(1)

    @staticmethod
    def immediates() -> WgslCapabilities:
        return WgslCapabilities(2)

    @staticmethod
    def external_texture() -> WgslCapabilities:
        return WgslCapabilities(4)

    @staticmethod
    def empty() -> WgslCapabilities:
        return WgslCapabilities(0)

    @staticmethod
    def all() -> WgslCapabilities:
        return WgslCapabilities(1 | 2 | 4)

    def contains(self, other: WgslCapabilities) -> Bool:
        return (self.bits & other.bits) == other.bits

    def union(self, other: WgslCapabilities) -> WgslCapabilities:
        return WgslCapabilities(self.bits | other.bits)

    def __or__(self, rhs: WgslCapabilities) -> WgslCapabilities:
        return self.union(rhs)

    def __eq__(self, other: Self) -> Bool:
        return self.bits == other.bits
