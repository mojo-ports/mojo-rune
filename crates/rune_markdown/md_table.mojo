# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/blocks/table.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""GFM section 4.10 pipe-table delimiter-row and cell-row splitting."""

from rune_markdown.md_types import Alignment, TableCellSlice
from rune_markdown.md_util import find_byte, trim_span

comptime MAX_TABLE_COLUMNS = 1024
comptime MAX_AUTOCOMPLETED_CELLS = 1 << 18


struct DelimiterRow(Copyable, Movable):
    var ok: Bool
    var aligns: List[Alignment]

    def __init__(out self):
        self.ok = False
        self.aligns = List[Alignment]()


def _parse_delimiter_cell(bytes: List[UInt8], cell_start: Int, cell_end: Int) -> Optional[Alignment]:
    var st = trim_span(bytes, cell_start, cell_end)
    var cs = st[0]
    var ce = st[1]
    if cs >= ce:
        return None
    var n = ce - cs
    var left = bytes[cs] == 58
    var right = n > 1 and bytes[ce - 1] == 58
    var mid_start = cs + (1 if left else 0)
    var mid_end = ce - (1 if right else 0)
    if mid_start >= mid_end:
        return None
    for k in range(mid_start, mid_end):
        if bytes[k] != 45:
            return None
    if left and right:
        return Alignment.Center
    if left:
        return Alignment.Left
    if right:
        return Alignment.Right
    return Alignment.Unset


struct OuterPipes(Copyable, Movable):
    var s: Int
    var e: Int
    var has_leading: Bool
    var has_trailing: Bool

    def __init__(out self):
        self.s = 0
        self.e = 0
        self.has_leading = False
        self.has_trailing = False


def _strip_outer_pipes(bytes: List[UInt8], start: Int, end: Int) -> OuterPipes:
    var st = trim_span(bytes, start, end)
    var s = st[0]
    var e = st[1]
    var has_leading = s < e and bytes[s] == 124
    if has_leading:
        s += 1
    var has_trailing = e > s and bytes[e - 1] == 124 and not (e - 1 > s and bytes[e - 2] == 92)
    if has_trailing:
        e -= 1
    var r = OuterPipes()
    r.s = s
    r.e = e
    r.has_leading = has_leading
    r.has_trailing = has_trailing
    return r^


def parse_delimiter_row(bytes: List[UInt8], start: Int, end: Int) -> DelimiterRow:
    """Parses a GFM delimiter row in `bytes[start..end]` (e.g. `| :--- | :---: | ---: |`)."""
    var res = DelimiterRow()
    var op = _strip_outer_pipes(bytes, start, end)
    var s = op.s
    var e = op.e
    var had_outer_pipe = op.has_leading or op.has_trailing
    var first_pipe = find_byte(bytes, 124, s, e)
    if not had_outer_pipe and first_pipe < 0:
        return res^
    var aligns = List[Alignment]()
    var cell_start = s
    var next_pipe = first_pipe
    while next_pipe >= 0:
        var i = next_pipe
        if i > s and bytes[i - 1] == 92:
            return res^
        if len(aligns) + 1 >= MAX_TABLE_COLUMNS:
            return res^
        var a = _parse_delimiter_cell(bytes, cell_start, i)
        if not a:
            return res^
        aligns.append(a.value())
        cell_start = i + 1
        next_pipe = find_byte(bytes, 124, cell_start, e)
    var last = _parse_delimiter_cell(bytes, cell_start, e)
    if not last:
        return res^
    aligns.append(last.value())
    res.ok = True
    res.aligns = aligns^
    return res^


def split_table_row_into(
    bytes: List[UInt8],
    start: Int,
    end: Int,
    max_cols: Int,
    mut cells: List[TableCellSlice],
    collect: Bool,
) -> Int:
    """Splits a row on unescaped `|`; appends cells when `collect`; returns the column count."""
    var cap = min(max_cols, MAX_TABLE_COLUMNS)
    if cap == 0:
        return 1
    var op = _strip_outer_pipes(bytes, start, end)
    var s = op.s
    var e = op.e
    var count = 0
    var cell_start = s
    var has_escaped = False
    var cursor = s
    while True:
        var i = find_byte(bytes, 124, cursor, e)
        if i < 0:
            break
        if i > s and bytes[i - 1] == 92:
            has_escaped = True
        else:
            if collect:
                var st = trim_span(bytes, cell_start, i)
                cells.append(TableCellSlice(cell_start, i, st[0], st[1], has_escaped))
            count += 1
            if count >= cap:
                return cap + 1
            cell_start = i + 1
            has_escaped = False
        cursor = i + 1
    if collect:
        var st = trim_span(bytes, cell_start, e)
        var raw_end = e if op.has_trailing else end
        cells.append(TableCellSlice(cell_start, raw_end, st[0], st[1], has_escaped))
    return count + 1
