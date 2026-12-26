# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-light/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

comptime MAX_LIGHTS = 8
comptime FLAG_OCCLUDER: UInt32 = 1
comptime FLAG_EMISSIVE: UInt32 = 2
comptime FLAG_RAISED: UInt32 = 4
comptime FLAG_GI_HINT: UInt32 = 8
comptime FLAG_UNLIT: UInt32 = 16

@fieldwise_init
struct TextPolicy(Copyable, ImplicitlyCopyable):
    var floor: Float32
    var ceiling: Float32
    var lit: Float32
    var specular: Float32

    @staticmethod
    def default() -> TextPolicy:
        return TextPolicy(0.82, 1.25, 1.0, 0.15)

@fieldwise_init
struct Gi(Copyable, ImplicitlyCopyable):
    var strength: Float32
    var air: Float32
    var bounce: Float32
    var absorption: Float32
    var emission: Float32

    @staticmethod
    def default() -> Gi:
        return Gi(1.0, 0.12, 0.25, 0.35, 1.0)

@fieldwise_init
struct Settings(Copyable):
    var ambient: SIMD[DType.float32, 4] # RGB in the first three lanes.
    var exposure: Float32
    var text: TextPolicy
    var gi: Optional[Gi]
    var background_gloss: Float32
    var background_roughness: Float32
    var contact_ao: Float32
    var rim: Float32
    var shafts_over: Float32
    var albedo_floor: Float32
    var seed: Float32
    var time: Float32

    @staticmethod
    def default() -> Settings:
        return Settings(SIMD[DType.float32, 4](0.55, 0.55, 0.58, 0.0), 1.0,
                        TextPolicy.default(), None, 0.4, 0.55, 0.35, 0.6, 0.35,
                        0.025, 0.0, 0.0)
