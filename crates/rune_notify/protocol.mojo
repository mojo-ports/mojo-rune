# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/protocol.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure parser for Windows toast protocol-activation links (`<scheme>://notification/<id>?<info>`)
and percent-encoded toast launch/action arguments.

Differences from the Rust source:
- Works on bytes (`List[UInt8]`) so slicing and the `..` / `\\` / control checks are byte exact.
- `rune_core::sort::small_sort_unstable_by` is replaced by an insertion sort. The sort is by
  (key, value) pairs, a total order, so the output equals Rust's for any input.
- `from_utf8_lossy` is emulated (`_lossy`): invalid sequences become U+FFFD using the maximal
  subpart rule of the Rust std.
- `str::trim` is limited to ASCII whitespace (Rust also trims some non-ASCII spaces).
- Control characters: ASCII C0 and DEL, plus U+0080..U+009F (`char::is_control`).
"""

from rune_notify.model import Click


comptime LINK_HOST: String = "notification"


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _to_string(b: List[UInt8], start: Int, end: Int) -> String:
    var out = List[UInt8]()
    for i in range(start, end):
        out.append(b[i])
    return String(unsafe_from_utf8=Span(out))


def _lower(b: UInt8) -> UInt8:
    if b >= 65 and b <= 90:
        return b + 32
    return b


def _is_alpha(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def _is_alnum(b: UInt8) -> Bool:
    return _is_alpha(b) or (b >= 48 and b <= 57)


def _eq_ignore_ascii_case(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if _lower(a[i]) != _lower(b[i]):
            return False
    return True


def _eq_ci_str(a: String, b: String) -> Bool:
    return _eq_ignore_ascii_case(_bytes(a), _bytes(b))


def _find(b: List[UInt8], needle: List[UInt8], start: Int) -> Int:
    """Index of the first `needle` at or after `start`, or -1."""
    var n = len(needle)
    var i = start
    while i + n <= len(b):
        var ok = True
        for j in range(n):
            if b[i + j] != needle[j]:
                ok = False
                break
        if ok:
            return i
        i += 1
    return -1


def is_valid_scheme(scheme: String) -> Bool:
    """Valid RFC 3986 scheme of at least two characters."""
    var b = _bytes(scheme)
    if len(b) < 2 or not _is_alpha(b[0]):
        return False
    for c in b:
        if not (_is_alnum(c) or c == 43 or c == 45 or c == 46):
            return False
    return True


def is_valid_activation_scheme(scheme: String) -> Bool:
    """A valid scheme that is not a standard web, script, file, or messaging scheme."""
    if not is_valid_scheme(scheme):
        return False
    var s = _bytes(scheme)
    var blocked = List[String]()
    blocked.append("about")
    blocked.append("blob")
    blocked.append("data")
    blocked.append("file")
    blocked.append("ftp")
    blocked.append("http")
    blocked.append("https")
    blocked.append("javascript")
    blocked.append("mailto")
    blocked.append("vbscript")
    blocked.append("ws")
    blocked.append("wss")
    for name in blocked:
        if _eq_ignore_ascii_case(s, _bytes(name)):
            return False
    return True


def _hex_val(c: UInt8) -> Int:
    if c >= 48 and c <= 57:
        return Int(c) - 48
    if c >= 97 and c <= 102:
        return Int(c) - 87
    if c >= 65 and c <= 70:
        return Int(c) - 55
    return -1


def _is_seq_lead(c: UInt8) -> Int:
    """Length of a UTF-8 sequence led by `c`, or 0 when `c` cannot lead one."""
    if c < 128:
        return 1
    if c >= 194 and c <= 223:
        return 2
    if c >= 224 and c <= 239:
        return 3
    if c >= 240 and c <= 244:
        return 4
    return 0


def _second_ok(lead: UInt8, c: UInt8) -> Bool:
    if lead == 224:
        return c >= 160 and c <= 191
    if lead == 237:
        return c >= 128 and c <= 159
    if lead == 240:
        return c >= 144 and c <= 191
    if lead == 244:
        return c >= 128 and c <= 143
    return c >= 128 and c <= 191


def _lossy(b: List[UInt8]) -> String:
    """`String::from_utf8_lossy`: each maximal invalid subpart becomes one U+FFFD."""
    var out = List[UInt8]()
    var n = len(b)
    var i = 0
    while i < n:
        var c = b[i]
        if c < 128:
            out.append(c)
            i += 1
            continue
        var want = _is_seq_lead(c)
        if want == 0:
            out.append(239)
            out.append(191)
            out.append(189)
            i += 1
            continue
        var k = 1
        while k < want and i + k < n:
            var ok: Bool
            if k == 1:
                ok = _second_ok(c, b[i + k])
            else:
                ok = b[i + k] >= 128 and b[i + k] <= 191
            if not ok:
                break
            k += 1
        if k == want:
            for j in range(want):
                out.append(b[i + j])
        else:
            out.append(239)
            out.append(191)
            out.append(189)
        i += k
    return String(unsafe_from_utf8=Span(out))


def _unpercent(s: String) -> String:
    var b = _bytes(s)
    var n = len(b)
    var out = List[UInt8]()
    var i = 0
    while i < n:
        var decoded = -1
        if b[i] == 37 and i + 2 < n:
            var h0 = _hex_val(b[i + 1])
            var h1 = _hex_val(b[i + 2])
            if b[i + 1] == 43:
                # Rust's from_str_radix accepts a leading '+'.
                decoded = h1
            elif h0 >= 0 and h1 >= 0:
                decoded = h0 * 16 + h1
        if decoded >= 0:
            out.append(UInt8(decoded))
            i += 3
        else:
            out.append(b[i])
            i += 1
    return _lossy(out)


def _pair_less(a: Tuple[String, String], b: Tuple[String, String]) -> Bool:
    var ak = _bytes(a[0])
    var bk = _bytes(b[0])
    var n = min(len(ak), len(bk))
    for i in range(n):
        if ak[i] != bk[i]:
            return ak[i] < bk[i]
    if len(ak) != len(bk):
        return len(ak) < len(bk)
    var av = _bytes(a[1])
    var bv = _bytes(b[1])
    var m = min(len(av), len(bv))
    for i in range(m):
        if av[i] != bv[i]:
            return av[i] < bv[i]
    return len(av) < len(bv)


def decode_args(args: String) -> List[Tuple[String, String]]:
    """Decodes percent-encoded `key=value&key=value` arguments, sorted by pair."""
    var b = _bytes(args)
    var pairs = List[Tuple[String, String]]()
    var start = 0
    var n = len(b)
    for i in range(n + 1):
        if i == n or b[i] == 38:
            if i > start:
                var eq = -1
                for j in range(start, i):
                    if b[j] == 61:
                        eq = j
                        break
                if eq >= 0:
                    pairs.append(
                        (
                            _unpercent(_to_string(b, start, eq)),
                            _unpercent(_to_string(b, eq + 1, i)),
                        )
                    )
                else:
                    pairs.append((_unpercent(_to_string(b, start, i)), ""))
            start = i + 1
    # Insertion sort; equal pairs are identical, so stability does not matter.
    for i in range(1, len(pairs)):
        var j = i
        while j > 0 and _pair_less(pairs[j], pairs[j - 1]):
            var tmp = pairs[j].copy()
            pairs[j] = pairs[j - 1].copy()
            pairs[j - 1] = tmp^
            j -= 1
    return pairs^


def _has_control(s: String) -> Bool:
    var b = _bytes(s)
    for i in range(len(b)):
        var c = b[i]
        if c < 32 or c == 127:
            return True
        if c == 194 and i + 1 < len(b) and b[i + 1] >= 128 and b[i + 1] <= 159:
            return True
    return False


def _contains_sep(s: String) -> Bool:
    for c in _bytes(s):
        if c == 47 or c == 92:
            return True
    return False


def parse_protocol_click(url: String, expected_scheme: String) -> Optional[Click]:
    """Parses `<scheme>://notification/<id>?<info>`; see protocol.rs for the rules."""
    if not is_valid_activation_scheme(expected_scheme):
        return None
    var trimmed = _bytes(String(url.strip()))
    var sep = _find(trimmed, _bytes("://"), 0)
    if sep < 0:
        return None
    var head = _to_string(trimmed, 0, sep)
    if not _eq_ci_str(head, expected_scheme):
        return None
    var rest_start = sep + 3

    var hl = len(LINK_HOST.as_bytes())
    if len(trimmed) - rest_start < hl + 1:
        return None
    if not _eq_ci_str(_to_string(trimmed, rest_start, rest_start + hl), LINK_HOST):
        return None
    if trimmed[rest_start + hl] != 47:
        return None
    var rest = rest_start + hl + 1
    for i in range(rest, len(trimmed)):
        if trimmed[i] == 35:
            return None
    var q = -1
    for i in range(rest, len(trimmed)):
        if trimmed[i] == 63:
            q = i
            break
    var path_end = len(trimmed) if q < 0 else q
    var query = "" if q < 0 else _to_string(trimmed, q + 1, len(trimmed))
    var id_end = path_end
    if id_end > rest and trimmed[id_end - 1] == 47:
        id_end -= 1
    if id_end == rest:
        return None
    var raw_id = _to_string(trimmed, rest, id_end)
    if _contains_sep(raw_id):
        return None
    var id = _unpercent(raw_id)
    if len(id.as_bytes()) == 0 or id == "." or id == ".." or _contains_sep(id) or _has_control(id):
        return None
    return Click(id^, decode_args(query))
