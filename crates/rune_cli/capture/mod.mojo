# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/capture/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Offline `.runecap` v1 reader helpers and the save-path and terminal-escaping rules of `rune capture`.

This module ports capture/mod.rs: the wire constants, control-character escaping, bounded file reads,
little-endian header fields, count bounds, the `--out` path rule, `parse_header`, `decode_bytes` and
`read_file` (the last two use capture/parse.mojo, capture/sections.mojo and capture/scan.mojo).

Deferred (marked `DEFERRED` below and in the sibling modules):
- `format_inspect_summary` (capture/mod.rs): needs analyze.find_first_bad_frame, which imports this module,
  so it moves with `run_inspect` to a later module.
- `run`, `run_inspect` and `run_save`: `run_save` needs `send_inspect_rpc` (part 144.10). `run_diff` and the
  request / reply handling of `run_save` are in capture/diff.mojo and capture/save.mojo.
- `view` submodule (`run_view`) is in capture/view.mojo; `pack_for_test` / `pack_raw_for_test` (cfg(test) only).

Deviations from Rust:
- `PathBuf` is `String`; relative `--out` joins `$PWD` (Mojo 1.3 has no getcwd); `Result<_, CliError>` is `raises` with `Error(message)`, see args/flags.mojo.
- `Vec<u8>` is `List[UInt8]`; `&[u8; 8]` magic is returned by `runecap_magic()` (Mojo has no byte-array constant).
- `DecodedRunecap` lives here, not in types.mojo (owned by 144.12).
- `read_file_bounded` reads the whole file and then checks the size. Rust streams with `take(limit)`, so it
  never allocates more than `max_bytes + 1`; the Mojo version can allocate the full file size first.
