# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/linux/ssip.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure SSIP (speech-dispatcher) wire codec: reply/event parser, SMTP dot-stuffing, SSML `<mark>`
word-checkpoint injector, voice-list parser, rate/pitch/volume mapping, and endpoint resolution.

Changes from Rust:
- `Option<T>` becomes `Optional[T]`, or a flag plus a value where Rust stores a struct.
- `SsipMessage` is a struct with `is_reply` and two payload fields (Mojo 1.3 has no payload enums).
  `SsipEvent` is a struct with `code` (700..705) and `msg_id`/`mark`.
- `SsipEndpoint` is a struct with `is_unix`; `path` is used for Unix and `host`/`port` for TCP.
- `std::net::Ipv6Addr::from_str` is a hand-written validator (RFC 4291 text form with an optional
  embedded IPv4 tail). Zone IDs (`%...`) are accepted as Rust does.
- Floats are `Float64` (Rust `f32` values widen exactly; rounding of the mapped result can differ
  only on exact half-way cases). `log2` and `round` come from `std.math`. Rust's `as i32` on NaN gives 0,
  kept here.
- Byte-level scanning is used where Rust works on `char`s. Every escaped character and separator
  is ASCII, so it cannot match inside a multi-byte UTF-8 sequence.
"""

from std.math import log2, round, isnan
from rune_speech.model import SpeechVoice, SpeechVoiceQuality
from rune_speech.utf16 import next_word_range


comptime MAX_SSML_MARKS: Int = 4096
comptime DEFAULT_SSIP_PORT: Int = 6560


def _b(c: String) -> UInt8:
    return c.as_bytes()[0]


def _is_digit(c: UInt8) -> Bool:
    return c >= _b("0") and c <= _b("9")


def _is_hex(c: UInt8) -> Bool:
    return _is_digit(c) or (c >= _b("a") and c <= _b("f")) or (c >= _b("A") and c <= _b("F"))


def _all_digits(s: String) -> Bool:
    var b = s.as_bytes()
    if len(b) == 0:
        return False
    for i in range(len(b)):
        if not _is_digit(b[i]):
            return False
    return True


def _parse_u64(s: String) -> Optional[UInt64]:
    """Decimal `u64`, rejecting empty, non-digit and overflowing input (Rust `parse::<u64>`)."""
    if not _all_digits(s):
        return None
    var v = UInt64(0)
    var max_v = UInt64(18446744073709551615)
    for c in s.as_bytes():
        var d = UInt64(c - _b("0"))
        if v > (max_v - d) // 10:
            return None
        v = v * 10 + d
    return v


def _parse_port(s: String) -> Optional[Int]:
    """Decimal `u16` port."""
    if not _all_digits(s):
        return None
    var v = 0
    for c in s.as_bytes():
        v = v * 10 + Int(c - _b("0"))
        if v > 65535:
            return None
    return v


def _split_on(s: String, sep: UInt8) -> List[String]:
    """Splits on every `sep` byte, keeping empty pieces (like Rust `split`)."""
    var out = List[String]()
    var b = s.as_bytes()
    var start = 0
    for i in range(len(b)):
        if b[i] == sep:
            out.append(String(s[byte=start:i]))
            start = i + 1
    out.append(String(s[byte=start:]))
    return out^


def _is_space(c: UInt8) -> Bool:
    return c == 32 or (c >= 9 and c <= 13)


def _trim(s: String) -> String:
    """ASCII whitespace trim (Rust `trim` also trims non-ASCII Unicode whitespace; SSIP fields are ASCII)."""
    var b = s.as_bytes()
    var start = 0
    var end = len(b)
    while start < end and _is_space(b[start]):
        start += 1
    while end > start and _is_space(b[end - 1]):
        end -= 1
    return String(s[byte=start:end])


def _find_byte(s: String, needle: String) -> Int:
    """Index of the first occurrence of the single ASCII byte `needle`, or -1."""
    var b = s.as_bytes()
    var c = needle.as_bytes()[0]
    for i in range(len(b)):
        if b[i] == c:
            return i
    return -1


def _rfind_byte(s: String, needle: String) -> Int:
    var b = s.as_bytes()
    var c = needle.as_bytes()[0]
    var i = len(b)
    while i > 0:
        i -= 1
        if b[i] == c:
            return i
    return -1


def _find_str(s: String, pat: String) -> Int:
    var b = s.as_bytes()
    var p = pat.as_bytes()
    if len(p) == 0:
        return 0
    for i in range(len(b) - len(p) + 1):
        var ok = True
        for j in range(len(p)):
            if b[i + j] != p[j]:
                ok = False
                break
        if ok:
            return i
    return -1


def _eq_ignore_ascii_case(a: String, b: String) -> Bool:
    var x = a.as_bytes()
    var y = b.as_bytes()
    if len(x) != len(y):
        return False
    for i in range(len(x)):
        var p = x[i]
        var q = y[i]
        if p >= 65 and p <= 90:
            p += 32
        if q >= 65 and q <= 90:
            q += 32
        if p != q:
            return False
    return True


def _rtrim_slashes(s: String) -> String:
    var n = s.byte_length()
    var b = s.as_bytes()
    var end = n
    while end > 0 and b[end - 1] == _b("/"):
        end -= 1
    return String(s[byte=0:end])


@fieldwise_init
struct SsipReply(Copyable, Movable):
    """Synchronous SSIP command reply (codes 100..599)."""

    var code: Int
    var lines: List[String]
    var message: String

    def is_ok(self) -> Bool:
        return self.code >= 200 and self.code < 300


struct SsipEvent(Copyable, Movable):
    """Asynchronous SSIP notification (700..705). `mark` is set only for 700 INDEX MARK."""

    var code: Int
    var msg_id: UInt64
    var mark: String

    def __init__(out self, code: Int, msg_id: UInt64, mark: String = ""):
        self.code = code
        self.msg_id = msg_id
        self.mark = mark

    def __eq__(self, other: SsipEvent) -> Bool:
        return self.code == other.code and self.msg_id == other.msg_id and self.mark == other.mark


struct SsipMessage(Copyable, Movable):
    """Either a reply (`is_reply`, `reply`) or an event (`event`), as `SsipParser` yields them."""

    var is_reply: Bool
    var reply: SsipReply
    var event: SsipEvent

    def __init__(out self, var reply: SsipReply):
        self.is_reply = True
        self.reply = reply^
        self.event = SsipEvent(0, 0)

    def __init__(out self, var event: SsipEvent):
        self.is_reply = False
        self.reply = SsipReply(0, List[String](), String())
        self.event = event^


struct SsipParser(Movable):
    """Incremental line-oriented SSIP parser. `pending_code` is -1 when no multi-line block is open."""

    var pending_code: Int
    var pending_lines: List[String]

    def __init__(out self):
        self.pending_code = -1
        self.pending_lines = List[String]()

    def feed_line(mut self, raw_line: String) -> Optional[SsipMessage]:
        """Feeds one line (CR/LF stripped here). Returns a message when a terminating `NNN ` line arrives."""
        var line = String(raw_line)
        var n = line.byte_length()
        var lb = line.as_bytes()
        while n > 0 and (lb[n - 1] == 13 or lb[n - 1] == 10):
            n -= 1
        var trimmed = String(line[byte=0:n])
        line = trimmed^
        lb = line.as_bytes()
        if n < 4 or not (_is_digit(lb[0]) and _is_digit(lb[1]) and _is_digit(lb[2])):
            return None
        var sep = lb[3]
        if sep != _b("-") and sep != _b(" "):
            return None
        var code = Int(lb[0] - _b("0")) * 100 + Int(lb[1] - _b("0")) * 10 + Int(lb[2] - _b("0"))
        var payload = String(line[byte=4:])
        if sep == _b("-"):
            if self.pending_code != code:
                self.pending_code = code
                self.pending_lines = List[String]()
            self.pending_lines.append(payload)
            return None
        var lines = List[String]()
        if self.pending_code == code:
            lines = self.pending_lines^
            self.pending_lines = List[String]()
        else:
            self.pending_lines = List[String]()
        self.pending_code = -1
        return _classify_block(code, lines^, payload)


def _classify_block(code: Int, var lines: List[String], message: String) -> Optional[SsipMessage]:
    if code >= 700 and code <= 705:
        var msg_id = UInt64(0)
        if len(lines) > 0:
            var parsed = _parse_u64(_trim(lines[0]))
            if parsed:
                msg_id = parsed.value()
        var mark = String()
        if code == 700 and len(lines) > 2:
            mark = lines[2]
        return SsipMessage(SsipEvent(code, msg_id, mark))
    return SsipMessage(SsipReply(code, lines^, message))


def build_ssml_with_marks(text: String) -> String:
    """`<speak>` document with `<mark name="w{start}_{end}"/>` before each word (capped at `MAX_SSML_MARKS`)."""
    var out = String("<speak>")
    var n = text.byte_length()
    var cursor = 0
    var marks = 0
    while marks < MAX_SSML_MARKS:
        var word_opt = next_word_range(text, cursor)
        if not word_opt:
            break
        var word = word_opt.value()
        if word[0] > cursor:
            _push_xml_escaped(out, text, cursor, word[0])
        out += '<mark name="w' + String(word[0]) + "_" + String(word[1]) + '"/>'
        _push_xml_escaped(out, text, word[0], word[1])
        cursor = word[1]
        marks += 1
    if cursor < n:
        _push_xml_escaped(out, text, cursor, n)
    out += "</speak>"
    return out^


def _xml_entity(c: UInt8) -> String:
    """Entity for one of `& < > " '`, or "" for any other byte."""
    if c == _b("&"):
        return "&amp;"
    if c == _b("<"):
        return "&lt;"
    if c == _b(">"):
        return "&gt;"
    if c == _b('"'):
        return "&quot;"
    if c == _b("'"):
        return "&apos;"
    return String("")


def _push_xml_escaped(mut out: String, text: String, start: Int, end: Int):
    """Appends `text[start:end]` with the five XML entities escaped (ASCII bytes only; see header)."""
    var b = text.as_bytes()
    var seg = start
    for i in range(start, end):
        var rep = _xml_entity(b[i])
        if rep.byte_length() == 0:
            continue
        out += String(text[byte=seg:i])
        out += rep
        seg = i + 1
    out += String(text[byte=seg:end])


def parse_msg_id(s: String) -> Optional[UInt64]:
    """A `225-<msg_id>` payload: trimmed decimal `u64` (Rust `trim().parse::<u64>()`)."""
    return _parse_u64(_trim(s))


def parse_word_mark(mark: String) -> Optional[Tuple[Int, Int]]:
    """Parses `w{start}_{end}` into a UTF-8 byte range (`start <= end`)."""
    var b = mark.as_bytes()
    if len(b) == 0 or b[0] != _b("w"):
        return None
    var body = String(mark[byte=1:])
    var parts = _split_on(body, _b("_"))
    if len(parts) != 2:
        return None
    if not (_all_digits(parts[0]) and _all_digits(parts[1])):
        return None
    var start = Int(_parse_u64(parts[0]).or_else(UInt64(0)))
    var end = Int(_parse_u64(parts[1]).or_else(UInt64(0)))
    if start > end:
        return None
    return (start, end)


def dot_stuff_payload(payload: String) -> String:
    """SMTP dot-stuffing: each line gets CRLF, leading dots are doubled, then `.\\r\\n` ends the data."""
    var out = String()
    var pieces = _split_on(payload, _b("\n"))
    for p in pieces:
        var clean = String(p)
        var cb = clean.as_bytes()
        if len(cb) > 0 and cb[len(cb) - 1] == 13:
            var stripped = String(clean[byte=0 : len(cb) - 1])
            clean = stripped^
            cb = clean.as_bytes()
        if len(cb) > 0 and cb[0] == _b("."):
            out += "."
        out += clean
        out += "\r\n"
    out += ".\r\n"
    return out^


def _normalize_lang_tag(raw: String) -> String:
    if _eq_ignore_ascii_case(raw, "none"):
        return String("")
    var out = String()
    var b = raw.as_bytes()
    var seg = 0
    for i in range(len(b)):
        if b[i] == _b("_"):
            out += String(raw[byte=seg:i])
            out += "-"
            seg = i + 1
    out += String(raw[byte=seg:])
    return out^


def parse_voice_list(lines: List[String]) -> List[SpeechVoice]:
    """Parses `249-Name<TAB>Lang<TAB>Variant` lines. `is_default` marks the first input line only."""
    var voices = List[SpeechVoice]()
    for idx in range(len(lines)):
        var parts = _split_on(lines[idx], _b("\t"))
        var name = _trim(parts[0])
        var lang_raw = _trim(parts[1]) if len(parts) > 1 else String("")
        if name.byte_length() == 0:
            continue
        var language = _normalize_lang_tag(lang_raw)
        var v = SpeechVoice(name, name, language)
        v = v.with_quality(SpeechVoiceQuality.Standard).with_default(idx == 0).with_local_service(True)
        voices.append(v^)
    return voices^


def _clamp_round(x: Float64, lo: Float64, hi: Float64) -> Int:
    if isnan(x):
        return 0
    var r = round(x)
    if r < lo:
        r = lo
    if r > hi:
        r = hi
    return Int(r)


def map_rate(rate: Float64) -> Int:
    """Speaking rate (0.1..4.0, 1.0 -> 0) into SSIP -100..+100."""
    return _clamp_round(50.0 * log2(rate), -100.0, 100.0)


def map_pitch(pitch: Float64) -> Int:
    """Pitch (0.5..2.0, 1.0 -> 0) into SSIP -100..+100."""
    return _clamp_round(100.0 * log2(pitch), -100.0, 100.0)


def map_volume(volume: Float64) -> Int:
    """Volume (0.0..1.0, 1.0 -> +100, 0.0 -> -100) into SSIP -100..+100."""
    return _clamp_round(volume * 200.0 - 100.0, -100.0, 100.0)


def sanitize_command_arg(value: String) -> String:
    """Drops CR, LF and NUL so a value stays on one SSIP command line."""
    var out = String()
    var b = value.as_bytes()
    var seg = 0
    for i in range(len(b)):
        var c = b[i]
        if c == 13 or c == 10 or c == 0:
            out += String(value[byte=seg:i])
            seg = i + 1
    out += String(value[byte=seg:])
    return out^


struct SsipEndpoint(Copyable, Movable):
    """Parsed `SPEECHD_ADDRESS` (or derived) target: a Unix socket path, or a TCP host and port."""

    var is_unix: Bool
    var path: String
    var host: String
    var port: Int

    def __init__(out self, is_unix: Bool, path: String, host: String, port: Int):
        self.is_unix = is_unix
        self.path = path
        self.host = host
        self.port = port

    @staticmethod
    def unix(path: String) -> SsipEndpoint:
        return SsipEndpoint(True, path, String(), 0)

    @staticmethod
    def tcp(host: String, port: Int) -> SsipEndpoint:
        return SsipEndpoint(False, String(), host, port)

    def __eq__(self, other: SsipEndpoint) -> Bool:
        return (
            self.is_unix == other.is_unix
            and self.path == other.path
            and self.host == other.host
            and self.port == other.port
        )


def _is_ipv4(s: String) -> Bool:
    var parts = _split_on(s, _b("."))
    if len(parts) != 4:
        return False
    for p in parts:
        if not _all_digits(p) or p.byte_length() > 3:
            return False
        if p.byte_length() > 1 and p.as_bytes()[0] == _b("0"):
            return False
        var v = 0
        for c in p.as_bytes():
            v = v * 10 + Int(c - _b("0"))
        if v > 255:
            return False
    return True


def _ipv6_groups(part: String, allow_v4_tail: Bool) -> Int:
    """Number of 16-bit groups in `part` (an IPv4 tail counts as 2), or -1 if invalid."""
    if part.byte_length() == 0:
        return 0
    var pieces = _split_on(part, _b(":"))
    var count = 0
    for i in range(len(pieces)):
        var p = pieces[i]
        if i == len(pieces) - 1 and allow_v4_tail and _find_byte(p, ".") >= 0:
            if not _is_ipv4(p):
                return -1
            count += 2
        else:
            var pb = p.as_bytes()
            if len(pb) < 1 or len(pb) > 4:
                return -1
            for c in pb:
                if not _is_hex(c):
                    return -1
            count += 1
    return count


def _is_ipv6_addr(s: String) -> Bool:
    if s.byte_length() == 0:
        return False
    var dc = _find_str(s, "::")
    if dc >= 0:
        var left = String(s[byte=0:dc])
        var right = String(s[byte=dc + 2:])
        if _find_str(right, "::") >= 0:
            return False
        var l = _ipv6_groups(left, False)
        var r = _ipv6_groups(right, True)
        return l >= 0 and r >= 0 and l + r <= 7
    return _ipv6_groups(s, True) == 8


def _is_valid_ipv6_host(host: String) -> Bool:
    """Accepts `addr` or `addr%zone`; the zone must be non-empty with no whitespace or control bytes."""
    var pct = _find_byte(host, "%")
    var addr = host
    if pct >= 0:
        var zone = String(host[byte=pct + 1:])
        if zone.byte_length() == 0:
            return False
        for c in zone.as_bytes():
            if c <= 32 or c == 127:
                return False
        addr = String(host[byte=0:pct])
    return _is_ipv6_addr(addr)


def _parse_inet_socket(raw: String) -> Optional[SsipEndpoint]:
    var r = _trim(raw)
    var rb = r.as_bytes()
    if len(rb) == 0:
        return None
    if rb[0] == _b("["):
        var rest = String(r[byte=1:])
        var close = _find_byte(rest, "]")
        if close < 0:
            return None
        var host = _trim(String(rest[byte=0:close]))
        var tail = String(rest[byte=close + 1:])
        if not _is_valid_ipv6_host(host):
            return None
        var port = DEFAULT_SSIP_PORT
        if tail.byte_length() > 0:
            if tail.as_bytes()[0] != _b(":"):
                return None
            var p = _parse_port(String(tail[byte=1:]))
            if not p:
                return None
            port = p.value()
        return SsipEndpoint.tcp(host, port)
    var colons = 0
    for c in rb:
        if c == _b(":"):
            colons += 1
    if colons > 1:
        if _is_valid_ipv6_host(r):
            return SsipEndpoint.tcp(r, DEFAULT_SSIP_PORT)
        return None
    var last = _rfind_byte(r, ":")
    if last >= 0:
        var host = String(r[byte=0:last])
        if host.byte_length() == 0:
            return None
        var p = _parse_port(String(r[byte=last + 1:]))
        if not p:
            return None
        return SsipEndpoint.tcp(host, p.value())
    return SsipEndpoint.tcp(r, DEFAULT_SSIP_PORT)


def resolve_endpoint(
    speechd_address: Optional[String],
    xdg_runtime_dir: Optional[String],
    home: Optional[String],
) -> Optional[SsipEndpoint]:
    """`SPEECHD_ADDRESS`, then `$XDG_RUNTIME_DIR/speech-dispatcher/speechd.sock`, then `$HOME/...`."""
    if speechd_address:
        var addr = _trim(speechd_address.value())
        if addr.byte_length() > 0:
            if addr.startswith("unix_socket:"):
                var p = _trim(String(addr[byte=12:]))
                if p.byte_length() > 0:
                    return SsipEndpoint.unix(p)
            elif addr.startswith("inet_socket:"):
                var ep = _parse_inet_socket(String(addr[byte=12:]))
                if ep:
                    return ep.value().copy()
            else:
                return SsipEndpoint.unix(addr)
    if xdg_runtime_dir:
        var xdg = _trim(xdg_runtime_dir.value())
        if xdg.byte_length() > 0:
            return SsipEndpoint.unix(_rtrim_slashes(xdg) + "/speech-dispatcher/speechd.sock")
    if home:
        var h = _trim(home.value())
        if h.byte_length() > 0:
            return SsipEndpoint.unix(_rtrim_slashes(h) + "/.speech-dispatcher/speechd.sock")
    return None
