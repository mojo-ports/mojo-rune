# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/display.rs and
# crates/rune-edit/src/display_map/mod.rs (golden driver; Rust twin in golden/golden_rich_display)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Print display text, display soft breaks, pills, blocks and display maps for the same traces
as golden/golden_rich_display (same LCG, same draw order, same output format)."""

from rune_edit.blocks import count_lines
from rune_edit.display_rich import (
    DisplayMap,
    display_blocks,
    display_pills,
    display_soft_breaks,
    display_text,
    map_range_to_display,
)
from rune_edit.html_export import Block, BlockKind
from rune_edit.marks import Mark, MarkRange
from rune_edit.rich_document import RichEdit


def rnd(mut state: Int, n: Int) -> Int:
    state = (state * 1664525 + 1013904223) & 0xFFFFFFFF
    return (state >> 16) % n


def sample(i: Int) -> String:
    if i == 0:
        return String("")
    if i == 1:
        return String("ab")
    if i == 2:
        return String("a\nb\nc")
    if i == 3:
        return String("h\u00e9llo\n\u05e9x")
    if i == 4:
        return String("\U0001f469\u200dx\ny")
    if i == 5:
        return String("one\n\ntwo\n")
    return String("\u00e9\u00e9")


def boundaries(text: String) -> List[Int]:
    var out = List[Int]()
    var bytes = text.as_bytes()
    for i in range(len(bytes) + 1):
        if i == len(bytes) or (bytes[i] & 0xC0) != 0x80:
            out.append(i)
    return out^


def block_code(b: Block) -> String:
    if b.kind == BlockKind.Paragraph:
        return String("P")
    if b.kind == BlockKind.Bullet:
        return String("B") + String(b.level)
    if b.kind == BlockKind.Numbered:
        return String("N") + String(b.level)
    if b.kind == BlockKind.Quote:
        return String("Q")
    if b.kind == BlockKind.Code:
        return String("C")
    if b.kind == BlockKind.Heading:
        return String("H") + String(b.level)
    return String("R")


def mark_value_text(value: String) -> String:
    if value.byte_length() == 0:
        return String("-")
    return value


def rich_scenarios():
    var state = 777
    for sc in range(200):
        var text = sample(rnd(state, 7))
        var bounds = boundaries(text)
        var nmarks = rnd(state, 4)
        var marks = List[MarkRange]()
        for k in range(nmarks):
            var i = rnd(state, len(bounds))
            var j = rnd(state, len(bounds))
            var kind = rnd(state, 8)
            var value = String("")
            if kind == 5:
                value = String("https://e.x/") + String(k)
            elif kind == 6:
                value = String("pill") + String(k)
            elif kind == 7:
                value = String("#00ff00")
            marks.append(MarkRange(bounds[min(i, j)], bounds[max(i, j)], Mark(kind, value)))
        var e = RichEdit(String(text))
        e = e^.rich_on()
        e.set_marks(marks^)
        var lines = count_lines(text)
        if rnd(state, 2) == 0:
            var dense = List[Block]()
            for _ in range(lines):
                var c = rnd(state, 10)
                if c <= 2:
                    dense.append(Block(BlockKind.Paragraph))
                elif c == 3:
                    dense.append(Block(BlockKind.Bullet, rnd(state, 4)))
                elif c == 4:
                    dense.append(Block(BlockKind.Numbered, rnd(state, 4)))
                elif c == 5:
                    dense.append(Block(BlockKind.Quote))
                elif c == 6:
                    dense.append(Block(BlockKind.Code))
                elif c <= 8:
                    dense.append(Block(BlockKind.Heading, 1 + rnd(state, 6)))
                else:
                    dense.append(Block(BlockKind.Rule))
            e.set_blocks(dense)
        var nsoft = rnd(state, 4)
        if nsoft > 0:
            var soft = List[Int]()
            for _ in range(nsoft):
                soft.append(rnd(state, lines + 2))
            e.set_soft_breaks(soft)

        var line = String("R ") + String(sc) + " " + String(text.byte_length())
        for b in text.as_bytes():
            line += " " + String(Int(b))
        print(line)

        var m = String("M ") + String(sc) + " " + String(len(e.marks))
        for mi in range(len(e.marks)):
            var mr = e.marks[mi].copy()
            m += " " + String(mr.start) + " " + String(mr.end) + " " + String(mr.mark.kind)
            m += " " + mark_value_text(mr.mark.value)
        print(m)

        var blocks = e.blocks_dense()
        var b_line = String("B ") + String(sc) + " " + String(len(blocks))
        for blk in blocks:
            b_line += " " + block_code(blk)
        print(b_line)

        var s_line = String("S ") + String(sc) + " " + String(len(e.soft_breaks))
        for v in e.soft_breaks:
            s_line += " " + String(v)
        print(s_line)

        var disp = display_text(e)
        var d_line = String("D ") + String(sc) + " " + String(disp.byte_length())
        for b in disp.as_bytes():
            d_line += " " + String(Int(b))
        print(d_line)

        var ds = display_soft_breaks(e)
        var ds_line = String("DS ") + String(sc) + " " + String(len(ds))
        for v in ds:
            ds_line += " " + String(v)
        print(ds_line)

        var pills = display_pills(e)
        var dp_line = String("DP ") + String(sc) + " " + String(len(pills))
        for p in pills:
            dp_line += " " + String(p[0]) + " " + String(p[1]) + " " + mark_value_text(p[2])
        print(dp_line)

        var dblocks = display_blocks(e)
        var db_line = String("DB ") + String(sc) + " " + String(len(dblocks))
        for blk in dblocks:
            db_line += " " + block_code(blk)
        print(db_line)

        var mr_line = String("MR ") + String(sc)
        for _ in range(3):
            var a = rnd(state, text.byte_length() + 3)
            var c = rnd(state, text.byte_length() + 3)
            var segs = map_range_to_display(e, a, c)
            mr_line += " [" + String(a) + " " + String(c) + ":" + String(len(segs))
            for seg in segs:
                mr_line += " " + String(seg[0]) + " " + String(seg[1])
            mr_line += "]"
        print(mr_line)


def map_scenarios():
    var state = 4242
    for sc in range(200):
        var text = sample(rnd(state, 7))
        var length = text.byte_length()
        var concealed_mode = rnd(state, 2) == 0
        var map: DisplayMap
        if concealed_mode:
            var k = rnd(state, 4)
            var ranges = List[Tuple[Int, Int]]()
            for _ in range(k):
                var s = rnd(state, length + 3)
                var e = rnd(state, length + 3)
                ranges.append((s, e))
            map = DisplayMap.from_concealed(text, ranges)
        else:
            var k = rnd(state, 4)
            var reps = List[Tuple[Int, Int, Int]]()
            var cur = 0
            for _ in range(k):
                if cur >= length:
                    break
                var gap = rnd(state, 3)
                var s = min(cur + gap, length)
                var e = min(s + 1 + rnd(state, 3), length)
                if e <= s:
                    break
                var dlen = rnd(state, 4)
                reps.append((s, e, dlen))
                cur = e
            map = DisplayMap.from_replacements(length, reps)
        var mode = 0 if concealed_mode else 1
        var head = (
            String("MC ") + String(sc) + " " + String(mode) + " " + String(map.model_len)
            + " " + String(map.display_len) + " " + String(Int(map.is_identity()))
            + " " + String(len(map.spans))
        )
        for sp in map.spans:
            head += (
                " " + String(sp.model_start) + " " + String(sp.model_end)
                + " " + String(sp.display_start) + " " + String(sp.display_end)
            )
        print(head)

        var mto = String("MTO ") + String(sc)
        for m_i in range(length + 3):
            mto += " " + String(map.model_to_display(m_i)) + "/" + String(map.model_to_display_end(m_i))
        print(mto)

        var dtm = String("DTM ") + String(sc)
        for d in range(map.display_len + 3):
            var rep = String("-")
            var r = map.replacement_at_display(d)
            if r:
                var t = r.value()
                rep = String(t[0]) + ":" + String(t[1])
            dtm += (
                " " + String(map.display_to_model(d)) + "/" + String(map.display_to_model_start(d))
                + "/" + String(map.display_to_model_nearest(d)) + "/" + rep
            )
        print(dtm)

        var mrm = String("MRM ") + String(sc)
        for _ in range(3):
            var a = rnd(state, length + 3)
            var c = rnd(state, length + 3)
            var segs = map.map_range(a, c)
            mrm += " [" + String(a) + " " + String(c) + ":" + String(len(segs))
            for seg in segs:
                mrm += " " + String(seg[0]) + " " + String(seg[1])
            mrm += "]"
        print(mrm)


def main():
    rich_scenarios()
    map_scenarios()
