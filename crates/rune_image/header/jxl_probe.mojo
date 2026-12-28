# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/header/jxl_probe.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""JPEG XL header probe: bare codestream (`FF 0A`) and ISO-BMFF container (`jxlc` / `jxlp` boxes).

Reads only the SizeHeader fields of the first codestream bytes; no pixel decoding.
"""

from rune_image.lib import ImageError, MAX_SIDE
from rune_image.limits import ImageLimits
from rune_image.header.common import be_u32, check_dimensions, read_bmff_box


def jxl_container_sig() -> List[UInt8]:
    var s: List[UInt8] = [0x00, 0x00, 0x00, 0x0C, 0x4A, 0x58, 0x4C, 0x20, 0x0D, 0x0A, 0x87, 0x0A]
    return s^


def _starts_with(bytes: List[UInt8], p: List[UInt8]) -> Bool:
    if len(bytes) < len(p):
        return False
    for i in range(len(p)):
        if bytes[i] != p[i]:
            return False
    return True


def _is(kind: List[UInt8], lit: String) -> Bool:
    var b = lit.as_bytes()
    if len(kind) != len(b):
        return False
    for i in range(len(kind)):
        if kind[i] != b[i]:
            return False
    return True


def _codestream_magic() -> List[UInt8]:
    var m: List[UInt8] = [0xFF, 0x0A]
    return m^


def is_jxl(bytes: List[UInt8]) -> Bool:
    return _starts_with(bytes, _codestream_magic()) or _starts_with(bytes, jxl_container_sig())


def dimensions_with_limits(bytes: List[UInt8], limits: ImageLimits) raises -> Tuple[Int, Int]:
    if _starts_with(bytes, _codestream_magic()):
        return check_jxl_codestream(bytes, limits)
    if _starts_with(bytes, jxl_container_sig()):
        return check_jxl_container(bytes, limits)
    raise Error("ImageError(\"invalid JPEG XL header\")")


struct JxlBits(Copyable, Movable):
    """LSB-first bit reader over a byte list (Rust `JxlBits`)."""

    var bytes: List[UInt8]
    var bit_pos: Int

    def __init__(out self, var bytes: List[UInt8]):
        self.bytes = bytes^
        self.bit_pos = 0

    def read(mut self, n: Int) -> Optional[Int]:
        var end = self.bit_pos + n
        if end > len(self.bytes) * 8:
            return None
        var val = 0
        for i in range(n):
            var pos = self.bit_pos + i
            var bit = (Int(self.bytes[pos // 8]) >> (pos % 8)) & 1
            val = val | (bit << i)
        self.bit_pos = end
        return Optional[Int](val)

    def read_u2s(mut self) -> Optional[Int]:
        var sel = self.read(2)
        if not sel:
            return None
        var s = sel.value()
        var bits = 9
        if s == 1:
            bits = 13
        elif s == 2:
            bits = 18
        elif s == 3:
            bits = 30
        return self.read(bits)


def _need(v: Optional[Int], msg: String) raises -> Int:
    if not v:
        raise Error("ImageError(\"" + msg + "\")")
    return v.value()


def check_jxl_codestream(bytes: List[UInt8], limits: ImageLimits) raises -> Tuple[Int, Int]:
    var invalid = "invalid JPEG XL header"
    if not _starts_with(bytes, _codestream_magic()):
        raise Error("ImageError(\"" + invalid + "\")")
    var body = List[UInt8](capacity=len(bytes))
    for i in range(2, len(bytes)):
        body.append(bytes[i])
    var bits = JxlBits(body^)
    var small = _need(bits.read(1), invalid) != 0
    var ysize: Int
    if small:
        ysize = (_need(bits.read(5), invalid) + 1) * 8
    else:
        ysize = _need(bits.read_u2s(), invalid) + 1
    var ratio = _need(bits.read(3), invalid)
    var xsize: Int
    if ratio == 0:
        if small:
            xsize = (_need(bits.read(5), invalid) + 1) * 8
        else:
            xsize = _need(bits.read_u2s(), invalid) + 1
    elif ratio == 1:
        xsize = ysize
    elif ratio == 2:
        xsize = ysize * 12 // 10
    elif ratio == 3:
        xsize = ysize * 4 // 3
    elif ratio == 4:
        xsize = ysize * 3 // 2
    elif ratio == 5:
        xsize = ysize * 16 // 9
    elif ratio == 6:
        xsize = ysize * 5 // 4
    else:
        xsize = ysize * 2
    var w = xsize if xsize <= 4294967295 else 4294967295
    check_dimensions(w, ysize, limits)
    return (w, ysize)


def _append_head(mut buf: List[UInt8], cap: Int, chunk: List[UInt8]):
    """Rust `append_jxl_head`: appends up to `cap` bytes total."""
    var take = min(cap - len(buf), len(chunk))
    for i in range(take):
        buf.append(chunk[i])


def check_jxl_container(bytes: List[UInt8], limits: ImageLimits) raises -> Tuple[Int, Int]:
    var invalid = "invalid JPEG XL container"
    var pos = len(jxl_container_sig())
    var version = -1
    var codestream = List[UInt8]()
    var saw_jxlp = False
    var saw_last_jxlp = False
    var next_jxlp = 0
    var pend_has = List[Bool]()
    var pend_last = List[Bool]()
    var pend_data = List[List[UInt8]]()
    for _ in range(16):
        pend_has.append(False)
        pend_last.append(False)
        pend_data.append(List[UInt8]())
    while True:
        var boxo = read_bmff_box(bytes, pos, invalid)
        if not boxo:
            break
        var b = boxo.value().copy()
        pos = b.end
        var payload = List[UInt8](capacity=b.end - b.start)
        for i in range(b.start, b.end):
            payload.append(bytes[i])
        if version < 0:
            if not _is(b.kind, "ftyp") or len(payload) < 8 or not (payload[0] == 0x6A and payload[1] == 0x78 and payload[2] == 0x6C and payload[3] == 0x20):
                raise Error("ImageError(\"" + invalid + "\")")
            var ver_opt = be_u32(payload, 4)
            if not ver_opt:
                raise Error("ImageError(\"" + invalid + "\")")
            var ver = ver_opt.value()
            if ver > 1:
                raise Error("ImageError(\"" + invalid + "\")")
            version = ver
            continue
        if _is(b.kind, "ftyp"):
            raise Error("ImageError(\"" + invalid + "\")")
        if _is(b.kind, "jxlc"):
            if saw_jxlp:
                raise Error("ImageError(\"" + invalid + "\")")
            return check_jxl_codestream(payload, limits)
        if _is(b.kind, "jxlp"):
            if saw_last_jxlp or len(payload) < 4:
                raise Error("ImageError(\"" + invalid + "\")")
            saw_jxlp = True
            var raw = _need(be_u32(payload, 0), invalid)
            var is_last = (raw & 0x80000000) != 0
            var idx = raw & 0x7FFFFFFF
            var chunk = List[UInt8](capacity=len(payload) - 4)
            for i in range(4, len(payload)):
                chunk.append(payload[i])
            if idx < next_jxlp:
                raise Error("ImageError(\"" + invalid + "\")")
            if idx == next_jxlp:
                _append_head(codestream, 16, chunk)
                if is_last:
                    saw_last_jxlp = True
                else:
                    next_jxlp += 1
                    var k = next_jxlp
                    while k < 16:
                        if not pend_has[k]:
                            break
                        pend_has[k] = False
                        _append_head(codestream, 16, pend_data[k])
                        if pend_last[k]:
                            saw_last_jxlp = True
                            break
                        next_jxlp += 1
                        k = next_jxlp
            else:
                if version != 1:
                    raise Error("ImageError(\"" + invalid + "\")")
                if idx >= 16:
                    raise Error("ImageError(\"" + invalid + "\")")
                if pend_has[idx]:
                    raise Error("ImageError(\"" + invalid + "\")")
                pend_has[idx] = True
                pend_last[idx] = is_last
                pend_data[idx] = chunk^
            if len(codestream) >= 11:
                return check_jxl_codestream(codestream, limits)
    if len(codestream) > 0:
        return check_jxl_codestream(codestream, limits)
    raise Error("ImageError(\"" + invalid + "\")")
