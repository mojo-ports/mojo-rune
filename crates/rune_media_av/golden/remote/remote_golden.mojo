# Golden driver: prints the same lines as golden/remote/src/main.rs (the upstream rune-media-av
# remote/protocol.rs and remote/cache.rs compiled by rustc). Diff the two outputs.
from rune_media_av.remote.cache import ChunkCache, ChunkCacheConfig, INSERT_INSERTED, INSERT_REPLACED, INSERT_TOO_LARGE
from rune_media_av.remote.mod import RemoteError
from rune_media_av.remote.protocol import (
    ByteRange,
    ContentRange,
    Header,
    ResourceValidators,
    ValidatedRangeBody,
    BODY_FULL,
    BODY_PARTIAL,
    BODY_UNSATISFIABLE,
    infer_mime_and_ext,
    parse_retry_after_secs,
    validate_range_response,
)


def opt(v: Optional[UInt64]) -> String:
    if v:
        return String(v.value())
    return "-"


def opt_of(has: Bool, x: UInt64) -> String:
    return String(x) if has else String("-")


def b(x: Bool) -> String:
    return "true" if x else "false"


def hdr(name: String, value: String) -> Header:
    return Header(name, value)


def bytes_of(n: Int, v: UInt8) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(n):
        out.append(v)
    return out^


def show_range(o: UInt64, l: UInt64) raises:
    try:
        var r = ByteRange.from_offset_len(o, l)
        print(
            "range ok "
            + String(r.start())
            + " "
            + String(r.end())
            + " "
            + String(r.end_exclusive())
            + " "
            + String(r.len())
            + " "
            + r.to_header_value()
        )
    except e:
        print("range err " + e.to_string())


def show_new(s: UInt64, e: UInt64) raises:
    try:
        var r = ByteRange.new(s, e)
        print("new ok " + String(r.start()) + " " + String(r.end()))
    except err:
        print("new err " + err.to_string())


def show_parse(v: String) raises:
    try:
        var r = ByteRange.parse_header_value(v)
        print("parse ok " + String(r.start()) + " " + String(r.end()))
    except e:
        print("parse err " + e.to_string())


def show_cr(v: String) raises:
    try:
        var cr = ContentRange.parse(v)
        if cr.unsatisfied:
            print("CR ok unsat " + String(cr.total))
        else:
            print(
                "CR ok bytes "
                + String(cr.start)
                + " "
                + String(cr.end)
                + " "
                + opt(cr.total_len())
            )
    except e:
        print("CR err " + e.to_string())


def show_resp(
    status: UInt16,
    headers: List[Header],
    var body: List[UInt8],
    has_total: Bool,
    total: UInt64,
    max_single: UInt64,
    max_full: UInt64,
    require: Bool,
) raises:
    var req = ByteRange.new(0, 99)
    try:
        var res = validate_range_response(
            status, headers, body^, req, has_total, total, max_single, max_full, require
        )
        var v = res[0].copy()
        if v.kind == BODY_PARTIAL:
            print(
                "resp ok partial start="
                + String(v.start)
                + " len="
                + String(len(v.bytes))
                + " total="
                + opt_of(v.has_total_len, v.total_len)
                + " trunc="
                + b(v.truncated)
            )
        elif v.kind == BODY_FULL:
            print("resp ok full len=" + String(len(v.bytes)))
        elif v.kind == BODY_UNSATISFIABLE:
            print("resp ok unsat total=" + opt_of(v.has_total_len, v.total_len))
    except e:
        print("resp err " + e.to_string())


