# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/open_url.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Open a link in the system's default handler: the pure helpers are ported here
(`encode_outside_host`, the link checks `check_link` and its wrappers, `OpenUrlError`,
`redact_url_for_log` and `format_failure_log`), copied from upstream `rune-shell/src/open_url.rs`
and the `rune-el/src/open_url.rs` helpers it re-exports, so nothing here depends on rune_el.

Queueing (step 121.2, partial): `Link`, `Opened` and the `Tx::open_url*` queueing methods are
ported as `Link`, `Opened` (callbacks as `DynFn1` shared through an `ArcPointer`, the same
`Rc<Cell<Option<..>>>` shape as upstream), `OpenUrlQueue` and the free functions `queue_*`.
Deviations: there is no frame runtime, so `open_queued` delivers each outcome at once instead of on
a later frame; the `_erased` variants (upstream `StateAccess`) are not ported, and a callback
captures its state through a shared cell, as Rust code would use `Rc<RefCell<_>>`.
The character classes follow Rust's `char` tests
(`is_whitespace`, `is_control`) over decoded UTF-8 code points. `open_macos` is the macOS opener (`NSWorkspace` `openURL:` through rune_objc)
and takes a link the caller has already checked. The other platform openers (`ShellExecuteW`,
`xdg-open`, `UIApplication`, `Intent.ACTION_VIEW`, the web hook), `open_system` and
`open_system_with_token` are not ported. `open_macos` uses `NSURL.URLWithString:` only, not the
`NSURLComponents` fallback of upstream `build_macos_url`.
"""

from std.memory import ArcPointer
from std.sys import CompilationTarget

from rune_port_rt.dyn_fn import DynFn1
from rune_objc.app_kit.system import NSWorkspace
from rune_objc.cf.string import NSString
from rune_objc.foundation.url import NSURL
from rune_objc.retained import AutoreleasePool


def _hex_digit(v: Int) -> UInt32:
    # Uppercase hex digit, as Rust's `{b:02X}`.
    if v < 10:
        return UInt32(48 + v)
    return UInt32(55 + v)


def _pct_encode_byte(b: UInt8, mut out: String):
    var v = Int(b)
    out += "%"
    out.append(Codepoint(unsafe_unchecked_codepoint=_hex_digit(v >> 4)))
    out.append(Codepoint(unsafe_unchecked_codepoint=_hex_digit(v & 15)))


def _encode_part(part: String, mut out: String):
    for b in part.as_bytes():
        if b < 0x80:
            out.append(Codepoint(unsafe_unchecked_codepoint=UInt32(b)))
        else:
            _pct_encode_byte(b, out)


def _pos(found: Optional[Int]) -> Int:
    if found:
        return found.value()
    return -1


def _first_of(s: String) -> Int:
    # Smallest index of '/', '?' or '#' in `s` (the authority ends there), or -1 if none occurs.
    var best = -1
    for needle in ["/", "?", "#"]:
        var at = _pos(s.find(needle))
        if at >= 0 and (best < 0 or at < best):
            best = at
    return best


def open_macos(url: String) raises:
    """Hands `url` to the default handler through `[NSWorkspace openURL:]` (upstream macOS `open`).
    Raises when the URL does not parse or no app opens it. Main thread only (AppKit)."""
    with AutoreleasePool():
        var encoded = encode_outside_host(url)
        var nsurl = NSURL.with_string(NSString.from_str(encoded))
        if not nsurl:
            raise Error("invalid link: " + url)
        var workspace = NSWorkspace.shared_workspace()
        if not workspace[].open_url(nsurl.value()[]):
            raise Error("no app opened it")


def open_platform(url: String) raises:
    """Platform dispatch for `open`: macOS is ported; other targets raise (their openers are not
    in the tree)."""
    comptime if CompilationTarget.is_macos():
        open_macos(url)
    else:
        raise Error("this platform can't open links")


def encode_outside_host(url: String) -> String:
    """Percent-encodes non-ASCII bytes everywhere but an http(s) link's host, which Foundation
    IDNA-encodes. Only the host is left for it to fix, so it leaves existing `%XX` escapes alone."""
    var ascii = True
    for b in url.as_bytes():
        if b >= 0x80:
            ascii = False
            break
    if ascii:
        return url

    # Host byte range (start, end) inside `url`; (0, 0) when there is no http(s) prefix.
    var prefix = 0
    if url.startswith("https://"):
        prefix = 8
    elif url.startswith("http://"):
        prefix = 7
    var host_start = 0
    var host_end = 0
    if prefix > 0:
        var after = String(url[byte=prefix:])
        var auth_end = _first_of(after)
        var authority = String(after)
        if auth_end >= 0:
            authority = String(after[byte=0:auth_end])
        var at = _pos(authority.rfind("@"))
        var rel_start = 0 if at < 0 else at + 1
        var colon = _pos(String(authority[byte=rel_start:]).find(":"))
        var rel_end = authority.byte_length()
        if colon >= 0:
            rel_end = rel_start + colon
        host_start = prefix + rel_start
        host_end = prefix + rel_end

    var out = String()
    _encode_part(String(url[byte=0:host_start]), out)
    out += String(url[byte=host_start:host_end])
    _encode_part(String(url[byte=host_end:]), out)
    return out^


# Maximum link length in bytes (upstream `MAX_LEN`).
comptime MAX_LEN = 8192

# `OpenUrlError.kind` tags, in upstream declaration order.
comptime OPEN_URL_EMPTY = 0
comptime OPEN_URL_INVALID = 1
comptime OPEN_URL_UNSUPPORTED_SCHEME = 2
comptime OPEN_URL_FAILED = 3


struct OpenUrlError(Copyable, Movable):
    """Why a link was refused or didn't open. Upstream enum: `Empty`, `Invalid`,
    `UnsupportedScheme(String)` and `Failed(String)`. `text` carries the scheme for
    `UNSUPPORTED_SCHEME` and the reason for `FAILED`; it is empty otherwise."""

    var kind: Int
    var text: String

    def __init__(out self, kind: Int, text: String):
        self.kind = kind
        self.text = text

    def describe(self) -> String:
        """Upstream `Display` for `OpenUrlError`."""
        if self.kind == OPEN_URL_EMPTY:
            return "empty link"
        if self.kind == OPEN_URL_INVALID:
            return "not a valid link"
        if self.kind == OPEN_URL_UNSUPPORTED_SCHEME:
            return "links with the " + self.text + ": scheme can't be opened"
        return "couldn't open the link: " + self.text


struct LinkCheck(Copyable, Movable):
    """Result of a link check: `ok` with the canonical `url`, or `error` (upstream `Result<String,
    OpenUrlError>`). `url` is empty when `ok` is False."""

    var ok: Bool
    var url: String
    var error: OpenUrlError

    def __init__(out self, ok: Bool, url: String, var error: OpenUrlError):
        self.ok = ok
        self.url = url
        self.error = error^


def _accepted(url: String) -> LinkCheck:
    return LinkCheck(True, url, OpenUrlError(OPEN_URL_EMPTY, String()))


def _refused(kind: Int, text: String) -> LinkCheck:
    return LinkCheck(False, String(), OpenUrlError(kind, text))


def _is_ws_cp(c: Int) -> Bool:
    # Rust's `char::is_whitespace` (the Unicode White_Space property).
    if c == 32 or (c >= 9 and c <= 13) or c == 0x85 or c == 0xA0 or c == 0x1680:
        return True
    if c >= 0x2000 and c <= 0x200A:
        return True
    return c == 0x2028 or c == 0x2029 or c == 0x202F or c == 0x205F or c == 0x3000


def _is_control_cp(c: Int) -> Bool:
    # Rust's `char::is_control` (general category Cc).
    return c < 32 or (c >= 127 and c <= 159)


def _cp_width(lead: Int) -> Int:
    # Byte length of the UTF-8 sequence that starts with `lead`.
    if lead < 0xE0:
        return 1 if lead < 0x80 else 2
    if lead < 0xF0:
        return 3
    return 4


def _cp_at(s: String, i: Int) -> Int:
    # The code point that starts at byte `i` of valid UTF-8 `s`.
    var bs = s.as_bytes()
    var b = Int(bs[i])
    var w = _cp_width(b)
    if w == 1 or i + w > len(bs):
        return b
    var v = b & (0x7F >> w)
    for k in range(1, w):
        v = (v << 6) | (Int(bs[i + k]) & 0x3F)
    return v


def _is_hex(b: Int) -> Bool:
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 70) or (b >= 97 and b <= 102)


def _is_alpha(b: Int) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def _is_alnum(b: Int) -> Bool:
    return _is_alpha(b) or (b >= 48 and b <= 57)


def _ascii_lower(s: String) -> String:
    var out = String()
    for b in s.as_bytes():
        var v = Int(b)
        if v >= 65 and v <= 90:
            v += 32
        out.append(Codepoint(unsafe_unchecked_codepoint=UInt32(v)))
    return out^


def _index_of_any(s: String, chars: String) -> Int:
    # Smallest byte index in `s` holding any byte of `chars`, or -1.
    var bs = s.as_bytes()
    var cs = chars.as_bytes()
    for i in range(len(bs)):
        for j in range(len(cs)):
            if bs[i] == cs[j]:
                return i
    return -1


def _last_index_of(s: String, ch: String) -> Int:
    var bs = s.as_bytes()
    var c = ch.as_bytes()[0]
    var i = len(bs) - 1
    while i >= 0:
        if bs[i] == c:
            return i
        i -= 1
    return -1


def _contains_any(s: String, chars: String) -> Bool:
    return _index_of_any(s, chars) >= 0


def _has_sub(s: String, needle: String) -> Bool:
    return _pos(s.find(needle)) >= 0


def _trim(s: String) -> String:
    # Trims Unicode whitespace at both ends (upstream `str::trim`).
    var n = s.byte_length()
    var start = 0
    while start < n and _is_ws_cp(_cp_at(s, start)):
        start += _cp_width(Int(s.as_bytes()[start]))
    var end = n
    while end > start:
        var j = end - 1
        while j > start and (Int(s.as_bytes()[j]) & 0xC0) == 0x80:
            j -= 1
        if not _is_ws_cp(_cp_at(s, j)):
            break
        end = j
    return String(s[byte=start:end])


def _sub(s: String, start: Int, end: Int) -> String:
    return String(s[byte=start:end])


def has_scheme(url: String) -> Bool:
    """Whether `url` starts with a URI scheme (`scheme:...`) before any `/`, `?` or `#`,
    excluding scheme-relative `//...` references."""
    var u = _trim(url)
    if u.startswith("//"):
        return False
    var i = _index_of_any(u, ":/?#")
    return i >= 0 and u.as_bytes()[i] == 58


def _bad_percent(s: String) -> Bool:
    var bs = s.as_bytes()
    var n = len(bs)
    var i = 0
    while i < n:
        if bs[i] == 37:
            if i + 2 >= n:
                return True
            var a = Int(bs[i + 1])
            var b = Int(bs[i + 2])
            if not _is_hex(a) or not _is_hex(b) or (a == 48 and b == 48):
                return True
            i += 3
        else:
            i += 1
    return False


def _has_ussd_char(s: String) -> Bool:
    # Literal `*` or `#`, or `%2A`, `%2a` or `%23` (upstream `has_ussd_char`), in a tel/sms recipient.
    var bs = s.as_bytes()
    var n = len(bs)
    var i = 0
    while i < n:
        var b = Int(bs[i])
        if b == 42 or b == 35:
            return True
        if b == 37 and i + 2 < n and Int(bs[i + 1]) == 50:
            var c = Int(bs[i + 2])
            if c == 97 or c == 65 or c == 51:
                return True
        i += 1
    return False


def _port_ok(p: String) -> Bool:
    # Upstream `p.parse::<u16>()` on a non-empty string (an optional leading '+' is accepted).
    var bs = p.as_bytes()
    var n = len(bs)
    var i = 0
    if n > 0 and bs[0] == 43:
        i = 1
    if i >= n:
        return False
    var value = 0
    while i < n:
        var b = Int(bs[i])
        if b < 48 or b > 57:
            return False
        value = value * 10 + (b - 48)
        if value > 65535:
            return False
        i += 1
    return True


def _valid_authority(authority: String) -> Bool:
    # Upstream `valid_authority`: userinfo (before the last '@') is checked, then the host/port.
    var host_port = authority
    var at = _last_index_of(authority, "@")
    if at >= 0:
        var userinfo = _sub(authority, 0, at)
        if userinfo.byte_length() == 0 or _contains_any(userinfo, "[]@"):
            return False
        host_port = _sub(authority, at + 1, authority.byte_length())
    var hp = host_port.as_bytes()
    if len(hp) > 0 and hp[0] == 91:
        # IPv6 literal: `[ipv6]` then an optional `:port`.
        var rest = _sub(host_port, 1, host_port.byte_length())
        var close = _index_of_any(rest, "]")
        if close < 0:
            return False
        var ipv6 = _sub(rest, 0, close)
        var port = _sub(rest, close + 1, rest.byte_length())
        if ipv6.byte_length() < 2 or not _contains_any(ipv6, ":") or ipv6.startswith(".") or _has_sub(ipv6, ".."):
            return False
        for b in ipv6.as_bytes():
            var v = Int(b)
            if not (_is_hex(v) or v == 58 or v == 46):
                return False
        if port.byte_length() > 0 and not port.startswith(":"):
            return False
        if port.byte_length() == 0:
            return True
        return _port_ok(_sub(port, 1, port.byte_length()))
    if _contains_any(host_port, "[]"):
        return False
    var colon = _index_of_any(host_port, ":")
    var host = host_port
    var has_port = False
    var port_text = String()
    if colon >= 0:
        host = _sub(host_port, 0, colon)
        has_port = True
        port_text = _sub(host_port, colon + 1, host_port.byte_length())
    if host.byte_length() == 0 or host.startswith(".") or _has_sub(host, "..") or _contains_any(host, "%:"):
        return False
    return not has_port or _port_ok(port_text)


def _has_bad_link_char(s: String) -> Bool:
    # Upstream `check_link` refusals: whitespace, control characters, and `\ " < > ` ^ { | }`.
    var n = s.byte_length()
    var i = 0
    while i < n:
        var v = _cp_at(s, i)
        if _is_ws_cp(v) or _is_control_cp(v):
            return True
        if v == 92 or v == 34 or v == 60 or v == 62 or v == 96 or v == 94 or v == 123 or v == 124 or v == 125:
            return True
        i += _cp_width(Int(s.as_bytes()[i]))
    return False


def check_link(url: String, relative: Bool) -> LinkCheck:
    """Upstream `check_link`: the link trimmed, with a lowercase scheme, or why it can't be.
    `relative` accepts a path/query/fragment without a scheme (and not `//`)."""
    var u = _trim(url)
    if u.byte_length() == 0:
        return _refused(OPEN_URL_EMPTY, String())
    if u.byte_length() > MAX_LEN or _has_bad_link_char(u) or _bad_percent(u):
        return _refused(OPEN_URL_INVALID, String())
    if relative and not u.startswith("//"):
        var first = _index_of_any(u, ":/?#")
        if first < 0 or u.as_bytes()[first] != 58:
            return _accepted(u)
    var colon = _index_of_any(u, ":")
    if colon < 0:
        return _refused(OPEN_URL_INVALID, String())
    var scheme = _sub(u, 0, colon)
    var rest = _sub(u, colon + 1, u.byte_length())
    if scheme.byte_length() == 0 or not _is_alpha(Int(scheme.as_bytes()[0])):
        return _refused(OPEN_URL_INVALID, String())
    for b in scheme.as_bytes():
        var v = Int(b)
        if not (_is_alnum(v) or v == 43 or v == 45 or v == 46):
            return _refused(OPEN_URL_INVALID, String())
    var canon = _ascii_lower(scheme)
    if not (canon == "http" or canon == "https" or canon == "mailto" or canon == "tel" or canon == "sms"):
        return _refused(OPEN_URL_UNSUPPORTED_SCHEME, canon)

    if canon == "http" or canon == "https":
        if not rest.startswith("//"):
            return _refused(OPEN_URL_INVALID, String())
        var after = _sub(rest, 2, rest.byte_length())
        var tail_start = _index_of_any(after, "/?#")
        if tail_start < 0:
            tail_start = after.byte_length()
        var authority = _sub(after, 0, tail_start)
        var tail = _sub(after, tail_start, after.byte_length())
        if _contains_any(tail, "[]") or not _valid_authority(authority):
            return _refused(OPEN_URL_INVALID, String())
    elif canon == "mailto":
        if rest.byte_length() == 0 or rest.startswith("//") or _contains_any(rest, "[]"):
            return _refused(OPEN_URL_INVALID, String())
    elif canon == "tel":
        if rest.byte_length() == 0 or rest.startswith("//") or _contains_any(rest, "[]") or _has_ussd_char(rest):
            return _refused(OPEN_URL_INVALID, String())
    else:
        var recipient = rest
        var q = _index_of_any(rest, "?")
        if q >= 0:
            recipient = _sub(rest, 0, q)
        if rest.byte_length() == 0 or rest.startswith("//") or _contains_any(rest, "[]") or _has_ussd_char(recipient):
            return _refused(OPEN_URL_INVALID, String())
    return _accepted(canon + ":" + rest)


def check(url: String) -> LinkCheck:
    """Upstream `check`: `check_link` for a link opened by the app."""
    return check_link(url, False)


def check_href(url: String) -> LinkCheck:
    """Upstream `check_href`: `check_link` with relative links allowed."""
    return check_link(url, True)


def _check_web_url(url: String) -> LinkCheck:
    var checked = check_link(url, True)
    if not checked.ok:
        return checked^
    for scheme in ["mailto", "tel", "sms"]:
        if checked.url.startswith(scheme + ":"):
            return _refused(OPEN_URL_UNSUPPORTED_SCHEME, scheme)
    return checked^


def check_image_url(url: String) -> LinkCheck:
    """Upstream `check_image_url`: http, https or a relative reference; `mailto`, `tel` and `sms` refused."""
    return _check_web_url(url)


def check_history_url(url: String) -> LinkCheck:
    """Upstream `check_history_url`: same rules as `check_image_url`."""
    return _check_web_url(url)


def check_http_url(url: String) -> LinkCheck:
    """Upstream `check_http_url`: an absolute http or https link only."""
    var checked = check_link(url, False)
    if not checked.ok:
        return checked^
    if checked.url.startswith("https://") or checked.url.startswith("http://"):
        return checked^
    var colon = _index_of_any(checked.url, ":")
    var scheme = String()
    if colon >= 0:
        scheme = _sub(checked.url, 0, colon)
    return _refused(OPEN_URL_UNSUPPORTED_SCHEME, scheme)


def redact_url_for_log(url: String) -> String:
    """Upstream `redact_url_for_log`: a log-safe form of `url` with credentials, non-root paths,
    queries, fragments and `mailto:`/`tel:`/`sms:` recipients removed.

    http(s) keeps `scheme://host[:port]` (plus `/` for a bare root without userinfo), with
    `/<redacted>` replacing any other tail or userinfo. `mailto:`, `tel:` and `sms:` become
    `<scheme>:<redacted>`. Anything else becomes `<redacted>`."""
    var u = _trim(url)
    var colon = _index_of_any(u, ":")
    if colon >= 0:
        var scheme = _ascii_lower(_sub(u, 0, colon))
        var rest = _sub(u, colon + 1, u.byte_length())
        if scheme == "http" or scheme == "https":
            var scheme_lower = scheme
            if rest.startswith("//"):
                var after = _sub(rest, 2, rest.byte_length())
                var tail_start = _index_of_any(after, "/?#\\")
                if tail_start < 0:
                    tail_start = after.byte_length()
                var authority = _sub(after, 0, tail_start)
                var tail = _sub(after, tail_start, after.byte_length())
                var at = _last_index_of(authority, "@")
                var has_userinfo = at >= 0
                var host_port = authority
                if has_userinfo:
                    host_port = _sub(authority, at + 1, authority.byte_length())
                if _valid_authority(host_port) and not _has_bad_link_char(host_port):
                    var has_sensitive_tail = tail.byte_length() > 0 and tail != "/"
                    if has_userinfo or has_sensitive_tail:
                        return scheme_lower + "://" + host_port + "/<redacted>"
                    return scheme_lower + "://" + host_port + tail
        elif scheme == "mailto":
            return "mailto:<redacted>"
        elif scheme == "tel":
            return "tel:<redacted>"
        elif scheme == "sms":
            return "sms:<redacted>"
    return "<redacted>"


def format_failure_log(url: String, redact_logs: Bool, error_text: String) -> String:
    """Upstream `format_failure_log`: the stderr line for a failed launch. With `redact_logs`
    the URL is omitted completely."""
    if redact_logs:
        return "rune: open_url(<redacted>): " + error_text
    return "rune: open_url(" + redact_url_for_log(url) + "): " + error_text


# --- Link queue (upstream `Link`, `Opened`, `OpenedFn` and the `Tx::open_url*` queueing) -----------


struct OpenOutcome(Copyable, Movable):
    """What came of an open (upstream `Result<(), OpenUrlError>`): `ok`, or `error` when the link
    was refused or the system didn't take it. `error` is unused when `ok`."""

    var ok: Bool
    var error: OpenUrlError

    def __init__(out self, ok: Bool, var error: OpenUrlError):
        self.ok = ok
        self.error = error^


