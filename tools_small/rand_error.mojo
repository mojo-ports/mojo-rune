# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-rand/src/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Error types returned by OS entropy calls and UUID parsing."""

enum EntropyKind(Copyable, ImplicitlyCopyable, Equatable):
    case Unsupported
    case Os
    case Unavailable


@fieldwise_init
struct EntropyError(Copyable, Equatable, Writable):
    """Os(code) carries errno in `code`; other kinds have code 0."""

    var kind: EntropyKind
    var code: Int32

    @staticmethod
    def unsupported() -> Self:
        return Self(EntropyKind.Unsupported, 0)

    @staticmethod
    def os(code: Int32) -> Self:
        return Self(EntropyKind.Os, code)

    @staticmethod
    def unavailable() -> Self:
        return Self(EntropyKind.Unavailable, 0)

    def __eq__(self, other: Self) -> Bool:
        return self.kind == other.kind and self.code == other.code

    def message(self) -> String:
        match self.kind:
            case EntropyKind.Unsupported:
                return "OS entropy source is unsupported on this target"
            case EntropyKind.Os:
                if self.code == 0:
                    return "OS entropy source reported failure"
                return String("OS entropy call failed with error code ", self.code)
            case EntropyKind.Unavailable:
                return "OS entropy source returned an invalid or empty read"

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.message())


enum UuidErrorKind(Copyable, ImplicitlyCopyable, Equatable):
    case InvalidLength
    case InvalidHyphen
    case InvalidHexByte


@fieldwise_init
struct UuidError(Copyable, Equatable, Writable):
    """InvalidLength uses `value` as found length; the others as byte index."""

    var kind: UuidErrorKind
    var value: Int

    @staticmethod
    def invalid_length(found: Int) -> Self:
        return Self(UuidErrorKind.InvalidLength, found)

    @staticmethod
    def invalid_hyphen(index: Int) -> Self:
        return Self(UuidErrorKind.InvalidHyphen, index)

    @staticmethod
    def invalid_hex_byte(index: Int) -> Self:
        return Self(UuidErrorKind.InvalidHexByte, index)

    def __eq__(self, other: Self) -> Bool:
        return self.kind == other.kind and self.value == other.value

    def message(self) -> String:
        match self.kind:
            case UuidErrorKind.InvalidLength:
                return String("invalid UUID byte length: expected 36, found ", self.value)
            case UuidErrorKind.InvalidHyphen:
                return String("expected ASCII '-' separator in UUID at byte offset ", self.value)
            case UuidErrorKind.InvalidHexByte:
                return String("invalid ASCII hex byte in UUID at byte offset ", self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.message())
