# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/element_path.rs
# (the key-segment helpers only: is_unkeyed_segment, is_portal_segment, key_needs_escape,
# decode_key_segment, segment_matches_key, keyed_suffix_matches).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Keyed path segments of an element path, as the field-selection matching reads them.

Path segments are split on `/`. A user key that needs escaping is stored as `#!` plus the key with
`%2F` for `/` and `%25` for `%`. `#<digits>` is an unkeyed index and `#p<digits>` (or `#p`) a
synthetic portal segment; neither decodes to a key."""

comptime ESCAPE_PREFIX = "#!"


def _is_digit(c: UInt8) -> Bool:
    return c >= 48 and c <= 57


def is_unkeyed_segment(seg: String) -> Bool:
    """Whether `seg` is an unkeyed positional segment (`#<digits>`)."""
    var b = seg.as_bytes()
    if len(b) <= 1 or b[0] != 35:
        return False
    for i in range(1, len(b)):
        if not _is_digit(b[i]):
            return False
    return True


def is_portal_segment(seg: String) -> Bool:
    """Whether `seg` is a synthetic inline-portal segment (`#p` or `#p<digits>`)."""
    var b = seg.as_bytes()
    if len(b) < 2 or b[0] != 35 or b[1] != 112:
        return False
    for i in range(2, len(b)):
        if not _is_digit(b[i]):
            return False
    return True


def key_needs_escape(key: String) -> Bool:
    """Whether a user key must be escaped so it cannot alias a separator, an index, a portal or
    the escape prefix itself."""
    var b = key.as_bytes()
    if len(b) == 0:
        return True
    if b[0] == 35 and (
        (len(b) > 1 and b[1] == 33) or is_unkeyed_segment(key) or is_portal_segment(key)
    ):
        return True
    for i in range(len(b)):
        if b[i] == 47:
            return True
    return False


def decode_key_segment(seg: String) -> Optional[String]:
    """Decodes one keyed path segment back to the user's key. None for an unkeyed `#<n>`, a
    portal `#p<n>`, an empty segment, or a segment holding `/`."""
    if seg.byte_length() == 0 or is_unkeyed_segment(seg) or is_portal_segment(seg):
        return None
    var sb = seg.as_bytes()
    for i in range(len(sb)):
        if sb[i] == 47:
            return None
    if not seg.startswith(ESCAPE_PREFIX):
        return seg
    var body = String(seg[byte=2:])
    var bytes = body.as_bytes()
    var has_pct = False
    for i in range(len(bytes)):
        if bytes[i] == 37:
            has_pct = True
            break
    if not has_pct:
        return body
    # Mirrors upstream exactly: a `%` is decoded only when `i + 2 < len`.
    var out = List[UInt8]()
    var i = 0
    while i < len(bytes):
        if bytes[i] == 37 and i + 2 < len(bytes):
            var a = bytes[i + 1]
            var c = bytes[i + 2]
            var replacement: Int = -1
            if a == 50 and c == 70:  # "2F" -> "/"
                replacement = 47
            elif a == 50 and c == 53:  # "25" -> "%"
                replacement = 37
            if replacement >= 0:
                out.append(UInt8(replacement))
                i += 3
                continue
        out.append(bytes[i])
        i += 1
    return String(unsafe_from_utf8=Span(out))


def segment_matches_key(seg: String, key: String) -> Bool:
    """Whether encoded path segment `seg` represents user key `key`."""
    if not key_needs_escape(key):
        return seg == key
    if not seg.startswith(ESCAPE_PREFIX):
        return False
    var decoded = decode_key_segment(seg)
    return Bool(decoded) and decoded.value() == key


def keyed_suffix_matches(path: String, selector: String) -> Bool:
    """Whether `path`'s keyed segments, ignoring unkeyed `#n` indices, end with a contiguous suffix
    of decoded keys whose `/`-join equals `selector`: `slider/knob` matches `form/#2/slider/#0/knob`."""
    if selector.byte_length() == 0:
        return False
    var rest = selector
    var segs = path.split("/")
    var j = len(segs) - 1
    while j >= 0:
        var k = decode_key_segment(String(segs[j]))
        j -= 1
        if not k:
            continue
        var key = k.value()
        var rest_len = rest.byte_length()
        var key_len = key.byte_length()
        if key_len > rest_len or not rest.endswith(key):
            return False
        var head = String(rest[byte=0 : rest_len - key_len])
        if head.byte_length() == 0:
            return True
        if not head.endswith("/"):
            return False
        rest = String(head[byte=0 : head.byte_length() - 1])
    return False
