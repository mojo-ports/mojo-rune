# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg/src/markers.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""JPEG marker parsing and validation. Optional marker bytes use `-1` for `None`."""

from rune_jpeg.error import DecodeLimits, err_dimensions_exceeded, err_missing_huffman
from rune_jpeg.huffman import HuffmanTable, build_huffman
from rune_jpeg.idct import zz
from rune_jpeg.info import (
    AdobeTransform,
    ColorSpace,
    ComponentInfo,
    DensityUnit,
    Encoding,
    FrameHeader,
    IccState,
    JfifInfo,
    JpegInfo,
    MAX_COMPONENTS,
    ScanComponent,
    ScanHeader,
    infer_color_space,
)

comptime MAX_MCU_BLOCKS: Int = 10

comptime MARKER_TEM: Int = 0x01
comptime MARKER_SOF0: Int = 0xC0
comptime MARKER_SOF1: Int = 0xC1
comptime MARKER_SOF2: Int = 0xC2
comptime MARKER_DHT: Int = 0xC4
comptime MARKER_RST0: Int = 0xD0
comptime MARKER_RST7: Int = 0xD7
comptime MARKER_SOI: Int = 0xD8
comptime MARKER_EOI: Int = 0xD9
comptime MARKER_SOS: Int = 0xDA
comptime MARKER_DQT: Int = 0xDB
comptime MARKER_DNL: Int = 0xDC
comptime MARKER_DRI: Int = 0xDD
comptime MARKER_DHP: Int = 0xDE
comptime MARKER_APP0: Int = 0xE0
comptime MARKER_APP1: Int = 0xE1
comptime MARKER_APP2: Int = 0xE2
comptime MARKER_APP14: Int = 0xEE
comptime MARKER_APP15: Int = 0xEF
comptime MARKER_COM: Int = 0xFE


struct DecoderState(Copyable):
    var has_frame: Bool
    var frame: FrameHeader
    var quant_has: List[Bool]
    var quant: List[List[UInt16]]  # 4 tables of 64 natural-order entries
    var dc_huff: List[HuffmanTable]
    var ac_huff: List[HuffmanTable]
    var restart_interval: Int
    var has_jfif: Bool
    var jfif: JfifInfo
    var has_adobe: Bool
    var adobe_transform: AdobeTransform
    var has_exif: Bool
    var exif_start: Int
    var exif_end: Int
    var icc: IccState
    var collect_metadata: Bool
    var limits: DecodeLimits

    def __init__(out self, limits: DecodeLimits, collect_metadata: Bool):
        self.has_frame = False
        self.frame = FrameHeader()
        self.quant_has = List[Bool](length=4, fill=False)
        self.quant = List[List[UInt16]]()
        self.dc_huff = List[HuffmanTable]()
        self.ac_huff = List[HuffmanTable]()
        for _ in range(4):
            self.quant.append(List[UInt16](length=64, fill=0))
            self.dc_huff.append(HuffmanTable())
            self.ac_huff.append(HuffmanTable())
        self.restart_interval = 0
        self.has_jfif = False
        self.jfif = JfifInfo(0, 0, DensityUnit.Unitless, 0, 0)
        self.has_adobe = False
        self.adobe_transform = AdobeTransform.Unknown
        self.has_exif = False
        self.exif_start = 0
        self.exif_end = 0
        self.icc = IccState()
        self.collect_metadata = collect_metadata
        self.limits = limits

    def build_info(self, data: List[UInt8]) raises -> JpegInfo:
        if not self.has_frame:
            raise Error("MissingFrameHeader")
        var frame = self.frame.copy()
        var info = JpegInfo()
        var color_space = infer_color_space(frame, self.has_jfif, self.has_adobe, self.adobe_transform)
        var max_meta = self.limits.max_metadata_bytes()
        if self.collect_metadata:
            if self.has_exif and self.exif_end > self.exif_start and self.exif_end - self.exif_start <= max_meta:
                if self.exif_end - self.exif_start > self.limits.max_bytes:
                    raise Error("MemoryLimitExceeded")
                for p in range(self.exif_start, self.exif_end):
                    info.exif.append(data[p])
                info.has_exif = True
            var icc = self.icc.assemble(data, max_meta)
            if icc[0]:
                info.has_icc = True
                info.icc_profile = icc[1].copy()
        info.width = frame.width
        info.height = frame.height
        info.precision = frame.precision
        info.num_components = frame.num_components
        info.color_space = color_space
        info.encoding = frame.encoding
        info.components = frame.components.copy()
        info.has_adobe = self.has_adobe
        info.adobe_transform = self.adobe_transform
        info.has_jfif = self.has_jfif
        info.jfif = self.jfif
        info.restart_interval = self.restart_interval
        return info^


