# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/split/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Typed failure outcomes for lazy code-splitting boundaries (step 129.64).

Rust's `SplitError` enum with data becomes one struct: a kind tag plus the fields each variant uses.
`Fetch` uses `status`, `Stale` uses `expected` and `found`, and the other variants use none of them.
`__str__` and `write_to` both produce the Rust `Display` text. `debug_text()` produces the text that
`#[derive(Debug)]` produces for the same variant. Debug quoting escapes `\\`, `"`, `\n`, `\r` and `\t`
only, which is enough for build identifiers. Other control characters are not escaped.
"""


comptime SPLIT_FETCH: Int8 = 0
comptime SPLIT_COMPILE: Int8 = 1
comptime SPLIT_STALE: Int8 = 2
comptime SPLIT_TIMEOUT: Int8 = 3


def _debug_quote(s: String) -> String:
    var out = String('"')
    for c in s.codepoint_slices():
        if c == "\\":
            out += "\\\\"
        elif c == '"':
            out += '\\"'
        elif c == "\n":
            out += "\\n"
        elif c == "\r":
            out += "\\r"
        elif c == "\t":
            out += "\\t"
        else:
            out += c
    out += '"'
    return out^


struct SplitError(Copyable, Equatable, ImplicitlyCopyable, Writable):
    """Rust `SplitError`: one kind tag, plus the fields of the variant that uses them."""

    var kind: Int8
    var status: UInt16
    var expected: String
    var found: String

    def __init__(out self, kind: Int8, status: UInt16, var expected: String, var found: String):
        self.kind = kind
        self.status = status
        self.expected = expected^
        self.found = found^

    @staticmethod
    def fetch(status: UInt16) -> SplitError:
        """Rust `SplitError::Fetch(status)`: HTTP status, or 0 for a transport error."""
        return SplitError(SPLIT_FETCH, status, String(), String())

    @staticmethod
    def compile() -> SplitError:
        """Rust `SplitError::Compile`."""
        return SplitError(SPLIT_COMPILE, 0, String(), String())

    @staticmethod
    def stale(var expected: String, var found: String) -> SplitError:
        """Rust `SplitError::stale`: build identifiers of the expected and the found chunk."""
        return SplitError(SPLIT_STALE, 0, expected^, found^)

    @staticmethod
    def timeout() -> SplitError:
        """Rust `SplitError::Timeout`."""
        return SplitError(SPLIT_TIMEOUT, 0, String(), String())

    def is_fetch(self) -> Bool:
        return self.kind == SPLIT_FETCH

    def is_compile(self) -> Bool:
        return self.kind == SPLIT_COMPILE

    def is_stale(self) -> Bool:
        return self.kind == SPLIT_STALE

    def is_timeout(self) -> Bool:
        return self.kind == SPLIT_TIMEOUT

    def is_retryable(self) -> Bool:
        """Rust `is_retryable`: Fetch, Compile and Timeout are transient; Stale is not."""
        return self.kind != SPLIT_STALE

    def __eq__(self, other: Self) -> Bool:
        return (
            self.kind == other.kind
            and self.status == other.status
            and self.expected == other.expected
            and self.found == other.found
        )

    def __str__(self) -> String:
        var out = String()
        self.write_to(out)
        return out^

    def write_to(self, mut writer: Some[Writer]):
        """Rust `Display for SplitError`."""
        if self.kind == SPLIT_FETCH:
            if self.status == 0:
                writer.write("failed to fetch split chunk (network error)")
            else:
                writer.write("failed to fetch split chunk (HTTP " + String(self.status) + ")")
        elif self.kind == SPLIT_COMPILE:
            writer.write("failed to compile or instantiate split chunk")
        elif self.kind == SPLIT_STALE:
            writer.write(
                "stale split chunk (expected build `" + self.expected + "`, found `" + self.found + "`)"
            )
        else:
            writer.write("split chunk load timed out")

    def debug_text(self) -> String:
        """Rust `#[derive(Debug)] for SplitError`."""
        if self.kind == SPLIT_FETCH:
            return "Fetch(" + String(self.status) + ")"
        elif self.kind == SPLIT_COMPILE:
            return "Compile"
        elif self.kind == SPLIT_STALE:
            return (
                "Stale { expected: " + _debug_quote(self.expected) + ", found: "
                + _debug_quote(self.found) + " }"
            )
        return "Timeout"
