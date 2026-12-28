# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/catalog/spans.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of the six inline tests of upstream catalog/spans.rs."""

from std.testing import TestSuite, assert_true, assert_equal

from rune_i18n.catalog.spans import (
    BlobBuilder,
    Messages,
    MISSING_U16,
    MISSING_U32,
    PACKED_U16_MAGIC,
    PACKED_U32_MAGIC,
    SPAN_BLOCK_KEYS,
    U32_MISSING_BIT,
    blob,
    validate_spans,
    read_u32_le,
    push_u32_le,
    push_u16_le,
)


def some(s: String) -> Optional[String]:
    return Optional[String](s)


def same(a: Optional[String], b: Optional[String]) -> Bool:
    if a and b:
        return a.value() == b.value()
    return not a and not b


def magic_of(spans: List[UInt8]) -> Int:
    var m = read_u32_le(spans, 0)
    if not m:
        return -1
    return m.value()


def write_u32(mut buf: List[UInt8], offset: Int, value: Int):
    for shift in range(4):
        buf[offset + shift] = UInt8((value >> (8 * shift)) & 0xFF)


def write_u16(mut buf: List[UInt8], offset: Int, value: Int):
    buf[offset] = UInt8(value & 0xFF)
    buf[offset + 1] = UInt8((value >> 8) & 0xFF)


def legacy_entry(start: Int, length: Int) -> List[UInt8]:
    var out = List[UInt8]()
    push_u32_le(out, start)
    push_u32_le(out, length)
    return out^


def concat(a: List[UInt8], b: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8]()
    for x in a:
        out.append(x)
    for y in b:
        out.append(y)
    return out^


def build_from(items: List[Optional[String]]) -> Tuple[String, List[UInt8]]:
    var builder = BlobBuilder.new()
    for item in items:
        if item:
            builder.push(item.value())
        else:
            builder.push_missing()
    return builder.finish()


def validates(text: String, spans: List[UInt8], key_count: Int) -> Bool:
    try:
        validate_spans(text, spans, key_count)
        return True
    except:
        return False


def rejects(text: String, spans: List[UInt8], key_count: Int) -> Bool:
    return not validates(text, spans, key_count)


def test_round_trip_block_boundaries_and_tiny_legacy_fallback() raises:
    var samples = List[String]()
    samples.append("hi")
    samples.append("")
    samples.append("caf\u00e9")
    samples.append("\u65e5\u672c\u8a9e")
    samples.append("\u0645\u0631\u062d\u0628\u0627")
    samples.append("\U0001F680\U0001F30D")
    samples.append("\u2066LTR\u2069")
    for count in [0, 1, 2, 3, 31, 32, 33, 64, 65, 100]:
        var items = List[Optional[String]]()
        for i in range(count):
            if i % 5 == 2:
                items.append(None)
            else:
                items.append(some(samples[i % len(samples)]))
        var built = build_from(items)
        var text = built[0]
        var spans = built[1].copy()
        assert_true(validates(text, spans, count), "validate count=" + String(count))
        if count == 0:
            assert_true(len(spans) == 0)
        elif count <= 2:
            assert_equal(len(spans), count * 8)
            assert_true(magic_of(spans) != PACKED_U16_MAGIC)
        else:
            var blocks = (count + SPAN_BLOCK_KEYS - 1) // SPAN_BLOCK_KEYS
            assert_equal(magic_of(spans), PACKED_U16_MAGIC)
            assert_equal(len(spans), 8 + blocks * 4 + count * 2)
            assert_true(len(spans) < count * 8)
        var messages = Messages.new(text.copy(), spans.copy())
        for i in range(count):
            var expected = items[i]
            assert_true(same(messages.get(i), expected), "count=" + String(count) + " key=" + String(i))
            var expected_iso = Optional[String]()
            if expected:
                expected_iso = some("\u2066" + expected.value() + "\u2069")
            assert_true(same(messages.get_isolated(i), expected_iso), "isolated count=" + String(count))
        assert_true(messages.get(count) == None)
        assert_true(messages.get(1 << 62) == None)