struct NextSection(Copyable):
    var is_scan: Bool
    var header: ScanHeader
    var data_start: Int

    def __init__(out self):
        self.is_scan = False
        self.header = ScanHeader()
        self.data_start = 0


def consume_soi(data: List[UInt8]) raises -> Int:
    if len(data) < 2:
        raise Error("UnexpectedEof")
    if data[0] != 0xFF or Int(data[1]) != MARKER_SOI:
        raise Error("InvalidSignature")
    return 2


def read_marker(data: List[UInt8], mut pos: Int) raises -> Int:
    """Returns the marker byte or `-1` when `pos` is at the end of the data."""
    var n = len(data)
    if pos >= n:
        return -1
    if data[pos] != 0xFF:
        raise Error("InvalidMarker")
    while pos < n and data[pos] == 0xFF:
        pos += 1
    if pos >= n:
        raise Error("UnexpectedEof")
    var marker = Int(data[pos])
    pos += 1
    if marker == 0x00:
        raise Error("InvalidMarker")
    return marker


def read_segment_span(data: List[UInt8], mut pos: Int) raises -> Tuple[Int, Int]:
    if pos + 2 > len(data):
        raise Error("UnexpectedEof")
    var ln = (Int(data[pos]) << 8) | Int(data[pos + 1])
    if ln < 2:
        raise Error("InvalidMarker")
    var start = pos + 2
    var end = start + (ln - 2)
    if end > len(data):
        raise Error("UnexpectedEof")
    pos = end
    return (start, end)


@always_inline
def be16(data: List[UInt8], p: Int) -> Int:
    return (Int(data[p]) << 8) | Int(data[p + 1])


def parse_until_scan(
    data: List[UInt8], mut pos: Int, initial_in: Int, mut state: DecoderState
) raises -> NextSection:
    var initial = initial_in
    while True:
        var marker: Int
        if initial >= 0:
            marker = initial
            initial = -1
        else:
            marker = read_marker(data, pos)
            if marker < 0:
                raise Error("UnexpectedEof")

        if marker == MARKER_EOI:
            return NextSection()
        if marker == MARKER_SOI:
            raise Error("InvalidMarker")
        if marker == MARKER_TEM or (marker >= MARKER_RST0 and marker <= MARKER_RST7):
            continue

        var span = read_segment_span(data, pos)
        var ps = span[0]
        var pe = span[1]
        var plen = pe - ps

        if marker == MARKER_SOF0:
            parse_sof(data, pos, ps, pe, Encoding.Baseline, state)
        elif marker == MARKER_SOF1:
            parse_sof(data, pos, ps, pe, Encoding.ExtendedSequential, state)
        elif marker == MARKER_SOF2:
            parse_sof(data, pos, ps, pe, Encoding.Progressive, state)
        elif (
            marker == 0xC3
            or (marker >= 0xC5 and marker <= 0xCB)
            or (marker >= 0xCD and marker <= 0xCF)
            or marker == MARKER_DHP
        ):
            raise Error("UnsupportedEncoding(" + String(marker) + ")")
        elif marker == MARKER_DQT:
            parse_dqt(data, ps, pe, state)
        elif marker == MARKER_DHT:
            parse_dht(data, ps, pe, state)
        elif marker == MARKER_DRI:
            if plen != 2:
                raise Error("InvalidMarker")
            state.restart_interval = be16(data, ps)
        elif marker == MARKER_APP0:
            parse_app0(data, ps, pe, state)
        elif marker == MARKER_APP1:
            parse_app1(data, ps, pe, state)
        elif marker == MARKER_APP2:
            parse_app2(data, ps, pe, state)
        elif marker == MARKER_APP14:
            parse_app14(data, ps, pe, state)
        elif marker == MARKER_DNL:
            if plen != 2:
                raise Error("InvalidMarker")
            if not state.has_frame:
                raise Error("InvalidMarker")
            var lines = be16(data, ps)
            if lines == 0 or lines != state.frame.height:
                raise Error("InvalidDimensions")
        elif (marker >= 0xE3 and marker <= 0xED) or marker == MARKER_APP15 or marker == MARKER_COM or marker == 0xCC or marker == 0xDF:
            pass
        elif marker == MARKER_SOS:
            var res = NextSection()
            res.header = parse_sos(data, ps, pe, state)
            res.is_scan = True
            res.data_start = pos
            return res^
        else:
            pass


