# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/image_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Port status: 14 of 14 upstream tests ported (no threads, no GPU, no notification service).
# The `Notification` builder test uses the builders in model.mojo (step 124.3) and reads the
# private `_avatar`, `_image` and `_expires_after` fields directly.
# The file-fixture test writes raw bytes with `open(path, "w").write_bytes(Span(...))`.
# The private-directory test calls `lstat`, `mkdir`, `chmod`, `symlink` and `rmdir` directly.
from std.ffi import external_call
from std.os import getenv, lstat, mkdir, remove
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_notify.image import *
from rune_notify.model import Notification


def ab(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def ints(vals: List[Int]) -> List[UInt8]:
    var out = List[UInt8](capacity=len(vals))
    for v in vals:
        out.append(UInt8(v))
    return out^


def zeros(n: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=n)
    for _ in range(n):
        out.append(0)
    return out^


def push_be16(mut out: List[UInt8], v: UInt16):
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))


def push_be32(mut out: List[UInt8], v: UInt32):
    out.append(UInt8((v >> 24) & 0xFF))
    out.append(UInt8((v >> 16) & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))


def push_le16(mut out: List[UInt8], v: UInt16):
    out.append(UInt8(v & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))


def push_le32(mut out: List[UInt8], v: UInt32):
    out.append(UInt8(v & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8((v >> 16) & 0xFF))
    out.append(UInt8((v >> 24) & 0xFF))


def be32_at(b: List[UInt8], i: Int) -> UInt32:
    return (UInt32(b[i]) << 24) | (UInt32(b[i + 1]) << 16) | (UInt32(b[i + 2]) << 8) | UInt32(b[i + 3])


def bytes_at_eq(b: List[UInt8], start: Int, pat: List[UInt8]) -> Bool:
    if start + len(pat) > len(b):
        return False
    for i in range(len(pat)):
        if b[start + i] != pat[i]:
            return False
    return True


def png_sig() -> List[UInt8]:
    return ints([137, 80, 78, 71, 13, 10, 26, 10])


def png_header(width: UInt32, height: UInt32) -> List[UInt8]:
    var out = png_sig()
    push_be32(out, 13)
    out.extend(ab("IHDR"))
    push_be32(out, width)
    push_be32(out, height)
    return out^


def jpeg_header(sof_marker: UInt8, width: UInt16, height: UInt16) -> List[UInt8]:
    # SOI, then an APP0 segment (length 4), then 0xFF fill bytes before the SOF segment (length 11).
    var out = ints([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04, 0x00, 0x00, 0xFF, 0xFF])
    out.append(sof_marker)
    out.extend(ints([0x00, 0x0B, 0x08]))
    push_be16(out, height)
    push_be16(out, width)
    out.extend(ints([0x01, 0x01, 0x11, 0x00]))
    return out^


def gif_header(width: UInt16, height: UInt16) -> List[UInt8]:
    var out = ab("GIF89a")
    push_le16(out, width)
    push_le16(out, height)
    return out^


def webp_vp8x_header(width: UInt32, height: UInt32) -> List[UInt8]:
    var out = ab("RIFF")
    push_le32(out, 22)
    out.extend(ab("WEBP"))
    out.extend(ab("VP8X"))
    push_le32(out, 10)
    out.extend(zeros(4))
    var w = width - 1
    var h = height - 1
    out.append(UInt8(w & 0xFF))
    out.append(UInt8((w >> 8) & 0xFF))
    out.append(UInt8((w >> 16) & 0xFF))
    out.append(UInt8(h & 0xFF))
    out.append(UInt8((h >> 8) & 0xFF))
    out.append(UInt8((h >> 16) & 0xFF))
    return out^


def dur_secs(s: UInt64) -> Dur:
    return Dur(s, 0)


def dur_max() -> Dur:
    return Dur(UInt64(18446744073709551615), 999999999)


def some_dur(d: Dur) -> Optional[Dur]:
    return Optional[Dur](d)


def assert_some_fmt(got: Optional[ImageFormat], want: ImageFormat) raises:
    if not got:
        raise Error("expected Some(format), got None")
    assert_true(got.value() == want)


def assert_no_fmt(got: Optional[ImageFormat]) raises:
    if got:
        raise Error("expected None, got Some(format)")


def assert_some_dims(got: Optional[Dims], w: UInt32, h: UInt32) raises:
    if not got:
        raise Error("expected Some(dims), got None")
    assert_equal(got.value().w, w)
    assert_equal(got.value().h, h)


def assert_no_dims(got: Optional[Dims]) raises:
    if got:
        raise Error("expected None, got Some(dims)")


def assert_some_int[T: Equatable & Copyable](got: Optional[T], want: T) raises:
    if not got:
        raise Error("expected Some(value), got None")
    assert_true(got.value() == want)


def assert_none_val[T: Copyable](got: Optional[T]) raises:
    if got:
        raise Error("expected None, got Some(value)")


def assert_none_res(var got: Optional[Resolved]) raises:
    if got:
        raise Error("expected None, got Some(resolved)")
    _ = got^.or_else(Resolved(ImageFormat.Png, List[UInt8]()))


def take_resolved(var got: Optional[Resolved]) raises -> Resolved:
    if not got:
        raise Error("expected Some(resolved), got None")
    return got.take()


def contains_str(items: List[String], s: String) -> Bool:
    for i in items:
        if i == s:
            return True
    return False


def test_mime_and_extension_allowlist_accepts_raster_and_rejects_untrusted() raises:
    assert_some_fmt(format_from_mime("image/png"), ImageFormat.Png)
    assert_some_fmt(format_from_mime(" IMAGE/PNG "), ImageFormat.Png)
    assert_some_fmt(format_from_mime("image/jpeg"), ImageFormat.Jpeg)
    assert_some_fmt(format_from_mime("image/jpg"), ImageFormat.Jpeg)
    assert_some_fmt(format_from_mime("image/gif"), ImageFormat.Gif)
    assert_some_fmt(format_from_mime("image/webp"), ImageFormat.Webp)

    assert_no_fmt(format_from_mime("image/svg+xml"))
    assert_no_fmt(format_from_mime("text/html"))
    assert_no_fmt(format_from_mime("application/octet-stream"))
    assert_no_fmt(format_from_mime(""))

    assert_some_fmt(format_from_extension("PNG"), ImageFormat.Png)
    assert_some_fmt(format_from_extension("jpg"), ImageFormat.Jpeg)
    assert_some_fmt(format_from_extension("JPEG"), ImageFormat.Jpeg)
    assert_some_fmt(format_from_extension("gif"), ImageFormat.Gif)
    assert_some_fmt(format_from_extension("webp"), ImageFormat.Webp)
    assert_no_fmt(format_from_extension("svg"))
    assert_no_fmt(format_from_extension("exe"))
    assert_no_fmt(format_from_extension(""))


def test_local_path_validation_rejects_remote_urls_unc_traversal_and_bad_extensions() raises:
    assert_some_fmt(validate_local_path("/tmp/avatar.png"), ImageFormat.Png)
    assert_some_fmt(validate_local_path("/Users/me/pic.JPEG"), ImageFormat.Jpeg)
    assert_some_fmt(validate_local_path("C:\\Users\\me\\photo.webp"), ImageFormat.Webp)
    assert_some_fmt(validate_local_path("D:/media/anim.gif"), ImageFormat.Gif)

    # Remote URLs and schemes must never be accepted.
    assert_no_fmt(validate_local_path("https://example.com/a.png"))
    assert_no_fmt(validate_local_path("http://127.0.0.1/a.png"))
    assert_no_fmt(validate_local_path("file:///tmp/a.png"))
    assert_no_fmt(validate_local_path("data:image/png;base64,AA=="))
    assert_no_fmt(validate_local_path("javascript:alert(1).png"))

    # UNC shares, relative paths, traversal, control chars, ADS, and disallowed extensions.
    assert_no_fmt(validate_local_path("\\\\evil-server\\share\\a.png"))
    assert_no_fmt(validate_local_path("//evil-server/share/a.png"))
    assert_no_fmt(validate_local_path("relative/avatar.png"))
    assert_no_fmt(validate_local_path("/tmp/../etc/a.png"))
    assert_no_fmt(validate_local_path("C:\\Users\\..\\evil.png"))
    assert_no_fmt(validate_local_path("/tmp/bad\x00name.png"))
    assert_no_fmt(validate_local_path("/tmp/bad\nname.png"))
    assert_no_fmt(validate_local_path("C:\\tmp\\evil.png:ads"))
    assert_no_fmt(validate_local_path("/tmp/vector.svg"))
    assert_no_fmt(validate_local_path("/tmp/noext"))
    assert_no_fmt(validate_local_path(""))


def test_encoded_and_rgba_size_caps_are_enforced() raises:
    assert_no_fmt(validate_encoded("image/png", List[UInt8]()))
    assert_some_fmt(validate_encoded("image/png", ints([1, 2, 3])), ImageFormat.Png)
    assert_no_fmt(validate_encoded("image/svg+xml", ints([1, 2, 3])))

    assert_some_fmt(validate_encoded("image/jpeg", zeros(MAX_IMAGE_BYTES)), ImageFormat.Jpeg)
    assert_no_fmt(validate_encoded("image/jpeg", zeros(MAX_IMAGE_BYTES + 1)))

    assert_none_val(validate_rgba(0, 1, List[UInt8]()))
    assert_none_val(validate_rgba(1, 0, List[UInt8]()))
    assert_none_val(validate_rgba(2, 2, zeros(15)))
    assert_some_int(validate_rgba(2, 2, zeros(16)), 16)
    assert_none_val(validate_rgba(MAX_IMAGE_DIMENSION + 1, 1, List[UInt8]()))
    assert_none_val(validate_rgba(UInt32(4294967295), UInt32(4294967295), List[UInt8]()))


def test_png_encoder_produces_valid_checksums_and_chunks() raises:
    assert_equal(crc32([ab("123456789")]), UInt32(0xCBF43926))
    assert_equal(adler32(ab("Wikipedia")), UInt32(0x11E60398))

    var pixels = ints([255, 0, 0, 255, 0, 255, 0, 255])
    var png = encode_rgba_as_png(2, 1, pixels).value().copy()
    assert_true(bytes_at_eq(png, 0, png_sig()))
    assert_true(bytes_at_eq(png, 12, ab("IHDR")))
    assert_equal(be32_at(png, 16), UInt32(2))
    assert_equal(be32_at(png, 20), UInt32(1))
    assert_equal(Int(png[24]), 8)
    assert_equal(Int(png[25]), 6)
    assert_true(bytes_at_eq(png, len(png) - 8, ab("IEND")))

    var resolved = take_resolved(resolve_in_memory_encoded(image_rgba(2, 1, pixels^)))
    assert_true(resolved.fmt == ImageFormat.Png)
    assert_equal(len(resolved.bytes), len(png))
    assert_true(bytes_at_eq(resolved.bytes, 0, png))


def test_path_to_file_uri_escapes_hostile_characters() raises:
    assert_equal(
        path_to_file_uri("C:\\Users\\Alice\\avatar.png").value(),
        "file:///C:/Users/Alice/avatar.png",
    )
    assert_equal(
        path_to_file_uri("/tmp/my avatar.jpg").value(),
        "file:///tmp/my%20avatar.jpg",
    )
    var hostile = path_to_file_uri("C:\\Users\\A & B\\pic\"1'<>.png").value()
    assert_equal(hostile, "file:///C:/Users/A%20%26%20B/pic%221%27%3C%3E.png")
    assert_true(not ('"' in hostile))
    assert_true(not ("'" in hostile))
    assert_true(not ("&" in hostile))
    assert_true(not ("<" in hostile))
    assert_true(not (">" in hostile))
    assert_none_val(path_to_file_uri("https://evil.example/a.png"))


def test_expiry_clamping_handles_zero_sub_ms_and_overflow() raises:
    var none_ttl = Optional[Dur]()
    var zero_ttl = some_dur(Dur(0, 0))
    assert_none_val(expiry_millis_i32(none_ttl))
    assert_none_val(expiry_millis_i32(zero_ttl))
    assert_some_int(expiry_millis_i32(some_dur(Dur(0, 1))), Int32(1))
    assert_some_int(expiry_millis_i32(some_dur(dur_secs(5))), Int32(5000))
    assert_some_int(expiry_millis_i32(some_dur(dur_max())), Int32(2147483647))

    assert_none_val(expiry_millis_i64(none_ttl))
    assert_none_val(expiry_millis_i64(zero_ttl))
    assert_some_int(expiry_millis_i64(some_dur(Dur(0, 500))), Int64(1))
    assert_some_int(expiry_millis_i64(some_dur(dur_max())), Int64(9223372036854775807))

    assert_some_int(expiry_millis_u32(some_dur(dur_secs(10))), UInt32(10000))
    assert_some_int(expiry_millis_u32(some_dur(dur_max())), UInt32(2147483647))

    assert_none_val(expiry_nanos_i64(none_ttl))
    assert_none_val(expiry_nanos_i64(zero_ttl))
    assert_some_int(expiry_nanos_i64(some_dur(Dur(0, 1))), Int64(1))
    assert_some_int(expiry_nanos_i64(some_dur(dur_max())), Int64(9223372036854775807))

    assert_none_val(expiration_universal_time(1000, none_ttl))
    assert_none_val(expiration_universal_time(1000, zero_ttl))
    assert_some_int(expiration_universal_time(1000, some_dur(dur_secs(2))), Int64(1000 + 20000000))
    assert_some_int(expiration_universal_time(1000, some_dur(Dur(0, 1))), Int64(1001))
    assert_some_int(
        expiration_universal_time(9223372036854775807 - 10, some_dur(dur_secs(10))),
        Int64(9223372036854775807),
    )


def test_encoded_dimension_probe_accepts_valid_and_rejects_oversized_headers() raises:
    # PNG: bounds, generated RGBA PNG, oversized bomb, zero, truncated, mismatched format.
    var valid_png = png_header(MAX_IMAGE_DIMENSION, MAX_IMAGE_DIMENSION)
    assert_some_dims(validate_encoded_dimensions(ImageFormat.Png, valid_png), MAX_IMAGE_DIMENSION, MAX_IMAGE_DIMENSION)
    var encoded_rgba = encode_rgba_as_png(3, 2, zeros(24)).value().copy()
    assert_some_dims(validate_encoded_dimensions(ImageFormat.Png, encoded_rgba), 3, 2)

    var bomb_png = png_header(65535, 65535)
    assert_some_dims(probe_encoded_dimensions(ImageFormat.Png, bomb_png), 65535, 65535)
    assert_no_dims(validate_encoded_dimensions(ImageFormat.Png, bomb_png))
    assert_no_dims(validate_encoded_dimensions(ImageFormat.Png, png_header(MAX_IMAGE_DIMENSION + 1, 1)))
    assert_no_dims(validate_encoded_dimensions(ImageFormat.Png, png_header(1, MAX_IMAGE_DIMENSION + 1)))
    assert_no_dims(validate_encoded_dimensions(ImageFormat.Png, png_header(0, 16)))
    assert_no_dims(validate_encoded_dimensions(ImageFormat.Png, png_sig()))
    assert_no_dims(validate_encoded_dimensions(ImageFormat.Jpeg, valid_png))

    # JPEG: baseline SOF0 (0xC0), progressive SOF2 (0xC2), oversized, zero, SOS before SOF.
    var valid_jpg = jpeg_header(0xC0, 1920, 1080)
    assert_some_dims(validate_encoded_dimensions(ImageFormat.Jpeg, valid_jpg), 1920, 1080)
    var valid_prog_jpg = jpeg_header(0xC2, UInt16(MAX_IMAGE_DIMENSION), 512)
    assert_some_dims(validate_encoded_dimensions(ImageFormat.Jpeg, valid_prog_jpg), MAX_IMAGE_DIMENSION, 512)
    var bomb_jpg = jpeg_header(0xC0, UInt16(MAX_IMAGE_DIMENSION + 1), 64)
    assert_some_dims(probe_encoded_dimensions(ImageFormat.Jpeg, bomb_jpg), MAX_IMAGE_DIMENSION + 1, 64)
    assert_no_dims(validate_encoded_dimensions(ImageFormat.Jpeg, bomb_jpg))
    assert_no_dims(validate_encoded_dimensions(ImageFormat.Jpeg, jpeg_header(0xC2, 64, 5000)))
    assert_no_dims(validate_encoded_dimensions(ImageFormat.Jpeg, jpeg_header(0xC0, 0, 64)))
    assert_no_dims(validate_encoded_dimensions(ImageFormat.Jpeg, ints([0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x02])))

    # GIF and WebP: valid and oversized headers.
    assert_some_dims(validate_encoded_dimensions(ImageFormat.Gif, gif_header(640, 480)), 640, 480)
    assert_no_dims(validate_encoded_dimensions(ImageFormat.Gif, gif_header(5000, 64)))
    assert_some_dims(validate_encoded_dimensions(ImageFormat.Webp, webp_vp8x_header(800, 600)), 800, 600)
    assert_no_dims(validate_encoded_dimensions(ImageFormat.Webp, webp_vp8x_header(10000, 10000)))


def test_expiry_tracker_cancels_and_supersedes_generations() raises:
    var tracker = ExpiryTracker()
    var r1 = tracker.arm_at("a", 1000, dur_secs(30))
    assert_equal(len(r1.expired), 0)
    var r2 = tracker.arm_at("a", 2000, dur_secs(60))
    assert_equal(len(r2.expired), 0)
    assert_true(r1.seq != r2.seq)
    assert_true(not tracker.complete("a", r1.seq))
    assert_true(tracker.complete("a", r2.seq))
    assert_true(not tracker.complete("a", r2.seq))

    var rb = tracker.arm_at("b", 3000, dur_max())
    assert_equal(tracker.len(), 1)
    tracker.cancel("b")
    assert_true(not tracker.complete("b", rb.seq))
    assert_equal(tracker.len(), 0)


def test_expiry_tracker_preserves_over_512_active_timers_and_sweeps_only_expired() raises:
    var tracker = ExpiryTracker()
    var base_ms: UInt64 = 1000
    var total = EXPIRY_TRACKER_MAX + 88

    # Arm more than 512 concurrently active timers; none may be evicted while still live.
    var armed_ids = List[String]()
    var armed_seqs = List[UInt64]()
    for i in range(total):
        var id = "live-" + String(i)
        var r = tracker.arm_at(id, base_ms, dur_secs(60))
        assert_equal(len(r.expired), 0)
        armed_ids.append(id)
        armed_seqs.append(r.seq)
    assert_equal(tracker.len(), total)

    # Every active timer, including the earliest IDs, must still complete cleanly.
    for i in range(total):
        assert_true(tracker.complete(armed_ids[i], armed_seqs[i]))
    assert_equal(tracker.len(), 0)

    # Past-deadline entries are swept once over EXPIRY_TRACKER_MAX, without touching
    # still-live entries or a re-armed ID.
    var short_ids = List[String]()
    var short_seqs = List[UInt64]()
    for i in range(EXPIRY_TRACKER_MAX):
        var id = "short-" + String(i)
        var r = tracker.arm_at(id, base_ms, dur_secs(5))
        assert_equal(len(r.expired), 0)
        short_ids.append(id)
        short_seqs.append(r.seq)
    var long_ids = List[String]()
    var long_seqs = List[UInt64]()
    for i in range(10):
        var id = "long-" + String(i)
        var r = tracker.arm_at(id, base_ms, dur_secs(60))
        assert_equal(len(r.expired), 0)
        long_ids.append(id)
        long_seqs.append(r.seq)

    # Re-arm "short-0" (already past its deadline) at base_ms + 10s. It must not appear in
    # `expired`, while the other 511 overdue entries are swept and the 10 live long timers stay.
    var after_short_ms = base_ms + 10000
    var rr = tracker.arm_at("short-0", after_short_ms, dur_secs(60))
    assert_equal(len(rr.expired), EXPIRY_TRACKER_MAX - 1)
    assert_true(not contains_str(rr.expired, "short-0"))
    assert_equal(tracker.len(), 11)

    # Late callbacks for swept entries must not trigger duplicate removals.
    for i in range(EXPIRY_TRACKER_MAX):
        assert_true(not tracker.complete(short_ids[i], short_seqs[i]))
    # The re-armed entry and all 10 long-lived entries still complete cleanly.
    assert_true(tracker.complete("short-0", rr.seq))
    for i in range(10):
        assert_true(tracker.complete(long_ids[i], long_seqs[i]))
    assert_equal(tracker.len(), 0)


def test_materialize_temp_file_writes_validated_extension_and_reads_back() raises:
    var st = TempFiles()
    var rgba = image_rgba(1, 1, ints([10, 20, 30, 255]))
    var temp_path = materialize_temp_file(rgba, st).value()
    assert_true(temp_path.endswith(".png"))
    var back = take_resolved(read_validated_bytes(image_path(temp_path)))
    assert_true(back.fmt == ImageFormat.Png)
    assert_true(bytes_at_eq(back.bytes, 0, png_sig()))

    assert_equal(resolve_local_file_path(image_path(temp_path), st).value(), temp_path)
    assert_none_val(resolve_local_file_path(image_path("/nonexistent-rune-notify-path/missing.png"), st))


def test_resolve_in_memory_encoded_rejects_oversized_and_truncated_headers() raises:
    assert_none_res(resolve_in_memory_encoded(image_png(png_header(5000, 5000))))
    assert_none_res(resolve_in_memory_encoded(image_png(png_header(MAX_IMAGE_DIMENSION + 1, 1))))
    assert_none_res(resolve_in_memory_encoded(image_png(png_header(0, 16))))
    assert_none_res(resolve_in_memory_encoded(image_png(png_sig())))
    var valid_png = png_header(MAX_IMAGE_DIMENSION, MAX_IMAGE_DIMENSION)
    var ok_png = take_resolved(resolve_in_memory_encoded(image_png(valid_png.copy())))
    assert_true(ok_png.fmt == ImageFormat.Png)
    assert_equal(len(ok_png.bytes), len(valid_png))
    assert_none_res(resolve_in_memory_encoded(image_jpeg(jpeg_header(0xC0, 5000, 16))))
    var valid_jpg = jpeg_header(0xC0, 32, 24)
    var ok_jpg = take_resolved(resolve_in_memory_encoded(image_jpeg(valid_jpg.copy())))
    assert_true(ok_jpg.fmt == ImageFormat.Jpeg)
    assert_equal(len(ok_jpg.bytes), len(valid_jpg))


def test_file_image_helpers_reject_oversized_and_truncated_headers() raises:
    var st = TempFiles()
    var tmp = getenv("TMPDIR")
    if tmp.byte_length() == 0:
        tmp = "/tmp"
    if not tmp.endswith("/"):
        tmp += "/"
    var oversized_png_path = tmp + "rune-notify-test-oversized.png"
    var truncated_png_path = tmp + "rune-notify-test-truncated.png"
    var valid_png_path = tmp + "rune-notify-test-valid.png"
    var oversized_jpg_path = tmp + "rune-notify-test-oversized.jpg"
    var valid_jpg_path = tmp + "rune-notify-test-valid.jpg"

    var oversized_png = png_header(5000, 5000)
    var valid_png = png_header(16, 16)
    var oversized_jpg = jpeg_header(0xC0, 5000, 16)
    var valid_jpg = jpeg_header(0xC0, 32, 24)

    assert_none_res(read_validated_bytes(image_png(oversized_png.copy())))
    assert_none_val(resolve_local_file_path(image_png(oversized_png.copy()), st))
    assert_none_val(materialize_temp_file(image_png(oversized_png.copy()), st))

    with open(oversized_png_path, "w") as f:
        f.write_bytes(Span(oversized_png))
    with open(truncated_png_path, "w") as f:
        f.write_bytes(Span(png_sig()))
    with open(valid_png_path, "w") as f:
        f.write_bytes(Span(valid_png))
    with open(oversized_jpg_path, "w") as f:
        f.write_bytes(Span(oversized_jpg))
    with open(valid_jpg_path, "w") as f:
        f.write_bytes(Span(valid_jpg))

    assert_none_res(read_validated_bytes(image_path(oversized_png_path)))
    assert_none_val(resolve_local_file_path(image_path(oversized_png_path), st))
    assert_none_val(materialize_temp_file(image_path(oversized_png_path), st))
    assert_none_res(read_validated_bytes(image_path(truncated_png_path)))
    assert_none_val(resolve_local_file_path(image_path(truncated_png_path), st))
    assert_none_res(read_validated_bytes(image_path(oversized_jpg_path)))
    assert_none_val(resolve_local_file_path(image_path(oversized_jpg_path), st))

    var vp = take_resolved(read_validated_bytes(image_path(valid_png_path)))
    assert_true(vp.fmt == ImageFormat.Png)
    assert_equal(len(vp.bytes), len(valid_png))
    assert_equal(resolve_local_file_path(image_path(valid_png_path), st).value(), valid_png_path)
    var vj = take_resolved(read_validated_bytes(image_path(valid_jpg_path)))
    assert_true(vj.fmt == ImageFormat.Jpeg)
    assert_equal(resolve_local_file_path(image_path(valid_jpg_path), st).value(), valid_jpg_path)

    var materialized = resolve_local_file_path(image_png(valid_png.copy()), st).value()
    remove(materialized)
    remove(oversized_png_path)
    remove(truncated_png_path)
    remove(valid_png_path)
    remove(oversized_jpg_path)
    remove(valid_jpg_path)


def c_bytes(s: String) -> List[UInt8]:
    """NUL-terminated copy of `s` for passing to C; keep the list alive across the call."""
    var b = s.as_bytes()
    var out = List[UInt8](length=len(b) + 1, fill=0)
    for i in range(len(b)):
        out[i] = b[i]
    return out^


def rmdir_quiet(path: String):
    var c = c_bytes(path)
    _ = external_call["rmdir", Int32, Int](Int(c.unsafe_ptr()))
    _ = len(c)  # keep the buffer alive across the C call


def unlink_quiet(path: String):
    try:
        remove(path)
    except:
        pass


def test_private_temp_dir_uses_unique_non_symlink_directory() raises:
    var tmp = getenv("TMPDIR")
    if tmp.byte_length() == 0:
        tmp = "/tmp"
    if not tmp.endswith("/"):
        tmp += "/"
    var pid = Int(external_call["getpid", Int32]())
    var base = tmp + "rune-notify-dir-test-" + String(pid)
    try:
        mkdir(base, 0o700)
    except:
        pass

    var first = create_private_temp_dir_in(base).value()
    var second = create_private_temp_dir_in(base).value()
    assert_true(first != second)
    var predictable = base + "/rune-notify-img-" + String(pid)
    assert_true(first != predictable)

    var file_path = base + "/not-a-dir"
    with open(file_path, "w") as f:
        f.write_bytes(Span(ab("x")))

    var id = verify_private_dir(first, None).value().copy()
    assert_true(verify_private_dir(first, Optional[DirId](id.copy())).__bool__())
    var wrong = DirId(id.uid, id.dev, id.ino + 1)
    assert_false(verify_private_dir(first, Optional[DirId](wrong.copy())).__bool__())
    assert_false(verify_private_dir(file_path, None).__bool__())

    var victim = base + "/victim"
    mkdir(victim, 0o700)
    var victim_c = c_bytes(victim)
    _ = external_call["chmod", Int32, Int, Int32](Int(victim_c.unsafe_ptr()), 0o755)
    _ = len(victim_c)  # keep the buffer alive across the C call
    assert_false(verify_private_dir(victim, None).__bool__())

    var target_c = c_bytes(victim)
    var link_c = c_bytes(predictable)
    var s = external_call["symlink", Int32, Int, Int](Int(target_c.unsafe_ptr()), Int(link_c.unsafe_ptr()))
    _ = len(target_c) + len(link_c)  # keep the buffers alive across the C call
    assert_equal(Int(s), 0)
    assert_false(verify_private_dir(predictable, None).__bool__())
    var third = create_private_temp_dir_in(base).value()
    assert_true(third != predictable)

    var victim_mode = Int(lstat(victim).st_mode) & 0o777
    assert_equal(victim_mode, 0o755)

    unlink_quiet(predictable)
    rmdir_quiet(first)
    rmdir_quiet(second)
    rmdir_quiet(third)
    unlink_quiet(file_path)
    rmdir_quiet(victim)
    rmdir_quiet(base)


def test_notification_builder_sets_avatar_image_and_expiry_backwards_compatibly() raises:
    var plain = Notification("n-plain", "Title")
    if plain._avatar.__bool__() or plain._image.__bool__() or plain._expires_after.__bool__():
        raise Error("plain notification must have no avatar, image or expiry")

    var rich = (
        Notification("n-rich", "Alice")
        .body("Sent a photo")
        .avatar(image_png(ints([0x89, 80, 78, 71])))
        .image(image_jpeg(ints([0xFF, 0xD8, 0xFF])))
        .expires_after(Dur(30, 0))
    )
    if not rich._avatar.__bool__() or not rich._image.__bool__() or not rich._expires_after.__bool__():
        raise Error("rich notification must have avatar, image and expiry set")
    assert_equal(rich._expires_after.value().secs, UInt64(30))
    assert_equal(rich._expires_after.value().nanos, UInt32(0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
