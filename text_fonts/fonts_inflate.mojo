# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/default_fonts.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Raw RFC 1951 inflate for the packed bundled Inter faces.

Upstream calls `rune-deflate`. The `deflate/` module of this port has a file named `tables.mojo`
that collides with `unicode/tables.mojo` when both directories are on the import path (as they must
be here: fallback routing needs `unicode/`), so `text_fonts/` carries its own small decoder (the
classic canonical-Huffman `puff` algorithm), used only to unpack three fixed assets."""

comptime _MAXBITS = 15


struct _Bits(Copyable):
    var data: List[UInt8]
    var pos: Int
    var bitbuf: Int
    var bitcnt: Int

    def __init__(out self, var data: List[UInt8], pos: Int):
        self.data = data^
        self.pos = pos
        self.bitbuf = 0
        self.bitcnt = 0

    def bits(mut self, need: Int) raises -> Int:
        var val = self.bitbuf
        while self.bitcnt < need:
            if self.pos >= len(self.data):
                raise Error("UnexpectedEof")
            val |= Int(self.data[self.pos]) << self.bitcnt
            self.pos += 1
            self.bitcnt += 8
        self.bitbuf = val >> need
        self.bitcnt -= need
        return val & ((1 << need) - 1)


struct _Huff(Copyable):
    var count: List[Int]
    var symbol: List[Int]

    def __init__(out self, lengths: List[Int], n: Int):
        self.count = List[Int]()
        for _ in range(_MAXBITS + 1):
            self.count.append(0)
        self.symbol = List[Int]()
        for _ in range(n):
            self.symbol.append(0)
        for s in range(n):
            self.count[lengths[s]] += 1
        var offs = List[Int]()
        for _ in range(_MAXBITS + 1):
            offs.append(0)
        for l in range(1, _MAXBITS):
            offs[l + 1] = offs[l] + self.count[l]
        for s in range(n):
            if lengths[s] != 0:
                self.symbol[offs[lengths[s]]] = s
                offs[lengths[s]] += 1


def _decode(mut b: _Bits, h: _Huff) raises -> Int:
    var code = 0
    var first = 0
    var index = 0
    for l in range(1, _MAXBITS + 1):
        code |= b.bits(1)
        var c = h.count[l]
        if code - c < first:
            return h.symbol[index + (code - first)]
        index += c
        first += c
        first <<= 1
        code <<= 1
    raise Error("BadCode")


def _lens_base() -> List[Int]:
    return [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]


def _lens_extra() -> List[Int]:
    return [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]


def _dist_base() -> List[Int]:
    return [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]


def _dist_extra() -> List[Int]:
    return [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]


def _codes(mut b: _Bits, mut out: List[UInt8], lencode: _Huff, distcode: _Huff, max_out: Int) raises:
    var lb = _lens_base()
    var le = _lens_extra()
    var db = _dist_base()
    var de = _dist_extra()
    while True:
        var sym = _decode(b, lencode)
        if sym < 256:
            if len(out) >= max_out:
                raise Error("OutputLimit")
            out.append(UInt8(sym))
        elif sym == 256:
            return
        else:
            sym -= 257
            if sym >= 29:
                raise Error("BadLength")
            var length = lb[sym] + b.bits(le[sym])
            var ds = _decode(b, distcode)
            if ds >= 30:
                raise Error("BadDistance")
            var dist = db[ds] + b.bits(de[ds])
            if dist > len(out):
                raise Error("BadDistance")
            if len(out) + length > max_out:
                raise Error("OutputLimit")
            var from_ = len(out) - dist
            for k in range(length):
                out.append(out[from_ + k])


def inflate_raw_stream(src: List[UInt8], start_pos: Int, mut out: List[UInt8], max_output_bytes: Int) raises -> Int:
    """Appends the inflated stream at `src[start_pos:]` to `out`; returns the offset after it."""
    var b = _Bits(src.copy(), start_pos)
    var last = False
    while not last:
        last = b.bits(1) == 1
        var kind = b.bits(2)
        if kind == 0:
            b.bitbuf = 0
            b.bitcnt = 0
            if b.pos + 4 > len(b.data):
                raise Error("UnexpectedEof")
            var n = Int(b.data[b.pos]) | (Int(b.data[b.pos + 1]) << 8)
            var nn = Int(b.data[b.pos + 2]) | (Int(b.data[b.pos + 3]) << 8)
            if n != (nn ^ 0xFFFF):
                raise Error("BadStored")
            b.pos += 4
            if b.pos + n > len(b.data):
                raise Error("UnexpectedEof")
            if len(out) + n > max_output_bytes:
                raise Error("OutputLimit")
            for k in range(n):
                out.append(b.data[b.pos + k])
            b.pos += n
        elif kind == 1:
            var l = List[Int]()
            for s in range(288):
                l.append(8 if s < 144 else (9 if s < 256 else (7 if s < 280 else 8)))
            var d = List[Int]()
            for _ in range(30):
                d.append(5)
            _codes(b, out, _Huff(l, 288), _Huff(d, 30), max_output_bytes)
        elif kind == 2:
            var nlen = b.bits(5) + 257
            var ndist = b.bits(5) + 1
            var ncode = b.bits(4) + 4
            if nlen > 286 or ndist > 30:
                raise Error("BadCounts")
            var order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
            var lengths = List[Int]()
            for _ in range(19):
                lengths.append(0)
            for i in range(ncode):
                lengths[order[i]] = b.bits(3)
            var cl = _Huff(lengths, 19)
            var ll = List[Int]()
            for _ in range(nlen + ndist):
                ll.append(0)
            var idx = 0
            while idx < nlen + ndist:
                var sym = _decode(b, cl)
                if sym < 16:
                    ll[idx] = sym
                    idx += 1
                else:
                    var prev = 0
                    var rep: Int
                    if sym == 16:
                        if idx == 0:
                            raise Error("BadRepeat")
                        prev = ll[idx - 1]
                        rep = 3 + b.bits(2)
                    elif sym == 17:
                        rep = 3 + b.bits(3)
                    else:
                        rep = 11 + b.bits(7)
                    if idx + rep > nlen + ndist:
                        raise Error("BadRepeat")
                    for _ in range(rep):
                        ll[idx] = prev
                        idx += 1
            var lit = List[Int]()
            for i in range(nlen):
                lit.append(ll[i])
            var dd = List[Int]()
            for i in range(ndist):
                dd.append(ll[nlen + i])
            _codes(b, out, _Huff(lit, nlen), _Huff(dd, ndist), max_output_bytes)
        else:
            raise Error("BadBlockType")
    return b.pos
