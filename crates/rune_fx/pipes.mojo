# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/src/pipes.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# PARTIAL PORT (111.3). Ported: BLENDS, WARM_SLOTS, WarmMask (insert, is_empty, write_pairs),
# blend_index, blend_state (as `BlendSpec` plain data).
#
# DEFERRED (one-line markers):
# - `Target`, `Pipes`, `Passes` (the OnceLock pipeline caches, `build`, `warm`, `get`): they hold
#   rune_gpu Device / RenderPipeline / ShaderModule / PipelineLayout / PipelineCache values, and the Mojo
#   rune_gpu port has only id-typed descriptors (gpu_types.mojo). Port with the rune_gpu pipeline API.
# - `in_parallel` (std::thread::scope): Mojo 1.3 has no threads, so `warm` builds sequentially there.
# - `CLIP`, `COMMON`, `SOURCES` (the WGSL sources, `crate::wgsl::*`): the generated wgsl module is not
#   ported; the shader files are in crates/rune_fx/shaders upstream, not yet read by Mojo.
# - the cfg(test) `WarmMask::from_raw_bits` / `raw_words` and the `tests` module (clip_wgsl_matches_rune):
#   the WGSL check needs the wgsl sources above.

from rune_fx.lib import FxBlend
from rune_fx.pack import KINDS

comptime BLENDS: Int = 2
comptime WARM_SLOTS: Int = KINDS * BLENDS


struct WarmMask(Copyable, ImplicitlyCopyable):
    """A fixed 128-bit `(kind, blend)` set, so `Pipes.warm` deduplicates without heap allocation.
    Bit `kind * BLENDS + blend` lives in word `bit >> 6` (`[u64; 2]` in Rust)."""

    var w0: UInt64
    var w1: UInt64

    def __init__(out self):
        self.w0 = 0
        self.w1 = 0

    def insert(mut self, kind: Int, blend: Int):
        var bit = kind * BLENDS + blend
        var mask = UInt64(1) << UInt64(bit & 63)
        if (bit >> 6) == 0:
            self.w0 = self.w0 | mask
        else:
            self.w1 = self.w1 | mask

    def is_empty(self) -> Bool:
        return (self.w0 | self.w1) == 0

    def write_pairs(self) -> List[Tuple[Int, Int]]:
        """Set `(kind, blend)` pairs in ascending order (Rust `write_pairs`)."""
        var out = List[Tuple[Int, Int]]()
        for word_idx in range(2):
            var word = self.w0 if word_idx == 0 else self.w1
            for tz in range(64):
                if ((word >> UInt64(tz)) & 1) == 1:
                    var bit = word_idx * 64 + tz
                    out.append((bit // BLENDS, bit % BLENDS))
        return out^


def blend_index(blend: FxBlend) -> Int:
    """The pipeline index for `blend`: premultiplied over (0), or screen (1)."""
    if blend == FxBlend.Screen:
        return 1
    return 0


@fieldwise_init
struct BlendSpec(Copyable, ImplicitlyCopyable, Equatable):
    """A blend state as plain data (the Rust `rune_gpu::BlendState`). `preset` names the rune_gpu
    constant when there is one (`PREMULTIPLIED_ALPHA_BLENDING`), else "" and the components apply.
    Factors and operations are their wgpu names: "one", "one_minus_src", "add"."""

    var preset: String
    var color_src: String
    var color_dst: String
    var color_op: String
    var alpha_src: String
    var alpha_dst: String
    var alpha_op: String


def blend_state(index: Int) -> BlendSpec:
    """The blend state of pipeline `index` (`blend_state`)."""
    if index == 0:
        return BlendSpec("PREMULTIPLIED_ALPHA_BLENDING", "one", "one_minus_src_alpha", "add", "one", "one_minus_src_alpha", "add")
    # The alpha component is `BlendComponent::OVER` in Rust.
    return BlendSpec("", "one", "one_minus_src", "add", "one", "one_minus_src_alpha", "add")
