# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/errors.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Error values for the direct libxcb X11 client (connect, parse, connection).

Deviations from Rust (partial port: connect path and setup parse so far; see ROADMAP step 122):
- Rust `ParseError` / `ConnectError` / `ConnectionError` enums are kept as `comptime` Int32 codes
  inside `Error` messages. `raise` carries the Rust `Display` text, so callers match on the text
  prefix (`is_parse_error`) where Rust matched the variant.
- Rust `io::Error` payloads become the errno text in the message."""

from std.collections import Optional

comptime PARSE_INSUFFICIENT_DATA = "insufficient X11 wire data"
comptime PARSE_INVALID_VALUE = "invalid X11 wire value"
comptime PARSE_CONVERSION_FAILED = "X11 integer conversion failed"

comptime CONNECT_LIBXCB_NOT_FOUND = "libxcb.so.1 not available"
comptime CONNECT_INVALID_DISPLAY_NAME = "invalid X11 display name"
comptime CONNECT_INVALID_SCREEN = "X11 default screen missing"


def parse_error(what: StringLiteral) -> Error:
    """Parse error with the Rust `ParseError` Display text."""
    return Error("X11 wire parse error: " + String(what))


def connect_failed(code: Int32) -> Error:
    return Error("xcb_connect failed (error " + String(code) + ")")


def setup_parse_failed(what: StringLiteral) -> Error:
    return Error("X11 setup parse failed: " + String(what))


# --- Protocol errors (errors.rs ErrorKind / X11Error / ReplyError) ---

comptime ERROR_KIND_REQUEST: UInt8 = 1
comptime ERROR_KIND_VALUE: UInt8 = 2
comptime ERROR_KIND_WINDOW: UInt8 = 3
comptime ERROR_KIND_PIXMAP: UInt8 = 4
comptime ERROR_KIND_ATOM: UInt8 = 5
comptime ERROR_KIND_CURSOR: UInt8 = 6
comptime ERROR_KIND_FONT: UInt8 = 7
comptime ERROR_KIND_MATCH: UInt8 = 8
comptime ERROR_KIND_DRAWABLE: UInt8 = 9
comptime ERROR_KIND_ACCESS: UInt8 = 10
comptime ERROR_KIND_ALLOC: UInt8 = 11
comptime ERROR_KIND_COLORMAP: UInt8 = 12
comptime ERROR_KIND_GCONTEXT: UInt8 = 13
comptime ERROR_KIND_ID_CHOICE: UInt8 = 14
comptime ERROR_KIND_NAME: UInt8 = 15
comptime ERROR_KIND_LENGTH: UInt8 = 16
comptime ERROR_KIND_IMPLEMENTATION: UInt8 = 17
comptime ERROR_KIND_SHM_BAD_SEG: UInt8 = 255
comptime ERROR_KIND_UNKNOWN: UInt8 = 254


def error_kind_from_wire(error_code: UInt8, shm_first_error: Optional[UInt8]) -> UInt8:
    """Rust `ErrorKind::from_wire`. Codes 1..17 map to their kinds; the MIT-SHM base code maps to
    `ERROR_KIND_SHM_BAD_SEG`; anything else is `ERROR_KIND_UNKNOWN` (the raw code stays in `error_code`)."""
    if shm_first_error:
        if error_code == shm_first_error.value():
            return ERROR_KIND_SHM_BAD_SEG
    if error_code >= 1 and error_code <= 17:
        return error_code
    return ERROR_KIND_UNKNOWN


@fieldwise_init
struct X11Error(Copyable, ImplicitlyCopyable):
    """Decoded X11 protocol error packet (Rust `X11Error`). `error_kind` is an `ERROR_KIND_*` code."""

    var error_kind: UInt8
    var error_code: UInt8
    var sequence: UInt16
    var bad_value: UInt32
    var minor_opcode: UInt16
    var major_opcode: UInt8


def x11_error_text(e: X11Error) -> String:
    """Rust `Display` for `X11Error`."""
    return (
        "X11 error kind "
        + String(e.error_kind)
        + " (code="
        + String(e.error_code)
        + ", major="
        + String(e.major_opcode)
        + ", minor="
        + String(e.minor_opcode)
        + ", seq="
        + String(e.sequence)
        + ", resource="
        + String(e.bad_value)
        + ")"
    )


def connection_closed() -> Error:
    return Error("X11 connection closed")
