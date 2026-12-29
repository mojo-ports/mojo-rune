# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/html/serialize.rs
# (serialize_html_with, collect_paragraphs, serialize_inline, serialize_marks, the mark tag
# table, is_safe_img_src from html.rs), the HtmlImage type of crates/rune-edit/src/html/options.rs
# and the selected_html_range / to_html entry points of crates/rune-edit/src/document.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Part 46.7 of the rich-text port. Deviations, recorded per the port rules:
# - Rust takes a `&mut dyn FnMut(id, label) -> Option<HtmlImage>` callback. Mojo has no
#   closures here, so the caller passes a table of PillImage rows; the first row whose id
#   matches is used. Mode 1 is HtmlImage::pill_alt(label), mode 2 is HtmlImage::alt(fixed),
#   mode 0 is HtmlImage::new(src) with no alt. `use_images = False` is Rust's `None` callback.
# - Rust's `MarkSweepScratch`, `SubSweep` and the thread-local scratch / trim / rest hooks are
#   performance-only and are not ported. Candidate marks are found by a filter over the whole
#   mark list (touching the segment, in index order), which gives the same covering order as
#   the sweep for start-sorted marks (normalised marks are always start-sorted).
# - `forced_dir` is passed in explicitly: the TextEdit direction field (Rust forced_dir) is not
#   ported yet (later part). Pass None for the default.
# - Selected-range exports return empty text for secure RichEdit fields, while whole-document
#   `to_html` follows Rust and serializes the requested document.
# - The serializer uses a local UTF-8-clamped mark view because app code may assign `text`
#   directly. Valid duplicate and zero-width marks keep their original order and boundaries.
# - is_safe_img_src works on ASCII bytes. Non-ASCII characters are treated as ordinary
#   non-scheme characters (Rust filters Unicode whitespace and control characters). Golden
#   inputs are ASCII for image sources.
# - Rust Block::Bullet(u8) and Block::Heading(u8) map to Block(kind, level) from html_export.mojo.
"""HTML serialization of rich text: block tags, inline marks, and pills as images or spans."""

from rune_edit.html_export import Block, BlockKind, escape_html, escape_html_attr
from rune_edit.marks import (
    MARK_BOLD,
    MARK_CODE,
    MARK_COLOR,
    MARK_ITALIC,
    MARK_LINK,
    MARK_PILL,
    MARK_STRIKE,
    MARK_UNDERLINE,
    Mark,
    MarkRange,
)
from rune_edit.rich_document import RichEdit
from rune_text_types.tt_direction import Direction, Flow
from rune_unicode.utf8 import floor_boundary


comptime DIR_NONE: UInt8 = 0
comptime DIR_LTR: UInt8 = 1
comptime DIR_RTL: UInt8 = 2
comptime SLOT_COUNT: Int = 7
comptime PILL_MAX_ALT_SCHEME: Int = 11
comptime IMAGE_FALLBACK_LABEL_BYTES: String = "\uFFFC"


struct HtmlImage(Movable):
    """Rust HtmlImage: `src` and an optional `alt` (`has_alt` distinguishes alt="" from none)."""

    var src: String
    var has_alt: Bool
    var alt: String

    def __init__(out self, var src: String):
        self.src = src^
        self.has_alt = False
        self.alt = String("")

    def with_alt(var self, var alt: String) -> HtmlImage:
        """Rust HtmlImage::alt: an explicit alt, empty included."""
        self.has_alt = True
        self.alt = alt^
        return self^

    def pill_alt(var self, label: String) -> HtmlImage:
        """Rust HtmlImage::pill_alt: alt from a pill label; omitted when empty or the fallback."""
        self.has_alt = not (label.byte_length() == 0 or label == IMAGE_FALLBACK_LABEL_BYTES)
        self.alt = String(label)
        return self^


@fieldwise_init
struct PillImage(Copyable):
    """One row of the pill export table (stands in for the Rust export_image callback)."""

    var id: String
    var src: String
    var mode: Int
    var fixed_alt: String


@fieldwise_init
struct _PillExport(Movable):
    var found: Bool
    var src: String
    var has_alt: Bool
    var alt: String


struct _Para(Copyable):
    """One serialized paragraph slice: byte range, block and soft-break flag (Rust tuple)."""

    var start: Int
    var end: Int
    var block: Block
    var soft: Bool

    def __init__(out self, start: Int, end: Int, block: Block, soft: Bool):
        self.start = start
        self.end = end
        self.block = block
        self.soft = soft


def _clamp(v: Int, lo: Int, hi: Int) -> Int:
    return min(max(v, lo), hi)


