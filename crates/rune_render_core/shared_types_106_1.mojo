# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-render-core/src (shared items of part 106.1)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Partial: constants only. Deferred to later passes of 106.1: WIDE_INSTANCE_BYTES and
# GLYPH_PACK_SAVED_BYTES_PER_GLYPH (need the Instance size), blend_state (needs rune_gpu BlendState),
# and the structs, enums and functions that need Renderer or other later parts.

comptime COMPACT_MAX_STYLES: Int = 64  # draw/classify.rs
comptime COMPACT_GLYPH_BYTES: UInt64 = 24  # draw/classify.rs
comptime COMPACT_STYLE_ENTRY_BYTES: UInt64 = 64  # draw/classify.rs
comptime COMPACT_STYLE_BLOCK_BYTES: UInt64 = UInt64(COMPACT_MAX_STYLES) * COMPACT_STYLE_ENTRY_BYTES  # draw/compact_glyph.rs
comptime MAX_SHADER_PIPELINES: Int = 64  # element_shader/abi.rs