def parse_sof(
    data: List[UInt8],
    after_sof_pos: Int,
    ps: Int,
    pe: Int,
    encoding: Encoding,
    mut state: DecoderState,
) raises:
    if state.has_frame:
        raise Error("DuplicateFrameHeader")
    var plen = pe - ps
    if plen < 6:
        raise Error("InvalidFrameHeader")
    var precision = Int(data[ps])
    if precision != 8:
        raise Error("UnsupportedPrecision(" + String(precision) + ")")
    var raw_height = be16(data, ps + 1)
    var width = be16(data, ps + 3)
    if width == 0:
        raise Error("InvalidDimensions")
    if width > state.limits.max_width:
        raise err_dimensions_exceeded(width, raw_height)
    var height = raw_height
    if raw_height == 0:
        height = find_dnl_height(data, after_sof_pos)
    _ = state.limits.check_dimensions(width, height)

    var nc = Int(data[ps + 5])
    if not (nc == 1 or nc == 3 or nc == 4):
        raise Error("UnsupportedComponentCount(" + String(nc) + ")")
    if plen != 6 + nc * 3:
        raise Error("InvalidFrameHeader")

    var frame = FrameHeader()
    var max_h = 0
    var max_v = 0
    for i in range(nc):
        var base = ps + 6 + i * 3
        var id = Int(data[base])
        for p in range(i):
            if frame.components[p].id == id:
                raise Error("InvalidFrameHeader")
        var samp = Int(data[base + 1])
        var h_samp = samp >> 4
        var v_samp = samp & 0x0F
        if h_samp < 1 or h_samp > 4 or v_samp < 1 or v_samp > 4:
            raise Error("InvalidSamplingFactor")
        var quant_table = Int(data[base + 2])
        if quant_table >= 4:
            raise Error("InvalidQuantTable")
        frame.components[i] = ComponentInfo(id, h_samp, v_samp, quant_table)
        max_h = max(max_h, h_samp)
        max_v = max(max_v, v_samp)

    frame.encoding = encoding
    frame.precision = precision
    frame.width = width
    frame.height = height
    frame.num_components = nc
    frame.max_h = max_h
    frame.max_v = max_v
    frame.mcus_x = (width + max_h * 8 - 1) // (max_h * 8)
    frame.mcus_y = (height + max_v * 8 - 1) // (max_v * 8)
    state.frame = frame^
    state.has_frame = True


