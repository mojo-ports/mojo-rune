# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/src/percent.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bytewise WHATWG percent encoding and forgiving percent decoding."""


@fieldwise_init
struct AsciiSet(Copyable, ImplicitlyCopyable):
    var mask: SIMD[DType.uint32, 4]

    def add(self, byte: UInt8) -> AsciiSet:
        var result = self.mask
        if byte < 128:
            result[Int(byte >> 5)] |= UInt32(1) << UInt32(byte & 31)
        return AsciiSet(result)

    def remove(self, byte: UInt8) -> AsciiSet:
        var result = self.mask
        if byte < 128:
            result[Int(byte >> 5)] &= ~(UInt32(1) << UInt32(byte & 31))
        return AsciiSet(result)

    def should_percent_encode(self, byte: UInt8) -> Bool:
        if byte >= 128:
            return True
        return (self.mask[Int(byte >> 5)] & (UInt32(1) << UInt32(byte & 31))) != 0


comptime CONTROLS = AsciiSet(SIMD[DType.uint32, 4](0xFFFF_FFFF, 0, 0, 0x8000_0000))
comptime FRAGMENT = CONTROLS.add(32).add(34).add(60).add(62).add(96)
comptime QUERY = CONTROLS.add(32).add(34).add(35).add(60).add(62)
comptime SPECIAL_QUERY = QUERY.add(39)
comptime PATH = QUERY.add(63).add(94).add(96).add(123).add(125)
comptime PATH_SEGMENT = PATH.add(47).add(37)
comptime SPECIAL_PATH_SEGMENT = PATH_SEGMENT.add(92)
comptime USERINFO = PATH.add(47).add(58).add(59).add(61).add(64).add(91).add(92).add(93).add(124)
comptime COMPONENT = USERINFO.add(36).add(37).add(38).add(43).add(44)
comptime APPLICATION_WWW_FORM_URLENCODED = COMPONENT.add(33).add(39).add(40).add(41).add(126)
comptime NON_ALPHANUMERIC = AsciiSet(SIMD[DType.uint32, 4](0xFFFF_FFFF, 0xFC00_FFFF, 0xF800_0001, 0xF800_0001))
comptime UNRESERVED = NON_ALPHANUMERIC.remove(45).remove(46).remove(95).remove(126)


def _append_byte(mut output: String, byte: UInt8):
    output.append(Codepoint(unsafe_unchecked_codepoint=UInt32(byte)))


def _append_encoded(mut output: String, byte: UInt8):
    var hex = "0123456789ABCDEF".as_bytes()
    output += "%"
    _append_byte(output, hex[Int(byte >> 4)])
    _append_byte(output, hex[Int(byte & 15)])


def percent_encode_byte(byte: UInt8) -> String:
    var output = String()
    _append_encoded(output, byte)
    return output^


def percent_encode[o: ImmOrigin](input: Span[UInt8, o], ascii_set: AsciiSet) -> String:
    var output = String()
    for i in range(len(input)):
        var byte = input[i]
        if ascii_set.should_percent_encode(byte):
            _append_encoded(output, byte)
        else:
            _append_byte(output, byte)
    return output^


def utf8_percent_encode(input: String, ascii_set: AsciiSet) -> String:
    return percent_encode(input.as_bytes(), ascii_set)


def _hex(byte: UInt8) -> Int:
    if 48 <= byte and byte <= 57:
        return Int(byte) - 48
    var lower = byte | 32
    if 97 <= lower and lower <= 102:
        return Int(lower) - 97 + 10
    return -1


def percent_decode[o: ImmOrigin](input: Span[UInt8, o]) -> List[UInt8]:
    var output = List[UInt8]()
    var i = 0
    while i < len(input):
        if input[i] == 37 and len(input) - i >= 3:
            var high = _hex(input[i + 1])
            var low = _hex(input[i + 2])
            if high >= 0 and low >= 0:
                output.append(UInt8(high * 16 + low))
                i += 3
                continue
        output.append(input[i])
        i += 1
    return output^


def percent_decode_str(input: String) -> List[UInt8]:
    return percent_decode(input.as_bytes())