def _ok_outcome() -> OpenOutcome:
    return OpenOutcome(True, OpenUrlError(OPEN_URL_EMPTY, String()))


struct _OpenedSlot(Movable):
    # Upstream `Cell<Option<OpenedFn>>`: the callback, present until the runner takes it.
    var f: Optional[DynFn1[OpenOutcome, NoneType]]

    def __init__(out self, var f: DynFn1[OpenOutcome, NoneType]):
        self.f = Optional[DynFn1[OpenOutcome, NoneType]](f^)


struct Opened(Copyable, Movable):
    """Upstream `Opened`: a link's callback. Clones share it (`Rc`), and the runner takes it once."""

    var _slot: ArcPointer[_OpenedSlot]

    def __init__[F: def(OpenOutcome) -> None](out self, var f: F):
        self._slot = ArcPointer[_OpenedSlot](_OpenedSlot(DynFn1[OpenOutcome, NoneType](f^)))

    def __init__(out self, *, copy: Self):
        self._slot = copy._slot.copy()

    def take(self) -> Optional[DynFn1[OpenOutcome, NoneType]]:
        """Upstream `Opened::take`: the callback the first time, `None` after."""
        return self._slot[].f.take()


struct Link(Copyable, Movable):
    """A link a handler asked to open, already checked (upstream `Link`). `url` is the canonical
    link `check` returned; `redact_logs` hides it from logs and from `debug_string`."""

    var url: String
    var same_tab: Bool
    var in_app: Bool
    var redact_logs: Bool
    var opened: Optional[Opened]

    def __init__(
        out self,
        var url: String,
        same_tab: Bool,
        in_app: Bool,
        redact_logs: Bool,
        var opened: Optional[Opened],
    ):
        self.url = url^
        self.same_tab = same_tab
        self.in_app = in_app
        self.redact_logs = redact_logs
        self.opened = opened^

    def debug_string(self) -> String:
        """Upstream `Debug` for `Link`: the URL reads `<redacted>` when `redact_logs` is set."""
        var shown = String("<redacted>") if self.redact_logs else self.url
        var opened_text = String("Some(Opened)") if self.opened else String("None")
        return (
            "Link { url: \"" + shown + "\", same_tab: " + String(self.same_tab)
            + ", in_app: " + String(self.in_app) + ", redact_logs: " + String(self.redact_logs)
            + ", opened: " + opened_text + " }"
        )


