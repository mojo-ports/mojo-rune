# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/cache/svg_fonts.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Immutable snapshot of the process-wide default SVG `<text>` font set (part 72.2).

The snapshot is taken once when an image cache entry key is derived, so async decode, fetch and
gpu_only reload jobs never race a later `set_default_svg_fonts` call.

Deviations (Mojo 1.3 has no closures stored in values, no trait objects, no `Arc`, no `RwLock`):
- Rust `Option<DefaultSvgFonts>` is `SvgFontSnapshot.present` plus `fonts_hash`. The font set
  itself (`Arc<rune_svg::FontSet>`) is not ported yet (rune_svg text is a later part), so the
  snapshot carries only the BLAKE3 digest that `mix_hash` needs. `as_default` is therefore not
  ported.
- The process-wide `RwLock<DefaultSvgFontsState>` becomes a plain value: `capture` takes the
  current process default as an argument and returns an independent copy.
- The svg-rendering wrappers that call the unported `svg` module raise `not_ported`. The closure
  `alive` parameter of `mip_chain_alive` is not ported with them (it needs `Decoded`).
"""

from rune_core.blake3.mod import Hasher
from rune_image.lib import not_ported
from rune_image.limits import ImageLimits


def _zero_hash() -> List[UInt8]:
    """Rust `NO_SVG_FONTS_HASH`: the 32-byte zero digest, meaning no default fonts."""
    var out = List[UInt8]()
    for _ in range(32):
        out.append(UInt8(0))
    return out^


def _is_zero_hash(fonts_hash: List[UInt8]) -> Bool:
    for i in range(len(fonts_hash)):
        if fonts_hash[i] != UInt8(0):
            return False
    return True


def _digest_tag() -> List[UInt8]:
    """Rust `b"\0rune-svg-fonts\0"` (the domain tag for a non-empty fonts digest)."""
    var out = List[UInt8]()
    out.append(UInt8(0))
    for b in "rune-svg-fonts".as_bytes():
        out.append(b)
    out.append(UInt8(0))
    return out^


struct SvgFontSnapshot(Copyable, Movable):
    """Rust `SvgFontSnapshot`: `inner: Option<DefaultSvgFonts>`, reduced to its digest."""

    var present: Bool
    var fonts_hash: List[UInt8]

    def __init__(out self, present: Bool, var fonts_hash: List[UInt8]):
        self.present = present
        self.fonts_hash = fonts_hash^

    @staticmethod
    def empty() -> SvgFontSnapshot:
        """Empty snapshot: no default SVG text fonts, zero digest (Rust `empty`)."""
        return SvgFontSnapshot(False, _zero_hash())

    @staticmethod
    def from_digest(var fonts_hash: List[UInt8]) -> SvgFontSnapshot:
        """Snapshot of a resolved default font set whose BLAKE3 digest is `fonts_hash`."""
        return SvgFontSnapshot(True, fonts_hash^)

    @staticmethod
    def capture(process_default: SvgFontSnapshot) -> SvgFontSnapshot:
        """Rust `capture`: the process default at the time of the call, as an independent copy.

        The caller passes the process-wide value in place of the Rust global."""
        return process_default.copy()

    def mix_hash(self, mut hasher: Hasher):
        """Mixes the digest into `hasher` when non-empty; leaves it unchanged otherwise
        (Rust `mix_hash` with `hash_svg_fonts_digest`, which skips the zero digest)."""
        if not self.present or _is_zero_hash(self.fonts_hash):
            return
        hasher.update(_digest_tag())
        hasher.update(self.fonts_hash)


def preflight_dimensions(
    bytes: List[UInt8], limits: ImageLimits, fonts: SvgFontSnapshot
) raises -> Tuple[UInt32, UInt32]:
    """Rust `preflight_dimensions`. Raises `not_ported` until the svg module is ported."""
    raise not_ported("svg_preflight_dimensions_with_fonts (svg module)")


def rgba_with_size_and_limits(
    bytes: List[UInt8], px: UInt32, limits: ImageLimits, fonts: SvgFontSnapshot
) raises -> Tuple[UInt32, UInt32, SIMD[DType.float32, 2], List[UInt8]]:
    """Rust `rgba_with_size_and_limits`. Raises `not_ported` until the svg module is ported."""
    raise not_ported("svg_rgba_with_size_and_limits_with_fonts (svg module)")
