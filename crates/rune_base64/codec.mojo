# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-base64/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Scalar RFC 4648 codec with strict alphabet, padding, and tail validation."""

enum Alphabet(Copyable, ImplicitlyCopyable):
    case Standard
    case UrlSafe


def encoded_len(bytes_len: Int, padding: Bool) -> Optional[Int]:
    if bytes_len < 0:
        return None
    var remainder = bytes_len % 3
    var tail = 0
    if remainder != 0:
        tail = 4 if padding else remainder + 1
    var groups = bytes_len // 3
    if groups > (0x7FFF_FFFF_FFFF_FFFF - tail) // 4:
        return None
    return groups * 4 + tail


def decoded_len_estimate(encoded_len: Int) -> Int:
    var remainder = encoded_len % 4
    var tail = 0 if remainder == 0 else (2 if remainder == 3 else 1)
    return encoded_len // 4 * 3 + tail


@fieldwise_init
struct Engine(Copyable, ImplicitlyCopyable):
    var alphabet: Alphabet
    var pad: Bool

    def encoded_len(self, size: Int) -> Optional[Int]:
        return encoded_len(size, self.pad)

    def decoded_len_estimate(self, size: Int) -> Int:
        return decoded_len_estimate(size)

    def encode[o: ImmOrigin](self, input: Span[UInt8, o]) -> String:
        var result = String()
        self.encode_string(input, result)
        return result^

    def encode_string[o: ImmOrigin](self, input: Span[UInt8, o], mut output: String):
        var alphabet: String
        match self.alphabet:
            case Alphabet.Standard:
                alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
            case Alphabet.UrlSafe:
                alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
        var chars = alphabet.as_bytes()
        var bits = UInt32(0)
        var pending = 0
        for i in range(len(input)):
            bits = (bits << 8) | UInt32(input[i])
            pending += 8
            while pending >= 6:
                pending -= 6
                var byte = chars[Int((bits >> UInt32(pending)) & 63)]
                output.append(Codepoint(unsafe_unchecked_codepoint=UInt32(byte)))
            bits &= (UInt32(1) << UInt32(pending)) - 1
        if pending != 0:
            var byte = chars[Int((bits << UInt32(6 - pending)) & 63)]
            output.append(Codepoint(unsafe_unchecked_codepoint=UInt32(byte)))
            if self.pad:
                for _ in range(3 - len(input) % 3):
                    output += "="

    def encode_slice[o: ImmOrigin](
        self, input: Span[UInt8, o], mut output: List[UInt8]
    ) raises -> Int:
        var size = self.encoded_len(len(input))
        if not size or size.value() > len(output):
            raise Error("base64 output slice too small")
        var encoded = self.encode(input)
        var bytes = encoded.as_bytes()
        for i in range(len(bytes)):
            output[i] = bytes[i]
        return len(bytes)

    def _digit(self, byte: UInt8) -> Int:
        if 65 <= byte and byte <= 90:
            return Int(byte) - 65
        if 97 <= byte and byte <= 122:
            return Int(byte) - 97 + 26
        if 48 <= byte and byte <= 57:
            return Int(byte) - 48 + 52
        match self.alphabet:
            case Alphabet.Standard:
                if byte == 43:
                    return 62
                if byte == 47:
                    return 63
            case Alphabet.UrlSafe:
                if byte == 45:
                    return 62
                if byte == 95:
                    return 63
        return -1

    def decode[o: ImmOrigin](self, input: Span[UInt8, o]) raises -> List[UInt8]:
        var end = len(input)
        if self.pad and end != 0:
            if end % 4 != 0:
                if end % 4 == 1 and input[end - 1] != 61:
                    raise Error("invalid base64 length")
                raise Error("invalid base64 padding")
            if input[end - 1] == 61:
                end -= 1
                if input[end - 1] == 61:
                    end -= 1
        elif end != 0:
            if input[end - 1] == 61:
                raise Error("invalid base64 padding")
            if end % 4 == 1:
                raise Error("invalid base64 length")
        var result = List[UInt8]()
        var bits = UInt32(0)
        var pending = 0
        for i in range(end):
            var digit = self._digit(input[i])
            if digit < 0:
                raise Error(String("invalid base64 byte at ", i))
            bits = (bits << 6) | UInt32(digit)
            pending += 6
            if pending >= 8:
                pending -= 8
                result.append(UInt8((bits >> UInt32(pending)) & 255))
            bits &= (UInt32(1) << UInt32(pending)) - 1
        if bits != 0:
            raise Error("nonzero base64 trailing bits")
        return result^

    def decode_vec[o: ImmOrigin](self, input: Span[UInt8, o], mut output: List[UInt8]) raises:
        var bytes = self.decode(input)
        for i in range(len(bytes)):
            output.append(bytes[i])

    def decode_slice[o: ImmOrigin](
        self, input: Span[UInt8, o], mut output: List[UInt8]
    ) raises -> Int:
        var bytes = self.decode(input)
        if len(bytes) > len(output):
            raise Error("base64 output slice too small")
        for i in range(len(bytes)):
            output[i] = bytes[i]
        return len(bytes)


comptime STANDARD = Engine(Alphabet.Standard, True)
comptime STANDARD_NO_PAD = Engine(Alphabet.Standard, False)
comptime URL_SAFE = Engine(Alphabet.UrlSafe, True)
comptime URL_SAFE_NO_PAD = Engine(Alphabet.UrlSafe, False)
