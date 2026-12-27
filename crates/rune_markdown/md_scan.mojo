# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/inlines/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Inline scanners for backticks, autolinks, raw HTML, bare URLs, and optional math.

All scanners work on absolute `[start, end)` windows of a byte buffer. The plain-text trigger
masks and SWAR scans of the Rust version are dropped (they are fast paths only).
"""

from rune_markdown.md_html import (
    TagScanKind,
    scan_close_tag,
    scan_open_tag_cached,
)
from rune_markdown.md_types import LinkType
from rune_markdown.md_util import (
    find_byte,
    find_byte2,
    find_bytes,
    is_ascii_alnum,
    is_ascii_alpha,
    is_ascii_punct,
    is_ascii_ws,
    starts_with,
    to_ascii_lower,
)

comptime SMALL_BACKTICK_MAX = 32


struct FailCache(Copyable, Movable):
    """Monotonic failure watermarks preventing repeated scans to EOF when a closer is absent."""

    var no_angle_close: Int
    var no_link_angle_close: Int
    var no_comment_close: Int
    var no_pi_close: Int
    var no_cdata_close: Int
    var no_single_quote: Int
    var no_double_quote: Int
    var no_single_dollar: Int
    var no_double_dollar: Int
    var no_close_paren: Int
    var no_close_bracket: Int

    def __init__(out self):
        self.no_angle_close = 0
        self.no_link_angle_close = 0
        self.no_comment_close = 0
        self.no_pi_close = 0
        self.no_cdata_close = 0
        self.no_single_quote = 0
        self.no_double_quote = 0
        self.no_single_dollar = 0
        self.no_double_dollar = 0
        self.no_close_paren = 0
        self.no_close_bracket = 0

    def clear(mut self):
        self.no_angle_close = 0
        self.no_link_angle_close = 0
        self.no_comment_close = 0
        self.no_pi_close = 0
        self.no_cdata_close = 0
        self.no_single_quote = 0
        self.no_double_quote = 0
        self.no_single_dollar = 0
        self.no_double_dollar = 0
        self.no_close_paren = 0
        self.no_close_bracket = 0


struct BacktickIndex(Movable):
    """Monotonic backtick-closer index: first run of exactly `len` backticks starting at or after
    `open_end` (callers pass non-decreasing `open_end` directly after a maximal run)."""

    var small_cursor: List[Int]
    var small_last: List[Int]
    var scanned_to_eof: Bool
    var overflow_built: Bool
    # run lengths (> 32) with their flat [start, end, start, end, ...] run lists and cursors
    var ov_lens: List[Int]
    var ov_runs: List[List[Int]]
    var ov_cursor: List[Int]

    def __init__(out self):
        # Allocated lazily by `find_close`: most inline spans contain no backtick at all.
        self.small_cursor = List[Int]()
        self.small_last = List[Int]()
        self.scanned_to_eof = False
        self.overflow_built = False
        self.ov_lens = List[Int]()
        self.ov_runs = List[List[Int]]()
        self.ov_cursor = List[Int]()

    def clear(mut self):
        for k in range(len(self.small_cursor)):
            self.small_cursor[k] = 0
            self.small_last[k] = 0
        self.scanned_to_eof = False
        if self.overflow_built:
            self.ov_lens.clear()
            self.ov_runs.clear()
            self.ov_cursor.clear()
            self.overflow_built = False

    def find_close(mut self, bytes: List[UInt8], end: Int, open_end: Int, length: Int) -> Tuple[Int, Int]:
        """Returns `(close_start, close_end)` within `bytes[..end]`, or `(-1, -1)`."""
        if length == 0 or open_end >= end:
            return (-1, -1)
        if len(self.small_cursor) == 0:
            self.small_cursor = List[Int](length=SMALL_BACKTICK_MAX, fill=0)
            self.small_last = List[Int](length=SMALL_BACKTICK_MAX, fill=0)
        if length <= SMALL_BACKTICK_MAX:
            var idx = length - 1
            if self.scanned_to_eof and self.small_last[idx] < open_end:
                return (-1, -1)
            var scan_from = max(open_end, self.small_cursor[idx])
            var i = scan_from
            while True:
                var start = find_byte(bytes, 96, i, end)
                if start < 0:
                    break
                i = start + 1
                while i < end and bytes[i] == 96:
                    i += 1
                var run_len = i - start
                if run_len <= SMALL_BACKTICK_MAX:
                    var r_idx = run_len - 1
                    if start > self.small_last[r_idx]:
                        self.small_last[r_idx] = start
                if run_len == length:
                    self.small_cursor[idx] = start
                    return (start, i)
            self.small_cursor[idx] = end
            if scan_from == open_end:
                self.scanned_to_eof = True
            return (-1, -1)
        if not self.overflow_built:
            self.overflow_built = True
            var i = open_end
            while True:
                var start = find_byte(bytes, 96, i, end)
                if start < 0:
                    break
                i = start + 1
                while i < end and bytes[i] == 96:
                    i += 1
                var run_len = i - start
                if run_len <= SMALL_BACKTICK_MAX:
                    var r_idx = run_len - 1
                    if start > self.small_last[r_idx]:
                        self.small_last[r_idx] = start
                else:
                    var oi = -1
                    for q in range(len(self.ov_lens)):
                        if self.ov_lens[q] == run_len:
                            oi = q
                            break
                    if oi < 0:
                        oi = len(self.ov_lens)
                        self.ov_lens.append(run_len)
                        self.ov_runs.append(List[Int]())
                        self.ov_cursor.append(0)
                    self.ov_runs[oi].append(start)
                    self.ov_runs[oi].append(i)
            self.scanned_to_eof = True
        var oi = -1
        for q in range(len(self.ov_lens)):
            if self.ov_lens[q] == length:
                oi = q
                break
        if oi < 0:
            return (-1, -1)
        var cursor = self.ov_cursor[oi]
        var cnt = len(self.ov_runs[oi]) // 2
        while cursor < cnt and self.ov_runs[oi][cursor * 2] < open_end:
            cursor += 1
        self.ov_cursor[oi] = cursor
        if cursor < cnt:
            return (self.ov_runs[oi][cursor * 2], self.ov_runs[oi][cursor * 2 + 1])
        return (-1, -1)


struct AutolinkScan(Copyable, Movable):
    var ok: Bool
    var link_type: LinkType
    var inner_start: Int
    var inner_end: Int
    var total_end: Int

    def __init__(out self):
        self.ok = False
        self.link_type = LinkType.Autolink
        self.inner_start = 0
        self.inner_end = 0
        self.total_end = 0


def _is_uri_autolink(bytes: List[UInt8], s: Int, e: Int) -> Bool:
    var colon = find_byte(bytes, 58, s, e)
    if colon < 0:
        return False
    var rel = colon - s
    if rel < 2 or rel > 32 or not is_ascii_alpha(bytes[s]):
        return False
    for k in range(s + 1, colon):
        var b = bytes[k]
        if not (is_ascii_alnum(b) or b == 43 or b == 46 or b == 45):
            return False
    return True


def _is_email_local(b: UInt8) -> Bool:
    if is_ascii_alnum(b):
        return True
    # . ! # $ % & ' * + / = ? ^ _ ` { | } ~ -
    return (
        b == 46
        or b == 33
        or b == 35
        or b == 36
        or b == 37
        or b == 38
        or b == 39
        or b == 42
        or b == 43
        or b == 47
        or b == 61
        or b == 63
        or b == 94
        or b == 95
        or b == 96
        or b == 123
        or b == 124
        or b == 125
        or b == 126
        or b == 45
    )


def _is_email_autolink(bytes: List[UInt8], s: Int, e: Int) -> Bool:
    var at = find_byte(bytes, 64, s, e)
    if at < 0:
        return False
    if at == s or at + 1 >= e:
        return False
    for k in range(s, at):
        if not _is_email_local(bytes[k]):
            return False
    var label_start = at + 1
    while True:
        var dot = find_byte(bytes, 46, label_start, e)
        var label_end = dot if dot >= 0 else e
        var n = label_end - label_start
        if n == 0 or n > 63 or bytes[label_start] == 45 or bytes[label_end - 1] == 45:
            return False
        for k in range(label_start, label_end):
            if not (is_ascii_alnum(bytes[k]) or bytes[k] == 45):
                return False
        if dot < 0:
            break
        label_start = dot + 1
    return True


def scan_autolink(bytes: List[UInt8], end: Int, start: Int, mut cache: FailCache) -> AutolinkScan:
    """Scans a CommonMark section 6.5 URI/email autolink at `bytes[start] == '<'` within `[..end]`."""
    var res = AutolinkScan()
    if start < cache.no_angle_close or start >= end or bytes[start] != 60:
        return res^
    var inner_start = start + 1
    var i = inner_start
    while i < end:
        var b = bytes[i]
        if b == 62:
            break
        if b <= 0x20 or b == 0x7F or b == 60:
            return res^
        i += 1
    if i >= end:
        cache.no_angle_close = end
        return res^
    if _is_uri_autolink(bytes, inner_start, i):
        res.ok = True
        res.link_type = LinkType.Autolink
        res.inner_start = inner_start
        res.inner_end = i
        res.total_end = i + 1
        return res^
    if _is_email_autolink(bytes, inner_start, i):
        res.ok = True
        res.link_type = LinkType.Email
        res.inner_start = inner_start
        res.inner_end = i
        res.total_end = i + 1
        return res^
    return res^


def scan_inline_html(bytes: List[UInt8], end: Int, start: Int, mut cache: FailCache) -> Int:
    """Scans a CommonMark section 6.6 raw inline HTML construct at `bytes[start] == '<'`.

    Returns the exclusive end offset, or -1.
    """
    if start < cache.no_angle_close or start >= end or bytes[start] != 60:
        return -1
    var rlen = end - start
    if starts_with(bytes, start, end, "<!--"):
        if starts_with(bytes, start, end, "<!-->"):
            return start + 5
        if starts_with(bytes, start, end, "<!--->"):
            return start + 6
        if start < cache.no_comment_close:
            return -1
        var f = find_bytes(bytes, start + 4, end, "-->")
        if f < 0:
            cache.no_comment_close = end
            return -1
        return f + 3
    if starts_with(bytes, start, end, "<?"):
        if start < cache.no_pi_close:
            return -1
        var f = find_bytes(bytes, start + 2, end, "?>")
        if f < 0:
            cache.no_pi_close = end
            return -1
        return f + 2
    if starts_with(bytes, start, end, "<![CDATA["):
        if start < cache.no_cdata_close:
            return -1
        var f = find_bytes(bytes, start + 9, end, "]]>")
        if f < 0:
            cache.no_cdata_close = end
            return -1
        return f + 3
    if rlen >= 3 and bytes[start + 1] == 33 and is_ascii_alpha(bytes[start + 2]):
        var f = find_byte(bytes, 62, start + 2, end)
        if f < 0:
            cache.no_angle_close = end
            return -1
        return f + 1
    if starts_with(bytes, start, end, "</"):
        var l = scan_close_tag(bytes, start, end)
        if l < 0:
            return -1
        return start + l
    var r = scan_open_tag_cached(bytes, start, end, start < cache.no_single_quote, start < cache.no_double_quote)
    if r.kind == TagScanKind.Matched:
        return start + r.length
    if r.kind == TagScanKind.NoMatch:
        return -1
    if r.kind == TagScanKind.EofAngle:
        if not r.saw_gt_in_quote:
            cache.no_angle_close = end
        return -1
    if r.kind == TagScanKind.EofSingleQuote:
        cache.no_single_quote = end
        return -1
    cache.no_double_quote = end
    return -1


struct BareUrlCache(Copyable, Movable):
    var slice_end: Int
    var token_end: Int
    var min_url_end: Int
    var bad_domain_end: Int

    def __init__(out self):
        self.slice_end = 0
        self.token_end = 0
        self.min_url_end = 0
        self.bad_domain_end = 0


def find_bare_url_lead(bytes: List[UInt8], start: Int, end: Int) -> Int:
    """Offset of the first `h`, `H`, `w` or `W` in `bytes[start..end]`, or -1."""
    var i = start
    while i < end:
        var b = bytes[i] | 0x20
        if b == 104 or b == 119:
            return i
        i += 1
    return -1


def _trim_unconditional_tail(bytes: List[UInt8], start: Int, end0: Int) -> Int:
    var end = end0
    while end > start:
        var b = bytes[end - 1]
        if b == 63 or b == 33 or b == 46 or b == 44 or b == 58 or b == 42 or b == 95 or b == 126 or b == 41 or b == 93:
            end -= 1
        elif b == 59:
            var k = end - 1
            while k > start and is_ascii_alnum(bytes[k - 1]):
                k -= 1
            if k > start and k < end - 1 and bytes[k - 1] == 38:
                end = k - 1
            else:
                break
        else:
            break
    return end


def _trim_url_tail(bytes: List[UInt8], start: Int, end0: Int) -> Int:
    var end = end0
    var have_paren = False
    var paren_opens = 0
    var paren_closes = 0
    var have_bracket = False
    var bracket_opens = 0
    var bracket_closes = 0
    while True:
        if end <= start:
            return end
        var b = bytes[end - 1]
        if b == 63 or b == 33 or b == 46 or b == 44 or b == 58 or b == 42 or b == 95 or b == 126:
            end -= 1
        elif b == 41 or b == 93:
            var open_b: UInt8 = 40 if b == 41 else 91
            if b == 41:
                if not have_paren:
                    have_paren = True
                    paren_opens = 0
                    paren_closes = 0
                    for k in range(start, end):
                        if bytes[k] == open_b:
                            paren_opens += 1
                        elif bytes[k] == b:
                            paren_closes += 1
                if paren_closes > paren_opens:
                    paren_closes -= 1
                    end -= 1
                else:
                    break
            else:
                if not have_bracket:
                    have_bracket = True
                    bracket_opens = 0
                    bracket_closes = 0
                    for k in range(start, end):
                        if bytes[k] == open_b:
                            bracket_opens += 1
                        elif bytes[k] == b:
                            bracket_closes += 1
                if bracket_closes > bracket_opens:
                    bracket_closes -= 1
                    end -= 1
                else:
                    break
        elif b == 59:
            var k = end - 1
            while k > start and is_ascii_alnum(bytes[k - 1]):
                k -= 1
            if k > start and k < end - 1 and bytes[k - 1] == 38:
                end = k - 1
            else:
                break
        else:
            break
    return end


def _scan_gfm_domain(bytes: List[UInt8], start: Int, limit: Int) -> Int:
    """Returns -1 when valid, otherwise the failing offset."""
    var seg_count = 0
    var last1 = False
    var cur_len = 0
    var cur_underscore = False
    var i = start
    while i < limit:
        var b = bytes[i]
        if b == 47 or b == 63 or b == 35 or b == 58:
            break
        if b == 46:
            if cur_len == 0:
                return i
            last1 = cur_underscore
            seg_count += 1
            cur_len = 0
            cur_underscore = False
        elif b == 95:
            cur_underscore = True
            cur_len += 1
        elif is_ascii_alnum(b) or b == 45 or b >= 0x80:
            cur_len += 1
        else:
            return i
        i += 1
    if cur_len == 0:
        return i
    var last0 = last1
    last1 = cur_underscore
    seg_count += 1
    if seg_count >= 2 and not last0 and not last1:
        return -1
    return i


struct BareUrl(Copyable, Movable):
    var ok: Bool
    var url_end: Int
    var prepend_http: Bool

    def __init__(out self):
        self.ok = False
        self.url_end = 0
        self.prepend_http = False


def _ci_prefix(bytes: List[UInt8], start: Int, end: Int, lit: StringLiteral) -> Bool:
    var p = lit.as_bytes()
    if end - start < len(p):
        return False
    for k in range(len(p)):
        if to_ascii_lower(bytes[start + k]) != p[k]:
            return False
    return True


def scan_bare_url(bytes: List[UInt8], start: Int, end: Int, mut cache: BareUrlCache) -> BareUrl:
    """Scans a GFM section 6.9 bare URL (`http://`, `https://`, `www.`) at `start` within `[..end]`."""
    var res = BareUrl()
    if start > 0:
        var prev = bytes[start - 1]
        if not is_ascii_ws(prev) and not (prev == 40 or prev == 42 or prev == 95 or prev == 126 or prev == 91):
            return res^
    var rlen = end - start
    var prefix_len: Int
    var prepend_http = False
    if rlen > 8 and _ci_prefix(bytes, start, end, "https://"):
        prefix_len = 8
    elif rlen > 7 and _ci_prefix(bytes, start, end, "http://"):
        prefix_len = 7
    elif rlen > 4 and _ci_prefix(bytes, start, end, "www."):
        prefix_len = 4
        prepend_http = True
    else:
        return res^
    var host_start = start + prefix_len
    if cache.slice_end != end or start >= cache.token_end:
        var i = host_start
        while i < end and not is_ascii_ws(bytes[i]) and bytes[i] != 60:
            i += 1
        cache.slice_end = end
        cache.token_end = i
        cache.min_url_end = _trim_unconditional_tail(bytes, start, i)
        cache.bad_domain_end = 0
    var token_end = cache.token_end
    var min_url_end = cache.min_url_end
    if host_start >= min_url_end or host_start < cache.bad_domain_end:
        return res^
    var fail_at = _scan_gfm_domain(bytes, host_start, min_url_end)
    if fail_at >= 0:
        cache.bad_domain_end = fail_at
        return res^
    var url_end = _trim_url_tail(bytes, start, token_end)
    if url_end <= host_start:
        return res^
    res.ok = True
    res.url_end = url_end
    res.prepend_http = prepend_http
    return res^


struct MathScan(Copyable, Movable):
    var ok: Bool
    var display: Bool
    var inner_start: Int
    var inner_end: Int
    var total_end: Int

    def __init__(out self):
        self.ok = False
        self.display = False
        self.inner_start = 0
        self.inner_end = 0
        self.total_end = 0


def _math(display: Bool, a: Int, b: Int, c: Int) -> MathScan:
    var m = MathScan()
    m.ok = True
    m.display = display
    m.inner_start = a
    m.inner_end = b
    m.total_end = c
    return m^


def scan_math(bytes: List[UInt8], start: Int, end: Int, mut cache: FailCache) -> MathScan:
    """Scans `$...$` (inline) or `$$...$$` (display) math."""
    if start >= end or bytes[start] != 36:
        return MathScan()
    if start + 1 < end and bytes[start + 1] == 36:
        if start < cache.no_double_dollar or start + 2 >= end:
            return MathScan()
        if bytes[start + 2] == 36:
            if start + 3 < end and bytes[start + 3] == 36:
                return _math(True, start + 2, start + 2, start + 4)
            return MathScan()
        var i = start + 2
        var limit = end - 1
        while i < limit:
            var rel = find_byte2(bytes, 36, 92, i, limit)
            if rel < 0:
                break
            i = rel
            if bytes[i] == 92:
                i += 2 if bytes[i + 1] < 0x80 else 1
                continue
            if bytes[i + 1] == 36:
                return _math(True, start + 2, i, i + 2)
            cache.no_double_dollar = max(cache.no_double_dollar, i - 1 if i > 0 else 0)
            return MathScan()
        cache.no_double_dollar = end
        return MathScan()
    if start < cache.no_single_dollar or start + 1 >= end:
        return MathScan()
    if is_ascii_ws(bytes[start + 1]):
        return MathScan()
    var i = start + 1
    while i < end:
        var rel = find_byte2(bytes, 36, 92, i, end)
        if rel < 0:
            break
        i = rel
        if bytes[i] == 92:
            i += 2 if (i + 1 < end and bytes[i + 1] < 0x80) else 1
            continue
        if is_ascii_ws(bytes[i - 1]):
            return MathScan()
        return _math(False, start + 1, i, i + 1)
    cache.no_single_dollar = end
    return MathScan()