def find_dnl_height(data: List[UInt8], pos_in: Int) raises -> Int:
    var pos = pos_in
    while True:
        var marker = read_marker(data, pos)
        if marker < 0:
            raise Error("InvalidDimensions")
        if marker == MARKER_EOI or marker == MARKER_SOI:
            raise Error("InvalidDimensions")
        if marker == MARKER_TEM or (marker >= MARKER_RST0 and marker <= MARKER_RST7):
            continue
        _ = read_segment_span(data, pos)
        if marker == MARKER_SOS:
            break
    var n = len(data)
    while pos < n:
        if data[pos] != 0xFF:
            pos += 1
            continue
        while pos < n and data[pos] == 0xFF:
            pos += 1
        if pos >= n:
            raise Error("InvalidDimensions")
        var marker = Int(data[pos])
        pos += 1
        if marker == 0x00 or (marker >= MARKER_RST0 and marker <= MARKER_RST7):
            continue
        if marker != MARKER_DNL:
            raise Error("InvalidDimensions")
        var span = read_segment_span(data, pos)
        if span[1] - span[0] != 2:
            raise Error("InvalidMarker")
        var lines = be16(data, span[0])
        if lines == 0:
            raise Error("InvalidDimensions")
        return lines
    raise Error("InvalidDimensions")


def parse_dqt(data: List[UInt8], ps: Int, pe: Int, mut state: DecoderState) raises:
    var rem = ps
    if pe - rem <= 0:
        raise Error("InvalidQuantTable")
    while pe - rem > 0:
        var pq_tq = Int(data[rem])
        var precision = pq_tq >> 4
        var tq = pq_tq & 0x0F
        if tq >= 4 or precision > 1:
            raise Error("InvalidQuantTable")
        rem += 1
        var table = List[UInt16](length=64, fill=0)
        if precision == 0:
            if pe - rem < 64:
                raise Error("InvalidQuantTable")
            for k in range(64):
                table[zz(k)] = UInt16(data[rem + k])
            rem += 64
        else:
            if pe - rem < 128:
                raise Error("InvalidQuantTable")
            for k in range(64):
                table[zz(k)] = UInt16(be16(data, rem + k * 2))
            rem += 128
        state.quant[tq] = table^
        state.quant_has[tq] = True


def parse_dht(data: List[UInt8], ps: Int, pe: Int, mut state: DecoderState) raises:
    var rem = ps
    if pe - rem <= 0:
        raise Error("InvalidHuffmanTable")
    while pe - rem > 0:
        if pe - rem < 17:
            raise Error("InvalidHuffmanTable")
        var tc_th = Int(data[rem])
        var cls = tc_th >> 4
        var th = tc_th & 0x0F
        if cls > 1 or th >= 4:
            raise Error("InvalidHuffmanTable")
        var counts = List[Int](length=16, fill=0)
        var total = 0
        for i in range(16):
            counts[i] = Int(data[rem + 1 + i])
            total += counts[i]
        if total > 256 or pe - rem < 17 + total:
            raise Error("InvalidHuffmanTable")
        var table = build_huffman(counts, data, rem + 17, total)
        if cls == 0:
            state.dc_huff[th] = table^
        else:
            state.ac_huff[th] = table^
        rem += 17 + total


