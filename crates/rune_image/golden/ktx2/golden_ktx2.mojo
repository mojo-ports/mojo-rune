# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as golden/ktx2/rust_driver (upstream ktx2/mod.rs, step 73.16).

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
  crates/rune_image/golden/ktx2/golden_ktx2.mojo
Each case builds a synthetic KTX2 byte stream (the same bytes as the Rust driver) and prints either
`case NAME ok w=W h=H mips=N srgb=B premult=B` followed by one `  level I bytes=N fnv=HEX` line per
level (FNV-1a 64 over the level bytes), or `case NAME err ImageError("...")`. Diff against the Rust
driver output; the golden diff must be empty.
"""

from rune_image.blocks import BlockMipChain
from rune_image.ktx2.mod import decode_bytes_with_limits
from rune_image.limits import ImageLimits, limits_new
from rune_image.mips.dims import mip_dimensions


comptime HEX: String = "0123456789abcdef"


def hex64(u: UInt64) -> String:
    var o = String("")
    for k in range(16):
        var shift = 4 * (15 - k)
        o += String(HEX[byte=Int((u >> UInt64(shift)) & UInt64(0xF))])
    return o


def fnv_bytes(data: List[UInt8]) -> UInt64:
    var h: UInt64 = 0xCBF29CE484222325
    for i in range(len(data)):
        h ^= UInt64(data[i])
        h *= UInt64(0x00000100000001B3)
    return h


def push_u32(mut b: List[UInt8], v: Int):
    for i in range(4):
        b.append(UInt8((v >> (8 * i)) & 0xFF))


def push_u64(mut b: List[UInt8], v: Int):
    for i in range(8):
        b.append(UInt8((v >> (8 * i)) & 0xFF))


def push_all(mut b: List[UInt8], src: List[UInt8]):
    for i in range(len(src)):
        b.append(src[i])


def cstr(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for c in s.as_bytes():
        out.append(c)
    out.append(0)
    return out^


def joined(a: String, b: String) -> List[UInt8]:
    var out = cstr(a)
    var tail = cstr(b)
    for i in range(len(tail)):
        out.append(tail[i])
    return out^


def kv_entry(entry: List[UInt8], pad: UInt8) -> List[UInt8]:
    """KTX2 key/value record: u32 length, entry bytes, then zero pad (`pad` byte value) to 4 bytes."""
    var out = List[UInt8]()
    push_u32(out, len(entry))
    push_all(out, entry)
    while len(out) % 4 != 0:
        out.append(pad)
    return out^


def make_dfd(transfer: Int, primaries: Int, flags: Int) -> List[UInt8]:
    """Basic DFD block with no sample words: totalSize 28, block size 24."""
    var out = List[UInt8]()
    push_u32(out, 28)
    push_u32(out, 0)
    push_u32(out, (24 << 16) | 2)
    push_u32(out, (primaries << 8) | (transfer << 16) | (flags << 24))
    push_u32(out, 0)
    push_u32(out, 0)
    push_u32(out, 0)
    return out^


def payload(level: Int, n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for j in range(n):
        out.append(UInt8((level * 37 + j * 11 + 5) % 256))
    return out^


def block_len(bw: Int, bh: Int, w: Int, h: Int) -> Int:
    return ((w + bw - 1) // bw) * ((h + bh - 1) // bh) * 16


def build(
    vk: Int,
    w: Int,
    h: Int,
    level_count: Int,
    type_size: Int,
    sc: Int,
    dfd: List[UInt8],
    kvd: List[UInt8],
    levels: List[List[UInt8]],
    uncomp: List[Int],
) -> List[UInt8]:
    """KTX2 file: 80-byte header, level index, DFD, KVD, then level data."""
    var index_end = 80 + 24 * level_count
    var dfd_off = index_end if len(dfd) > 0 else 0
    var kvd_off = dfd_off + len(dfd) if len(kvd) > 0 else 0
    var data_off = index_end + len(dfd) + len(kvd)
    var out = List[UInt8]()
    var ident: List[UInt8] = [0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A]
    push_all(out, ident)
    push_u32(out, vk)
    push_u32(out, type_size)
    push_u32(out, w)
    push_u32(out, h)
    push_u32(out, 0)
    push_u32(out, 0)
    push_u32(out, 1)
    push_u32(out, level_count)
    push_u32(out, sc)
    push_u32(out, dfd_off)
    push_u32(out, len(dfd))
    push_u32(out, kvd_off)
    push_u32(out, len(kvd))
    push_u64(out, 0)
    push_u64(out, 0)
    var off = data_off
    for lv in range(level_count):
        push_u64(out, off)
        push_u64(out, len(levels[lv]))
        push_u64(out, uncomp[lv])
        off += len(levels[lv])
    push_all(out, dfd)
    push_all(out, kvd)
    for lv in range(level_count):
        push_all(out, levels[lv])
    return out^


def mip_levels(w: Int, h: Int, level_count: Int, bw: Int, bh: Int) -> Tuple[List[List[UInt8]], List[Int]]:
    var levels = List[List[UInt8]]()
    var sizes = List[Int]()
    for lv in range(level_count):
        var d = mip_dimensions(w, h, lv)
        var n = block_len(bw, bh, d[0], d[1])
        sizes.append(n)
        levels.append(payload(lv, n))
    return (levels^, sizes^)


def report(name: String, result: BlockMipChain) -> String:
    var out = "case " + name + " ok w=" + String(result.size_w) + " h=" + String(result.size_h)
    out += " mips=" + String(len(result.levels))
    out += " srgb=" + ("1" if result.srgb else "0") + " premult=" + ("1" if result.premultiplied else "0")
    out += "\n"
    for lv in range(len(result.levels)):
        out += "  level " + String(lv) + " bytes=" + String(len(result.levels[lv])) + " fnv=" + hex64(fnv_bytes(result.levels[lv])) + "\n"
    return out


def run(
    name: String, file: List[UInt8], has_max: Bool, max_px: Int, limits: ImageLimits
) -> String:
    try:
        var chain = decode_bytes_with_limits(file, has_max, max_px, limits)
        return report(name, chain)
    except e:
        return "case " + name + " err " + String(e) + "\n"


comptime GEN_CASES: Int = 1000


struct Rng(Movable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def draw(mut self) -> UInt64:
        self.state = self.state * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        return self.state >> UInt64(33)

    def below(mut self, n: Int) -> Int:
        return Int(self.draw() % UInt64(n))


def zstd_frame(n: Int, rle: Bool, level: Int, magic_ok: Bool) -> List[UInt8]:
    var out = List[UInt8]()
    if magic_ok:
        out.append(0x28)
        out.append(0xB5)
        out.append(0x2F)
        out.append(0xFD)
    else:
        out.append(1)
        out.append(2)
        out.append(3)
        out.append(4)
    out.append(0xA0)
    push_u32(out, n)
    var hdr = (n << 3) | ((1 if rle else 0) << 1) | 1
    out.append(UInt8(hdr & 0xFF))
    out.append(UInt8((hdr >> 8) & 0xFF))
    out.append(UInt8((hdr >> 16) & 0xFF))
    var p = payload(level, n)
    if rle:
        out.append(p[0])
    else:
        push_all(out, p)
    return out^


def gen_name(i: Int) -> String:
    var digits = String(i)
    var pad = String("")
    for _ in range(4 - digits.byte_length()):
        pad += "0"
    return "gen_" + pad + digits


def gen_case(i: Int, mut rng: Rng) -> String:
    var vk: Int
    var bw: Int
    var bh: Int
    if rng.below(20) == 0:
        vk = rng.below(100)
        bw = 4
        bh = 4
    else:
        var pick = rng.below(8)
        var vk_ids: List[Int] = [145, 146, 157, 158, 159, 160, 173, 184]
        var bws: List[Int] = [4, 4, 4, 4, 5, 5, 10, 12]
        var bhs: List[Int] = [4, 4, 4, 4, 4, 4, 5, 12]
        vk = vk_ids[pick]
        bw = bws[pick]
        bh = bhs[pick]
    var w = 1 + rng.below(40)
    var h = 1 + rng.below(40)
    var full_chain = 1
    var side = w if w > h else h
    while side > 1:
        side = side // 2
        full_chain += 1
    var level_count = 1 + rng.below(6)
    if level_count > full_chain:
        level_count = full_chain
    var type_size = 2 if rng.below(24) == 0 else 1
    var zstd = rng.below(4) == 0
    var sc = 2 if zstd else 0
    var t_draw = rng.below(20)
    var transfer = 2 if t_draw <= 9 else (1 if t_draw <= 18 else 5)
    var primaries = 1 if rng.below(2) == 0 else 10
    var flags = rng.below(2)
    var dfd = List[UInt8]()
    if rng.below(25) != 0:
        dfd = make_dfd(transfer, primaries, flags)
    var kvd_pick = rng.below(32)
    var kvd = List[UInt8]()
    if kvd_pick <= 15:
        pass
    elif kvd_pick <= 23:
        kvd = kv_entry(joined("KTXorientation", "rd"), 0)
    elif kvd_pick <= 27:
        kvd = kv_entry(joined("KTXwriter", "rune"), 0)
    elif kvd_pick == 28:
        kvd = kv_entry(joined("KTXorientation", "rd"), 0)
        var extra = kv_entry(joined("KTXwriter", "rune"), 0)
        push_all(kvd, extra)
    elif kvd_pick == 29:
        kvd = kv_entry(joined("KTXorientation", "ld"), 0)
    elif kvd_pick == 30:
        var nul_free: List[UInt8] = [97, 98, 99]
        kvd = kv_entry(nul_free, 0)
    else:
        var pad_bad: List[UInt8] = [97, 0, 118]
        kvd = kv_entry(pad_bad, 0x55)
    var levels = List[List[UInt8]]()
    var uncomp = List[Int]()
    for lv in range(level_count):
        var d = mip_dimensions(w, h, lv)
        var n = block_len(bw, bh, d[0], d[1])
        var rle = rng.below(2) == 0
        var magic_ok = rng.below(12) != 0
        var mismatch = rng.below(64)
        var u = n
        if mismatch == 0:
            u = n + 1
        elif mismatch == 1:
            u = n - 1
        if zstd:
            levels.append(zstd_frame(n, rle, lv, magic_ok))
        else:
            levels.append(payload(lv, n))
        uncomp.append(u)
    var file = build(vk, w, h, level_count, type_size, sc, dfd, kvd, levels, uncomp)
    if rng.below(16) == 0:
        var cut = 1 + rng.below(8)
        file = _prefix(file, len(file) - cut)
    var has_max = rng.below(3) == 0
    var px_pick = rng.below(4)
    var max_px = 16
    if px_pick == 1:
        max_px = 64
    elif px_pick == 2:
        max_px = 256
    elif px_pick == 3:
        max_px = 1024
    var l = limits_new()
    if rng.below(8) == 0:
        l.mips = False
    if rng.below(20) == 0:
        l.max_pixels = 10 + rng.below(200)
    return run(gen_name(i), file, has_max, max_px, l)


def main():
    var dfd_srgb = make_dfd(2, 1, 0)
    var kvd_rd = kv_entry(joined("KTXorientation", "rd"), 0)
    var out = String("")
    var lim = limits_new()

    # Valid files.
    var bc7_raw = payload(0, 16)
    var f = build(145, 4, 4, 1, 1, 0, dfd_srgb, List[UInt8](), [bc7_raw.copy()], [16])
    out += run("bc7_linear_1x_raw", f, False, 0, lim)

    var f2 = build(146, 4, 4, 1, 1, 0, dfd_srgb, kvd_rd, [bc7_raw.copy()], [16])
    out += run("bc7_srgb_with_orientation_kvd", f2, False, 0, lim)

    var chain3 = mip_levels(20, 12, 3, 4, 4)
    var f3 = build(157, 20, 12, 3, 1, 0, dfd_srgb, List[UInt8](), chain3[0], chain3[1])
    out += run("astc4x4_linear_3_levels", f3, False, 0, lim)

    var chain7 = mip_levels(64, 48, 7, 4, 4)
    var f4 = build(158, 64, 48, 7, 1, 0, dfd_srgb, List[UInt8](), chain7[0], chain7[1])
    out += run("astc4x4_srgb_pick_start_20", f4, True, 20, lim)
    out += run("astc4x4_srgb_pick_start_16", f4, True, 16, lim)
    out += run("astc4x4_srgb_all_levels", f4, False, 0, lim)

    var lim_nomips = limits_new()
    lim_nomips.mips = False
    out += run("astc4x4_srgb_no_mips_pick_20", f4, True, 20, lim_nomips)

    var dfd_p3 = make_dfd(1, 10, 1)
    var f5 = build(146, 4, 4, 1, 1, 0, dfd_p3, List[UInt8](), [bc7_raw.copy()], [16])
    out += run("bc7_dfd_linear_displayp3_premult", f5, False, 0, lim)

    # Zstandard supercompression (scheme 2) with one raw block and one RLE block.
    var zraw: List[UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0x20, 16, 0x81, 0x00, 0x00]
    push_all(zraw, payload(0, 16))
    var f6 = build(145, 4, 4, 1, 1, 2, dfd_srgb, List[UInt8](), [zraw.copy()], [16])
    out += run("bc7_zstd_raw_block", f6, False, 0, lim)

    var zrle: List[UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0x20, 16, 0x83, 0x00, 0x00, 0x7F]
    var f7 = build(145, 4, 4, 1, 1, 2, dfd_srgb, List[UInt8](), [zrle.copy()], [16])
    out += run("bc7_zstd_rle_block", f7, False, 0, lim)

    var zbad: List[UInt8] = [1, 2, 3, 4]
    var f8 = build(145, 4, 4, 1, 1, 2, dfd_srgb, List[UInt8](), [zbad.copy()], [16])
    out += run("bc7_zstd_bad_frame", f8, False, 0, lim)

    # Errors.
    var f9 = build(100, 4, 4, 1, 1, 0, dfd_srgb, List[UInt8](), [bc7_raw.copy()], [16])
    out += run("err_unsupported_vkformat", f9, False, 0, lim)

    var f10 = build(146, 4, 4, 1, 2, 0, dfd_srgb, List[UInt8](), [bc7_raw.copy()], [16])
    out += run("err_type_size", f10, False, 0, lim)

    var f11 = build(146, 4, 4, 1, 1, 0, make_dfd(5, 1, 0), List[UInt8](), [bc7_raw.copy()], [16])
    out += run("err_dfd_transfer", f11, False, 0, lim)

    var kvd_ld = kv_entry(joined("KTXorientation", "ld"), 0)
    var f12 = build(146, 4, 4, 1, 1, 0, dfd_srgb, kvd_ld, [bc7_raw.copy()], [16])
    out += run("err_kvd_orientation", f12, False, 0, lim)

    var kvd_nonul = kv_entry([97, 98, 99], 0)
    var f13 = build(146, 4, 4, 1, 1, 0, dfd_srgb, kvd_nonul, [bc7_raw.copy()], [16])
    out += run("err_kvd_missing_nul", f13, False, 0, lim)

    var kvd_pad = kv_entry([97, 0, 118], 0x55)
    var f14 = build(146, 4, 4, 1, 1, 0, dfd_srgb, kvd_pad, [bc7_raw.copy()], [16])
    out += run("err_kvd_nonzero_padding", f14, False, 0, lim)

    var kvd_unaligned: List[UInt8] = [1, 0, 0, 0, 0, 0]
    var f15 = build(146, 4, 4, 1, 1, 0, dfd_srgb, kvd_unaligned, [bc7_raw.copy()], [16])
    out += run("err_kvd_unaligned", f15, False, 0, lim)

    var f16 = build(145, 4, 4, 1, 1, 0, dfd_srgb, List[UInt8](), [bc7_raw.copy()], [15])
    out += run("err_uncompressed_length", f16, False, 0, lim)

    var f17 = build(145, 4, 4, 1, 1, 0, dfd_srgb, List[UInt8](), [bc7_raw.copy()], [16])
    var f17t = List[UInt8]()
    for i in range(len(f17) - 4):
        f17t.append(f17[i])
    out += run("err_truncated_level", f17t, False, 0, lim)

    out += run("err_truncated_header", _prefix(f17, 79), False, 0, lim)

    var f18 = build(145, 0, 4, 1, 1, 0, dfd_srgb, List[UInt8](), [List[UInt8]()], [0])
    out += run("err_zero_width", f18, False, 0, lim)

    var lim_pixels = limits_new()
    lim_pixels.max_pixels = 10
    out += run("err_pixel_budget", f, False, 0, lim_pixels)

    var f19 = build(145, 4, 4, 1, 1, 0, List[UInt8](), List[UInt8](), [bc7_raw.copy()], [16])
    out += run("err_missing_dfd", f19, False, 0, lim)

    var f20 = _prefix(f3, 80 + 24)
    out += run("err_truncated_level_index", f20, False, 0, lim)

    var grng = Rng(UInt64(0x5EEDCAFE0001))
    for i in range(GEN_CASES):
        out += gen_case(i, grng)

    print(out, end="")


def _prefix(b: List[UInt8], n: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=n)
    for i in range(n):
        out.append(b[i])
    return out^