def main() raises:
    # ByteRange
    show_range(1024, 512)
    show_range(0, 0)
    show_range(18446744073709551615, 2)
    show_new(10, 5)
    show_new(0, 18446744073709551615)
    show_parse("bytes=1024-1535")
    show_parse("items=0-10")
    show_parse("bytes=10")
    show_parse("bytes=a-3")

    # ContentRange
    show_cr("bytes 0-1023/4096")
    show_cr("BYTES 100-199/*")
    show_cr("bytes */4096")
    show_cr("")
    show_cr("items 0-10/20")
    show_cr("bytes 10-5/20")
    show_cr("bytes 0-20/20")
    show_cr("bytes 0-10/0")
    show_cr("bytes 0-10/20 extra")
    show_cr("bytes -10/20")
    show_cr("bytes abc-def/20")

    # Validators
    var strong = List[Header]()
    strong.append(hdr("ETag", "\"sha256-v1\""))
    strong.append(hdr("Last-Modified", "Wed, 21 Oct 2025 07:28:00 GMT"))
    strong.append(hdr("Accept-Ranges", "bytes"))
    var pinned = ResourceValidators.from_headers(strong)
    var ifr = pinned.if_range_value()
    print(
        "V etag="
        + pinned.etag
        + " strong="
        + b(pinned.is_strong_etag())
        + " ifrange="
        + (ifr.value() if ifr else String("-"))
        + " accept="
        + ("bytes" if pinned.accept_ranges_bytes else "none")
    )
    try:
        pinned.verify_and_merge(ResourceValidators.from_headers(strong))
        print("merge ok")
    except e:
        print("merge err " + e.to_string())
    var v2 = List[Header]()
    v2.append(hdr("ETag", "\"sha256-v2\""))
    try:
        pinned.verify_and_merge(ResourceValidators.from_headers(v2))
        print("merge ok")
    except e:
        print("merge err " + e.to_string())
    var weak_h = List[Header]()
    weak_h.append(hdr("ETag", "W/\"weak-1\""))
    weak_h.append(hdr("Last-Modified", "Wed, 21 Oct 2025 07:28:00 GMT"))
    var weak = ResourceValidators.from_headers(weak_h)
    var wifr = weak.if_range_value()
    print(
        "V weak strong="
        + b(weak.is_strong_etag())
        + " ifrange="
        + (wifr.value() if wifr else String("-"))
    )

    # validate_range_response
    var h206 = List[Header]()
    h206.append(hdr("Content-Range", "bytes 0-99/1000"))
    show_resp(206, h206, bytes_of(100, 7), True, 1000, 4096, 8192, True)
    show_resp(206, h206, bytes_of(40, 7), True, 1000, 4096, 8192, True)
    show_resp(206, h206, bytes_of(101, 7), True, 1000, 4096, 8192, True)
    var wrong = List[Header]()
    wrong.append(hdr("Content-Range", "bytes 10-99/1000"))
    show_resp(206, wrong, bytes_of(90, 7), True, 1000, 4096, 8192, True)
    show_resp(206, h206, bytes_of(100, 7), True, 999, 4096, 8192, True)
    var cl200 = List[Header]()
    cl200.append(hdr("Content-Length", "200"))
    show_resp(200, cl200, bytes_of(200, 3), True, 200, 4096, 1024, False)
    var cl_huge = List[Header]()
    cl_huge.append(hdr("Content-Length", "50000000"))
    show_resp(200, cl_huge, bytes_of(16, 0), False, 0, 4096, 1024, False)
    show_resp(200, cl200, bytes_of(200, 3), True, 200, 4096, 1024, True)
    var h416 = List[Header]()
    h416.append(hdr("Content-Range", "bytes */512"))
    show_resp(416, h416, List[UInt8](), True, 512, 4096, 8192, False)
    show_resp(412, List[Header](), List[UInt8](), False, 0, 4096, 8192, False)
    show_resp(503, List[Header](), List[UInt8](), False, 0, 4096, 8192, False)

    # Retry-After
    var retry_inputs = List[String]()
    retry_inputs.append("3")
    retry_inputs.append("999999")
    retry_inputs.append("-5")
    retry_inputs.append("Wed, 21 Oct 2025")
    retry_inputs.append(" 7 ")
    retry_inputs.append("")
    for v in retry_inputs:
        var d = parse_retry_after_secs(v, 15)
        print("retry " + (String(d.value()) if d else String("-")))

    # MIME / ext
    var m0 = infer_mime_and_ext(None, None, String("video/quicktime; charset=binary"), String("/a/b"))
    print("mime " + m0[0] + " ext " + m0[1])
    var m1 = infer_mime_and_ext(None, None, None, String("/media/track.m4a"))
    print("mime " + m1[0] + " ext " + m1[1])
    var m2 = infer_mime_and_ext(String("audio/ogg"), String(".OGG"), None, String("/blob/hash"))
    print("mime " + m2[0] + " ext " + m2[1])
    var m3 = infer_mime_and_ext(None, None, None, String("/blob/hash"))
    print("mime " + m3[0] + " ext " + m3[1])
    var m4 = infer_mime_and_ext(None, None, String("audio/x-wav"), String("/x.mp3"))
    print("mime " + m4[0] + " ext " + m4[1])

    # Cache (memory only)
    var cfg = ChunkCacheConfig.default()
    cfg.chunk_size = 64
    cfg.max_memory_bytes = 256
    cfg.max_chunks = 2
    var c = ChunkCache.new(cfg^, String("k"))
    print("ins " + outcome(c.insert(0, bytes_of(64, 1))))
    print("ins " + outcome(c.insert(1, bytes_of(64, 2))))
    var got = c.get(0)
    print("get " + b(Bool(got)))
    print("ins " + outcome(c.insert(2, bytes_of(64, 3))))
    print("ins " + outcome(c.insert(0, bytes_of(64, 4))))
    print("ins " + outcome(c.insert(9, bytes_of(300, 0))))
    print("has " + b(c.contains(0)) + " " + b(c.contains(1)) + " " + b(c.contains(2)))
    var s = c.snapshot_stats()
    print(
        "stats mem="
        + String(s.memory_bytes)
        + " chunks="
        + String(s.memory_chunks)
        + " hits="
        + String(s.memory_hits)
        + " misses="
        + String(s.misses)
        + " evict="
        + String(s.evictions)
        + " inval="
        + String(s.invalidations)
    )
    var miss = c.get(1)
    print("get miss " + b(not Bool(miss)))
    c.invalidate_all()
    print("cleared " + b(c.has_cached_chunks()) + " " + String(c.snapshot_stats().invalidations))
    var bad = ChunkCacheConfig.default()
    bad.chunk_size = 32
    try:
        _ = ChunkCache.new(bad^, String("k"))
        print("cfg ok")
    except e:
        print("cfg err " + e.to_string())


def outcome(o: UInt8) -> String:
    if o == INSERT_INSERTED:
        return "Inserted"
    if o == INSERT_REPLACED:
        return "Replaced"
    return "TooLarge"
