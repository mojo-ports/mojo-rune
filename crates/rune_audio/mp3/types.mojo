# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/mp3/mod.rs (shared types)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""MP3 shared types and scalefactor band tables.

Split out of `mp3/mod.rs` so that `bits`, `header`, `requant_stereo`, `huffman`, `synth` and `mod`
can import without a cycle (Rust allows the cycle, Mojo does not). Rust enums with payloads are
enums here: `BlockType::Short { is_mixed }` is `BlockKind.Short` / `BlockKind.ShortMixed`, and
`ChannelMode::JointStereo { mid_side, intensity }` is a `ChannelMode` struct with a kind and two flags.
"""


enum MpegVersion(Copyable, ImplicitlyCopyable, Equatable):
    case Mpeg1
    case Mpeg2
    case Mpeg2p5


enum ChannelKind(Copyable, ImplicitlyCopyable, Equatable):
    case Stereo
    case JointStereo
    case DualChannel
    case Mono


@fieldwise_init
struct ChannelMode(Copyable, ImplicitlyCopyable):
    var kind: ChannelKind
    var mid_side: Bool
    var intensity: Bool

    def count(self) -> Int:
        if self.kind == ChannelKind.Mono:
            return 1
        return 2


enum BlockKind(Copyable, ImplicitlyCopyable, Equatable):
    case Long
    case Start
    case Short
    case ShortMixed
    case End


@fieldwise_init
struct GranuleChannel(Copyable):
    var part2_3_length: Int
    var big_values: Int
    var global_gain: Int
    var scalefac_compress: Int
    var block_type: BlockKind
    var subblock_gain: List[Int]  # 3
    var table_select: List[Int]  # 3
    var region1_start: Int
    var region2_start: Int
    var preflag: Bool
    var scalefac_scale: Bool
    var count1_table_select: Int
    var scalefacs: List[Int]  # 39
    var rzero: Int


def new_granule_channel() -> GranuleChannel:
    var sub = List[Int]()
    var tsel = List[Int]()
    for _ in range(3):
        sub.append(0)
        tsel.append(0)
    var sf = List[Int]()
    for _ in range(39):
        sf.append(0)
    return GranuleChannel(0, 0, 0, 0, BlockKind.Long, sub^, tsel^, 0, 0, False, False, 0, sf^, 0)


@fieldwise_init
struct Granule(Copyable):
    var channels: List[GranuleChannel]  # 2


def new_granule() -> Granule:
    var chs = List[GranuleChannel]()
    chs.append(new_granule_channel())
    chs.append(new_granule_channel())
    return Granule(chs^)


@fieldwise_init
struct FrameData(Copyable):
    var main_data_begin: Int
    var scfsi: List[Bool]  # [ch][band] flattened: ch * 4 + band
    var granules: List[Granule]  # 2


def new_frame_data() -> FrameData:
    var scfsi = List[Bool]()
    for _ in range(8):
        scfsi.append(False)
    var grs = List[Granule]()
    grs.append(new_granule())
    grs.append(new_granule())
    return FrameData(0, scfsi^, grs^)


def sfb_long(sr_idx: Int, i: Int) -> Int:
    """Long-block scalefactor band boundary `SFB_LONG[sr_idx][i]` (`i` in 0..=22)."""
    return _long_table(sr_idx)[i]


def _long_table(sr_idx: Int) -> List[Int]:
    if sr_idx == 0:
        return [0, 4, 8, 12, 16, 20, 24, 30, 36, 44, 52, 62, 74, 90, 110, 134, 162, 196, 238, 288, 342, 418, 576]
    elif sr_idx == 1:
        return [0, 4, 8, 12, 16, 20, 24, 30, 36, 42, 50, 60, 72, 88, 106, 128, 156, 190, 230, 276, 330, 384, 576]
    elif sr_idx == 2:
        return [0, 4, 8, 12, 16, 20, 24, 30, 36, 44, 54, 66, 82, 102, 126, 156, 194, 240, 296, 364, 448, 550, 576]
    elif sr_idx == 3:
        return [0, 6, 12, 18, 24, 30, 36, 44, 54, 66, 80, 96, 116, 140, 168, 200, 238, 284, 336, 396, 464, 522, 576]
    elif sr_idx == 4:
        return [0, 6, 12, 18, 24, 30, 36, 44, 54, 66, 80, 96, 114, 136, 162, 194, 232, 278, 332, 394, 464, 540, 576]
    elif sr_idx == 8:
        return [0, 12, 24, 36, 48, 60, 72, 88, 108, 132, 160, 192, 232, 280, 336, 400, 476, 566, 568, 570, 572, 574, 576]
    else:
        return [0, 6, 12, 18, 24, 30, 36, 44, 54, 66, 80, 96, 116, 140, 168, 200, 238, 284, 336, 396, 464, 522, 576]


def sfb_short_width(sr_idx: Int, i: Int) -> Int:
    """Per-window short scalefactor band width `SFB_SHORT_WIDTHS[sr_idx][i]` (`i` in 0..=12)."""
    return _short_table(sr_idx)[i]


def _short_table(sr_idx: Int) -> List[Int]:
    if sr_idx == 0:
        return [4, 4, 4, 4, 6, 8, 10, 12, 14, 18, 22, 30, 56]
    if sr_idx == 1:
        return [4, 4, 4, 4, 6, 6, 10, 12, 14, 16, 20, 26, 66]
    if sr_idx == 2:
        return [4, 4, 4, 4, 6, 8, 12, 16, 20, 26, 34, 42, 12]
    if sr_idx == 3:
        return [4, 4, 4, 6, 6, 8, 10, 14, 18, 26, 32, 42, 18]
    if sr_idx == 4:
        return [4, 4, 4, 6, 8, 10, 12, 14, 18, 24, 32, 44, 12]
    if sr_idx == 8:
        return [8, 8, 8, 12, 16, 20, 24, 28, 36, 2, 2, 2, 26]
    return [4, 4, 4, 6, 8, 10, 12, 14, 18, 24, 30, 40, 18]


def sfb_mixed_switch(sr_idx: Int) -> Int:
    """`SFB_MIXED_SWITCH[sr_idx]`."""
    if sr_idx < 3:
        return 8
    if sr_idx == 3 or sr_idx > 8:
        return 6
    return 6


def short_or_mixed_bands(sr_idx: Int, is_mixed: Bool) -> Tuple[List[Int], Int]:
    """Expands the short or mixed-block band boundary table. Returns `(bands[40], len)`."""
    var out = List[Int]()
    for _ in range(40):
        out.append(0)
    if not is_mixed:
        var cur = 0
        var ln = 1
        for w_i in range(13):
            var w = sfb_short_width(sr_idx, w_i)
            for _ in range(3):
                cur += w
                out[ln] = cur
                ln += 1
        return (out^, ln)
    var sw = sfb_mixed_switch(sr_idx)
    var ln2 = sw + 1
    for i in range(ln2):
        out[i] = sfb_long(sr_idx, i)
    var cur2 = out[sw]
    for w_i in range(3, 13):
        var w = sfb_short_width(sr_idx, w_i)
        for _ in range(3):
            cur2 += w
            out[ln2] = cur2
            ln2 += 1
    return (out^, ln2)
