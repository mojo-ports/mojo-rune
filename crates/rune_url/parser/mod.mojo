# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/src/parser.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Explicit WHATWG URL state machine parser (WHATWG URL Standard section 4.3).

Deviations: code points are Int with -1 for end of input (Rust Option<char>). Both fast paths
(fast_forward_ascii, try_fast_forward_authority) are ported as they are in Rust. `base` is
`Optional[Url]`. The parser works on the byte list of the cleaned input.
"""

from rune_url.error import ParseError, parse_error
from rune_url.host import HostInternal, host_internal_is_domain
from rune_url.parser.builder import (
    FlatUrlBuilder,
    encode_char,
    is_normalized_windows_drive_letter,
    is_windows_drive_letter,
    path_segments_of,
    preprocess_input,
    push_cp,
    push_flat_path_segment,
    shorten_flat_path,
    utf8_encode,
)
from rune_url.percent import AsciiSet, CONTROLS, FRAGMENT, PATH, QUERY, SPECIAL_QUERY, USERINFO, find_byte, find_either
from rune_url.url import Url, default_port, is_special_scheme, substr, split_on_slash


comptime PATH_RUN = PATH.add(47)
comptime SPECIAL_PATH_RUN = PATH_RUN.add(92)
comptime NO_CP = -1


enum State(Copyable, ImplicitlyCopyable):
    case SchemeStart
    case Scheme
    case NoScheme
    case SpecialRelativeOrAuthority
    case PathOrAuthority
    case Relative
    case RelativeSlash
    case SpecialAuthoritySlashes
    case SpecialAuthorityIgnoreSlashes
    case Authority
    case Host
    case Port
    case File
    case FileSlash
    case FileHost
    case PathStart
    case Path
    case OpaquePath
    case Query
    case Fragment


enum Control(Copyable, ImplicitlyCopyable):
    case Continue
    case Reconsume
    case Done


def parse_url(input: String, base: Optional[Url]) raises -> Url:
    """Parses `input` as a WHATWG URL, optionally resolved against `base`."""
    var cleaned = preprocess_input(input)
    var parser = Parser(cleaned, base)
    parser.run()
    return parser.url.finish()


def _decode_at(bytes: List[UInt8], pos: Int) -> Tuple[Int, Int]:
    """Code point and byte length at `pos` (input is valid UTF-8); (-1, 0) at end."""
    if pos >= len(bytes):
        return (NO_CP, 0)
    var b0 = Int(bytes[pos])
    if b0 < 0x80:
        return (b0, 1)
    if b0 < 0xE0:
        return (((b0 & 0x1F) << 6) | (Int(bytes[pos + 1]) & 0x3F), 2)
    if b0 < 0xF0:
        return (
            ((b0 & 0x0F) << 12) | ((Int(bytes[pos + 1]) & 0x3F) << 6) | (Int(bytes[pos + 2]) & 0x3F),
            3,
        )
    return (
        ((b0 & 0x07) << 18)
        | ((Int(bytes[pos + 1]) & 0x3F) << 12)
        | ((Int(bytes[pos + 2]) & 0x3F) << 6)
        | (Int(bytes[pos + 3]) & 0x3F),
        4,
    )


def _bytes_sub(bytes: List[UInt8], start: Int, end: Int) -> String:
    """Byte range [start, end) of the cleaned input (boundaries are ASCII delimiters)."""
    return String(unsafe_from_utf8=Span(bytes)[start:end])


def _cps_of(s: String) -> List[Int]:
    var out = List[Int]()
    var b = s.as_bytes()
    var pos = 0
    var bl = List[UInt8]()
    for i in range(len(b)):
        bl.append(b[i])
    while pos < len(bl):
        var step = _decode_at(bl, pos)
        out.append(step[0])
        pos += step[1]
    return out^


def _lower(c: Int) -> Int:
    if c >= 65 and c <= 90:
        return c + 32
    return c


def _is_ascii_alpha(c: Int) -> Bool:
    return c != NO_CP and ((c >= 65 and c <= 90) or (c >= 97 and c <= 122))


def _is_ascii_digit(c: Int) -> Bool:
    return c != NO_CP and c >= 48 and c <= 57


def _is_ascii_alnum(c: Int) -> Bool:
    return _is_ascii_alpha(c) or _is_ascii_digit(c)


def _port_is_default(scheme: String, port: UInt16) -> Bool:
    var dp = default_port(scheme)
    return dp and dp.value() == port


def _parse_port_bytes(bytes: List[UInt8], start: Int, end: Int) raises -> UInt16:
    var port = 0
    for i in range(start, end):
        if bytes[i] < 48 or bytes[i] > 57:
            raise parse_error(ParseError.InvalidPort)
        port = port * 10 + (Int(bytes[i]) - 48)
        if port > 65535:
            raise parse_error(ParseError.InvalidPort)
    return UInt16(port)


struct Parser(Movable):
    var bytes: List[UInt8]
    var pointer: Int
    var state: State
    var has_base: Bool
    var base: Url
    var url: FlatUrlBuilder
    var buffer: String
    var at_sign_seen: Bool
    var inside_brackets: Bool
    var password_token_seen: Bool

    def __init__(out self, input: String, base: Optional[Url]):
        self.bytes = List[UInt8]()
        var ib = input.as_bytes()
        for i in range(len(ib)):
            self.bytes.append(ib[i])
        self.pointer = 0
        self.state = State.SchemeStart
        self.has_base = False
        self.base = Url.empty()
        if base:
            self.has_base = True
            self.base = base.value().copy()
        self.url = FlatUrlBuilder()
        self.buffer = String()
        self.at_sign_seen = False
        self.inside_brackets = False
        self.password_token_seen = False

    def run(mut self) raises:
        while True:
            if self.fast_forward_ascii():
                continue
            var step = _decode_at(self.bytes, self.pointer)
            var c = step[0]
            var ctrl = self.step(c)
            if ctrl == Control.Continue:
                if c == NO_CP:
                    return
                self.pointer += step[1]
            elif ctrl == Control.Reconsume:
                continue
            else:
                return

    def fast_forward_ascii(mut self) -> Bool:
        """Bulk-copies a run of unencoded ASCII in Path, Query or Fragment state."""
        var start = self.pointer
        var n = len(self.bytes)
        if start >= n:
            return False
        var special = self.url.is_special()
        var use_set: AsciiSet
        if self.state == State.Path:
            if len(self.buffer.as_bytes()) == 0 and self.bytes[start] == 46:
                return False
            use_set = SPECIAL_PATH_RUN if special else PATH_RUN
        elif self.state == State.Query:
            use_set = SPECIAL_QUERY if special else QUERY
        elif self.state == State.Fragment:
            use_set = FRAGMENT
        else:
            return False
        var length = n - start
        for i in range(start, n):
            if use_set.should_percent_encode(self.bytes[i]):
                length = i - start
                break
        if length == 0:
            return False
        var run = _bytes_sub(self.bytes, start, start + length)
        if self.state == State.Path:
            self.buffer += run
        elif self.state == State.Query:
            if not self.url.query:
                self.url.query = String()
            self.url.query = self.url.query.value() + run
        else:
            if not self.url.fragment:
                self.url.fragment = String()
            self.url.fragment = self.url.fragment.value() + run
        self.pointer = start + length
        return True

    def after_ascii_is(self, byte: UInt8) -> Bool:
        return self.pointer + 1 < len(self.bytes) and self.bytes[self.pointer + 1] == byte

    def is_authority_end(self, c: Int) -> Bool:
        return c == NO_CP or c == 47 or c == 63 or c == 35 or (self.url.is_special() and c == 92)

    def step(mut self, c: Int) raises -> Control:
        var st = self.state
        if st == State.SchemeStart:
            return self.step_scheme_start(c)
        if st == State.Scheme:
            return self.step_scheme(c)
        if st == State.NoScheme:
            return self.step_no_scheme(c)
        if st == State.SpecialRelativeOrAuthority:
            return self.step_special_relative_or_authority(c)
        if st == State.PathOrAuthority:
            return self.step_path_or_authority(c)
        if st == State.Relative:
            return self.step_relative(c)
        if st == State.RelativeSlash:
            return self.step_relative_slash(c)
        if st == State.SpecialAuthoritySlashes:
            return self.step_special_authority_slashes(c)
        if st == State.SpecialAuthorityIgnoreSlashes:
            return self.step_special_authority_ignore(c)
        if st == State.Authority:
            return self.step_authority(c)
        if st == State.Host:
            return self.step_host(c)
        if st == State.Port:
            return self.step_port(c)
        if st == State.File:
            return self.step_file(c)
        if st == State.FileSlash:
            return self.step_file_slash(c)
        if st == State.FileHost:
            return self.step_file_host(c)
        if st == State.PathStart:
            return self.step_path_start(c)
        if st == State.Path:
            return self.step_path(c)
        if st == State.OpaquePath:
            return self.step_opaque_path(c)
        if st == State.Query:
            return self.step_query(c)
        return self.step_fragment(c)

    def step_scheme_start(mut self, c: Int) -> Control:
        if _is_ascii_alpha(c):
            push_cp(self.url.scheme, _lower(c))
            self.state = State.Scheme
            return Control.Continue
        self.state = State.NoScheme
        return Control.Reconsume

    def step_scheme(mut self, c: Int) -> Control:
        if _is_ascii_alnum(c) or c == 43 or c == 45 or c == 46:
            push_cp(self.url.scheme, _lower(c))
            return Control.Continue
        if c == 58:  # ':'
            if self.url.scheme == "file":
                self.state = State.File
            elif self.url.is_special() and self.has_base and self.base.scheme() == self.url.scheme:
                self.state = State.SpecialRelativeOrAuthority
            elif self.url.is_special():
                self.state = State.SpecialAuthoritySlashes
            elif self.after_ascii_is(47):
                self.state = State.PathOrAuthority
                self.pointer += 1
            else:
                self.url.path = String()
                self.url.has_opaque_path = True
                self.state = State.OpaquePath
            return Control.Continue
        self.url.scheme = String()
        self.state = State.NoScheme
        self.pointer = 0
        return Control.Reconsume

    def step_no_scheme(mut self, c: Int) raises -> Control:
        if not self.has_base:
            raise parse_error(ParseError.RelativeUrlWithoutBase)
        if self.base.has_opaque_path:
            if c != 35:
                raise parse_error(ParseError.RelativeUrlWithCannotBeABaseBase)
            self.url.scheme = self.base.scheme()
            self.url.path = self.base.path()
            self.url.has_opaque_path = self.base.has_opaque_path
            self.url.query = self.base.query()
            self.url.fragment = String()
            self.state = State.Fragment
            return Control.Continue
        if self.base.scheme() == "file":
            self.state = State.File
        else:
            self.state = State.Relative
        return Control.Reconsume

    def step_special_relative_or_authority(mut self, c: Int) -> Control:
        if c == 47 and self.after_ascii_is(47):
            self.state = State.SpecialAuthorityIgnoreSlashes
            self.pointer += 1
            return Control.Continue
        self.state = State.Relative
        return Control.Reconsume

    def step_path_or_authority(mut self, c: Int) -> Control:
        if c == 47:
            self.state = State.Authority
            return Control.Continue
        self.state = State.Path
        return Control.Reconsume

    def _load_base_path(mut self):
        self.url.path = self.base.path()
        self.url.has_opaque_path = self.base.has_opaque_path

    def step_relative(mut self, c: Int) -> Control:
        self.url.scheme = self.base.scheme()
        if c == 47 or (self.url.is_special() and c == 92):
            self.state = State.RelativeSlash
            return Control.Continue
        self.url.copy_authority_from(self.base)
        self._load_base_path()
        if c == 63:
            return self.enter_query()
        if c == 35:
            self.url.query = self.base.query()
            return self.enter_fragment()
        if c != NO_CP:
            shorten_flat_path(self.url.scheme, self.url.path)
            self.state = State.Path
            return Control.Reconsume
        self.url.query = self.base.query()
        return Control.Done

    def step_relative_slash(mut self, c: Int) -> Control:
        if self.url.is_special() and (c == 47 or c == 92):
            self.state = State.SpecialAuthorityIgnoreSlashes
            return Control.Continue
        if c == 47:
            self.state = State.Authority
            return Control.Continue
        self.url.copy_authority_from(self.base)
        self.url.path = String()
        self.url.has_opaque_path = False
        self.state = State.Path
        return Control.Reconsume

    def step_special_authority_slashes(mut self, c: Int) -> Control:
        self.state = State.SpecialAuthorityIgnoreSlashes
        if c == 47 and self.after_ascii_is(47):
            self.pointer += 1
            return Control.Continue
        return Control.Reconsume

    def step_special_authority_ignore(mut self, c: Int) -> Control:
        if c == 47 or c == 92:
            return Control.Continue
        self.state = State.Authority
        return Control.Reconsume

    def try_fast_forward_authority(mut self) raises -> Bool:
        """Parses an `@`-free authority straight into host and port. False when `@` is seen."""
        var n = len(self.bytes)
        var start = self.pointer
        var special = self.url.is_special()
        var end = start
        var colon = -1
        var in_brackets = False
        while end < n:
            var b = self.bytes[end]
            if b == 64:  # '@'
                return False
            if b == 47 or b == 63 or b == 35:
                break
            if b == 92 and special:
                break
            if b == 91:
                in_brackets = True
            elif b == 93:
                in_brackets = False
            elif b == 58 and not in_brackets and colon < 0:
                colon = end
            end += 1
        if colon >= 0:
            if colon == start:
                raise parse_error(ParseError.EmptyHost)
            self.url.parse_host(_bytes_sub(self.bytes, start, colon), not special)
            if colon + 1 < end:
                var port = _parse_port_bytes(self.bytes, colon + 1, end)
                if _port_is_default(self.url.scheme, port):
                    self.url.port = None
                else:
                    self.url.port = port
        else:
            if start == end:
                if special:
                    raise parse_error(ParseError.EmptyHost)
                self.url.clear_host(True)
            else:
                self.url.parse_host(_bytes_sub(self.bytes, start, end), not special)
        self.pointer = end
        self.state = State.PathStart
        return True

    def step_authority(mut self, c: Int) raises -> Control:
        if (
            not self.at_sign_seen
            and not self.password_token_seen
            and not self.inside_brackets
            and len(self.buffer.as_bytes()) == 0
            and self.try_fast_forward_authority()
        ):
            return Control.Reconsume
        if c == 64:  # '@'
            if self.at_sign_seen:
                var prefixed = String("%40")
                prefixed += self.buffer
                self.buffer = prefixed^
            self.at_sign_seen = True
            var taken = self.buffer.copy()
            self.buffer = String()
            for ch in _cps_of(taken):
                if ch == 58 and not self.password_token_seen:  # ':'
                    self.password_token_seen = True
                    continue
                if self.password_token_seen:
                    encode_char(self.url.password, ch, USERINFO)
                else:
                    encode_char(self.url.username, ch, USERINFO)
            return Control.Continue
        if self.is_authority_end(c):
            if self.at_sign_seen and len(self.buffer.as_bytes()) == 0:
                raise parse_error(ParseError.EmptyHost)
            self.pointer -= len(self.buffer.as_bytes())
            self.buffer = String()
            self.state = State.Host
            return Control.Reconsume
        if c != NO_CP:
            push_cp(self.buffer, c)
        return Control.Continue

    def step_host(mut self, c: Int) raises -> Control:
        if c == 58 and not self.inside_brackets:  # ':'
            if len(self.buffer.as_bytes()) == 0:
                raise parse_error(ParseError.EmptyHost)
            self.url.parse_host(self.buffer, not self.url.is_special())
            self.buffer = String()
            self.state = State.Port
            return Control.Continue
        if self.is_authority_end(c):
            if len(self.buffer.as_bytes()) == 0:
                if self.url.is_special():
                    raise parse_error(ParseError.EmptyHost)
                self.url.clear_host(True)
            else:
                self.url.parse_host(self.buffer, not self.url.is_special())
                self.buffer = String()
            self.state = State.PathStart
            return Control.Reconsume
        if c != NO_CP:
            if c == 91:
                self.inside_brackets = True
            elif c == 93:
                self.inside_brackets = False
            push_cp(self.buffer, c)
        return Control.Continue

    def step_port(mut self, c: Int) raises -> Control:
        if _is_ascii_digit(c):
            push_cp(self.buffer, c)
            return Control.Continue
        if self.is_authority_end(c):
            var bb = self.buffer.as_bytes()
            if len(bb) > 0:
                var raw = List[UInt8]()
                for i in range(len(bb)):
                    raw.append(bb[i])
                var port = _parse_port_bytes(raw, 0, len(raw))
                if _port_is_default(self.url.scheme, port):
                    self.url.port = None
                else:
                    self.url.port = port
                self.buffer = String()
            self.state = State.PathStart
            return Control.Reconsume
        raise parse_error(ParseError.InvalidPort)

    def _remaining_starts_with_drive(self) -> Bool:
        """Rust starts_with_windows_drive_letter(input[pointer..])."""
        var n = len(self.bytes)
        var p = self.pointer
        if n - p < 2:
            return False
        if not _is_ascii_alpha(Int(self.bytes[p])):
            return False
        if not (self.bytes[p + 1] == 58 or self.bytes[p + 1] == 124):
            return False
        if n - p == 2:
            return True
        var c = self.bytes[p + 2]
        return c == 47 or c == 92 or c == 63 or c == 35

    def step_file(mut self, c: Int) -> Control:
        self.url.scheme = String("file")
        self.url.clear_host(True)
        if c == 47 or c == 92:
            self.state = State.FileSlash
            return Control.Continue
        if self.has_base and self.base.scheme() == "file":
            self.url.copy_host_from(self.base)
            self._load_base_path()
            if c == 63:
                return self.enter_query()
            if c == 35:
                self.url.query = self.base.query()
                return self.enter_fragment()
            if c != NO_CP:
                self.url.query = None
                if self._remaining_starts_with_drive():
                    self.url.path = String()
                else:
                    shorten_flat_path("file", self.url.path)
                self.state = State.Path
                return Control.Reconsume
            self.url.query = self.base.query()
            return Control.Done
        self.state = State.Path
        return Control.Reconsume

    def step_file_slash(mut self, c: Int) -> Control:
        if c == 47 or c == 92:
            self.state = State.FileHost
            return Control.Continue
        if self.has_base and self.base.scheme() == "file":
            self.url.copy_host_from(self.base)
            if not self._remaining_starts_with_drive():
                var first = self.base.first_path_segment()
                if first and is_normalized_windows_drive_letter(first.value()):
                    self.url.path += "/" + first.value()
        self.state = State.Path
        return Control.Reconsume

    def step_file_host(mut self, c: Int) raises -> Control:
        if not (c == NO_CP or c == 47 or c == 92 or c == 63 or c == 35):
            if c != NO_CP:
                push_cp(self.buffer, c)
            return Control.Continue
        if is_windows_drive_letter(self.buffer):
            self.state = State.Path
            return Control.Reconsume
        if len(self.buffer.as_bytes()) == 0:
            self.url.clear_host(True)
        else:
            self.url.parse_host(self.buffer, False)
            if host_internal_is_domain(self.url.host_internal) and self.url.host_str == "localhost":
                self.url.clear_host(True)
            self.buffer = String()
        self.state = State.PathStart
        return Control.Reconsume

    def step_path_start(mut self, c: Int) -> Control:
        if self.url.is_special():
            self.state = State.Path
            if c == 47 or c == 92:
                return Control.Continue
            return Control.Reconsume
        if c == 63:
            return self.enter_query()
        if c == 35:
            return self.enter_fragment()
        if c == 47:
            self.state = State.Path
            return Control.Continue
        if c != NO_CP:
            self.state = State.Path
            return Control.Reconsume
        return Control.Done

    def step_path(mut self, c: Int) -> Control:
        var is_sep = c == 47 or (self.url.is_special() and c == 92)
        if c == NO_CP or is_sep or c == 63 or c == 35:
            push_flat_path_segment(self.url.scheme, self.url.path, self.buffer, is_sep)
            if c == 63:
                return self.enter_query()
            if c == 35:
                return self.enter_fragment()
            if c == NO_CP:
                return Control.Done
            return Control.Continue
        if c != NO_CP:
            encode_char(self.buffer, c, PATH)
        return Control.Continue

    def step_opaque_path(mut self, c: Int) -> Control:
        if c == 63:
            return self.enter_query()
        if c == 35:
            return self.enter_fragment()
        if c == NO_CP:
            return Control.Done
        if c == 32:
            if self.after_ascii_is(63) or self.after_ascii_is(35):
                self.url.path += "%20"
            else:
                self.url.path += " "
            return Control.Continue
        var tmp = String()
        encode_char(tmp, c, CONTROLS)
        self.url.path += tmp
        return Control.Continue

    def step_query(mut self, c: Int) -> Control:
        if c == 35:
            return self.enter_fragment()
        if c == NO_CP:
            return Control.Done
        var set = SPECIAL_QUERY if self.url.is_special() else QUERY
        if not self.url.query:
            self.url.query = String()
        var q = self.url.query.value()
        encode_char(q, c, set)
        self.url.query = q^
        return Control.Continue

    def step_fragment(mut self, c: Int) -> Control:
        if c == NO_CP:
            return Control.Done
        if not self.url.fragment:
            self.url.fragment = String()
        var f = self.url.fragment.value()
        encode_char(f, c, FRAGMENT)
        self.url.fragment = f^
        return Control.Continue

    def enter_query(mut self) -> Control:
        self.url.query = String()
        self.state = State.Query
        return Control.Continue

    def enter_fragment(mut self) -> Control:
        self.url.fragment = String()
        self.state = State.Fragment
        return Control.Continue
