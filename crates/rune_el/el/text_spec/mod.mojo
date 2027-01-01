# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/text_spec.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Partial port (step 86.11): `RevealUnit` only.
#
# Not ported (blocked): `TextSpec` and its methods. Its fields use `TextStr` and `StyleRef` (86.7),
# `SharedSpans` (86.18), `TextFlags` (86.21), `TextCold` / `TextRare` / `TextExtra` (86.22), and
# the text layout inputs (`crate::text::TextInput`, `shape_key`, the `mix_*` functions). The three
# upstream inline tests (`set_dir_preserving_shape_*`, `mix_shape_attrs_*`,
# `single_cold_as_text_input_*`) need those too, so tests/test_el_text_spec.mojo is not written yet.
"""Text element record and reveal settings, part 86.11 (partial)."""


enum RevealUnit(Copyable, ImplicitlyCopyable, Equatable):
    """What streaming text reveal schedules fade starts for (`RevealUnit` upstream, `#[repr(u8)]`)."""

    # One fade start per whitespace-delimited word (default).
    case Word
    # One fade start per non-whitespace extended grapheme cluster (UAX #29).
    case Grapheme


comptime REVEAL_UNIT_DEFAULT = RevealUnit.Word