def _is_rtl_opt(d: Optional[Direction]) -> Bool:
    if not d:
        return False
    return d.value().is_rtl()


def _is_safe_img_src(url: String) -> Bool:
    """Rust is_safe_img_src (ASCII form): reject empty sources and javascript:/vbscript: schemes."""
    var scheme = String("")
    var scheme_len = 0
    var counted = 0
    var saw_any = False
    for b in url.as_bytes():
        if b <= 0x1F or b == 0x7F or b == 0x20:
            continue
        if counted == 64:
            break
        counted += 1
        saw_any = True
        var is_alnum = (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
        if is_alnum or b == 43 or b == 45 or b == 46:
            if scheme_len < PILL_MAX_ALT_SCHEME:
                var lower = b + 32 if b >= 65 and b <= 90 else b
                scheme += String(chr(Int(lower)))
                scheme_len += 1
        elif b == 58:
            return not (scheme == "javascript" or scheme == "vbscript")
        else:
            return True
    return saw_any


def _export(images: List[PillImage], id: String, label: String) -> _PillExport:
    """Rust export_image(id, label) over the PillImage table: first matching id wins."""
    var out = _PillExport(False, String(""), False, String(""))
    for img in images:
        if img.id == id:
            out.found = True
            out.src = img.src
            if img.mode == 1:
                var pa = HtmlImage(img.src).pill_alt(label)
                out.has_alt = pa.has_alt
                out.alt = pa.alt
            elif img.mode == 2:
                out.has_alt = True
                out.alt = img.fixed_alt
            return out^
    return out^


def _escape_range(text: String, a: Int, b: Int, mut out: String):
    escape_html(String(text[byte=a:b]), out)


def _attr(value: String, mut out: String):
    escape_html_attr(value, out)


def _dir_attr(dirs: List[UInt8], idx: Int) -> String:
    if idx >= len(dirs):
        return ""
    if dirs[idx] == DIR_LTR:
        return ' dir="ltr"'
    if dirs[idx] == DIR_RTL:
        return ' dir="rtl"'
    return ""


def _collect(
    edit: RichEdit,
    start: Int,
    end: Int,
    forced: Optional[Flow],
    mut paras: List[_Para],
    mut dirs: List[UInt8],
):
    """Rust collect_paragraphs: lines overlapping [start, end] with inherited direction. `dirs`
    is filled only once a collected non-code block resolves to RTL."""
    var bytes = edit.text.as_bytes()
    var n = len(bytes)
    var soft = edit.soft_breaks.copy()
    var forced_dir = Optional[Direction]()
    if forced:
        forced_dir = Optional[Direction](Direction.Rtl if forced.value() == Flow.Rtl else Direction.Ltr)
    var sb = 0
    var line_start = 0
    var line_idx = 0
    var last_dir = Optional[Direction]()
    var first_strong = Optional[Int]()
    var rtl = False
    while line_start <= end:
        var line_end = line_start
        while line_end < n and bytes[line_end] != 10:
            line_end += 1
        var cur_dir = forced_dir
        if not cur_dir:
            cur_dir = Direction.of(String(edit.text[byte=line_start:line_end]))
        if cur_dir:
            last_dir = cur_dir
        var p_end_nl = line_end + 1 if line_end < n else line_end
        if p_end_nl >= start:
            var sub_start = max(line_start, start)
            var sub_end = min(line_end, end)
            if sub_start <= sub_end and (
                sub_start < sub_end or start == end or (line_start >= start and line_end <= end)
            ):
                var block = edit.blocks.get(line_idx)
                var soft_break = False
                if line_start > start and len(soft) > 0:
                    while sb < len(soft) and soft[sb] < line_idx:
                        sb += 1
                    soft_break = sb < len(soft) and soft[sb] == line_idx
                var cur = len(paras)
                if not first_strong and last_dir:
                    first_strong = Optional[Int](cur)
                var last_is_rtl = _is_rtl_opt(last_dir)
                if not rtl and block.kind != BlockKind.Code and last_is_rtl:
                    rtl = True
                    var strong_from = first_strong.or_else(cur)
                    for j in range(len(paras)):
                        var is_code = paras[j].block.kind == BlockKind.Code
                        dirs.append(DIR_LTR if (is_code or j >= strong_from) else DIR_NONE)
                if rtl:
                    var d = DIR_NONE
                    if block.kind == BlockKind.Code or (last_dir and last_dir.value() == Direction.Ltr):
                        d = DIR_LTR
                    elif last_is_rtl:
                        d = DIR_RTL
                    dirs.append(d)
                paras.append(_Para(sub_start, sub_end, block, soft_break))
        if line_end == n:
            break
        line_start = line_end + 1
        line_idx += 1


def _touching(marks: List[MarkRange], lo: Int, hi: Int, pill: Bool) -> List[Int]:
    """Indices (ascending) of pill or non-pill marks with start <= hi and end >= lo."""
    var out = List[Int]()
    for i in range(len(marks)):
        if (marks[i].mark.kind == MARK_PILL) != pill:
            continue
        if marks[i].start <= hi and marks[i].end >= lo:
            out.append(i)
    return out^


def _order(kind: Int) -> Int:
    """Canonical nesting slot (Rust mark_tag order); -1 for pills (no tag)."""
    if kind == MARK_LINK:
        return 0
    if kind == MARK_COLOR:
        return 1
    if kind == MARK_BOLD:
        return 2
    if kind == MARK_ITALIC:
        return 3
    if kind == MARK_UNDERLINE:
        return 4
    if kind == MARK_STRIKE:
        return 5
    if kind == MARK_CODE:
        return 6
    return -1


def _empty_slots() -> List[Int]:
    var slots = List[Int]()
    for _ in range(SLOT_COUNT):
        slots.append(-1)
    return slots^


def _insert(mut slots: List[Int], mut overflow: List[Tuple[Int, Int]], mark_idx: Int, marks: List[MarkRange]):
    var order = _order(marks[mark_idx].mark.kind)
    if order < 0:
        return
    if slots[order] < 0:
        slots[order] = mark_idx
    else:
        overflow.append((order, mark_idx))


def _mark_open(m: Mark, mut out: String):
    if m.kind == MARK_LINK:
        out += '<a href="'
        _attr(m.value, out)
        out += '">'
    elif m.kind == MARK_COLOR:
        out += '<span style="color:'
        _attr(m.value, out)
        out += '">'
    elif m.kind == MARK_BOLD:
        out += "<strong>"
    elif m.kind == MARK_ITALIC:
        out += "<em>"
    elif m.kind == MARK_UNDERLINE:
        out += "<u>"
    elif m.kind == MARK_STRIKE:
        out += "<s>"
    elif m.kind == MARK_CODE:
        out += "<code>"


def _mark_close(m: Mark, mut out: String):
    if m.kind == MARK_LINK:
        out += "</a>"
    elif m.kind == MARK_COLOR:
        out += "</span>"
    elif m.kind == MARK_BOLD:
        out += "</strong>"
    elif m.kind == MARK_ITALIC:
        out += "</em>"
    elif m.kind == MARK_UNDERLINE:
        out += "</u>"
    elif m.kind == MARK_STRIKE:
        out += "</s>"
    elif m.kind == MARK_CODE:
        out += "</code>"


def _open_all(marks: List[MarkRange], slots: List[Int], overflow: List[Tuple[Int, Int]], mut out: String):
    for order in range(SLOT_COUNT):
        if slots[order] < 0:
            continue
        _mark_open(marks[slots[order]].mark, out)
        for ov in overflow:
            if ov[0] == order:
                _mark_open(marks[ov[1]].mark, out)


def _close_all(marks: List[MarkRange], slots: List[Int], overflow: List[Tuple[Int, Int]], mut out: String):
    for k in range(SLOT_COUNT):
        var order = SLOT_COUNT - 1 - k
        if slots[order] < 0:
            continue
        for j in range(len(overflow) - 1, -1, -1):
            if overflow[j][0] == order:
                _mark_close(marks[overflow[j][1]].mark, out)
        _mark_close(marks[slots[order]].mark, out)


def _serialize_marks(
    text: String,
    marks: List[MarkRange],
    rs: Int,
    re: Int,
    cands: List[Int],
    mut out: String,
):
    """Rust serialize_marks: split [rs, re) at candidate boundaries; each piece gets the tags of
    the marks covering it."""
    if rs >= re:
        return
    var raw = List[Int]()
    for i in cands:
        if marks[i].start < re and marks[i].end > rs:
            raw.append(_clamp(marks[i].start, rs, re))
            raw.append(_clamp(marks[i].end, rs, re))
    if len(raw) == 0:
        _escape_range(text, rs, re, out)
        return
    raw.append(rs)
    raw.append(re)
    sort(raw)
    var bounds = List[Int]()
    for v in raw:
        if len(bounds) == 0 or bounds[len(bounds) - 1] != v:
            bounds.append(v)
    var covering = List[Int]()
    var nxt = 0
    for w in range(len(bounds) - 1):
        var a = bounds[w]
        var b = bounds[w + 1]
        if a >= b:
            continue
        var kept = List[Int]()
        for idx in covering:
            if marks[idx].end > a:
                kept.append(idx)
        covering = kept^
        while nxt < len(cands) and marks[cands[nxt]].start <= a:
            var idx = cands[nxt]
            if marks[idx].end > a:
                covering.append(idx)
            nxt += 1
        var slots = _empty_slots()
        var overflow = List[Tuple[Int, Int]]()
        for mi in covering:
            _insert(slots, overflow, mi, marks)
        _open_all(marks, slots, overflow, out)
        _escape_range(text, a, b, out)
        _close_all(marks, slots, overflow, out)


def _serialize_inline(
    text: String,
    marks: List[MarkRange],
    rs: Int,
    re: Int,
    images: List[PillImage],
    use_images: Bool,
    mut out: String,
):
    """Rust serialize_inline: a pill wholly inside the range becomes an <img> (when the export
    table yields a safe src) or a <span data-pill> around its label's marks."""
    var pills = _touching(marks, rs, re, True)
    var any_whole = False
    for pi in pills:
        if rs <= marks[pi].start and marks[pi].end <= re:
            any_whole = True
    if not any_whole:
        _serialize_marks(text, marks, rs, re, _touching(marks, rs, re, False), out)
        return
    var at = rs
    for pi in pills:
        var ms = marks[pi].start
        var me = marks[pi].end
        if ms < rs or me > re:
            continue
        var id = marks[pi].mark.value
        if at < ms:
            _serialize_marks(text, marks, at, ms, _touching(marks, at, ms, False), out)
        var exported = _PillExport(False, String(""), False, String(""))
        if use_images:
            exported = _export(images, id, String(text[byte=ms:me]))
        if exported.found and _is_safe_img_src(exported.src):
            var outer = _empty_slots()
            var overflow = List[Tuple[Int, Int]]()
            for mi in _touching(marks, ms, me, False):
                if marks[mi].start <= ms and me <= marks[mi].end:
                    _insert(outer, overflow, mi, marks)
            _open_all(marks, outer, overflow, out)
            out += '<img src="'
            _attr(exported.src, out)
            out += '"'
            if exported.has_alt:
                out += ' alt="'
                _attr(exported.alt, out)
                out += '"'
            out += ">"
            _close_all(marks, outer, overflow, out)
        else:
            out += '<span data-pill="'
            _attr(id, out)
            out += '">'
            if ms < me:
                _serialize_marks(text, marks, ms, me, _touching(marks, ms, me, False), out)
            out += "</span>"
        at = me
    if at < re:
        _serialize_marks(text, marks, at, re, _touching(marks, at, re, False), out)


def _emit_block(
    text: String,
    marks: List[MarkRange],
    paras: List[_Para],
    dirs: List[UInt8],
    mut idx: Int,
    tag: String,
    block: Block,
    images: List[PillImage],
    use_images: Bool,
    mut out: String,
):
    """Rust emit_block: one element, then soft-broken continuation lines as <br> runs."""
    out += "<" + tag + _dir_attr(dirs, idx) + ">"
    _serialize_inline(text, marks, paras[idx].start, paras[idx].end, images, use_images, out)
    idx += 1
    while idx < len(paras) and paras[idx].soft and paras[idx].block == block:
        out += "<br>"
        _serialize_inline(text, marks, paras[idx].start, paras[idx].end, images, use_images, out)
        idx += 1
    out += "</" + tag + ">"


def _serialization_marks(text: String, marks: List[MarkRange]) -> List[MarkRange]:
    """Copy ranges with UTF-8-safe text bounds, preserving valid duplicate/overlap order."""
    var bytes = text.as_bytes()
    var out = List[MarkRange]()
    for i in range(len(marks)):
        ref mark = marks[i]
        var start = floor_boundary(bytes, min(max(mark.start, 0), len(bytes)))
        var end = floor_boundary(bytes, min(max(mark.end, 0), len(bytes)))
        if start <= end:
            out.append(MarkRange(start, end, mark.mark.copy()))
    return out^


def _close_list(kind: BlockKind, mut out: String):
    out += "</ul>" if kind == BlockKind.Bullet else "</ol>"


def serialize_html_range(
    edit: RichEdit,
    start_in: Int,
    end_in: Int,
    images: List[PillImage],
    use_images: Bool,
    forced_dir: Optional[Flow] = None,
) -> String:
    """Rust serialize_html_with: serialize byte range [start_in, end_in) of `edit`."""
    var n = edit.text.byte_length()
    var bytes = edit.text.as_bytes()
    var start = floor_boundary(bytes, min(max(start_in, 0), n))
    var end = floor_boundary(bytes, min(max(end_in, start), n))
    if end < start:
        end = start
    if start == end and edit.blocks.is_empty():
        return String("")
    # TextEdit's public text can be assigned directly by the host. Normalize a local mark view
    # so stale mark offsets cannot create invalid UTF-8 slices during serialization.
    var safe_marks = _serialization_marks(edit.text, edit.marks)
    var paras = List[_Para]()
    var dirs = List[UInt8]()
    _collect(edit, start, end, forced_dir, paras, dirs)
    if len(paras) == 0:
        return String("")
    var out = String("")
    var idx = 0
    while idx < len(paras):
        var block = paras[idx].block
        if block.kind == BlockKind.Code:
            out += "<pre" + _dir_attr(dirs, idx) + "><code>"
            var first = True
            while idx < len(paras) and paras[idx].block.kind == BlockKind.Code:
                if not first:
                    out += "\n"
                first = False
                _escape_range(edit.text, paras[idx].start, paras[idx].end, out)
                idx += 1
            out += "</code></pre>"
        elif block.is_list():
            var open = List[BlockKind]()
            while idx < len(paras) and paras[idx].block.is_list():
                var blk = paras[idx].block
                var kind = blk.kind
                var target = blk.level + 1
                while len(open) > target:
                    _close_list(open.pop(), out)
                if len(open) == target and open[len(open) - 1] != kind:
                    _close_list(open.pop(), out)
                while len(open) < target:
                    var lk = kind
                    if len(open) + 1 != target and len(open) > 0:
                        lk = open[len(open) - 1]
                    out += "<ul" if lk == BlockKind.Bullet else "<ol"
                    out += _dir_attr(dirs, idx) + ">"
                    open.append(lk)
                _emit_block(edit.text, safe_marks, paras, dirs, idx, "li", blk, images, use_images, out)
            while len(open) > 0:
                _close_list(open.pop(), out)
        elif block.kind == BlockKind.Quote:
            _emit_block(edit.text, safe_marks, paras, dirs, idx, "blockquote", block, images, use_images, out)
        elif block.kind == BlockKind.Heading:
            _emit_block(edit.text, safe_marks, paras, dirs, idx, "h" + String(block.level), block, images, use_images, out)
        elif block.kind == BlockKind.Rule:
            out += "<hr>"
            idx += 1
        else:
            _emit_block(edit.text, safe_marks, paras, dirs, idx, "p", Block(BlockKind.Paragraph), images, use_images, out)
    return out^


def to_html(edit: RichEdit, forced_dir: Optional[Flow] = None) -> String:
    """Rust TextEdit::to_html: whole document, pills as data-pill spans."""
    return serialize_html_range(edit, 0, edit.text.byte_length(), List[PillImage](), False, forced_dir)


def to_html_with_images(
    edit: RichEdit, images: List[PillImage], forced_dir: Optional[Flow] = None
) -> String:
    """Rust TextEdit::to_html_with_images: whole document, pills exported via `images`."""
    return serialize_html_range(edit, 0, edit.text.byte_length(), images, True, forced_dir)


def selected_html_range(
    edit: RichEdit, start: Int, end: Int, forced_dir: Optional[Flow] = None
) -> String:
    """Rust TextEdit::selected_html_range: both ends floored to a char boundary; "" when empty."""
    if edit.secure_mode:
        return String("")
    var n = edit.text.byte_length()
    var bytes = edit.text.as_bytes()
    var a = floor_boundary(bytes, _clamp(start, 0, n))
    var b = floor_boundary(bytes, _clamp(end, 0, n))
    if a >= b:
        return String("")
    return serialize_html_range(edit, a, b, List[PillImage](), False, forced_dir)


def selected_html(edit: RichEdit, forced_dir: Optional[Flow] = None) -> String:
    """Rust TextEdit::selected_html: the current selection, "" when empty."""
    if edit.secure_mode:
        return String("")
    var r = edit.range()
    if r[0] == r[1]:
        return String("")
    return serialize_html_range(edit, r[0], r[1], List[PillImage](), False, forced_dir)


def selected_html_with_images(
    edit: RichEdit, images: List[PillImage], forced_dir: Optional[Flow] = None
) -> String:
    """Rust TextEdit::selected_html_with_images: the current selection with pills exported."""
    if edit.secure_mode:
        return String("")
    var r = edit.range()
    if r[0] == r[1]:
        return String("")
    return serialize_html_range(edit, r[0], r[1], images, True, forced_dir)
