# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/image.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as golden/image/rust_printer.rs over the same generated
inputs. The two outputs must be identical (diff of the two files is empty).

Run: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
  crates/rune_notify/golden/image/golden.mojo > mojo.txt
"""

from std.os import getenv, mkdir
from std.pathlib import Path
from rune_notify.image import (
    Dims,
    Dur,
    ExpiryTracker,
    ImageFormat,
    NotificationImage,
    TempFiles,
    adler32,
    crc32,
    encode_rgba_as_png,
    expiration_universal_time,
    expiry_millis_i32,
    expiry_millis_i64,
    expiry_millis_u32,
    expiry_nanos_i64,
    format_from_extension,
    format_from_mime,
    image_encoded,
    image_path,
    image_rgba,
    path_to_file_uri,
    probe_encoded_dimensions,
    read_validated_bytes,
    resolve_in_memory_encoded,
    resolve_local_file_path,
    validate_encoded,
    validate_encoded_dimensions,
    validate_local_path,
    validate_rgba,
)


struct Rng(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next(mut self) -> UInt64:
        self.s = self.s * 6364136223846793005 + 1442695040888963407
        return self.s >> 33

    def rnd(mut self, n: Int) -> Int:
        return Int(self.next() % UInt64(n))

    def rnd62(mut self, n: Int) -> Int:
        var hi = self.next()
        var lo = self.next()
        var v = (hi << 31) | lo
        return Int(v % UInt64(n))

    def rbytes(mut self, n: Int) -> List[UInt8]:
        var out = List[UInt8](capacity=n)
        for _ in range(n):
            out.append(UInt8(self.next() & 0xFF))
        return out^


def _fnv(b: List[UInt8]) -> UInt64:
    var h = UInt64(0xCBF29CE484222325)
    for x in b:
        h = h ^ UInt64(x)
        h = h * UInt64(0x100000001B3)
    return h


def _hex(v: UInt64, width: Int) -> String:
    var digits = "0123456789abcdef".as_bytes()
    var out = List[UInt8]()
    for k in range(width):
        var sh = UInt64((width - 1 - k) * 4)
        out.append(digits[Int((v >> sh) & 0xF)])
    return String(unsafe_from_utf8=Span(out))


def _fmt(f: Optional[ImageFormat]) -> String:
    if not f:
        return "None"
    return f.value().extension()


def _dims(d: Optional[Dims]) -> String:
    if not d:
        return "None"
    return String(Int(d.value().w)) + "," + String(Int(d.value().h))


def _resolved_list(b: List[UInt8], ext: String) -> String:
    return ext + "," + String(len(b)) + "," + _hex(_fnv(b), 16)


def _resolved(r: Optional[List[UInt8]], ext: String) -> String:
    if not r:
        return "None"
    return _resolved_list(r.value().copy(), ext)


def _be16(mut v: List[UInt8], x: Int):
    v.append(UInt8((x >> 8) & 0xFF))
    v.append(UInt8(x & 0xFF))


def _be32(mut v: List[UInt8], x: Int):
    v.append(UInt8((x >> 24) & 0xFF))
    v.append(UInt8((x >> 16) & 0xFF))
    v.append(UInt8((x >> 8) & 0xFF))
    v.append(UInt8(x & 0xFF))


def _le16(mut v: List[UInt8], x: Int):
    v.append(UInt8(x & 0xFF))
    v.append(UInt8((x >> 8) & 0xFF))


def _lit(mut v: List[UInt8], s: String):
    for c in s.as_bytes():
        v.append(c)


def _truncate(mut v: List[UInt8], n: Int):
    while len(v) > n:
        _ = v.pop()


def _gen_bytes(mut r: Rng, kind: Int) -> List[UInt8]:
    if kind == 0:
        var n = r.rnd(64)
        return r.rbytes(n)
    if kind == 1:
        var v = List[UInt8]()
        for c in [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]:
            v.append(UInt8(c))
        var ihdr_len = 13
        if r.rnd(4) == 0:
            ihdr_len = r.rnd(20)
        _be32(v, ihdr_len)
        _lit(v, "IHDR")
        _be32(v, r.rnd(4200))
        _be32(v, r.rnd(4200))
        var pad = r.rnd(6)
        v.extend(r.rbytes(pad))
        if r.rnd(5) == 0:
            var cut = r.rnd(len(v) + 1)
            _truncate(v, cut)
        return v^
    if kind == 2:
        var tags = ["GIF89a", "GIF87a", "GIF89b"]
        var v = List[UInt8]()
        _lit(v, tags[r.rnd(3)])
        _le16(v, r.rnd(65536))
        _le16(v, r.rnd(65536))
        var pad = r.rnd(4)
        v.extend(r.rbytes(pad))
        if r.rnd(5) == 0:
            var cut = r.rnd(len(v) + 1)
            _truncate(v, cut)
        return v^
    if kind == 3:
        var markers = [0xE0, 0xDB, 0xC4, 0xC0, 0xC1, 0xC2, 0xC5, 0xC9, 0xCD, 0xFF, 0x00, 0x01, 0xD0, 0xD9, 0xDA]
        var v = List[UInt8]()
        v.append(0xFF)
        v.append(0xD8)
        var nseg = r.rnd(5) + 1
        for _ in range(nseg):
            if r.rnd(6) == 0:
                v.append(0xFF)
            v.append(0xFF)
            v.append(UInt8(markers[r.rnd(15)]))
            var seg_len = r.rnd(12)
            _be16(v, seg_len)
            var payload_len = seg_len - 2 if seg_len >= 2 else r.rnd(2)
            v.extend(r.rbytes(payload_len))
        return v^
    # kind 4: WEBP
    var tags = ["VP8X", "VP8L", "VP8 ", "VP8Q"]
    var tag_i = r.rnd(4)
    var v = List[UInt8]()
    _lit(v, "RIFF")
    v.extend(r.rbytes(4))
    _lit(v, "WEBP")
    _lit(v, tags[tag_i])
    var body = 30 + r.rnd(40)
    v.extend(r.rbytes(body))
    if tag_i == 1 and r.rnd(2) == 0:
        v[20] = 0x2F
    if tag_i == 2 and r.rnd(2) == 0:
        v[20] = v[20] & ~UInt8(1)
        v[23] = 0x9D
        v[24] = 0x01
        v[25] = 0x2A
    return v^


def _gen_dur(mut r: Rng) -> Optional[Dur]:
    var k = r.rnd(7)
    if k == 0:
        return None
    if k == 1:
        return Dur(0, 0)
    if k == 2:
        var s = UInt64(r.rnd(3))
        return Dur(s, UInt32(r.rnd(1000000000)))
    if k == 3:
        var s = UInt64(r.rnd(1000000))
        return Dur(s, UInt32(r.rnd(1000000000)))
    if k == 4:
        var s = UInt64(r.rnd62(1000000000000))
        return Dur(s, UInt32(r.rnd(1000000000)))
    if k == 5:
        return Dur(0, UInt32(r.rnd(1000000)))
    var s = UInt64(r.rnd(12000000000))
    return Dur(s, UInt32(r.rnd(1000000000)))


def _gen_path(mut r: Rng) -> String:
    var prefixes = ["/", "//", "C:\\", "c:/", "", "/x/", "\\\\srv\\", "http://h/", "D:"]
    var segs = ["dir", "..", ".", "a b", "a:b", "x\x01y", "e", ""]
    var files = [
        "a.png", "B.JPG", "c.webp", "d.bmp", "e", ".png", "f.jpeg", "g.gif", "h.png:s", "i.PnG", "j.",
        "k.jpg.bak", "tab\tname.png",
    ]
    var s = prefixes[r.rnd(9)]
    var nseg = r.rnd(4)
    var sep = "/" if r.rnd(2) == 0 else "\\"
    for _ in range(nseg):
        s += segs[r.rnd(8)]
        s += sep
    s += files[r.rnd(13)]
    return s


def _pad_u8(n: Int) -> UInt8:
    return UInt8(n & 0xFF)


def _rgba_pixels_seq(n: Int, start: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for x in range(n):
        out.append(UInt8((x + start) & 0xFF))
    return out^


def _join(parts: List[String]) -> String:
    var s = String()
    for i in range(len(parts)):
        if i > 0:
            s += ","
        s += parts[i]
    return s


def main() raises:
    var r = Rng(0x2545F4914F6CDD1D)

    var mimes = ["image/png", " IMAGE/PNG ", "image/jpg", "Image/JPEG", "image/jpeg\t", "image/gif", "image/webp", "image/bmp", "", "image/pn", "image/png;"]
    var mimes2 = ["image/png", "image/jpeg", "image/gif", "image/webp", "IMAGE/GIF", "image/bmp"]
    var exts = ["png", "PNG", "jpg", "JPEG", "jpeg", "Gif", "webp", "bmp", "", "p ng", "pn"]

    # A: MIME parsing.
    for i in range(1000):
        var m = mimes[r.rnd(len(mimes))]
        print("A", i, "[" + m + "]", _fmt(format_from_mime(m)))
    # B: extension parsing.
    for i in range(1000):
        var e = exts[r.rnd(len(exts))]
        print("B", i, "[" + e + "]", _fmt(format_from_extension(e)))
    # C: local path validation.
    for i in range(3000):
        var p = _gen_path(r)
        print("C", i, "[" + p + "]", _fmt(validate_local_path(p)))
    # D: encoded validation.
    for i in range(1000):
        var mime = mimes2[r.rnd(6)]
        var kind = r.rnd(5)
        var bytes = _gen_bytes(r, kind)
        if r.rnd(10) == 0:
            bytes = List[UInt8]()
        print("D", i, "[" + mime + "]", len(bytes), _fmt(validate_encoded(mime, bytes)))
    # E: header probes and dimension validation.
    for i in range(1500):
        var kind = r.rnd(5)
        var rf = r.rnd(4)
        var ext: String
        if kind == 1:
            ext = "png"
        elif kind == 2:
            ext = "gif"
        elif kind == 3:
            ext = "jpeg"
        elif kind == 4:
            ext = "webp"
        else:
            ext = ["png", "jpeg", "gif", "webp"][rf]
        var f = format_from_extension(ext).value()
        var bytes = _gen_bytes(r, kind)
        print(
            "E", i, f.extension(), kind,
            "probe=" + _dims(probe_encoded_dimensions(f, bytes)),
            "valid=" + _dims(validate_encoded_dimensions(f, bytes)),
        )
    # F: RGBA dimension and length validation.
    for i in range(1000):
        var picks = List[Int]()
        for _ in range(2):
            var k = r.rnd(8)
            if k == 0:
                picks.append(0)
            elif k == 1:
                picks.append(1)
            elif k == 2:
                picks.append(2)
            elif k == 3:
                picks.append(3)
            elif k == 4:
                picks.append(4095)
            elif k == 5:
                picks.append(4096)
            elif k == 6:
                picks.append(4097)
            else:
                picks.append(r.rnd(5000))
        var w = picks[0]
        var h = picks[1]
        var expected = w * h * 4
        var k2 = r.rnd(4)
        var length = expected
        if k2 == 1:
            length = expected + 1
        elif k2 == 2:
            length = 0
        elif k2 == 3:
            length = expected - 1 if expected > 0 else 0
        if length > 2000000:
            length = 3
        var px = List[UInt8](length=length, fill=UInt8(0))
        var got = validate_rgba(UInt32(w), UInt32(h), px)
        var s = "None"
        if got:
            s = String(got.value())
        print("F", i, w, h, length, "->", s)
    # G: file URIs.
    for i in range(1500):
        var p = _gen_path(r)
        var got = path_to_file_uri(p)
        var s = "None"
        if got:
            s = got.value()
        print("G", i, "[" + p + "]", s)
    # H: checksums.
    for i in range(600):
        var n = r.rnd(300)
        var data = r.rbytes(n)
        var split = r.rnd(n + 1)
        var head = List[UInt8]()
        var tail = List[UInt8]()
        for j in range(split):
            head.append(data[j])
        for j in range(split, n):
            tail.append(data[j])
        var parts = List[List[UInt8]]()
        parts.append(head^)
        parts.append(tail^)
        print("H", i, n, _hex(UInt64(crc32(parts)), 8), _hex(UInt64(adler32(data)), 8))
    # I: RGBA to PNG encoding.
    var dims_w = List[Int]()
    var dims_h = List[Int]()
    for i in range(400):
        var w = 0
        var h = 5
        if r.rnd(20) != 0:
            w = 1 + r.rnd(24)
            h = 1 + r.rnd(24)
        var px = r.rbytes(w * h * 4)
        var out = encode_rgba_as_png(UInt32(w), UInt32(h), px)
        var s = "None"
        if out:
            s = _resolved(out, "png")
        print("I", i, w, h, s)
        dims_w.append(w)
        dims_h.append(h)
    var big_w = [128, 200, 1, 300]
    var big_h = [128, 100, 4096, 60]
    for i in range(4):
        var w = big_w[i]
        var h = big_h[i]
        var px = r.rbytes(w * h * 4)
        var out = encode_rgba_as_png(UInt32(w), UInt32(h), px)
        var s = "None"
        if out:
            s = _resolved(out, "png")
        print("I big", i, w, h, s)
    # J: in-memory resolution.
    for i in range(800):
        var pick = r.rnd(3)
        var img = image_path("x.png")
        if pick == 1:
            var mime = mimes2[r.rnd(6)]
            var kind = r.rnd(5)
            img = image_encoded(mime, _gen_bytes(r, kind))
        elif pick == 2:
            var idx = r.rnd(len(dims_w))
            var w = dims_w[idx]
            var h = dims_h[idx]
            var px = r.rbytes(w * h * 4)
            img = image_rgba(UInt32(w), UInt32(h), px^)
        var res = resolve_in_memory_encoded(img)
        var s = "None"
        if res:
            s = _resolved_list(res.value().bytes.copy(), res.value().fmt.extension())
        print("J", i, s)
    # K: expiry clamps.
    for i in range(1500):
        var ttl = _gen_dur(r)
        var now = Int64(r.rnd62(2000000000000000)) - 1000000000000000
        var s32 = "None"
        var s64 = "None"
        var su = "None"
        var sn = "None"
        var st = "None"
        var a = expiry_millis_i32(ttl)
        if a:
            s32 = String(Int(a.value()))
        var b = expiry_millis_i64(ttl)
        if b:
            s64 = String(Int(b.value()))
        var c = expiry_millis_u32(ttl)
        if c:
            su = String(Int(c.value()))
        var d = expiry_nanos_i64(ttl)
        if d:
            sn = String(Int(d.value()))
        var e = expiration_universal_time(now, ttl)
        if e:
            st = String(Int(e.value()))
        print("K", i, s32, s64, su, sn, st)
    # L: expiry tracker sequences (threshold 4).
    var ids = ["a", "b", "c", "d", "e", "f"]
    for seq_i in range(40):
        var t = ExpiryTracker(4)
        var now = UInt64(1000)
        var last_seq = UInt64(0)
        for op in range(60):
            now += UInt64(r.rnd(50))
            var id = ids[r.rnd(6)]
            var k = r.rnd(10)
            if k <= 5:
                var ms = 0
                if r.rnd(3) != 0:
                    ms = r.rnd(300)
                var dur = Dur(UInt64(ms // 1000), UInt32((ms % 1000) * 1000000))
                var res = t.arm_at(id, now, dur)
                last_seq = res.seq
                print(
                    "L", seq_i, op, "arm", id, "ms=" + String(ms), "seq=" + String(Int(res.seq)),
                    "expired=[" + _join(res.expired) + "]", "len=" + String(t.len()),
                )
            elif k <= 7:
                t.cancel(id)
                print("L", seq_i, op, "cancel", id, "len=" + String(t.len()))
            else:
                var s = last_seq
                if r.rnd(2) != 0:
                    s = UInt64(r.rnd(10))
                var ok = t.complete(id, s)
                var oks = "true" if ok else "false"
                print(
                    "L", seq_i, op, "complete", id, String(Int(s)), "->", oks, "len=" + String(t.len()),
                )
    # M: file-backed resolution in the fixture directory shared with the Rust printer.
    var tmp = String("/tmp")
    var env_tmp = getenv("TMPDIR")
    if env_tmp.byte_length() > 0:
        tmp = env_tmp
    if not tmp.endswith("/"):
        tmp += "/"
    var fix = tmp + "rune_notify_golden_image_fixtures"
    try:
        mkdir(fix, 0o755)
    except:
        pass
    var f1 = fix + "/f1.png"
    var f1_pixels = List[UInt8]()
    for x in range(24):
        f1_pixels.append(UInt8((x * 7) & 0xFF))
    var png = encode_rgba_as_png(2, 3, f1_pixels).value().copy()
    Path(f1).write_bytes(png)
    Path(fix + "/empty.png").write_bytes(List[UInt8]())
    var junk = List[UInt8]()
    for x in range(100):
        junk.append(UInt8((x * 13) & 0xFF))
    Path(fix + "/junk.png").write_bytes(junk)

    var st = TempFiles()
    print("M1", _rv(f1, ""))
    print("M2", _resolve_str(f1, st))
    print("M3", _rv("f1.png", ""))
    print("M4", _rv(fix + "/missing.png", ""))
    print("M5", _rv(fix + "/empty.png", ""))
    print("M6", _rv(fix + "/junk.png", ""))
    print("M7", _resolve_str("f1.png", st))
    var samples = List[String]()
    for i in range(70):
        var px = _rgba_pixels_seq(16, i)
        var p = resolve_local_file_path(image_rgba(2, 2, px^), st)
        if not p:
            raise Error("materialize failed")
        samples.append(p.value())
    var live = 0
    for p in samples:
        if Path(p).exists():
            live += 1
    var first_exists = "true" if Path(samples[0]).exists() else "false"
    print("M8 live=" + String(live) + " first_exists=" + first_exists)
    var last_bytes = Path(samples[69]).read_bytes()
    print("M9 png," + String(len(last_bytes)) + "," + _hex(_fnv(last_bytes), 16))


def _rv(p: String, _unused: String) -> String:
    var res = read_validated_bytes(image_path(p))
    if not res:
        return "None"
    return _resolved_list(res.value().bytes.copy(), res.value().fmt.extension())


def _resolve_str(p: String, mut st: TempFiles) -> String:
    var res = resolve_local_file_path(image_path(p), st)
    if not res:
        return "None"
    return "Some(" + res.value() + ")"
