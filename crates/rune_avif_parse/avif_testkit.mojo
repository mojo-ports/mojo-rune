# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-avif-parse/tests/avif.rs (builder helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_avif_parse.avif_props import ALPHA_AUX_URN


from rune_avif_parse.avif_error import ParseLimits
from rune_avif_parse.avif_parse import read_avif, read_avif_with_limits


def app(mut dst: List[UInt8], src: List[UInt8]):
    for i in range(len(src)):
        dst.append(src[i])


def b(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    var sb = s.as_bytes()
    for i in range(len(sb)):
        out.append(sb[i])
    return out^


def be32(v: Int) -> List[UInt8]:
    var u = v & 0xFFFFFFFF
    return [UInt8((u >> 24) & 255), UInt8((u >> 16) & 255), UInt8((u >> 8) & 255), UInt8(u & 255)]


def be16(v: Int) -> List[UInt8]:
    return [UInt8((v >> 8) & 255), UInt8(v & 255)]


def cat(*parts: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8]()
    for p in parts:
        app(out, p)
    return out^


def bmff(kind: String, body: List[UInt8]) -> List[UInt8]:
    return cat(be32(8 + len(body)), b(kind), body)


def full(kind: String, version: Int, flags: Int, body: List[UInt8]) -> List[UInt8]:
    var buf = List[UInt8]()
    buf.append(UInt8(version))
    buf.append(UInt8((flags >> 16) & 255))
    buf.append(UInt8((flags >> 8) & 255))
    buf.append(UInt8(flags & 255))
    app(buf, body)
    return bmff(kind, buf)


def ftyp(major: String, minor: Int, compat: List[String]) -> List[UInt8]:
    var body = cat(b(major), be32(minor))
    for i in range(len(compat)):
        app(body, b(compat[i]))
    return bmff("ftyp", body)


def hdlr() -> List[UInt8]:
    var body = cat(be32(0), b("pict"))
    for _ in range(13):
        body.append(0)
    return full("hdlr", 0, 0, body)


def pitm_v0(id: Int) -> List[UInt8]:
    return full("pitm", 0, 0, be16(id))


def infe_v2(id: Int, kind: String) -> List[UInt8]:
    var body = cat(be16(id), be16(0), b(kind))
    body.append(0)
    return full("infe", 2, 0, body)


def iinf_v0(entries: List[List[UInt8]]) -> List[UInt8]:
    var body = be16(len(entries))
    for i in range(len(entries)):
        app(body, entries[i])
    return full("iinf", 0, 0, body)


def iref_entry(kind: String, from_id: Int, tos: List[Int]) -> List[UInt8]:
    var e = cat(be16(from_id), be16(len(tos)))
    for i in range(len(tos)):
        app(e, be16(tos[i]))
    return bmff(kind, e)


def iref_v0(entries: List[List[UInt8]]) -> List[UInt8]:
    var body = List[UInt8]()
    for i in range(len(entries)):
        app(body, entries[i])
    return full("iref", 0, 0, body)


def ipma_one(item: Int, essential: Bool, idx: Int) -> List[UInt8]:
    var body = be32(1)
    app(body, be16(item))
    body.append(1)
    body.append(UInt8((0x80 | idx) if essential else idx))
    return full("ipma", 0, 0, body)


def ispe(w: Int, h: Int) -> List[UInt8]:
    return full("ispe", 0, 0, cat(be32(w), be32(h)))


def auxc(urn: String) -> List[UInt8]:
    var body = b(urn)
    body.append(0)
    return full("auxC", 0, 0, body)


def iloc_v(version: Int, items: List[List[Int]]) -> List[UInt8]:
    """Each item is [id, method, off0, len0, off1, len1, ...]."""
    var body: List[UInt8] = [0x44, 0x00]
    app(body, be16(len(items)))
    for i in range(len(items)):
        ref it = items[i]
        app(body, be16(it[0]))
        if version >= 1:
            app(body, be16(it[1]))
        app(body, be16(0))
        var n = (len(it) - 2) // 2
        app(body, be16(n))
        for j in range(n):
            app(body, be32(it[2 + 2 * j]))
            app(body, be32(it[3 + 2 * j]))
    return full("iloc", version, 0, body)


def iprp_aux_alpha_for(item: Int) -> List[UInt8]:
    return bmff("iprp", cat(bmff("ipco", auxc(ALPHA_AUX_URN)), ipma_one(item, True, 1)))


def bmff_large(kind: String, body: List[UInt8]) -> List[UInt8]:
    var out = be32(1)
    app(out, b(kind))
    app(out, be32(0))
    app(out, be32(16 + len(body)))
    app(out, body)
    return out^


def bmff_eof(kind: String, body: List[UInt8]) -> List[UInt8]:
    var out = be32(0)
    app(out, b(kind))
    app(out, body)
    return out^


def ipma(entries: List[List[Int]]) -> List[UInt8]:
    """Each entry is [item, ess0, idx0, ess1, idx1, ...] (ess is 0 or 1)."""
    var body = be32(len(entries))
    for i in range(len(entries)):
        ref e = entries[i]
        app(body, be16(e[0]))
        var n = (len(e) - 1) // 2
        body.append(UInt8(n))
        for j in range(n):
            body.append(UInt8((0x80 | e[2 + 2 * j]) if e[1 + 2 * j] != 0 else e[2 + 2 * j]))
    return full("ipma", 0, 0, body)


def iref1(kind: String, from_id: Int, tos: List[Int]) -> List[UInt8]:
    return full("iref", 0, 0, iref_entry(kind, from_id, tos))


def assemble(ftyp_box: List[UInt8], meta_prefix: List[UInt8], items: List[List[Int]], mdat_body: List[UInt8], mdat_hdr: Int, mdat_kind: Int) -> List[UInt8]:
    """`items` are iloc v0 entries [id, method(ignored), rel_off, len, ...]; offsets are relative to mdat payload."""
    var placeholder = iloc_v(0, rebase(items, 0))
    var off = len(ftyp_box) + 12 + len(meta_prefix) + len(placeholder) + mdat_hdr
    var iloc = iloc_v(0, rebase(items, off))
    var meta = full("meta", 0, 0, cat(meta_prefix, iloc))
    var mdat: List[UInt8]
    if mdat_kind == 0:
        mdat = bmff("mdat", mdat_body)
    elif mdat_kind == 1:
        mdat = bmff_large("mdat", mdat_body)
    else:
        mdat = bmff_eof("mdat", mdat_body)
    return cat(ftyp_box, meta, mdat)


def rebase(items: List[List[Int]], base: Int) -> List[List[Int]]:
    var out = List[List[Int]]()
    for i in range(len(items)):
        var it = items[i].copy()
        var j = 2
        while j + 1 < len(it):
            it[j] += base
            j += 2
        out.append(it^)
    return out^


def starts_with(e: Error, prefix: String) -> Bool:
    return String(e).startswith(prefix)


def expect_err(bytes: List[UInt8], prefix: String) raises:
    try:
        _ = read_avif(bytes)
    except e:
        if not String(e).startswith(prefix):
            raise Error("expected error " + prefix + " got " + String(e))
        return
    raise Error("expected error " + prefix + " but parse succeeded")


def expect_err_lim(bytes: List[UInt8], limits: ParseLimits, prefix: String) raises:
    try:
        _ = read_avif_with_limits(bytes, limits)
    except e:
        if not String(e).startswith(prefix):
            raise Error("expected error " + prefix + " got " + String(e))
        return
    raise Error("expected error " + prefix + " but parse succeeded")


def eq_bytes(a: List[UInt8], s: String) -> Bool:
    var sb = s.as_bytes()
    if len(a) != len(sb):
        return False
    for i in range(len(a)):
        if a[i] != sb[i]:
            return False
    return True


def zeros(n: Int) -> List[UInt8]:
    var o = List[UInt8]()
    for _ in range(n):
        o.append(0)
    return o^


def raw(*vals: Int) -> List[UInt8]:
    var o = List[UInt8]()
    for v in vals:
        o.append(UInt8(v))
    return o^
