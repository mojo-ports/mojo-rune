# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/push_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Port status: 5 of 5 upstream tests ported in full.
# - base64url_round_trips_and_rejects_malformed_inputs: ported.
# - vapid_public_key_decoding_enforces_uncompressed_p256: ported.
# - support_endpoint_subscription_and_json_escaping: ported.
# - permission_js_error_classification_and_key_matching: ported (Permission codes come from
#   permission.mojo).
# - non_web_targets_report_unsupported_and_catch_callback_panics: ported single-threaded (thread
#   rule): `Arc<Mutex<Option<_>>>` slots are `ArcPointer[Optional[_]]` captured by the closures,
#   and the panicking callback is a closure that raises (the wiki unwinding mapping).
from std.testing import assert_true, assert_equal, TestSuite
from std.memory import ArcPointer
from rune_notify.push import *
from rune_notify.permission import (
    PERMISSION_ALLOWED,
    PERMISSION_DENIED,
    PERMISSION_NOT_DETERMINED,
    PERMISSION_PROVISIONAL,
    PERMISSION_UNAVAILABLE,
)


def ab(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def bytes_eq(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def hex_nibble(c: UInt8) -> UInt8:
    if c >= 48 and c <= 57:
        return c - 48
    if c >= 97 and c <= 102:
        return c - 97 + 10
    return c - 65 + 10


def hex_bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    var b = s.as_bytes()
    var i = 0
    while i + 1 < len(b):
        out.append(hex_nibble(b[i]) * 16 + hex_nibble(b[i + 1]))
        i += 2
    return out^


def p256_uncompressed(x_hex: String, y_hex: String) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(0x04)
    for v in hex_bytes(x_hex):
        out.append(v)
    for v in hex_bytes(y_hex):
        out.append(v)
    return out^


def decode_vapid_fails(s: String) -> Bool:
    try:
        _ = decode_vapid_public_key(s)
        return False
    except e:
        return e.kind == PUSH_FAILED


def decode_b64_fails(s: String) -> Bool:
    try:
        _ = decode_base64url(s)
        return False
    except:
        return True


def validate_fails(s: String) -> Bool:
    try:
        _ = validate_endpoint(s)
        return False
    except:
        return True


def test_base64url_round_trips_and_rejects_malformed_inputs() raises:
    # RFC 4648 section 10 test vectors (unpadded base64url).
    var vectors = List[Tuple[List[UInt8], String]]()
    vectors.append((List[UInt8](), String("")))
    vectors.append((ab("f"), String("Zg")))
    vectors.append((ab("fo"), String("Zm8")))
    vectors.append((ab("foo"), String("Zm9v")))
    vectors.append((ab("foob"), String("Zm9vYg")))
    vectors.append((ab("fooba"), String("Zm9vYmE")))
    vectors.append((ab("foobar"), String("Zm9vYmFy")))
    vectors.append((hex_bytes("fbffbf"), String("-_-_")))
    for v in vectors:
        var raw = v[0].copy()
        var enc = v[1]
        assert_equal(encode_base64url(raw), enc)
        assert_true(bytes_eq(decode_base64url(enc), raw))

    # Canonical trailing padding is accepted and normalized on encode.
    assert_true(bytes_eq(decode_base64url("Zg=="), ab("f")))
    assert_true(bytes_eq(decode_base64url("Zm8="), ab("fo")))

    # Exhaustive lengths 0..=68 round-trip cleanly.
    for n in range(69):
        var data = List[UInt8]()
        for i in range(n):
            data.append(UInt8((i * 37 + 13) % 256))
        var encoded = encode_base64url(data)
        var eb = ab(encoded)
        for c in eb:
            assert_true(c != 43 and c != 47 and c != 61)  # no '+', '/', '='
        assert_true(bytes_eq(decode_base64url(encoded), data))

    var bad = List[String]()
    for s in ["=", "==", "====", "A", "Zg=", "Zg===", "Zm9v=", "A=AA", "ab+c", "ab/c", "ab c", "AB", "AAB"]:
        bad.append(String(s))
    for s in bad:
        assert_true(decode_b64_fails(s))


def test_vapid_public_key_decoding_enforces_uncompressed_p256() raises:
    # Official NIST P-256 base point G, 2G, and -G = (Gx, p - Gy).
    var gx = "6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296"
    var gy = "4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5"
    var g2x = "7cf27b188d034f7e8a52380304b51ac3c08969e277f21b35a60b48fc47669978"
    var g2y = "07775510db8ed040293d9ac69f7430dbba7dade63ce982299e04b79d227873d1"
    var neg_gy = "b01cbd1c01e58065711814b583f061e9d431cca994cea1313449bf97c840ae0a"
    var p_hex = "ffffffff00000001000000000000000000000000ffffffffffffffffffffffff"
    var key = p256_uncompressed(gx, gy)
    var unpadded = encode_base64url(key)
    assert_equal(unpadded.byte_length(), 87)
    assert_true(bytes_eq(decode_vapid_public_key(unpadded), key))
    assert_true(bytes_eq(decode_vapid_public_key(unpadded + "="), key))
    assert_true(
        bytes_eq(
            decode_vapid_public_key(encode_base64url(p256_uncompressed(g2x, g2y))),
            p256_uncompressed(g2x, g2y),
        )
    )
    assert_true(
        bytes_eq(
            decode_vapid_public_key(encode_base64url(p256_uncompressed(gx, neg_gy))),
            p256_uncompressed(gx, neg_gy),
        )
    )

    assert_true(decode_vapid_fails(""))
    var short = List[UInt8]()
    for i in range(64):
        short.append(key[i])
    assert_true(decode_vapid_fails(encode_base64url(short)))
    var too_long = key.copy()
    too_long.append(0x99)
    assert_true(decode_vapid_fails(encode_base64url(too_long)))

    for bad_prefix in [0x00, 0x02, 0x03, 0xFF]:
        var bad = key.copy()
        bad[0] = UInt8(bad_prefix)
        assert_true(decode_vapid_fails(encode_base64url(bad)))

    # Off-curve point (Gy + 1), synthetic non-curve bytes, x >= p, y >= p, and (0, 0).
    var off_curve = key.copy()
    off_curve[64] = off_curve[64] + 1
    var synthetic = List[UInt8]()
    synthetic.append(0x04)
    for i in range(64):
        synthetic.append(UInt8((i * 7 + 1) % 256))
    var zero = List[UInt8]()
    zero.append(0x04)
    for _ in range(64):
        zero.append(0)
    var invalid = List[List[UInt8]]()
    invalid.append(off_curve.copy())
    invalid.append(synthetic.copy())
    invalid.append(p256_uncompressed(p_hex, gy))
    invalid.append(p256_uncompressed(gx, p_hex))
    invalid.append(zero.copy())
    for inv in invalid:
        assert_true(decode_vapid_fails(encode_base64url(inv)))
    assert_true(decode_vapid_fails("not+valid"))


def test_support_endpoint_subscription_and_json_escaping() raises:
    assert_true(is_push_supported(True, Optional[Bool](True), True, True, True))
    assert_true(not is_push_supported(False, Optional[Bool](True), True, True, True))
    assert_true(not is_push_supported(True, Optional[Bool](False), True, True, True))
    assert_true(not is_push_supported(True, None, True, True, True))
    assert_true(not is_push_supported(True, Optional[Bool](True), False, True, True))
    assert_true(not is_push_supported(True, Optional[Bool](True), True, False, True))
    assert_true(not is_push_supported(True, Optional[Bool](True), True, True, False))

    var ep = "https://fcm.googleapis.com/fcm/send/abc-123"
    var good = List[String]()
    for s in [
        ep,
        "https://push.example.com:8443/v1?k=1",
        "https://[::1]/push",
        "https://[::1]:443/push",
        "https://[2001:db8::1]/push",
        "HTTPS://EXAMPLE.COM:443",
        "https://example.com/push?a=@b",
    ]:
        good.append(String(s))
    for g in good:
        assert_equal(validate_endpoint(g), g)

    var bad = List[String]()
    for s in [
        "",
        "http://example.com/push",
        "javascript:alert(1)",
        "https://",
        "https:///x",
        "https:///path",
        "https://?q=1",
        "https://#frag",
        "https://:443/path",
        "https://@/push",
        "https://user:pass@example.com/push",
        "https://example.com:/push",
        "https://example.com:0/push",
        "https://example.com:65536/push",
        "https://example.com:abc/push",
        "https://example.com:+443/push",
        "https://[]/push",
        "https://[::1/push",
        "https://[::1]foo/push",
        "https://[::1]:/push",
        "https://[invalid]/push",
        "https://[:::]/push",
        "https://::1/push",
        "https://ex.com/\n",
        "https://ex.com/ a",
    ]:
        bad.append(String(s))
    for b in bad:
        assert_true(validate_fails(b))

    # Normalizes padded JSON keys and falls back to raw key bytes when JSON keys are missing or
    # not base64url.
    var sub = build_subscription(
        Optional[String](ep),
        Optional[String]("Zm8="),
        Optional[String]("legacy+key"),
        List[UInt8](),
        ab("foobar"),
    )
    assert_true(sub == PushSubscription(ep, "Zm8", "Zm9vYmFy"))
    assert_true(decode_fails_build(None, "Zm8", "Zm8", List[UInt8](), List[UInt8]()))
    assert_true(decode_fails_build(Optional[String](ep), "", "Zm8", List[UInt8](), List[UInt8]()))
    assert_true(decode_fails_build(Optional[String](ep), "Zm8", None, List[UInt8](), List[UInt8]()))

    var tricky = PushSubscription(
        "https://example.com/a\"b\\c\nd",
        "key_1",
        "auth-2" + String(chr(1)),
    )
    assert_equal(
        tricky.to_json(),
        "{\"endpoint\":\"https://example.com/a\\\"b\\\\c\\nd\",\"keys\":{\"p256dh\":\"key_1\",\"auth\":\"auth-2\\u0001\"}}",
    )


def decode_fails_build(
    endpoint: Optional[String],
    p256dh_json: Optional[String],
    auth_json: Optional[String],
    p256dh_bytes: List[UInt8],
    auth_bytes: List[UInt8],
) -> Bool:
    try:
        _ = build_subscription(endpoint, p256dh_json, auth_json, p256dh_bytes, auth_bytes)
        return False
    except e:
        return e.kind == PUSH_FAILED


def test_js_error_classification_and_key_matching() raises:
    classify_permission_for_push(PERMISSION_ALLOWED)
    classify_permission_for_push(PERMISSION_PROVISIONAL)
    var denied_ok = False
    try:
        classify_permission_for_push(PERMISSION_DENIED)
    except e:
        denied_ok = e == PushError(PUSH_DENIED, "")
    assert_true(denied_ok)
    var dismissed_ok = False
    try:
        classify_permission_for_push(PERMISSION_NOT_DETERMINED)
    except e:
        dismissed_ok = e == PushError(PUSH_DISMISSED, "")
    assert_true(dismissed_ok)
    var unavailable_unsupported = False
    try:
        classify_permission_for_push(PERMISSION_UNAVAILABLE)
    except e:
        unavailable_unsupported = e.is_unsupported()
    assert_true(unavailable_unsupported)

    var denied = classify_js_subscribe_error(
        Optional[String]("NotAllowedError"), Optional[String]("blocked")
    )
    assert_true(denied == PushError(PUSH_DENIED, ""))

    var unsupported = classify_js_subscribe_error(
        Optional[String]("NotSupportedError"), Optional[String]("off")
    )
    assert_true(unsupported.is_unsupported())

    var failed = classify_js_subscribe_error(
        Optional[String]("AbortError"), Optional[String]("network")
    )
    assert_true(failed == PushError(PUSH_FAILED, "AbortError: network"))
    assert_equal(format_js_error(None, None), "unknown browser error")
    assert_equal(PushError(PUSH_DENIED, "").display(), "Web Push permission denied")
    assert_equal(
        PushError(PUSH_DISMISSED, "").display(), "Web Push permission prompt dismissed"
    )

    var k1 = List[UInt8]()
    var k2 = List[UInt8]()
    for _ in range(65):
        k1.append(0x04)
        k2.append(0x04)
    k1[1] = 1
    k2[1] = 2
    assert_true(keys_match(True, k1.copy(), k1.copy()))
    assert_true(not keys_match(True, k2.copy(), k1.copy()))
    assert_true(not keys_match(False, List[UInt8](), k1.copy()))


def test_non_web_targets_report_unsupported_and_catch_callback_panics() raises:
    assert_true(not push_supported())

    var sub_res = ArcPointer[Optional[PushResult[PushSubscription]]](None)
    var sub_slot = sub_res

    def on_sub(r: PushResult[PushSubscription]) raises {var sub_slot} -> None:
        sub_slot[] = Optional[PushResult[PushSubscription]](r.copy())

    subscribe_push("invalid", on_sub)
    assert_true(sub_res[].value().unwrap_err().is_unsupported())

    var cur_res = ArcPointer[Optional[PushResult[Optional[PushSubscription]]]](None)
    var cur_slot = cur_res

    def on_cur(r: PushResult[Optional[PushSubscription]]) raises {var cur_slot} -> None:
        cur_slot[] = Optional[PushResult[Optional[PushSubscription]]](r.copy())

    current_push_subscription(on_cur)
    assert_true(cur_res[].value().unwrap_err().is_unsupported())

    var unsub_res = ArcPointer[Optional[PushResult[Bool]]](None)
    var unsub_slot = unsub_res

    def on_unsub(r: PushResult[Bool]) raises {var unsub_slot} -> None:
        unsub_slot[] = Optional[PushResult[Bool]](r.copy())

    unsubscribe_push(on_unsub)
    assert_true(unsub_res[].value().unwrap_err().is_unsupported())

    def panics(r: PushResult[PushSubscription]) raises -> None:
        raise Error("callback panic must be caught")

    subscribe_push("invalid", panics)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
