# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def _digit_value(byte: UInt8, radix: UInt32) -> Int:
    if byte >= UInt8(48) and byte <= UInt8(57):
        var digit = Int(byte) - 48
        return digit if UInt32(digit) < radix else -1
    if byte >= UInt8(65) and byte <= UInt8(70):
        var digit = Int(byte) - 55
        return digit if UInt32(digit) < radix else -1
    if byte >= UInt8(97) and byte <= UInt8(102):
        var digit = Int(byte) - 87
        return digit if UInt32(digit) < radix else -1
    return -1


def _numeric_entity_value(entity: String, start: Int, radix: UInt32) -> Optional[UInt32]:
    var bytes = entity.as_bytes()
    if start >= len(bytes):
        return None
    var value = UInt32(0)
    for i in range(start, len(bytes)):
        var digit = _digit_value(bytes[i], radix)
        if digit < 0:
            return None
        if value > UInt32(0x10FFFF) // radix:
            return None
        value = value * radix + UInt32(digit)
    if value > UInt32(0x10FFFF) or (value >= UInt32(0xD800) and value <= UInt32(0xDFFF)):
        return None
    return Optional[UInt32](value)


def _decode_xml_entity(entity: String) -> Optional[UInt32]:
    if entity == "amp":
        return Optional[UInt32](UInt32(38))
    if entity == "lt":
        return Optional[UInt32](UInt32(60))
    if entity == "gt":
        return Optional[UInt32](UInt32(62))
    if entity == "quot":
        return Optional[UInt32](UInt32(34))
    if entity == "apos":
        return Optional[UInt32](UInt32(39))
    var bytes = entity.as_bytes()
    if len(bytes) > 1 and bytes[0] == UInt8(35):
        if len(bytes) > 2 and (bytes[1] == UInt8(120) or bytes[1] == UInt8(88)):
            return _numeric_entity_value(entity, 2, UInt32(16))
        return _numeric_entity_value(entity, 1, UInt32(10))
    return None


def unescape_android_xml_entities(input: String) -> String:
    """Decode the Android font XML entities used by the upstream lightweight parser."""
    var bytes = input.as_bytes()
    var out = String()
    var cursor = 0
    while cursor < len(bytes):
        var amp = cursor
        while amp < len(bytes) and bytes[amp] != UInt8(38):
            amp += 1
        if amp >= len(bytes):
            out += String(input[byte=cursor:])
            break
        out += String(input[byte=cursor:amp])
        var semi = amp + 1
        while semi < len(bytes) and bytes[semi] != UInt8(59):
            semi += 1
        if semi < len(bytes):
            var decoded = _decode_xml_entity(String(input[byte=amp + 1:semi]))
            if decoded:
                out += chr(Int(decoded.value()))
                cursor = semi + 1
                continue
        out += "&"
        cursor = amp + 1
    return out^
