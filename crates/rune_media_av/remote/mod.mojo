# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/remote/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Remote HTTP `Range` streaming: shared error type (step 154.13 scope).

Deviations: Rust `RemoteError` enum variants become one `RemoteError` struct with a `kind` tag
(the Rust variant name) and the payload fields the variant carries; `to_string()` reproduces the
Rust `Display` text. `into_io_error` is not ported (no `std::io` analogue in this port). The
`pub use` re-exports of submodules owned by later parts (fetch, probe, stream, url, prefetch,
state) are not declared here yet; they arrive with their own parts.
"""


struct RemoteError(Copyable, Movable, Writable):
    """Rust `RemoteError`. `kind` is the Rust variant name.

    Payload mapping: `msg` for String-carrying variants and `Offline.reason`; `expected` / `actual`
    text for `ValidatorMismatch`; `n_actual` / `n_limit` for `PayloadTooLarge` (`actual`/`limit`)
    and `SizeMismatch` (`expected`/`actual` as numbers), with `n_limit` holding the expected size
    for `SizeMismatch`; `n_actual` holds `offline_elapsed_ms` for `Offline`; `status` for
    `HttpStatus`.
    """

    var kind: String
    var msg: String
    var expected: String
    var actual: String
    var n_actual: UInt64
    var n_limit: UInt64
    var status: UInt16

    def __init__(out self, kind: String, msg: String):
        self.kind = kind
        self.msg = msg
        self.expected = String()
        self.actual = String()
        self.n_actual = 0
        self.n_limit = 0
        self.status = 0

    def write_to[W: Writer](self, mut writer: W):
        writer.write(self.to_string())

    def to_string(self) -> String:
        """Rust `Display for RemoteError`."""
        if self.kind == "InvalidUrl":
            return "invalid remote media URL: " + self.msg
        if self.kind == "BlockedHost":
            return "remote host blocked by URL policy: " + self.msg
        if self.kind == "RedirectRejected":
            return "remote redirect rejected: " + self.msg
        if self.kind == "InvalidHeader":
            return "invalid HTTP header: " + self.msg
        if self.kind == "InvalidConfig":
            return "invalid remote stream configuration: " + self.msg
        if self.kind == "InvalidRange":
            return "invalid HTTP byte range: " + self.msg
        if self.kind == "PayloadTooLarge":
            return (
                "remote response too large ("
                + String(self.n_actual)
                + " bytes exceeds "
                + String(self.n_limit)
                + "-byte limit)"
            )
        if self.kind == "ValidatorMismatch":
            return (
                "remote resource changed mid-stream (expected "
                + self.expected
                + ", got "
                + self.actual
                + ")"
            )
        if self.kind == "SizeMismatch":
            return (
                "remote stream size changed (expected "
                + String(self.n_limit)
                + " bytes, got "
                + String(self.n_actual)
                + ")"
            )
        if self.kind == "RangeUnsupported":
            return "HTTP byte ranges unsupported: " + self.msg
        if self.kind == "HttpStatus":
            return "remote server returned HTTP " + String(self.status)
        if self.kind == "Offline":
            return (
                "remote stream offline after "
                + String(self.n_actual)
                + "ms: "
                + self.msg
            )
        if self.kind == "Transport":
            return "remote transport error: " + self.msg
        if self.kind == "Cancelled":
            return "remote media stream cancelled"
        return "remote disk cache error: " + self.msg


def invalid_url(msg: String) -> RemoteError:
    return RemoteError("InvalidUrl", msg)


def blocked_host(msg: String) -> RemoteError:
    return RemoteError("BlockedHost", msg)


def invalid_header(msg: String) -> RemoteError:
    return RemoteError("InvalidHeader", msg)


def invalid_config(msg: String) -> RemoteError:
    return RemoteError("InvalidConfig", msg)


def invalid_range(msg: String) -> RemoteError:
    return RemoteError("InvalidRange", msg)


def range_unsupported(msg: String) -> RemoteError:
    return RemoteError("RangeUnsupported", msg)


def payload_too_large(actual: UInt64, limit: UInt64) -> RemoteError:
    var e = RemoteError("PayloadTooLarge", String())
    e.n_actual = actual
    e.n_limit = limit
    return e^


def validator_mismatch(expected: String, actual: String) -> RemoteError:
    var e = RemoteError("ValidatorMismatch", String())
    e.expected = expected
    e.actual = actual
    return e^


def size_mismatch(expected: UInt64, actual: UInt64) -> RemoteError:
    var e = RemoteError("SizeMismatch", String())
    e.n_limit = expected
    e.n_actual = actual
    return e^


def http_status(status: UInt16) -> RemoteError:
    var e = RemoteError("HttpStatus", String())
    e.status = status
    return e^


def cancelled() -> RemoteError:
    return RemoteError("Cancelled", String())