"""

from std.os import getenv
from std.pathlib import Path

from rune_core.blake3.mod import Hasher

from rune_cli.capture.flags import HEADER_FLAGS_KNOWN
from rune_cli.capture.limits import (
    MAX_CAPTURE_ELEMENTS,
    MAX_CAPTURE_FRAMES,
    MAX_SEMANTIC_DELTAS,
    MAX_SEMANTIC_NODES,
    RUNECAP_VERSION,
)
from rune_cli.capture.parse import decode_payload
from rune_cli.capture.types import RunecapHeader, RunecapPayload

comptime RUNECAP_HEADER_LEN: Int = 68
"""Fixed header byte size before the canonical JSON payload."""
comptime MAX_DECODE_BYTES: Int = 16 * 1024 * 1024
"""Default safety limit when reading `.runecap` files (16 MiB)."""
comptime IDLE_GAP_THRESHOLD_MS: Float64 = 500.0
"""Interval threshold (ms) matching `rune::rewind::capture::IDLE_GAP_THRESHOLD_MS`."""

comptime MIN_BYTES_PER_FRAME: Int = 8
comptime MIN_BYTES_PER_ELEMENT: Int = 6
comptime MIN_BYTES_PER_SEMANTIC_NODE: Int = 12
comptime MIN_BYTES_PER_SEMANTIC_DELTA: Int = 12


def runecap_magic() -> List[UInt8]:
    """Eight-byte magic prefix `RUNECAP\\0` (`rune::rewind::capture::RUNECAP_MAGIC`)."""
    return [82, 85, 78, 69, 67, 65, 80, 0]


def _hex_digit(v: Int) -> String:
    return String("0123456789abcdef"[byte=v : v + 1])


def escape_terminal_str(s: String) -> String:
    """Escapes control characters (C0, DEL, C1) so untrusted `.runecap` strings cannot inject
    terminal escape sequences or forge extra summary lines. Matches Rust `char::escape_default`
    for the control set: `\\t`, `\\r`, `\\n` and `\\u{..}` with lowercase hex."""
    var out = String()
    for cp in s.codepoints():
        var v = Int(cp.to_u32())
        var is_control = v < 0x20 or (v >= 0x7F and v <= 0x9F)
        if not is_control:
            out += String(cp)
        elif v == 9:
            out += "\\t"
        elif v == 13:
            out += "\\r"
        elif v == 10:
            out += "\\n"
        else:
            out += "\\u{" + _hex_digit((v >> 4) & 0xF) + _hex_digit(v & 0xF) + "}"
    return out


def read_file_bounded(path: String, max_bytes: Int) raises -> List[UInt8]:
    """Reads at most `max_bytes` from `path`; a larger file is an error (see module note on streaming)."""
    var bytes: List[UInt8]
    try:
        bytes = Path(path).read_bytes()
    except e:
        raise Error("failed to read " + path + ": " + String(e))
    if len(bytes) > max_bytes:
        raise Error(path + " exceeds safety limit of " + String(max_bytes) + " bytes")
    return bytes^


def read_u16_le(bytes: List[UInt8], off: Int) -> UInt16:
    return UInt16(bytes[off]) | (UInt16(bytes[off + 1]) << 8)


def read_u32_le(bytes: List[UInt8], off: Int) -> UInt32:
    return (
        UInt32(bytes[off])
        | (UInt32(bytes[off + 1]) << 8)
        | (UInt32(bytes[off + 2]) << 16)
        | (UInt32(bytes[off + 3]) << 24)
    )


def check_count(
    field: String,
    count: UInt32,
    hard_cap: UInt32,
    payload_len: Int,
    min_bytes_each: Int,
) raises:
    """Rejects a header count above `min(hard_cap, payload_len / min_bytes_each)`."""
    var by_size = payload_len // max(min_bytes_each, 1)
    var bound = min(Int(hard_cap), by_size)
    if Int(count) > bound:
        raise Error(
            ".runecap header " + field + "=" + String(count) + " exceeds bound " + String(bound)
        )


def resolve_save_path(out_path: String) raises -> String:
    """`--out` must end with `.runecap` (case-insensitive); a relative path is joined to the cwd."""
    var name_start = 0
    var b = out_path.as_bytes()
    for i in range(len(b)):
        if b[i] == 47:
            name_start = i + 1
    var dot = -1
    for i in range(name_start, len(b)):
        if b[i] == 46:
            dot = i
    var has_ext = dot > name_start and String(out_path[byte=dot + 1 :]).lower() == "runecap"
    if not has_ext:
        raise Error("`rune capture save --out` path must end with the .runecap extension")
    if out_path.startswith("/"):
        return out_path
    # DEVIATION: std.os has no getcwd in Mojo 1.3; PWD is the shell cwd in normal use.
    return getenv("PWD") + "/" + out_path


def _hex_u16(v: UInt16) -> String:
    """`{:#06x}` for a flag word: `0x` plus four lowercase hex digits."""
    var out = String("0x")
    for shift in range(3, -1, -1):
        out += _hex_digit(Int((v >> UInt16(shift * 4)) & UInt16(0xF)))
    return out


def parse_header(bytes: List[UInt8], max_bytes: Int) raises -> RunecapHeader:
    """Validates a 68-byte `.runecap` v1 header before any payload buffer is allocated."""
    if len(bytes) < RUNECAP_HEADER_LEN:
        raise Error(
            "truncated .runecap header: got "
            + String(len(bytes))
            + " bytes, need "
            + String(RUNECAP_HEADER_LEN)
        )
    var magic = runecap_magic()
    for i in range(8):
        if bytes[i] != magic[i]:
            raise Error("invalid .runecap magic header")
    var version = read_u16_le(bytes, 8)
    if version != RUNECAP_VERSION:
        raise Error(
            "unsupported .runecap version "
            + String(version)
            + " (supported: "
            + String(RUNECAP_VERSION)
            + ")"
        )
    var flags = read_u16_le(bytes, 10)
    var unknown = flags & (HEADER_FLAGS_KNOWN ^ UInt16(0xFFFF))
    if unknown != 0:
        raise Error("unknown .runecap header flag bits: " + _hex_u16(unknown))
    var payload_len = read_u32_le(bytes, 12)
    var frame_count = read_u32_le(bytes, 16)
    var element_count = read_u32_le(bytes, 20)
    var semantic_node_count = read_u32_le(bytes, 24)
    var semantic_delta_count = read_u32_le(bytes, 28)
    var reserved = read_u32_le(bytes, 32)
    if reserved != 0:
        raise Error("non-zero .runecap reserved header field: " + String(reserved))

    var max_payload = max(max_bytes - RUNECAP_HEADER_LEN, 0)
    var payload_usize = Int(payload_len)
    if payload_usize > max_payload:
        raise Error(
            ".runecap payload "
            + String(payload_usize)
            + " bytes exceeds limit "
            + String(max_payload)
        )
    check_count("frame_count", frame_count, MAX_CAPTURE_FRAMES, payload_usize, MIN_BYTES_PER_FRAME)
    check_count(
        "element_count", element_count, MAX_CAPTURE_ELEMENTS, payload_usize, MIN_BYTES_PER_ELEMENT
    )
    check_count(
        "semantic_node_count",
        semantic_node_count,
        MAX_SEMANTIC_NODES,
        payload_usize,
        MIN_BYTES_PER_SEMANTIC_NODE,
    )
    check_count(
        "semantic_delta_count",
        semantic_delta_count,
        MAX_SEMANTIC_DELTAS,
        payload_usize,
        MIN_BYTES_PER_SEMANTIC_DELTA,
    )

    var blake3 = List[UInt8](capacity=32)
    for i in range(32):
        blake3.append(bytes[36 + i])
    return RunecapHeader(
        version,
        flags,
        payload_len,
        frame_count,
        element_count,
        semantic_node_count,
        semantic_delta_count,
        blake3^,
    )


@fieldwise_init
struct DecodedRunecap(Copyable, Movable):
    """Rust `DecodedRunecap` (capture/types.rs): validated header plus bounded payload.

    Defined here rather than in types.mojo, which part 144.12 owns; mod.mojo is its only user so far.
    """

    var header: RunecapHeader
    var payload: RunecapPayload
    var total_bytes: Int


def decode_bytes(bytes: List[UInt8], max_bytes: Int) raises -> DecodedRunecap:
    """Validates a whole `.runecap` buffer: header, BLAKE3 checksum, payload and header/payload counts."""
    if len(bytes) > max_bytes:
        raise Error(".runecap size " + String(len(bytes)) + " bytes exceeds limit " + String(max_bytes))
    var header = parse_header(bytes, max_bytes)
    var payload_len = len(bytes) - RUNECAP_HEADER_LEN
    if payload_len != Int(header.payload_len):
        raise Error(
            ".runecap payload length mismatch: header declares "
            + String(header.payload_len)
            + ", got "
            + String(payload_len)
        )
    var payload_bytes = List[UInt8](capacity=payload_len)
    for i in range(RUNECAP_HEADER_LEN, len(bytes)):
        payload_bytes.append(bytes[i])
    var prefix = List[UInt8](capacity=36)
    for i in range(36):
        prefix.append(bytes[i])
    var hasher = Hasher()
    hasher.update(prefix)
    hasher.update(payload_bytes)
    var digest = hasher.finalize().as_bytes()
    for i in range(32):
        if digest[i] != header.blake3[i]:
            raise Error(".runecap BLAKE3 checksum mismatch")

    var payload = decode_payload(payload_bytes^)

    _check_len("frame_count", header.frame_count, len(payload.frame_rel_ms))
    _check_len("element_count", header.element_count, payload.element_count)
    _check_len("semantic_node_count", header.semantic_node_count, len(payload.semantic.nodes))
    _check_len("semantic_delta_count", header.semantic_delta_count, payload.semantic_delta_count)

    if header.is_truncated() != payload.truncation.truncated:
        raise Error(
            ".runecap header flag truncated="
            + _bool_text(header.is_truncated())
            + " disagrees with payload value "
            + _bool_text(payload.truncation.truncated)
        )
    var payload_strict = payload.privacy.is_strict()
    if header.is_privacy_strict() != payload_strict:
        raise Error(
            ".runecap header flag privacy_strict="
            + _bool_text(header.is_privacy_strict())
            + " disagrees with payload value "
            + _bool_text(payload_strict)
        )
    return DecodedRunecap(header^, payload^, len(bytes))


def _bool_text(b: Bool) -> String:
    if b:
        return "true"
    return "false"


def _check_len(name: String, expected: UInt32, actual: Int) raises:
    """Rust `count_mismatch`: a header count must equal the number of decoded items."""
    if actual != Int(expected):
        raise Error(
            ".runecap "
            + name
            + " mismatch: header declares "
            + String(expected)
            + ", payload has "
            + String(actual)
        )


def read_file(path: String) raises -> DecodedRunecap:
    """Reads and validates a `.runecap` file from disk with the bounded reader."""
    var bytes = read_file_bounded(path, MAX_DECODE_BYTES)
    try:
        return decode_bytes(bytes, MAX_DECODE_BYTES)
    except e:
        raise Error(path + ": " + String(e))


# DEFERRED: pack_for_test / pack_raw_for_test (cfg(test) only, need rune_json Value builders).
# DEFERRED: format_inspect_summary, run, run_inspect, run_save (send_inspect_rpc, part 144.10).