def test_blob_isolates_missing_keys_and_handles_all_missing_and_empty_blocks() raises:
    var builder = BlobBuilder.new()
    for i in range(65):
        if i == 0:
            builder.push("")
        elif i == 64:
            builder.push("tail")
        else:
            builder.push_missing()
    var built = builder.finish()
    var text = built[0]
    var spans = built[1].copy()
    assert_equal(text, "tail")
    assert_equal(magic_of(spans), PACKED_U16_MAGIC)
    assert_true(validates(text, spans, 65))
    var messages = Messages.new(text.copy(), spans.copy())
    assert_true(same(messages.get(0), some("")))
    for i in range(1, 64):
        assert_true(messages.get(i) == None)
    assert_true(same(messages.get(64), some("tail")))

    var message = Dict[String, String]()
    message["a"] = "ok"
    var isolate = Dict[String, String]()
    isolate["b"] = "Save."
    var keys = List[String]()
    keys.append("a")
    keys.append("b")
    keys.append("c")
    keys.append("d")
    var iso = blob(keys, message, isolate)
    assert_equal(magic_of(iso[1]), PACKED_U16_MAGIC)
    assert_true(validates(iso[0], iso[1], 4))
    var iso_msgs = Messages.new(iso[0].copy(), iso[1].copy())
    assert_true(same(iso_msgs.get(0), some("ok")))
    assert_true(same(iso_msgs.get(1), some("\u2066Save.\u2069")))
    assert_true(iso_msgs.get(2) == None)
    assert_true(iso_msgs.get(3) == None)

    var none_items = List[Optional[String]]()
    none_items.append(None)
    none_items.append(None)
    none_items.append(None)
    var all_none = build_from(none_items)
    assert_true(len(all_none[0].as_bytes()) == 0)
    assert_equal(magic_of(all_none[1]), PACKED_U16_MAGIC)
    assert_true(validates(all_none[0], all_none[1], 3))
    var none_msgs = Messages.new(all_none[0].copy(), all_none[1].copy())
    assert_true(none_msgs.get(0) == None)
    assert_true(none_msgs.get(2) == None)


def test_u16_to_u32_threshold_at_65534_and_65535() raises:
    var max_u16 = String("a") * (MISSING_U16 - 1)
    assert_equal(max_u16.byte_length(), 65534)
    var items16 = List[Optional[String]]()
    items16.append(some(max_u16))
    items16.append(None)
    items16.append(some(""))
    items16.append(some("end"))
    var b16 = build_from(items16)
    assert_equal(magic_of(b16[1]), PACKED_U16_MAGIC)
    assert_true(validates(b16[0], b16[1], 4))
    var m16 = Messages.new(b16[0].copy(), b16[1].copy())
    assert_equal(m16.get(0).value().byte_length(), 65534)
    assert_true(m16.get(1) == None)
    assert_true(same(m16.get(2), some("")))
    assert_true(same(m16.get(3), some("end")))

    var min_u32 = String("b") * MISSING_U16
    assert_equal(min_u32.byte_length(), 65535)
    # N = 3: packed u32 is 8 + 16 = 24 bytes, equal to legacy 24 bytes, so legacy is emitted.
    var items_small = List[Optional[String]]()
    items_small.append(some(min_u32))
    items_small.append(None)
    items_small.append(some("z"))
    var small = build_from(items_small)
    assert_equal(len(small[1]), 24)
    assert_true(magic_of(small[1]) != PACKED_U32_MAGIC)
    assert_true(validates(small[0], small[1], 3))

    # N = 4: packed u32 is 8 + 20 = 28 bytes, below legacy 32 bytes.
    var items32 = List[Optional[String]]()
    items32.append(some(min_u32))
    items32.append(None)
    items32.append(some(""))
    items32.append(some("end"))
    var b32 = build_from(items32)
    assert_equal(magic_of(b32[1]), PACKED_U32_MAGIC)
    assert_equal(len(b32[1]), 28)
    assert_true(validates(b32[0], b32[1], 4))
    var m32 = Messages.new(b32[0].copy(), b32[1].copy())
    assert_equal(m32.get(0).value().byte_length(), 65535)
    assert_true(m32.get(1) == None)
    assert_true(same(m32.get(2), some("")))
    assert_true(same(m32.get(3), some("end")))
    assert_true(m32.get(4) == None)
    assert_true(same(m32.get_isolated(3), some("\u2066end\u2069")))
    assert_true(m32.get_isolated(1) == None)


def test_legacy_format_remains_compatible_including_missing_first_key() raises:
    var legacy = concat(
        concat(legacy_entry(MISSING_U32, 0), legacy_entry(0, 5)),
        concat(legacy_entry(5, 0), legacy_entry(5, 6)),
    )
    var text = String("hello\u65e5\u672c")
    assert_equal(magic_of(legacy), MISSING_U32)
    assert_true(validates(text, legacy, 4))
    var messages = Messages.new(text.copy(), legacy.copy())
    assert_true(messages.get(0) == None)
    assert_true(same(messages.get(1), some("hello")))
    assert_true(same(messages.get(2), some("")))
    assert_true(same(messages.get(3), some("\u65e5\u672c")))
    assert_true(messages.get(4) == None)


def bytes3() -> List[UInt8]:
    var out = List[UInt8]()
    out.append(0)
    out.append(0)
    out.append(0)
    return out^


