# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/xml/entity.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded decoding of XML references in SVG attribute values and text."""

comptime MAX_ENTITY_NAME_LEN = 256
comptime MAX_ENTITY_DEPTH = 10
comptime MAX_ENTITY_REFS_PER_SITE = 255


struct XmlEntityTable:
    var _indices: Dict[String, Int]
    var _values: List[String]

    def __init__(out self):
        self._indices = Dict[String, Int]()
        self._values = List[String]()

    def declare(mut self, var name: String, var value: String):
        """Record an internal declaration. The first value for a name wins."""
        if name in self._indices:
            return
        self._indices[name^] = len(self._values)
        self._values.append(value^)


@fieldwise_init
struct _Frame(Copyable, ImplicitlyCopyable):
    var entity: Int  # -1 denotes the original text.
    var offset: Int


def _predefined(name: String) -> UInt32:
    if name == "amp":
        return 38
    if name == "lt":
        return 60
    if name == "gt":
        return 62
    if name == "quot":
        return 34
    if name == "apos":
        return 39
    return 0


def _decode_char_ref[o: ImmOrigin](body: Span[UInt8, o]) raises -> UInt32:
    if not body:
        raise Error("SVG: empty numeric character reference")
    var start = 0
    var radix = 10
    if body[0] == 120 or body[0] == 88:
        start = 1
        radix = 16
    if len(body) - start == 0 or len(body) - start > 8:
        raise Error("SVG: invalid numeric character reference")
    # Rust's unsigned radix parser accepts a single leading plus.
    if body[start] == 43:
        start += 1
        if start == len(body):
            raise Error("SVG: invalid numeric character reference")
    var code: UInt32 = 0
    for i in range(start, len(body)):
        var byte = body[i]
        var lower = byte | 32
        var digit = -1
        if 48 <= byte and byte <= 57:
            digit = Int(byte) - 48
        elif 97 <= lower and lower <= 102:
            digit = Int(lower) - 97 + 10
        if digit < 0 or digit >= radix:
            raise Error("SVG: invalid numeric character reference")
        code = code * UInt32(radix) + UInt32(digit)
    if code == 0 or code > 0x10FFFF or (0xD800 <= code and code <= 0xDFFF):
        raise Error("SVG: invalid Unicode code point in character reference")
    return code


def _find_byte[o: ImmOrigin](bytes: Span[UInt8, o], start: Int, needle: UInt8) -> Int:
    for i in range(start, len(bytes)):
        if bytes[i] == needle:
            return i
    return len(bytes)


def _decode_frame(
    source: String,
    frame: _Frame,
    entities: XmlEntityTable,
    max_bytes: UInt,
    mut expanded_bytes: UInt,
    mut refs_used: Int,
    mut frames: List[_Frame],
    mut output: String,
) raises:
    var bytes = source.as_bytes()
    var pos = frame.offset
    while pos < len(bytes):
        var amp = _find_byte(bytes, pos, 38)
        if amp > pos:
            # Both ends are ASCII delimiter boundaries or the end of valid UTF-8.
            output += String(unsafe_from_utf8=bytes[pos:amp])
        if amp == len(bytes):
            return
        var end = _find_byte(bytes, amp + 1, 59)
        if end == len(bytes):
            raise Error("SVG: unterminated XML entity reference")
        if end == amp + 1:
            raise Error("SVG: empty XML entity reference")
        pos = end + 1
        if bytes[amp + 1] == 35:
            var code = _decode_char_ref(bytes[amp + 2:end])
            output.append(Codepoint(unsafe_unchecked_codepoint=code))
            continue
        if end - amp - 1 > MAX_ENTITY_NAME_LEN:
            raise Error("SVG: XML entity name exceeds maximum length")
        var name = String(unsafe_from_utf8=bytes[amp + 1:end])
        var predefined = _predefined(name)
        if predefined:
            output.append(Codepoint(unsafe_unchecked_codepoint=predefined))
            continue
        var entity = entities._indices.get(name)
        if not entity:
            raise Error("SVG: unknown XML entity reference")
        if len(frames) >= MAX_ENTITY_DEPTH or refs_used >= MAX_ENTITY_REFS_PER_SITE:
            raise Error("SVG exceeds maximum entity expansion depth")
        var index = entity.value()
        var value_size = UInt(entities._values[index].byte_length())
        expanded_bytes += min(value_size, UInt.max - expanded_bytes)
        var output_size = UInt(output.byte_length())
        if expanded_bytes > max_bytes or output_size + min(value_size, UInt.max - output_size) > max_bytes:
            raise Error("SVG exceeds maximum expanded byte budget")
        refs_used += 1
        frames.append(_Frame(frame.entity, pos))
        frames.append(_Frame(index, 0))
        return


def decode_xml_text(
    raw: String, entities: XmlEntityTable, max_bytes: UInt, mut expanded_bytes: UInt
) raises -> String:
    """Decode references and charge custom replacement bytes to the caller's budget."""
    var first_amp = _find_byte(raw.as_bytes(), 0, 38)
    if first_amp == raw.byte_length():
        return raw.copy()
    var output = String(unsafe_from_utf8=raw.as_bytes()[:first_amp])
    var frames = List[_Frame]()
    frames.append(_Frame(-1, first_amp))
    var refs_used = 0
    while frames:
        var frame = frames.pop()
        if frame.entity == -1:
            _decode_frame(raw, frame, entities, max_bytes, expanded_bytes, refs_used, frames, output)
        else:
            _decode_frame(entities._values[frame.entity], frame, entities, max_bytes, expanded_bytes, refs_used, frames, output)
    return output^
