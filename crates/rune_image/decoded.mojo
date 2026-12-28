# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/decoded.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Decoded image storage: linear-premultiplied `Mip`, the `MipChain` of mip levels, and `Decoded`.

Deviation (step 71 scope):
- No procwatch leases (`IMAGE_CACHES_GAUGE` accounting belongs to the cache, step 72); `materialized_bytes`
  and `decoded_bytes` keep the byte counts.
- `Decoded.motion` (an animation's other frames, `animated::Motion`) is not represented; animated images
  are step 79.
- Lazy sub-mips (`mips::build_sub_mips`, mip level 2 and up) raise NotPorted from `get` until step 72.
- Eager mip 1 for translucent images (`mips::build_mip1_straight`, needs `halve.rs`) is not built:
  `mip1_pending` is set instead, so `len()` and mip 0 are exact and `get(1)` raises NotPorted.
- The browser `WebBitmap` branch is not ported (wasm32 only).
"""

from rune_image.lib import ColorGamut, not_ported
from rune_image.limits import ImageLimits
from rune_image.mips.dims import mip_count_for, mip_dimensions, select_mip_level_for_size, pick_mip_level_for_size
from rune_image.place import ImageFilter
from rune_image.blocks import Blocks, BlockMipChain, block_chain_from_blocks


@fieldwise_init
struct Mip(Copyable, Movable):
    """One mip level: `width * height * 4` bytes, straight or premultiplied per the owner's convention."""

    var width: Int
    var height: Int
    var pixels: List[UInt8]


def mip_empty() -> Mip:
    return Mip(0, 0, List[UInt8]())


struct MipChain(Copyable, Movable):
    """Full-resolution mip 0, optional eager mip 1, and a single-level flag (`with_mips(false)`)."""

    var mip0: Mip
    var has_mip1: Bool
    var mip1: Mip
    var mip1_pending: Bool
    var single_level: Bool

    def __init__(out self):
        self.mip0 = mip_empty()
        self.has_mip1 = False
        self.mip1 = mip_empty()
        self.mip1_pending = False
        self.single_level = True

    def base_size(self) -> Optional[Tuple[Int, Int]]:
        if self.mip0.width > 0 and self.mip0.height > 0:
            return Optional[Tuple[Int, Int]]((self.mip0.width, self.mip0.height))
        return None

    def mip_dimensions(self, level: Int) -> Optional[Tuple[Int, Int]]:
        """Dimensions of mip `level` without materializing pixels."""
        if level >= self.len():
            return None
        var b = self.base_size()
        if not b:
            return None
        var base = b.value()
        var d = mip_dimensions(base[0], base[1], level)
        if d[0] > 0 and d[1] > 0:
            return Optional[Tuple[Int, Int]](d)
        return None

    def is_single_level(self) -> Bool:
        return self.single_level

    def first(self) -> Optional[Mip]:
        if self.is_empty():
            return None
        return Optional[Mip](self.mip0.copy())

    def len(self) -> Int:
        var b = self.base_size()
        if not b:
            return 0
        if self.single_level:
            return 1
        var base = b.value()
        return mip_count_for(base[0], base[1])

    def is_empty(self) -> Bool:
        return not self.base_size()

    def materialized_bytes(self) -> Int:
        var m1 = len(self.mip1.pixels) if self.has_mip1 else 0
        return len(self.mip0.pixels) + m1

    def get(self, level: Int) raises -> Optional[Mip]:
        """Rust `MipChain::get`: level 0 and eager level 1 are returned; levels 2 and up need the
        lazily built sub-mip pyramid (`mips::build_sub_mips`, step 72) and raise NotPorted."""
        if level == 0:
            return Optional[Mip](self.mip0.copy())
        if level >= self.len():
            return None
        if level == 1 and self.has_mip1:
            return Optional[Mip](self.mip1.copy())
        if level == 1 and self.mip1_pending:
            raise not_ported("mip 1 for translucent images (build_mip1_straight is step 72)")
        raise not_ported("lazy sub-mips (build_sub_mips is step 72)")

    def select_level(self, drawn_w: Float32, drawn_h: Float32) -> Optional[Int]:
        var b = self.base_size()
        if not b:
            return None
        var base = b.value()
        if self.single_level:
            return Optional[Int](0)
        return select_mip_level_for_size(base[0], base[1], drawn_w, drawn_h)

    def pick_level(self, drawn_w: Float32, drawn_h: Float32, filter: ImageFilter, limit: Int) -> Tuple[Int, Int, Int]:
        var b = self.base_size()
        var w = 0
        var h = 0
        if b:
            w = b.value()[0]
            h = b.value()[1]
        if self.single_level:
            return (0, w, h)
        return pick_mip_level_for_size(w, h, drawn_w, drawn_h, filter, limit)


def mip_chain_from_mip0(var mip0: Mip) -> MipChain:
    var c = MipChain()
    c.mip0 = mip0^
    c.single_level = False
    return c^


def mip_chain_from_mip0_only(var mip0: Mip) -> MipChain:
    """`ImageLimits::with_mips(false)`: `len() == 1`, never generates sub-mips."""
    var c = MipChain()
    c.mip0 = mip0^
    c.single_level = True
    return c^


def mip_chain_from_mip0_and_mip1(var mip0: Mip, var mip1: Mip) -> MipChain:
    var c = MipChain()
    c.mip0 = mip0^
    c.has_mip1 = True
    c.mip1 = mip1^
    c.single_level = False
    return c^


struct Decoded(Copyable, Movable):
    """A decoded image: raster mips, or a block-compressed chain (`blocks`), plus metadata."""

    var mips: MipChain
    var has_blocks: Bool
    var blocks: BlockMipChain
    var has_intrinsic: Bool
    var intrinsic_w: Float32
    var intrinsic_h: Float32
    var gamut: ColorGamut
    var opaque: Bool

    def __init__(out self, var mips: MipChain, gamut: ColorGamut):
        self.mips = mips^
        self.has_blocks = False
        self.blocks = BlockMipChain()
        self.has_intrinsic = False
        self.intrinsic_w = 0.0
        self.intrinsic_h = 0.0
        self.gamut = gamut
        self.opaque = False

    def size(self) -> Optional[Tuple[Int, Int]]:
        if self.has_blocks:
            return Optional[Tuple[Int, Int]]((self.blocks.size_w, self.blocks.size_h))
        return self.mips.base_size()

    def is_non_empty(self) -> Bool:
        return self.has_blocks or not self.mips.is_empty()

    def mip_count(self) -> Int:
        if self.has_blocks:
            return self.blocks.mip_count()
        return self.mips.len()

    def select_level(self, drawn_w: Float32, drawn_h: Float32) -> Optional[Int]:
        if self.has_blocks:
            return self.blocks.select_level(drawn_w, drawn_h)
        return self.mips.select_level(drawn_w, drawn_h)

    def decoded_bytes(self) -> Int:
        var block_bytes = self.blocks.total_bytes if self.has_blocks else 0
        return block_bytes + self.mips.materialized_bytes()


def decoded_from_blocks(var chain: BlockMipChain, gamut: ColorGamut) -> Decoded:
    """Rust `Decoded::from_blocks`: a block-backed image with no raster mips."""
    var d = Decoded(MipChain(), gamut)
    d.has_blocks = True
    d.blocks = chain^
    return d^


def decoded_from_block_levels(var blocks: Blocks, limits: ImageLimits) raises -> Decoded:
    """Rust `BlockMipChain::from_blocks`: validate `blocks` against `limits`, then wrap it."""
    var gamut = blocks.gamut
    var chain = block_chain_from_blocks(blocks^, limits)
    return decoded_from_blocks(chain^, gamut)