struct OpenUrlQueue(Movable):
    """The links the handlers queued, in queue order (upstream `cold.open_urls`)."""

    var links: List[Link]

    def __init__(out self):
        self.links = List[Link]()

    def take_links(mut self) -> List[Link]:
        """Upstream `take` of the queue: returns the queued links and leaves the queue empty."""
        var out = List[Link]()
        swap(out, self.links)
        return out^


def check_same_tab(url: String) -> LinkCheck:
    """Upstream `check_same_tab` on native targets: `check`, since a relative link needs a web
    page to resolve against."""
    return check_link(url, False)


def _queue(
    mut q: OpenUrlQueue,
    checked: LinkCheck,
    same_tab: Bool,
    in_app: Bool,
    redact_logs: Bool,
) -> OpenOutcome:
    # Queues a checked link with no callback. A refused link returns its error and queues nothing.
    if not checked.ok:
        return OpenOutcome(False, checked.error.copy())
    q.links.append(Link(checked.url, same_tab, in_app, redact_logs, Optional[Opened]()))
    return _ok_outcome()


def _queue_then[
    F: def(OpenOutcome) -> None
](
    mut q: OpenUrlQueue,
    checked: LinkCheck,
    same_tab: Bool,
    in_app: Bool,
    redact_logs: Bool,
    var on_result: F,
) -> OpenOutcome:
    # Queues a checked link with its callback. A refused link returns its error; `on_result` is
    # dropped unrun.
    if not checked.ok:
        return OpenOutcome(False, checked.error.copy())
    var opened = Optional[Opened](Opened(on_result^))
    q.links.append(Link(checked.url, same_tab, in_app, redact_logs, opened^))
    return _ok_outcome()


