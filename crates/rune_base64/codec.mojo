# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-base64/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Scalar RFC 4648 codec with strict alphabet, padding, and tail validation.

Errors are raised as `Error` whose text is the Rust `DecodeError` variant:
`InvalidByte(offset,byte)`, `InvalidLength(len)`, `InvalidLastSymbol(offset,byte)`,
`InvalidPadding`, `OutputSliceTooSmall`, `OutOfMemory`. Lengths are `Int` (signed 64-bit), not `usize`.
"""

enum Alphabet(Copyable, ImplicitlyCopyable):
    case Standard
    case UrlSafe

    def __eq__(self, other: Alphabet) -> Bool:
        return self.is_url_safe() == other.is_url_safe()

    def is_url_safe(self) -> Bool:
        match self:
            case Alphabet.Standard:
                return False
            case Alphabet.UrlSafe:
                return True


def _err_invalid_byte(offset: Int, byte: UInt8) -> Error:
    return Error(String("InvalidByte(", offset, ",", Int(byte), ")"))


def _err_invalid_length(length: Int) -> Error:
    return Error(String("InvalidLength(", length, ")"))


def _err_invalid_last_symbol(offset: Int, byte: UInt8) -> Error:
    return Error(String("InvalidLastSymbol(", offset, ",", Int(byte), ")"))


def _err_invalid_padding() -> Error:
    return Error("InvalidPadding")


def _err_output_too_small() -> Error:
    return Error("OutputSliceTooSmall")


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

    def __eq__(self, other: Engine) -> Bool:
        return self.alphabet == other.alphabet and self.pad == other.pad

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
            raise _err_output_too_small()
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
        var layout = _inspect_layout(input, self.pad)
        var data_len = layout[0]
        var result = List[UInt8](capacity=layout[1])
        var bits = UInt32(0)
        var pending = 0
        for i in range(data_len):
            var digit = self._digit(input[i])
            if digit < 0:
                raise _err_invalid_byte(i, input[i])
            bits = (bits << 6) | UInt32(digit)
            pending += 6
            if pending >= 8:
                pending -= 8
                result.append(UInt8((bits >> UInt32(pending)) & 255))
            bits &= (UInt32(1) << UInt32(pending)) - 1
        if bits != 0:
            raise _err_invalid_last_symbol(data_len - 1, input[data_len - 1])
        return result^

    def decode_vec[o: ImmOrigin](self, input: Span[UInt8, o], mut output: List[UInt8]) raises:
        var bytes = self.decode(input)
        for i in range(len(bytes)):
            output.append(bytes[i])

    def decode_slice[o: ImmOrigin](
        self, input: Span[UInt8, o], mut output: List[UInt8]
    ) raises -> Int:
        # Rust checks the output size before validating the data bytes.
        var layout = _inspect_layout(input, self.pad)
        if layout[1] > len(output):
            raise _err_output_too_small()
        var bytes = self.decode(input)
        for i in range(len(bytes)):
            output[i] = bytes[i]
        return len(bytes)


def _inspect_layout[o: ImmOrigin](input: Span[UInt8, o], pad: Bool) raises -> Tuple[Int, Int]:
    """Validates length and trailing padding in O(1): (data_len_without_pad, decoded_len)."""
    var len_ = len(input)
    if len_ == 0:
        return (0, 0)
    if pad:
        var rem = len_ % 4
        if rem != 0:
            if rem == 1 and input[len_ - 1] != 61:
                raise _err_invalid_length(len_)
            raise _err_invalid_padding()
        var pad_count = 0
        if input[len_ - 1] == 61:
            pad_count = 2 if input[len_ - 2] == 61 else 1
        return (len_ - pad_count, (len_ // 4) * 3 - pad_count)
    if input[len_ - 1] == 61:
        raise _err_invalid_padding()
    var extra = 0
    var rem = len_ % 4
    if rem == 1:
        raise _err_invalid_length(len_)
    elif rem == 2:
        extra = 1
    elif rem == 3:
        extra = 2
    return (len_, (len_ // 4) * 3 + extra)


comptime STANDARD = Engine(Alphabet.Standard, True)
comptime STANDARD_NO_PAD = Engine(Alphabet.Standard, False)
comptime URL_SAFE = Engine(Alphabet.UrlSafe, True)
comptime URL_SAFE_NO_PAD = Engine(Alphabet.UrlSafe, False)
