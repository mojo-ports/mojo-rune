# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/remote/protocol.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""HTTP `Range` / `Content-Range` / `ETag` / `Last-Modified` / `Retry-After` protocol parsing and
strict response validation (RFC 9110).

Deviations: Rust `&[(String, String)]` header lists become `List[Header]`; `Option<T>` becomes
`Optional[T]` (or a `has_*` flag plus value where the Rust field is a plain struct member);
`Duration` arguments and results are whole seconds in `UInt64` (the Rust code only ever builds
`Duration::from_secs`); Rust `Vec<u8>` bodies are `List[UInt8]`. ASCII case folding uses
`String.lower()` / `String.upper()`, which agree with Rust `to_ascii_lowercase` for ASCII input.
"""

from rune_media_av.remote.mod import (
    RemoteError,
    invalid_range,
    payload_too_large,
    range_unsupported,
    size_mismatch,
    validator_mismatch,
    http_status,
)

comptime U64_MAX: UInt64 = 0xFFFFFFFFFFFFFFFF


@fieldwise_init
struct Header(Copyable, Movable, ImplicitlyCopyable):
    """One HTTP response header `(name, value)`."""

    var name: String
    var value: String


# ---------------------------------------------------------------------------
# String helpers (ASCII whitespace and byte-level parsing, as in Rust std)
# ---------------------------------------------------------------------------


def _is_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 13 or b == 11 or b == 12


def _sub(s: String, start: Int, end: Int) -> String:
    var bs = s.as_bytes()
    var out = List[UInt8]()
    for i in range(start, end):
        out.append(bs[i])
    return String(unsafe_from_utf8=out)


def trim(s: String) -> String:
    """Rust `str::trim` (ASCII whitespace)."""
    var bs = s.as_bytes()
    var a = 0
    var b = len(bs)
    while a < b and _is_ws(bs[a]):
        a += 1
    while b > a and _is_ws(bs[b - 1]):
        b -= 1
    return _sub(s, a, b)


def _eq_ic(a: String, b: String) -> Bool:
    """Rust `eq_ignore_ascii_case`."""
    return a.lower() == b.lower()


def _split_once(s: String, sep: UInt8) -> Tuple[Bool, String, String]:
    """Rust `split_once` on a single ASCII byte. Returns (found, left, right)."""
    var bs = s.as_bytes()
    for i in range(len(bs)):
        if bs[i] == sep:
            return (True, _sub(s, 0, i), _sub(s, i + 1, len(bs)))
    return (False, String(), String())


def _split_ws(s: String) -> List[String]:
    """Rust `split_ascii_whitespace`."""
    var out = List[String]()
    var bs = s.as_bytes()
    var i = 0
    var n = len(bs)
    while i < n:
        while i < n and _is_ws(bs[i]):
            i += 1
        if i >= n:
            break
        var start = i
        while i < n and not _is_ws(bs[i]):
            i += 1
        out.append(_sub(s, start, i))
    return out^


def _split_commas(s: String) -> List[String]:
    var out = List[String]()
    var bs = s.as_bytes()
    var start = 0
    for i in range(len(bs)):
        if bs[i] == 44:
            out.append(_sub(s, start, i))
            start = i + 1
    out.append(_sub(s, start, len(bs)))
    return out^


def _all_digits(s: String) -> Bool:
    var bs = s.as_bytes()
    if len(bs) == 0:
        return False
    for i in range(len(bs)):
        if not (bs[i] >= 48 and bs[i] <= 57):
            return False
    return True


def _parse_u64_strict(raw: String, label: String) raises RemoteError -> UInt64:
    """Rust `parse_u64_strict`: ASCII digits only, no overflow."""
    if not _all_digits(raw):
        raise invalid_range("invalid " + label + " '" + raw + "'")
    var value: UInt64 = 0
    var bs = raw.as_bytes()
    for i in range(len(bs)):
        var d = UInt64(bs[i] - 48)
        if value > (U64_MAX - d) // 10:
            raise invalid_range(label + " '" + raw + "' overflows u64")
        value = value * 10 + d
    return value


def _parse_u64_opt(raw: String) -> Optional[UInt64]:
    """Rust `trimmed.parse::<u64>().ok()` for an all-digit string."""
    if not _all_digits(raw):
        return None
    var value: UInt64 = 0
    var bs = raw.as_bytes()
    for i in range(len(bs)):
        var d = UInt64(bs[i] - 48)
        if value > (U64_MAX - d) // 10:
            return None
        value = value * 10 + d
    return value


def find_header(headers: List[Header], name: String) -> Optional[String]:
    """Case-insensitive lookup for the first matching HTTP header value (Rust `find_header`)."""
    for h in headers:
        if _eq_ic(h.name, name):
            return h.value
    return None


# ---------------------------------------------------------------------------
# ByteRange
# ---------------------------------------------------------------------------


@fieldwise_init
struct ByteRange(Copyable, Movable, ImplicitlyCopyable, Equatable):
    """Inclusive HTTP byte range `[start, end]` (`start <= end < u64::MAX`)."""

    var _start: UInt64
    var _end: UInt64

    @staticmethod
    def new(start: UInt64, end: UInt64) raises RemoteError -> ByteRange:
        """Rust `ByteRange::new`: rejects inverted or overflowing bounds."""
        if start > end:
            raise invalid_range(
                "range start " + String(start) + " exceeds end " + String(end)
            )
        if end == U64_MAX:
            raise invalid_range("range end u64::MAX would overflow byte length")
        return ByteRange(start, end)

    @staticmethod
    def from_offset_len(offset: UInt64, length: UInt64) raises RemoteError -> ByteRange:
        """Rust `ByteRange::from_offset_len`."""
        if length == 0:
            raise invalid_range("byte range length must be non-zero")
        var span = length - 1
        if offset > U64_MAX - span:
            raise invalid_range("byte range offset + len overflow")
        return ByteRange.new(offset, offset + span)

    def start(self) -> UInt64:
        return self._start

    def end(self) -> UInt64:
        return self._end

    def end_exclusive(self) -> UInt64:
        return self._end + 1

    def len(self) -> UInt64:
        return self._end - self._start + 1

    def is_empty(self) -> Bool:
        return False

    def to_header_value(self) -> String:
        return "bytes=" + String(self._start) + "-" + String(self._end)

    @staticmethod
    def parse_header_value(value: String) raises RemoteError -> ByteRange:
        """Rust `ByteRange::parse_header_value`: `bytes=<start>-<end>`."""
        var trimmed = trim(value)
        var eq = _split_once(trimmed, 61)  # '='
        if not eq[0]:
            raise invalid_range("missing '=' in Range header '" + value + "'")
        var unit = eq[1]
        if not _eq_ic(unit, "bytes"):
            raise invalid_range(
                "unsupported range unit '" + unit + "' (expected bytes)"
            )
        var dash = _split_once(trim(eq[2]), 45)  # '-'
        if not dash[0]:
            raise invalid_range("missing '-' in Range header '" + value + "'")
        var start = _parse_u64_strict(dash[1], "Range start")
        var end = _parse_u64_strict(dash[2], "Range end")
        return ByteRange.new(start, end)

    def __eq__(self, other: ByteRange) -> Bool:
        return self._start == other._start and self._end == other._end


# ---------------------------------------------------------------------------
# ContentRange
# ---------------------------------------------------------------------------


@fieldwise_init
struct ContentRange(Copyable, Movable, ImplicitlyCopyable, Equatable):
    """Parsed `Content-Range` (RFC 9110 14.4).

    Rust enum: `Bytes { start, end, total: Option<u64> }` or `Unsatisfied { total }`. Here
    `unsatisfied` selects the variant; `has_total` mirrors `Option::Some` for `Bytes`.
    """

    var unsatisfied: Bool
    var start: UInt64
    var end: UInt64
    var has_total: Bool
    var total: UInt64

    @staticmethod
    def bytes(start: UInt64, end: UInt64, has_total: Bool, total: UInt64) -> ContentRange:
        return ContentRange(False, start, end, has_total, total)

    @staticmethod
    def unsatisfied_total(total: UInt64) -> ContentRange:
        return ContentRange(True, 0, 0, True, total)

    @staticmethod
    def parse(value: String) raises RemoteError -> ContentRange:
        """Rust `ContentRange::parse`: strict `bytes <start>-<end>/<total|*>` or `bytes */<n>`."""
        var tokens = _split_ws(trim(value))
        if len(tokens) == 0:
            raise invalid_range("empty Content-Range header")
        var unit = tokens[0]
        if not _eq_ic(unit, "bytes"):
            raise invalid_range("unsupported Content-Range unit '" + unit + "'")
        if len(tokens) < 2:
            raise invalid_range("missing range spec in Content-Range '" + value + "'")
        if len(tokens) > 2:
            raise invalid_range("unexpected trailing tokens in Content-Range '" + value + "'")
        var spec = tokens[1]
        var slash = _split_once(spec, 47)  # '/'
        if not slash[0]:
            raise invalid_range("missing '/' in Content-Range '" + value + "'")
        var range_part = slash[1]
        var total_part = slash[2]

        if range_part == "*":
            var total = _parse_u64_strict(total_part, "Content-Range unsatisfied total")
            return ContentRange.unsatisfied_total(total)

        var dash = _split_once(range_part, 45)  # '-'
        if not dash[0]:
            raise invalid_range("missing '-' in Content-Range '" + value + "'")
        var start = _parse_u64_strict(dash[1], "Content-Range start")
        var end = _parse_u64_strict(dash[2], "Content-Range end")
        var rng = ByteRange.new(start, end)

        if total_part == "*":
            return ContentRange.bytes(rng.start(), rng.end(), False, 0)
        var total_val = _parse_u64_strict(total_part, "Content-Range total")
        if total_val == 0 or rng.end() >= total_val:
            raise invalid_range(
                "Content-Range "
                + String(start)
                + "-"
                + String(end)
                + " out of bounds for total "
                + String(total_val)
            )
        return ContentRange.bytes(rng.start(), rng.end(), True, total_val)

    def range_len(self) -> Optional[UInt64]:
        """Expected byte length of a satisfied range, or `None` if unsatisfied."""
        if self.unsatisfied:
            return None
        return self.end - self.start + 1

    def total_len(self) -> Optional[UInt64]:
        """Total resource length advertised by this header, if known."""
        if self.unsatisfied:
            return self.total
        if self.has_total:
            return self.total
        return None

    def __eq__(self, other: ContentRange) -> Bool:
        return (
            self.unsatisfied == other.unsatisfied
            and self.start == other.start
            and self.end == other.end
            and self.has_total == other.has_total
            and self.total == other.total
        )


# ---------------------------------------------------------------------------
# ResourceValidators
# ---------------------------------------------------------------------------


struct ResourceValidators(Copyable, Movable, ImplicitlyCopyable, Equatable):
    """Entity validators (`ETag`, `Last-Modified`, `Accept-Ranges`) pinned across range requests."""

    var has_etag: Bool
    var etag: String
    var has_last_modified: Bool
    var last_modified: String
    var has_accept_ranges: Bool
    var accept_ranges_bytes: Bool

    def __init__(out self):
        self.has_etag = False
        self.etag = String()
        self.has_last_modified = False
        self.last_modified = String()
        self.has_accept_ranges = False
        self.accept_ranges_bytes = False

    @staticmethod
    def from_headers(headers: List[Header]) -> ResourceValidators:
        var out = ResourceValidators()
        var etag = find_header(headers, "etag")
        if etag:
            var t = trim(etag.value())
            if len(t.as_bytes()) > 0:
                out.has_etag = True
                out.etag = t
        var lm = find_header(headers, "last-modified")
        if lm:
            var t = trim(lm.value())
            if len(t.as_bytes()) > 0:
                out.has_last_modified = True
                out.last_modified = t
        var accept = find_header(headers, "accept-ranges")
        if accept:
            var has_bytes = False
            var has_none = False
            for tok in _split_commas(accept.value()):
                var t = trim(tok)
                if _eq_ic(t, "bytes"):
                    has_bytes = True
                elif _eq_ic(t, "none"):
                    has_none = True
            if has_bytes:
                out.has_accept_ranges = True
                out.accept_ranges_bytes = True
            elif has_none:
                out.has_accept_ranges = True
                out.accept_ranges_bytes = False
        return out^

    def is_strong_etag(self) -> Bool:
        """True when `etag` is present and not prefixed with `W/` or `w/` (RFC 9110 8.8.3)."""
        if not self.has_etag:
            return False
        var bs = self.etag.as_bytes()
        if len(bs) >= 2 and (bs[0] == 87 or bs[0] == 119) and bs[1] == 47:
            return False
        return True

    def if_range_value(self) -> Optional[String]:
        """Safe `If-Range` value (RFC 9110 13.1.5): strong ETag, else Last-Modified."""
        if self.is_strong_etag():
            return self.etag
        if self.has_last_modified:
            return self.last_modified
        return None

    def verify_and_merge(mut self, incoming: ResourceValidators) raises RemoteError:
        """Rust `verify_and_merge`: adopt missing fields, reject conflicting ETag / Last-Modified."""
        if incoming.has_etag:
            if self.has_etag:
                if self.etag != incoming.etag:
                    raise validator_mismatch(self.etag, incoming.etag)
            else:
                self.has_etag = True
                self.etag = incoming.etag

        if incoming.has_last_modified:
            if self.has_last_modified:
                # Only reject Last-Modified drift when no strong ETag matched.
                var etag_confirmed = (
                    self.has_etag and incoming.has_etag and incoming.etag == self.etag
                )
                if self.last_modified != incoming.last_modified and not etag_confirmed:
                    raise validator_mismatch(self.last_modified, incoming.last_modified)
            else:
                self.has_last_modified = True
                self.last_modified = incoming.last_modified

        if not self.has_accept_ranges:
            self.has_accept_ranges = incoming.has_accept_ranges
            self.accept_ranges_bytes = incoming.accept_ranges_bytes

    def __eq__(self, other: ResourceValidators) -> Bool:
        return (
            self.has_etag == other.has_etag
            and self.etag == other.etag
            and self.has_last_modified == other.has_last_modified
            and self.last_modified == other.last_modified
            and self.has_accept_ranges == other.has_accept_ranges
            and self.accept_ranges_bytes == other.accept_ranges_bytes
        )


# ---------------------------------------------------------------------------
# Response validation
# ---------------------------------------------------------------------------

comptime BODY_PARTIAL: UInt8 = 0
comptime BODY_FULL: UInt8 = 1
comptime BODY_UNSATISFIABLE: UInt8 = 2


struct ValidatedRangeBody(Copyable, Movable, Equatable):
    """Rust `ValidatedRangeBody`. `kind` is `BODY_PARTIAL`, `BODY_FULL` or `BODY_UNSATISFIABLE`.

    Partial uses `start`, `bytes`, `has_total_len` / `total_len`, `truncated`.
    Full uses `bytes`. Unsatisfiable uses `has_total_len` / `total_len`.
    """

    var kind: UInt8
    var start: UInt64
    var bytes: List[UInt8]
    var has_total_len: Bool
    var total_len: UInt64
    var truncated: Bool

    def __init__(
        out self,
        kind: UInt8,
        start: UInt64,
        var bytes: List[UInt8],
        has_total_len: Bool,
        total_len: UInt64,
        truncated: Bool,
    ):
        self.kind = kind
        self.start = start
        self.bytes = bytes^
        self.has_total_len = has_total_len
        self.total_len = total_len
        self.truncated = truncated

    def __eq__(self, other: ValidatedRangeBody) -> Bool:
        if self.kind != other.kind:
            return False
        if self.start != other.start or self.truncated != other.truncated:
            return False
        if self.has_total_len != other.has_total_len or self.total_len != other.total_len:
            return False
        return self.bytes == other.bytes


def parse_retry_after_secs(value: String, max_delay_secs: UInt64) -> Optional[UInt64]:
    """Integer `Retry-After` in seconds, clamped to `max_delay_secs` (Rust `parse_retry_after_secs`)."""
    var trimmed = trim(value)
    if len(trimmed.as_bytes()) == 0 or not _all_digits(trimmed):
        return None
    var secs = _parse_u64_opt(trimmed)
    if not secs:
        return None
    var s = secs.value()
    if s < max_delay_secs:
        return s
    return max_delay_secs


def parse_content_length(headers: List[Header]) raises RemoteError -> Optional[UInt64]:
    """Strict `Content-Length` as `UInt64` (Rust `parse_content_length`)."""
    var raw = find_header(headers, "content-length")
    if not raw:
        return None
    return _parse_u64_strict(trim(raw.value()), "Content-Length")


def validate_range_response(
    status: UInt16,
    headers: List[Header],
    var body: List[UInt8],
    requested: ByteRange,
    has_known_total_len: Bool,
    known_total_len: UInt64,
    max_single_fetch_bytes: UInt64,
    max_full_response_bytes: UInt64,
    require_range_support: Bool,
) raises RemoteError -> Tuple[ValidatedRangeBody, ResourceValidators]:
    """Validates a `206`, `200`, or `416` response (Rust `validate_range_response`)."""
    var validators = ResourceValidators.from_headers(headers)
    var body_len = UInt64(len(body))

    if status == 206:
        var raw = find_header(headers, "content-range")
        if not raw:
            raise invalid_range("206 Partial Content missing Content-Range header")
        var parsed = ContentRange.parse(raw.value())
        if parsed.unsatisfied:
            raise invalid_range("206 Partial Content returned unsatisfied Content-Range")
        var start = parsed.start
        var end = parsed.end

        if start != requested.start():
            raise invalid_range(
                "206 Content-Range start "
                + String(start)
                + " does not match requested start "
                + String(requested.start())
            )
        if end > requested.end():
            raise invalid_range(
                "206 Content-Range end "
                + String(end)
                + " exceeds requested end "
                + String(requested.end())
            )
        if has_known_total_len and parsed.has_total and known_total_len != parsed.total:
            raise size_mismatch(known_total_len, parsed.total)

        var expected_len = end - start + 1
        if expected_len > max_single_fetch_bytes:
            raise payload_too_large(expected_len, max_single_fetch_bytes)
        if body_len > max_single_fetch_bytes:
            raise payload_too_large(body_len, max_single_fetch_bytes)
        if body_len > expected_len:
            raise invalid_range(
                "206 body length "
                + String(body_len)
                + " exceeds Content-Range length "
                + String(expected_len)
            )

        var truncated = body_len < expected_len
        var total_opt = parsed.total_len()
        var result = ValidatedRangeBody(
            BODY_PARTIAL,
            start,
            body^,
            total_opt.__bool__(),
            total_opt.value() if total_opt else UInt64(0),
            truncated,
        )
        return (result^, validators^)

    if status == 200:
        if require_range_support:
            raise range_unsupported(
                "server responded 200 OK instead of 206 Partial Content"
            )
        var cl = parse_content_length(headers)
        if cl and cl.value() > max_full_response_bytes:
            raise payload_too_large(cl.value(), max_full_response_bytes)
        if body_len > max_full_response_bytes:
            raise payload_too_large(body_len, max_full_response_bytes)
        if has_known_total_len and body_len != known_total_len:
            raise size_mismatch(known_total_len, body_len)
        var full = ValidatedRangeBody(BODY_FULL, 0, body^, False, 0, False)
        return (full^, validators^)

    if status == 416:
        var total_len = Optional[UInt64]()
        var raw = find_header(headers, "content-range")
        if raw:
            try:
                var parsed = ContentRange.parse(raw.value())
                total_len = parsed.total_len()
            except:
                total_len = Optional[UInt64]()
        var unsat = ValidatedRangeBody(
            BODY_UNSATISFIABLE,
            0,
            List[UInt8](),
            total_len.__bool__(),
            total_len.value() if total_len else UInt64(0),
            False,
        )
        return (unsat^, validators^)

    if status == 412:
        raise validator_mismatch("precondition", "412 Precondition Failed")

    raise http_status(status)


# ---------------------------------------------------------------------------
# MIME / extension inference
# ---------------------------------------------------------------------------


def _ext_from_mime(mime: String) -> Optional[String]:
    var lower = mime.lower()
    if len(lower.as_bytes()) > 24:
        return None
    if lower == "video/mp4" or lower == "application/mp4":
        return String("mp4")
    if lower == "video/quicktime":
        return String("mov")
    if lower == "video/webm" or lower == "audio/webm":
        return String("webm")
    if lower == "video/x-matroska" or lower == "audio/x-matroska":
        return String("mkv")
    if lower == "audio/mp4" or lower == "audio/x-m4a":
        return String("m4a")
    if lower == "audio/mpeg":
        return String("mp3")
    if lower == "audio/ogg" or lower == "application/ogg":
        return String("ogg")
    if lower == "audio/wav" or lower == "audio/x-wav" or lower == "audio/wave":
        return String("wav")
    if lower == "audio/flac":
        return String("flac")
    return None


def _mime_from_ext(ext: String) -> String:
    if ext == "mov":
        return String("video/quicktime")
    if ext == "webm":
        return String("video/webm")
    if ext == "mkv":
        return String("video/x-matroska")
    if ext == "m4a":
        return String("audio/mp4")
    if ext == "mp3":
        return String("audio/mpeg")
    if ext == "ogg" or ext == "opus":
        return String("audio/ogg")
    if ext == "wav":
        return String("audio/wav")
    if ext == "flac":
        return String("audio/flac")
    return String("video/mp4")


def _trim_leading_dots(s: String) -> String:
    var bs = s.as_bytes()
    var a = 0
    while a < len(bs) and bs[a] == 46:
        a += 1
    return _sub(s, a, len(bs))


def _is_alnum_all(s: String) -> Bool:
    var bs = s.as_bytes()
    for i in range(len(bs)):
        var b = bs[i]
        var ok = (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
        if not ok:
            return False
    return True


def infer_mime_and_ext(
    explicit_mime: Optional[String],
    explicit_ext: Optional[String],
    content_type_header: Optional[String],
    url_path: String,
) -> Tuple[String, String]:
    """Clean `(mime, ext)` from overrides, HTTP `Content-Type`, and the URL path."""
    var header_mime = Optional[String]()
    if content_type_header:
        var first = _split_once(content_type_header.value(), 59)  # ';'
        var t = trim(first[1]) if first[0] else trim(content_type_header.value())
        if len(t.as_bytes()) > 0:
            header_mime = t

    var ext = String()
    var have_ext = False
    if explicit_ext:
        var e = trim(_trim_leading_dots(trim(explicit_ext.value())))
        if len(e.as_bytes()) > 0:
            ext = e.lower()
            have_ext = True
    if not have_ext and header_mime:
        var from_mime = _ext_from_mime(header_mime.value())
        if from_mime:
            ext = from_mime.value()
            have_ext = True
    if not have_ext:
        # Last path segment, then the text after its last '.'.
        var seg_start = 0
        var pbs = url_path.as_bytes()
        for i in range(len(pbs)):
            if pbs[i] == 47:
                seg_start = i + 1
        var seg = _sub(url_path, seg_start, len(pbs))
        var sbs = seg.as_bytes()
        var dot = -1
        for i in range(len(sbs)):
            if sbs[i] == 46:
                dot = i
        if dot >= 0:
            var e = trim(_sub(seg, dot + 1, len(sbs)))
            if len(e.as_bytes()) > 0 and len(e.as_bytes()) <= 12 and _is_alnum_all(e):
                ext = e.lower()
                have_ext = True
    if not have_ext:
        ext = String("mp4")

    var mime = String()
    var have_mime = False
    if explicit_mime:
        var m = trim(explicit_mime.value())
        if len(m.as_bytes()) > 0:
            mime = m
            have_mime = True
    if not have_mime and header_mime:
        mime = header_mime.value().lower()
        have_mime = True
    if not have_mime:
        mime = _mime_from_ext(ext)
    return (mime, ext)