def queue_open_url(mut q: OpenUrlQueue, url: String) -> OpenOutcome:
    """Upstream `Tx::open_url`: check and queue, no callback."""
    return _queue(q, check(url), False, False, False)


def queue_open_url_then[
    F: def(OpenOutcome) -> None
](mut q: OpenUrlQueue, url: String, var on_result: F) -> OpenOutcome:
    """Upstream `Tx::open_url_then`: `on_result` runs with what came of the open."""
    return _queue_then(q, check(url), False, False, False, on_result^)


def queue_open_url_redacted(mut q: OpenUrlQueue, url: String) -> OpenOutcome:
    """Upstream `Tx::open_url_redacted`: the URL is hidden from logs and debug output."""
    return _queue(q, check(url), False, False, True)


def queue_open_url_redacted_then[
    F: def(OpenOutcome) -> None
](mut q: OpenUrlQueue, url: String, var on_result: F) -> OpenOutcome:
    """Upstream `Tx::open_url_redacted_then`."""
    return _queue_then(q, check(url), False, False, True, on_result^)


def queue_open_url_same_tab(mut q: OpenUrlQueue, url: String) -> OpenOutcome:
    """Upstream `Tx::open_url_same_tab` (native: an absolute link only)."""
    return _queue(q, check_same_tab(url), True, False, False)


