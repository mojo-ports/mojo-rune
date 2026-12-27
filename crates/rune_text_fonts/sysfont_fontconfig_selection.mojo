# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig_ffi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_fonts.fonts_util import decode_at


def _is_whitespace(ch: UInt32) -> Bool:
    return (
        0x09 <= ch <= 0x0D or ch == 0x20 or ch == 0x85 or ch == 0xA0 or ch == 0x1680
        or 0x2000 <= ch <= 0x200A or ch == 0x2028 or ch == 0x2029 or ch == 0x202F
        or ch == 0x205F or ch == 0x3000
    )


def capability_has_otlayout(capability: String, tag: String) -> Bool:
    """Checks for an exact whitespace-delimited OpenType capability token."""
    if not tag:
        return False
    var token = "otlayout:" + tag
    var bytes = capability.as_bytes()
    var start = 0
    var at = 0
    while at < len(bytes):
        var ch, length = decode_at(bytes, at)
        if _is_whitespace(ch):
            if at - start == token.byte_length() and String(capability[byte=start:at]) == token:
                return True
            start = at + length
        at += length
    return at - start == token.byte_length() and String(capability[byte=start:at]) == token


@fieldwise_init
struct FallbackCandidate(Copyable, ImplicitlyCopyable):
    var family_index: Optional[Int]
    var has_otlayout: Bool
    var covered: UInt32


def select_fallback_candidate(
    candidates: List[FallbackCandidate], sample_len: UInt32, prefer_otlayout: Bool
) -> Optional[Int]:
    """Selects by coverage, then preferred shaping support, preserving Fontconfig order on ties."""
    var best = Optional[Int]()
    var best_coverage = UInt32(0)
    var best_shaped = False
    for candidate in candidates:
        if not candidate.family_index:
            continue
        var coverage = min(candidate.covered, sample_len)
        var shaped = prefer_otlayout and candidate.has_otlayout
        if not best or coverage > best_coverage or (coverage == best_coverage and shaped and not best_shaped):
            best = candidate.family_index
            best_coverage = coverage
            best_shaped = shaped
    return best