def parse_sos(data: List[UInt8], ps: Int, pe: Int, state: DecoderState) raises -> ScanHeader:
    if not state.has_frame:
        raise Error("MissingFrameHeader")
    ref frame = state.frame
    var plen = pe - ps
    if plen == 0:
        raise Error("InvalidScanHeader")
    var ns = Int(data[ps])
    if ns == 0 or ns > frame.num_components or plen != 1 + ns * 2 + 3:
        raise Error("InvalidScanHeader")

    var ss = Int(data[ps + 1 + ns * 2])
    var se = Int(data[ps + 2 + ns * 2])
    var ah_al = Int(data[ps + 3 + ns * 2])
    var ah = ah_al >> 4
    var al = ah_al & 0x0F

    if frame.encoding == Encoding.Progressive:
        if ss > se or se > 63 or ah > 13 or al > 13:
            raise Error("InvalidScanHeader")
        if ah != 0 and ah != al + 1:
            raise Error("InvalidScanHeader")
        if (ss == 0 and se != 0) or (ss > 0 and ns != 1):
            raise Error("InvalidScanHeader")
    elif ss != 0 or se != 63 or ah != 0 or al != 0:
        raise Error("InvalidScanHeader")

    var hdr = ScanHeader()
    var seen_mask = 0
    var mcu_blocks = 0
    var needs_dc = ss == 0 and ah == 0
    var needs_ac = se > 0

    for i in range(ns):
        var cs = Int(data[ps + 1 + i * 2])
        var td_ta = Int(data[ps + 2 + i * 2])
        var dc_table = td_ta >> 4
        var ac_table = td_ta & 0x0F
        if (needs_dc and dc_table >= 4) or (needs_ac and ac_table >= 4):
            raise Error("InvalidScanHeader")
        var comp_idx = -1
        for k in range(frame.num_components):
            if frame.components[k].id == cs:
                comp_idx = k
                break
        if comp_idx < 0:
            raise Error("InvalidScanHeader")
        if (seen_mask & (1 << comp_idx)) != 0:
            raise Error("InvalidScanHeader")
        seen_mask |= 1 << comp_idx

        if needs_dc and not state.dc_huff[dc_table].valid:
            raise err_missing_huffman(False, dc_table)
        if needs_ac and not state.ac_huff[ac_table].valid:
            raise err_missing_huffman(True, ac_table)
        var c = frame.components[comp_idx]
        mcu_blocks += c.h_samp * c.v_samp
        hdr.components[i] = ScanComponent(comp_idx, dc_table, ac_table)

    if ns > 1 and mcu_blocks > MAX_MCU_BLOCKS:
        raise Error("InvalidSamplingFactor")

    hdr.num_components = ns
    hdr.ss = ss
    hdr.se = se
    hdr.ah = ah
    hdr.al = al
    return hdr^


def starts_with(data: List[UInt8], p: Int, s: StringSpan) -> Bool:
    var b = s.as_bytes()
    for i in range(len(b)):
        if data[p + i] != b[i]:
            return False
    return True


def parse_app0(data: List[UInt8], ps: Int, pe: Int, mut state: DecoderState):
    if pe - ps >= 14 and starts_with(data, ps, "JFIF\0"):
        var u = Int(data[ps + 7])
        var units = DensityUnit.Unitless
        if u == 1:
            units = DensityUnit.DotsPerInch
        elif u == 2:
            units = DensityUnit.DotsPerCm
        state.has_jfif = True
        state.jfif = JfifInfo(
            Int(data[ps + 5]), Int(data[ps + 6]), units, be16(data, ps + 8), be16(data, ps + 10)
        )


def parse_app1(data: List[UInt8], ps: Int, pe: Int, mut state: DecoderState):
    if not state.collect_metadata or state.has_exif:
        return
    if pe - ps > 6 and starts_with(data, ps, "Exif\0\0"):
        var tiff_start = ps + 6
        if pe - tiff_start <= state.limits.max_metadata_bytes():
            state.has_exif = True
            state.exif_start = tiff_start
            state.exif_end = pe


def parse_app2(data: List[UInt8], ps: Int, pe: Int, mut state: DecoderState):
    if not state.collect_metadata:
        return
    if pe - ps >= 14 and starts_with(data, ps, "ICC_PROFILE\0"):
        state.icc.push(
            Int(data[ps + 12]), Int(data[ps + 13]), ps + 14, pe, state.limits.max_metadata_bytes()
        )


def parse_app14(data: List[UInt8], ps: Int, pe: Int, mut state: DecoderState):
    if pe - ps >= 12 and starts_with(data, ps, "Adobe"):
        var t = Int(data[ps + 11])
        if t == 0:
            state.has_adobe = True
            state.adobe_transform = AdobeTransform.Unknown
        elif t == 1:
            state.has_adobe = True
            state.adobe_transform = AdobeTransform.YCbCr
        elif t == 2:
            state.has_adobe = True
            state.adobe_transform = AdobeTransform.Ycck
