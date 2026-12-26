# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-http/src/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Error types returned by rune-http (and the io-error stand-in used by the Read trait)."""


enum IoErrorKind(Copyable, ImplicitlyCopyable, Equatable):
    case Interrupted
    case WouldBlock
    case TimedOut
    case UnexpectedEof
    case InvalidData
    case OutOfMemory
    case Other


@fieldwise_init
struct IoError(Copyable, Writable):
    """Stand-in for std::io::Error (kind + message)."""

    var kind: IoErrorKind
    var message: String

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.message)


enum HttpErrorKind(Copyable, ImplicitlyCopyable, Equatable):
    case Dns
    case Connect
    case Timeout
    case Tls
    case Io
    case InvalidUrl
    case InvalidHeader
    case InvalidResponse
    case TooManyHeaders
    case HeaderTooLarge
    case ProxyFailed
    case Redirect


struct HttpError(Copyable, Writable):
    """kind plus payload: msg (string variants and Io), count/max (TooManyHeaders), size/max
    (HeaderTooLarge), status/location (Redirect; has_location tells Option)."""

    var kind: HttpErrorKind
    var msg: String
    var count: Int
    var max: Int
    var status: Int
    var has_location: Bool
    var io_kind: IoErrorKind

    def __init__(out self, kind: HttpErrorKind, msg: String):
        self.kind = kind
        self.msg = msg
        self.count = 0
        self.max = 0
        self.status = 0
        self.has_location = False
        self.io_kind = IoErrorKind.Other

    @staticmethod
    def too_many_headers(count: Int, max: Int) -> Self:
        var e = Self(HttpErrorKind.TooManyHeaders, String())
        e.count = count
        e.max = max
        return e^

    @staticmethod
    def header_too_large(size: Int, max: Int) -> Self:
        var e = Self(HttpErrorKind.HeaderTooLarge, String())
        e.count = size
        e.max = max
        return e^

    @staticmethod
    def redirect(status: Int, location: Optional[String]) -> Self:
        var e = Self(HttpErrorKind.Redirect, String())
        e.status = status
        if location:
            e.has_location = True
            e.msg = location.value()
        return e^

    @staticmethod
    def from_io(err: IoError) -> Self:
        """From<io::Error>: TimedOut becomes Timeout."""
        if err.kind == IoErrorKind.TimedOut:
            return Self(HttpErrorKind.Timeout, err.message)
        var e = Self(HttpErrorKind.Io, err.message)
        e.io_kind = err.kind
        return e^

    @staticmethod
    def invalid_url(msg: String) -> Self:
        return Self(HttpErrorKind.InvalidUrl, msg)

    @staticmethod
    def invalid_header(msg: String) -> Self:
        return Self(HttpErrorKind.InvalidHeader, msg)

    @staticmethod
    def invalid_response(msg: String) -> Self:
        return Self(HttpErrorKind.InvalidResponse, msg)

    @staticmethod
    def proxy_failed(msg: String) -> Self:
        return Self(HttpErrorKind.ProxyFailed, msg)

    def is_timeout(self) -> Bool:
        if self.kind == HttpErrorKind.Timeout:
            return True
        return self.kind == HttpErrorKind.Io and self.io_kind == IoErrorKind.TimedOut

    def is_tls(self) -> Bool:
        return self.kind == HttpErrorKind.Tls

    def message(self) -> String:
        match self.kind:
            case HttpErrorKind.Dns:
                return String("DNS resolution failed: ", self.msg)
            case HttpErrorKind.Connect:
                return String("TCP connect failed: ", self.msg)
            case HttpErrorKind.Timeout:
                return String("HTTP timeout: ", self.msg)
            case HttpErrorKind.Tls:
                return String("TLS error: ", self.msg)
            case HttpErrorKind.Io:
                return String("I/O error: ", self.msg)
            case HttpErrorKind.InvalidUrl:
                return String("invalid URL: ", self.msg)
            case HttpErrorKind.InvalidHeader:
                return String("invalid header: ", self.msg)
            case HttpErrorKind.InvalidResponse:
                return String("invalid HTTP response: ", self.msg)
            case HttpErrorKind.TooManyHeaders:
                return String("too many headers (", self.count, ", limit ", self.max, ")")
            case HttpErrorKind.HeaderTooLarge:
                return String("header block too large (", self.count, " bytes, limit ", self.max, " bytes)")
            case HttpErrorKind.ProxyFailed:
                return String("HTTP proxy failed: ", self.msg)
            case HttpErrorKind.Redirect:
                if self.has_location:
                    return String("HTTP redirect ", self.status, " to ", self.msg)
                return String("HTTP redirect ", self.status)

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.message())
