# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/transport/tls/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""OS-native TLS support shared by the platform backends (`macos.mojo`, `unix.mojo`).

Deviations from Rust:
- Rust `io::Error` carrying a `TlsError` marker becomes `TlsIoError` (an `IoError` plus a `tls`
  flag), because the rune_http `IoError` stand-in has no payload slot. `is_tls_error` takes an
  `HttpError`; a marked stream error is promoted to `HttpError` kind `Tls` by `tls_io_to_http`
  (Rust keeps it as `Io` with the marker; both answer true to `is_tls_error`).
- `NativeTlsConnector` is not defined here: Rust's `mod.rs` imports the platform backend, which
  would be a cyclic import in Mojo. Each backend defines its own connector over the shared
  `bare_tls_host`.
- `rune_http::TlsConnector::connect` maps `Conn -> Conn`, and a native TLS stream is not a `Conn`;
  the backends therefore expose `handshake(host, Conn) -> NativeStream` and a `connect` of the
  same shape, but do not implement the `TlsConnector` trait.
- `IoErrorKind` has no ConnectionRefused/Reset/Aborted/NotConnected/BrokenPipe/Addr*/Network*
  kinds, so `is_raw_network_io_kind` covers the four kinds that exist (TimedOut, UnexpectedEof,
  Interrupted, WouldBlock).
- The Windows backend is not ported (no Mojo target)."""

from rune_http.http_error import HttpError, HttpErrorKind, IoError, IoErrorKind
from rune_http.http_proxy import parse_ip


@fieldwise_init
struct TlsError(Copyable, Writable):
    """Error marker for post-handshake TLS-layer failures."""

    var msg: String

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.msg)


@fieldwise_init
struct TlsIoError(Copyable, Writable):
    """A stream `IoError` plus whether it is TLS-marked (Rust `io::Error::other(TlsError(..))`)."""

    var err: IoError
    var tls: Bool

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.err.message)


def tls_error(msg: String) -> HttpError:
    return HttpError(HttpErrorKind.Tls, msg)


def is_tls_error(err: HttpError) -> Bool:
    """True when `err` came from the TLS layer rather than raw TCP I/O or a timeout."""
    return err.kind == HttpErrorKind.Tls


def is_tls_io_error(err: TlsIoError) -> Bool:
    return err.tls


def tls_io_to_http(err: TlsIoError) -> HttpError:
    """`io_to_http_error`: marked errors become `Tls`; others keep `From<io::Error>` (TimedOut ->
    Timeout)."""
    if err.tls:
        return tls_error(err.err.message)
    return HttpError.from_io(err.err)


def is_raw_network_io_kind(kind: IoErrorKind) -> Bool:
    return (
        kind == IoErrorKind.TimedOut
        or kind == IoErrorKind.UnexpectedEof
        or kind == IoErrorKind.Interrupted
        or kind == IoErrorKind.WouldBlock
    )


def map_stream_io_err(err: IoError, context: String) -> TlsIoError:
    """Tags non-network post-handshake stream errors as TLS, keeping raw socket and timeout errors
    unchanged."""
    if is_raw_network_io_kind(err.kind):
        return TlsIoError(err.copy(), False)
    return TlsIoError(IoError(IoErrorKind.Other, String(context, ": ", err.message)), True)


def unauthenticated_eof_error(mid_record: Bool) -> IoError:
    """`UnexpectedEof` for transport closure before an authenticated close_notify alert."""
    if mid_record:
        return IoError(IoErrorKind.UnexpectedEof, "EOF inside TLS record")
    return IoError(IoErrorKind.UnexpectedEof, "TLS peer closed without close_notify")


def is_ip_literal(host: String) -> Bool:
    """`host.parse::<IpAddr>().is_ok()`."""
    return Bool(parse_ip(host))


def bare_tls_host(host: String) raises HttpError -> String:
    """The host without IPv6 brackets; an empty host is a TLS error."""
    var bare = host.copy()
    if host.startswith("[") and host.endswith("]") and host.byte_length() >= 2:
        bare = String(host[byte = 1 : host.byte_length() - 1])
    if bare.byte_length() == 0:
        raise tls_error("Empty host for TLS")
    return bare^