def queue_open_url_same_tab_then[
    F: def(OpenOutcome) -> None
](mut q: OpenUrlQueue, url: String, var on_result: F) -> OpenOutcome:
    """Upstream `Tx::open_url_same_tab_then`."""
    return _queue_then(q, check_same_tab(url), True, False, False, on_result^)


def queue_open_url_same_tab_redacted(mut q: OpenUrlQueue, url: String) -> OpenOutcome:
    """Upstream `Tx::open_url_same_tab_redacted`."""
    return _queue(q, check_same_tab(url), True, False, True)


def queue_open_url_same_tab_redacted_then[
    F: def(OpenOutcome) -> None
](mut q: OpenUrlQueue, url: String, var on_result: F) -> OpenOutcome:
    """Upstream `Tx::open_url_same_tab_redacted_then`."""
    return _queue_then(q, check_same_tab(url), True, False, True, on_result^)


def queue_open_in_app_browser(mut q: OpenUrlQueue, url: String) -> OpenOutcome:
    """Upstream `Tx::open_in_app_browser`: an absolute http(s) link, no callback."""
    return _queue(q, check_http_url(url), False, True, False)


def open_queued[
    F: def(Link) -> OpenOutcome
](mut q: OpenUrlQueue, opener: F):
    """Opens each queued link in queue order through `opener` (the host's opener, or a seam in
    tests), then runs the link's callback with the outcome, once. Upstream delivers these on a
    later frame; with no frame runtime here they run at once."""
    var links = q.take_links()
    for i in range(len(links)):
        var outcome = opener(links[i].copy())
        if links[i].opened:
            var f = links[i].opened.value().take()
            if f:
                f.value()(outcome)
