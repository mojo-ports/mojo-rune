# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/open_url.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Open a link in the system's default handler: only the pure percent-encoding helper is ported
here (`encode_outside_host`, the `apple` branch used by the macOS open path).

Deviations (step 121.2, partial): the link checks and `Link`, `Opened`, `OpenUrlError` and the
failure-log redaction are re-exports of `rune_el::open_url` (a Codex directory, not ported), so
they are not here. `open_macos` is the macOS opener (`NSWorkspace` `openURL:` through rune_objc)
and takes a link the caller has already checked. The other platform openers (`ShellExecuteW`,
`xdg-open`, `UIApplication`, `Intent.ACTION_VIEW`, the web hook), `open_system` and
`open_system_with_token` are not ported. `open_macos` uses `NSURL.URLWithString:` only, not the
`NSURLComponents` fallback of upstream `build_macos_url`.
"""

from std.sys import CompilationTarget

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
