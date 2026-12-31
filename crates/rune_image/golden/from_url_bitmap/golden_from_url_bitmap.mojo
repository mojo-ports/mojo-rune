# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/from_url (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as golden/from_url_bitmap/rust_driver (upstream from_url/bitmap.rs header probe and
from_url/path.rs, step 73.6). Inputs come from the same LCG as the Rust driver.

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
  crates/rune_image/golden/from_url_bitmap/golden_from_url_bitmap.mojo
Diff the two outputs; the golden diff must be empty.
"""

from rune_image.from_url.bitmap import header_proven_opaque
from rune_image.from_url.path import file_path


struct Lcg(Movable):
    var x: Int

    def __init__(out self, seed: Int):
        self.x = seed

    def next(mut self, m: Int) -> Int:
        self.x = (self.x * 1103515245 + 12345) % 2147483648
        return (self.x >> 8) % m


def ascii(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for c in s.as_bytes():
        out.append(c)
    return out^


def rb(mut r: Lcg, n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(n):
        out.append(UInt8(r.next(256)))
    return out^


def be32(v: Int) -> List[UInt8]:
    return [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]


def le32(v: Int) -> List[UInt8]:
    return [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]


def concat(mut out: List[UInt8], more: List[UInt8]):
    for b in more:
        out.append(b)


def push_chunk(mut v: List[UInt8], kind: String, data: List[UInt8]):
    concat(v, be32(len(data)))
    concat(v, ascii(kind))
    concat(v, data)
    concat(v, [0, 0, 0, 0])


def push_riff(mut body: List[UInt8], tag: String, p: List[UInt8]):
    concat(body, ascii(tag))
    concat(body, le32(len(p)))
    concat(body, p)
    if (len(p) & 1) == 1:
        body.append(0)


def png_sig() -> List[UInt8]:
    return [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]


def png_fixed() -> List[UInt8]:
    var v = png_sig()
    var ihdr = List[UInt8]()
    for _ in range(13):
        ihdr.append(0)
    ihdr[3] = 1
    ihdr[7] = 1
    ihdr[8] = 8
    ihdr[9] = 2
    push_chunk(v, "IHDR", ihdr)
    push_chunk(v, "IDAT", [0])
    push_chunk(v, "IEND", List[UInt8]())
    return v^


def gen_header(mut r: Lcg) -> List[UInt8]:
    var k = r.next(8)
    if k == 0:
        var n = r.next(64)
        return rb(r, n)
    if k == 1:
        var n = r.next(20)
        var v: List[UInt8] = [0xFF, 0xD8]
        var extra = rb(r, n)
        concat(v, extra)
        return v^
    if k == 2:
        var ct_table: List[Int] = [0, 2, 3, 1, 4, 5, 6, 7]
        var ct = ct_table[r.next(8)]
        var v = png_sig()
        var ihdr_len = 12 if r.next(5) == 0 else 13
        var ihdr = List[UInt8]()
        for _ in range(ihdr_len):
            ihdr.append(0)
        if ihdr_len == 13:
            ihdr[3] = 1
            ihdr[7] = 1
            ihdr[8] = 8
            ihdr[9] = UInt8(ct)
        push_chunk(v, "IHDR", ihdr)
        var m = r.next(5)
        var kinds: List[String] = ["tEXt", "gAMA", "PLTE", "tRNS", "IDAT", "IHDR", "zTXt"]
        for _ in range(m):
            var kd = kinds[r.next(7)]
            var dl = r.next(4)
            var data = rb(r, dl)
            push_chunk(v, kd, data)
        if r.next(4) != 0:
            push_chunk(v, "IDAT", [0])
        if r.next(4) != 0:
            push_chunk(v, "IEND", List[UInt8]())
        if r.next(6) == 0:
            var cut = r.next(len(v))
            v.resize(cut, 0)
        return v^
    if k == 3:
        var body = ascii("WEBP")
        var m = 1 + r.next(3)
        var tags: List[String] = ["VP8 ", "VP8X", "VP8L", "ALPH", "EXIF", "ANIM", "ANMF"]
        for _ in range(m):
            var tag = tags[r.next(7)]
            var payload = List[UInt8]()
            if tag == "VP8 ":
                payload = [0, 0, 0, 0x9D, 1, 0x2A, 0x10, 0, 0x10, 0]
                if r.next(4) == 0:
                    payload[0] = 1
                if r.next(5) == 0:
                    var b = UInt8(r.next(256))
                    payload.append(b)
            elif tag == "VP8X":
                var fl: List[Int] = [0x00, 0x20, 0x10, 0x02, 0x2C]
                var flags = fl[r.next(5)]
                var l = 9 if r.next(8) == 0 else 10
                for _ in range(l):
                    payload.append(0)
                payload[0] = UInt8(flags)
            elif tag == "VP8L":
                payload.append(0x2F)
                for _ in range(4):
                    var b = UInt8(r.next(256))
                    payload.append(b)
            elif tag == "ALPH":
                var b = UInt8(r.next(256))
                payload.append(b)
            elif tag == "EXIF":
                var n = r.next(4)
                payload = rb(r, n)
            elif tag == "ANIM":
                for _ in range(6):
                    payload.append(0)
            else:
                for _ in range(16):
                    payload.append(0)
            push_riff(body, tag, payload)
        var riff_size = len(body)
        if r.next(6) == 0:
            riff_size += 1
        var v = ascii("RIFF")
        concat(v, le32(riff_size))
        concat(v, body)
        if r.next(10) == 0:
            v.append(0)
        return v^
    if k == 4:
        var dib_table: List[Int] = [40, 124, 12, 108]
        var dib = dib_table[r.next(4)]
        var bpp_table: List[Int] = [1, 4, 8, 16, 24, 32]
        var bpp = bpp_table[r.next(6)]
        var comp_table: List[Int] = [0, 0, 0, 1, 3]
        var comp = comp_table[r.next(5)]
        var t = r.next(5)
        var total: Int
        if t == 0:
            total = 54
        elif t == 1:
            total = 53
        elif t == 2:
            total = 138
        elif t == 3:
            total = 100
        else:
            total = r.next(60)
        var v = List[UInt8]()
        for _ in range(total):
            v.append(0)
        if total >= 2:
            v[0] = UInt8(ord("B"))
            v[1] = UInt8(ord("M"))
        if total >= 18:
            var d = le32(dib)
            for i in range(4):
                v[14 + i] = d[i]
        if total >= 30:
            v[28] = UInt8(bpp & 0xFF)
            v[29] = UInt8((bpp >> 8) & 0xFF)
        if total >= 34:
            var c = le32(comp)
            for i in range(4):
                v[30 + i] = c[i]
        return v^
    if k == 5:
        var v = png_fixed()
        var idx = r.next(len(v))
        var b = UInt8(r.next(256))
        v[idx] = b
        return v^
    if k == 6:
        var sel = r.next(5)
        var v: List[UInt8]
        if sel == 0:
            v = png_sig()
        elif sel == 1:
            v = ascii("RIFF")
            var t = rb(r, 4)
            concat(v, t)
            concat(v, ascii("WEBP"))
        elif sel == 2:
            v = ascii("BM")
        elif sel == 3:
            v = [0xFF, 0xD8]
        else:
            v = ascii("GIF89a")
        var n = r.next(40)
        var t2 = rb(r, n)
        concat(v, t2)
        return v^
    var n = r.next(16)
    return rb(r, n)


def main() raises:
    var r = Lcg(1)
    for i in range(1200):
        var v = gen_header(r)
        var total = 0
        for b in v:
            total += Int(b)
        var ok = 1 if header_proven_opaque(v) else 0
        print("h " + String(i) + " " + String(len(v)) + " " + String(total) + " " + String(ok))
    var frags: List[String] = [
        "file://", "file:///", "file://localhost/", "FILE:", "file:", "http://", "a:", "C:", "/", "\\", "//",
        "\\\\", "?", "..", "%2F", "%41", "%zz", "%", "tmp", "dir", "CON", "nul.txt", "com1", "LPT9.x", "%FF",
        "%C3%A9", "localhost", ".", " ", "x+y", "1x:", "-", "%5C", "%2e", "a.b.c", "PRN.", "aux", "%E4",
    ]
    var r2 = Lcg(2)
    for i in range(1200):
        var n = 1 + r2.next(5)
        var s = String("")
        for _ in range(n):
            s += frags[r2.next(len(frags))]
        try:
            var p = file_path(s)
            print("u " + String(i) + " OK " + p)
        except:
            print("u " + String(i) + " ERR")