def make_u32(entries: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    push_u32_le(out, PACKED_U32_MAGIC)
    push_u32_le(out, len(entries) - 1)
    for entry in entries:
        push_u32_le(out, entry)
    return out^


def test_validate_spans_rejects_malformed_packed_and_legacy_inputs() raises:
    var items = List[Optional[String]]()
    items.append(some("ab"))
    items.append(some("cd"))
    items.append(some("ef"))
    var b16 = build_from(items)
    var t16 = b16[0].copy()
    var s16 = b16[1].copy()
    assert_true(validates(t16, s16, 3))
    assert_true(rejects(t16, s16, 2))
    assert_true(rejects(t16, s16, 4))
    for cut in [4, 7, 8, len(s16) - 1]:
        var part = List[UInt8]()
        for i in range(cut):
            part.append(s16[i])
        assert_true(rejects(t16, part, 3), "cut=" + String(cut))
    var oversized = s16.copy()
    oversized.append(0)
    assert_true(rejects(t16, oversized, 3))

    # Zero-key and overflowing header counts are rejected.
    var zero_u16 = legacy_entry(PACKED_U16_MAGIC, 0)
    assert_true(rejects("", zero_u16, 0))
    var zero_u32 = List[UInt8]()
    push_u32_le(zero_u32, PACKED_U32_MAGIC)
    push_u32_le(zero_u32, 0)
    push_u32_le(zero_u32, 0)
    assert_true(rejects("", zero_u32, 0))
    var max_u16_hdr = legacy_entry(PACKED_U16_MAGIC, 4294967295)
    assert_true(rejects("", max_u16_hdr, 1))
    var max_u32_hdr = legacy_entry(PACKED_U32_MAGIC, 4294967295)
    assert_true(rejects("", max_u32_hdr, 1))

    # Bad block checkpoints (block 0 and block 1).
    var bad_cp0 = s16.copy()
    write_u32(bad_cp0, 8, 2)
    assert_true(rejects(t16, bad_cp0, 3))
    var many = List[Optional[String]]()
    for _ in range(33):
        many.append(some("x"))
    var bm = build_from(many)
    var bad_cp1 = bm[1].copy()
    write_u32(bad_cp1, 12, 31)
    assert_true(rejects(bm[0], bad_cp1, 33))

    # Span past text end, and a non-UTF-8 char boundary in packed u16.
    var past_end = s16.copy()
    write_u16(past_end, 16, 3)
    assert_true(rejects(t16, past_end, 3))
    var bad_utf8 = s16.copy()
    write_u16(bad_utf8, 12, 1)
    write_u16(bad_utf8, 14, 1)
    write_u16(bad_utf8, 16, 0)
    assert_true(rejects("\u00e9", bad_utf8, 3))

    # A truncated magic header never panics on lookup.
    var trunc = List[UInt8]()
    push_u32_le(trunc, PACKED_U16_MAGIC)
    assert_true(Messages.new("hi", trunc.copy()).get(0) == None)
    # A legacy magic-prefix without a matching packed layout, and short tables, fail.
    assert_true(rejects("", legacy_entry(PACKED_U16_MAGIC, 0), 1))
    assert_true(rejects("hi", bytes3(), 1))

    var valid_u32 = make_u32([0, 2, 2 + U32_MISSING_BIT, 2, 4])
    assert_true(validates("abcd", valid_u32, 4))
    assert_true(rejects("abcd", valid_u32, 3))
    var truncated_u32 = List[UInt8]()
    for i in range(len(valid_u32) - 1):
        truncated_u32.append(valid_u32[i])
    assert_true(rejects("abcd", truncated_u32, 4))
    var decreasing = make_u32([0, 3, 2, 2, 4])
    assert_true(rejects("abcd", decreasing, 4))
    assert_true(Messages.new("abcd", decreasing.copy()).get(1) == None)
    assert_true(rejects("abcd", make_u32([0, 1 + U32_MISSING_BIT, 2, 2, 4]), 4))
    assert_true(rejects("abcd", make_u32([0, 1, 2, 3, 4 + U32_MISSING_BIT]), 4))
    assert_true(rejects("abcd", make_u32([0, 1, 2, 3, 5]), 4))
    assert_true(rejects("\u00e9\u00e9", make_u32([0, 1, 2, 2, 4]), 4))


def test_exact_size_for_4294_keys() raises:
    var items = List[Optional[String]]()
    for i in range(4294):
        if i % 10 == 0:
            items.append(None)
        else:
            items.append(some("ok"))
    var built = build_from(items)
    var text = built[0].copy()
    var spans = built[1].copy()
    assert_equal(magic_of(spans), PACKED_U16_MAGIC)
    assert_equal(len(spans), 9136)
    assert_equal(4294 * 8 - len(spans), 25216)
    assert_true(validates(text, spans, 4294))
    var msgs = Messages.new(text.copy(), spans.copy())
    assert_true(msgs.get(0) == None)
    assert_true(same(msgs.get(1), some("ok")))
    assert_true(same(msgs.get(4293), some("ok")))
    assert_true(msgs.get(4294) == None)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
