# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout (golden driver, no upstream file)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cull-capable copy of golden.mojo: also arms `cull` / `cull2` directive lines (see the Rust twin lgolden_cull).

Golden driver: reads the shared scene DSL and prints every node's resolved rect.

Usage: `uv run mojo run --Werror -I layout layout/golden.mojo <scenes.txt>`; the Rust counterpart
(`scratchpad/layout`, path dependency on the upstream crate) prints the same text format.
"""
from std.sys import argv, stderr
from std.memory import bitcast
from std.time import perf_counter_ns
from rune_layout.geom import Opt, Size, Rect, Line, AvailableSpace, ASz
from rune_layout.length import Len, LenRect, GridTrack, GridPlacement
from rune_layout.types import (
    Position,
    Contain,
    Display,
    FlexDirection,
    FlexWrap,
    AlignItems,
    AlignItemsKeyword,
    AlignContent,
    AlignContentKeyword,
    Overflow,
    BoxSizing,
    Direction,
    TextAlign,
    GridAutoFlow,
)
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, ScrollCullTarget
from rune_layout.solver import compute_layout


def f32_(s: String) raises -> Float32:
    return Float32(Float64(s))


def len_dim(s: String) raises -> Len:
    if s == "auto":
        return Len.auto()
    if s == "min":
        return Len.min_content()
    if s == "max":
        return Len.max_content()
    if s == "fit":
        return Len.fit_content()
    if s == "stretch":
        return Len.stretch()
    if s.endswith("%"):
        return Len.percent(f32_(String(s[byte = 0 : s.byte_length() - 1])) / 100.0)
    return Len.length(f32_(s))


def avail(s: String) raises -> AvailableSpace:
    if s == "max":
        return AvailableSpace.max_content()
    if s == "min":
        return AvailableSpace.min_content()
    return AvailableSpace.definite(f32_(s))


def ai_kw(s: String) raises -> AlignItems:
    var k: AlignItemsKeyword
    if s == "normal":
        k = AlignItemsKeyword.Normal
    elif s == "start":
        k = AlignItemsKeyword.Start
    elif s == "end":
        k = AlignItemsKeyword.End
    elif s == "flexstart":
        k = AlignItemsKeyword.FlexStart
    elif s == "flexend":
        k = AlignItemsKeyword.FlexEnd
    elif s == "center":
        k = AlignItemsKeyword.Center
    elif s == "baseline":
        k = AlignItemsKeyword.Baseline
    elif s == "stretch":
        k = AlignItemsKeyword.Stretch
    else:
        raise Error("ai " + s)
    return AlignItems.new(k)


def ac_kw(s: String) raises -> AlignContent:
    var k: AlignContentKeyword
    if s == "normal":
        k = AlignContentKeyword.Normal
    elif s == "start":
        k = AlignContentKeyword.Start
    elif s == "end":
        k = AlignContentKeyword.End
    elif s == "flexstart":
        k = AlignContentKeyword.FlexStart
    elif s == "flexend":
        k = AlignContentKeyword.FlexEnd
    elif s == "center":
        k = AlignContentKeyword.Center
    elif s == "stretch":
        k = AlignContentKeyword.Stretch
    elif s == "spacebetween":
        k = AlignContentKeyword.SpaceBetween
    elif s == "spaceevenly":
        k = AlignContentKeyword.SpaceEvenly
    elif s == "spacearound":
        k = AlignContentKeyword.SpaceAround
    else:
        raise Error("ac " + s)
    return AlignContent.new(k)


def ov_kw(s: String) raises -> Overflow:
    if s == "visible":
        return Overflow.Visible
    if s == "hidden":
        return Overflow.Hidden
    if s == "scroll":
        return Overflow.Scroll
    if s == "clip":
        return Overflow.Clip
    raise Error("ov " + s)


def pairs(s: String) raises -> List[Tuple[Float32, Float32]]:
    var out = List[Tuple[Float32, Float32]]()
    for t in s.split(","):
        var parts = String(t).split(":")
        var a = f32_(String(parts[0]))
        var b = Float32(0.0)
        if len(parts) > 1:
            b = f32_(String(parts[1]))
        out.append((a, b))
    return out^


def simple_track(s: String) raises -> GridTrack:
    if s == "auto":
        return GridTrack.auto()
    if s == "min":
        return GridTrack.min_content()
    if s == "max":
        return GridTrack.max_content()
    if s.endswith("fr"):
        return GridTrack.fr(f32_(String(s[byte = 0 : s.byte_length() - 2])))
    if s.endswith("%"):
        return GridTrack.percent(f32_(String(s[byte = 0 : s.byte_length() - 1])) / 100.0)
    return GridTrack.fixed(f32_(s))


def track_tok(s: String) raises -> GridTrack:
    if s.startswith("mm:"):
        var parts = String(s[byte = 3 : s.byte_length()]).split(":")
        if len(parts) < 2:
            raise Error("mm track needs two parts: " + s)
        return GridTrack.minmax(simple_track(String(parts[0])), simple_track(String(parts[1])))
    if s.startswith("fit:"):
        return GridTrack.fit_content_px(f32_(String(s[byte = 4 : s.byte_length()])))
    if s.startswith("fitp:"):
        return GridTrack.fit_content_percent(f32_(String(s[byte = 5 : s.byte_length()])) / 100.0)
    return simple_track(s)


def tracks_of(s: String) raises -> List[GridTrack]:
    var out = List[GridTrack]()
    for t in s.split("/"):
        out.append(track_tok(String(t)))
    return out^


def placement(s: String) raises -> GridPlacement:
    if s == "auto":
        return GridPlacement.auto()
    if s.startswith("l"):
        return GridPlacement.line(Int32(Int(f32_(String(s[byte = 1 : s.byte_length()])))))
    if s.startswith("s"):
        return GridPlacement.span(Int32(Int(f32_(String(s[byte = 1 : s.byte_length()])))))
    raise Error("placement " + s)


def place_line(s: String) raises -> Line[GridPlacement]:
    var parts = s.split(":")
    if len(parts) < 2:
        raise Error("placement needs two parts: " + s)
    return Line[GridPlacement](placement(String(parts[0])), placement(String(parts[1])))


def gp(s: String) raises -> Line[GridPlacement]:
    var v = s.split(",")
    if len(v) < 2:
        raise Error("gp needs two parts: " + s)
    return Line[GridPlacement](
        GridPlacement.line(Int32(Int(f32_(String(v[0]))))), GridPlacement.span(Int32(Int(f32_(String(v[1])))))
    )


struct NodeDef(Copyable):
    var parent: Int
    var style: LayoutStyle
    var has_msz: Bool
    var mw: Float32
    var mh: Float32
    var kids: List[Int]

    def __init__(out self, parent: Int, var style: LayoutStyle, has_msz: Bool, mw: Float32, mh: Float32):
        self.parent = parent
        self.style = style^
        self.has_msz = has_msz
        self.mw = mw
        self.mh = mh
        self.kids = List[Int]()


def kv(p: String) raises -> Tuple[String, String]:
    var o = p.find("=")
    if not o:
        return (String(p), String(""))
    var i = o.value()
    return (String(p[byte = 0 : i]), String(p[byte = i + 1 : p.byte_length()]))


def build_style(props: List[String]) raises -> Tuple[LayoutStyle, Bool, Float32, Float32]:
    var dir = FlexDirection.Row
    var base_default = False
    for p in props:
        var t = kv(p)
        if t[0] == "dir":
            if t[1] == "row":
                dir = FlexDirection.Row
            elif t[1] == "col":
                dir = FlexDirection.Column
            elif t[1] == "rowrev":
                dir = FlexDirection.RowReverse
            elif t[1] == "colrev":
                dir = FlexDirection.ColumnReverse
        if t[0] == "base" and t[1] == "default":
            base_default = True
    var s = LayoutStyle()
    if base_default:
        s.set_flex_direction(dir)
    else:
        s = LayoutStyle.rune_base(dir)
    var has_msz = False
    var mw = Float32(0.0)
    var mh = Float32(0.0)
    var mar = List[Len]()
    for _ in range(4):
        mar.append(Len.zero())
    var mar_set = False
    for p in props:
        var t = kv(p)
        var k = t[0]
        var v = t[1]
        if k == "dir" or k == "base":
            pass
        elif k == "disp":
            if v == "flex":
                s.set_display(Display.Flex)
            elif v == "block":
                s.set_display(Display.Block)
            elif v == "grid":
                s.set_display(Display.Grid)
            elif v == "flowroot":
                s.set_display(Display.FlowRoot)
            elif v == "none":
                s.set_display(Display.None_)
        elif k == "w":
            s.set_width(len_dim(v))
        elif k == "h":
            s.set_height(len_dim(v))
        elif k == "minw":
            s.set_min_width(len_dim(v))
        elif k == "minh":
            s.set_min_height(len_dim(v))
        elif k == "maxw":
            s.set_max_width(len_dim(v))
        elif k == "maxh":
            s.set_max_height(len_dim(v))
        elif k == "pad":
            s.set_padding_all(f32_(v))
        elif k == "padl":
            s.set_pad_left(f32_(v))
        elif k == "padr":
            s.set_pad_right(f32_(v))
        elif k == "padt":
            s.set_pad_top(f32_(v))
        elif k == "padb":
            s.set_pad_bottom(f32_(v))
        elif k == "marl":
            mar[0] = len_dim(v)
            mar_set = True
        elif k == "marr":
            mar[1] = len_dim(v)
            mar_set = True
        elif k == "mart":
            mar[2] = len_dim(v)
            mar_set = True
        elif k == "marb":
            mar[3] = len_dim(v)
            mar_set = True
        elif k == "mar":
            var m = len_dim(v)
            mar[0] = m
            mar[1] = m
            mar[2] = m
            mar[3] = m
            mar_set = True
        elif k == "gap":
            var parts = v.split(",")
            s.set_gap(f32_(String(parts[0])), f32_(String(parts[1])))
        elif k == "grow":
            s.set_flex_grow(f32_(v))
        elif k == "flex":
            s.set_grow(f32_(v))
        elif k == "shrink":
            s.set_flex_shrink(f32_(v))
        elif k == "basis":
            s.set_flex_basis(len_dim(v))
        elif k == "wrap":
            if v == "wrap":
                s.set_flex_wrap(FlexWrap.Wrap)
            else:
                s.set_flex_wrap(FlexWrap.WrapReverse)
        elif k == "ai":
            s.set_align_items(ai_kw(v))
        elif k == "as":
            s.set_align_self(ai_kw(v))
        elif k == "jc":
            s.set_justify_content(ac_kw(v))
        elif k == "ac":
            s.set_align_content(ac_kw(v))
        elif k == "ji":
            s.set_justify_items(ai_kw(v))
        elif k == "js":
            s.set_justify_self(ai_kw(v))
        elif k == "border":
            var parts = v.split(",")
            s.set_border(
                f32_(String(parts[0])), f32_(String(parts[1])), f32_(String(parts[2])), f32_(String(parts[3]))
            )
        elif k == "box":
            s.set_box_sizing(BoxSizing.ContentBox)
        elif k == "ar":
            s.set_aspect_ratio(Opt.of(f32_(v)))
        elif k == "ord":
            s.set_order(Int32(Int(f32_(v))))
        elif k == "ovx":
            s.set_overflow(ov_kw(v), s.overflow_y)
        elif k == "ovy":
            s.set_overflow(s.overflow_x, ov_kw(v))
        elif k == "rtl":
            s.set_direction(Direction.Rtl)
        elif k == "ta":
            if v == "center":
                s.set_text_align(TextAlign.LegacyCenter)
            elif v == "right":
                s.set_text_align(TextAlign.LegacyRight)
            elif v == "left":
                s.set_text_align(TextAlign.LegacyLeft)
        elif k == "msz":
            var parts = v.split(",")
            has_msz = True
            mw = f32_(String(parts[0]))
            mh = f32_(String(parts[1]))
        elif k == "cols":
            s.set_grid_columns(pairs(v))
        elif k == "rows":
            s.set_grid_rows(pairs(v))
        elif k == "eqcols":
            s.set_equal_columns(Int(f32_(v)))
        elif k == "eqrows":
            s.set_equal_rows(Int(f32_(v)))
        elif k == "autofit":
            s.set_auto_fit_columns(f32_(v))
        elif k == "autofill":
            s.set_auto_fill_columns(f32_(v))
        elif k == "gcol":
            s.set_grid_column(gp(v))
        elif k == "place":
            var parts = v.split(",")
            s.set_grid_place(
                Int(f32_(String(parts[0]))),
                Int(f32_(String(parts[1]))),
                Int(f32_(String(parts[2]))),
                Int(f32_(String(parts[3]))),
            )
        elif k == "autocols":
            var t2 = List[GridTrack]()
            for x in v.split(","):
                t2.append(GridTrack.fixed(f32_(String(x))))
            s.set_grid_auto_columns(t2)
        elif k == "autorows":
            var t2 = List[GridTrack]()
            for x in v.split(","):
                t2.append(GridTrack.fixed(f32_(String(x))))
            s.set_grid_auto_rows(t2)
        elif k == "tcols":
            s.set_grid_column_tracks(tracks_of(v))
        elif k == "trows":
            s.set_grid_row_tracks(tracks_of(v))
        elif k == "tautocols":
            s.set_grid_auto_columns(tracks_of(v))
        elif k == "tautorows":
            s.set_grid_auto_rows(tracks_of(v))
        elif k == "gcolx":
            s.set_grid_column(place_line(v))
        elif k == "growx":
            s.set_grid_row(place_line(v))
        elif k == "pos":
            if v == "abs":
                s.set_position(Position.Absolute)
            elif v == "fixed":
                s.set_position(Position.Fixed)
            elif v == "rel":
                s.set_position(Position.Relative)
            elif v == "sticky":
                s.set_position(Position.Sticky)
            else:
                s.set_position(Position.Static)
        elif k == "inset":
            var parts = v.split(",")
            s.set_inset(
                LenRect(
                    len_dim(String(parts[0])), len_dim(String(parts[1])), len_dim(String(parts[2])), len_dim(String(parts[3]))
                )
            )
        elif k == "wholerows":
            s.set_whole_rows()
        elif k == "sbw":
            s.set_scrollbar_width(f32_(v))
        elif k == "contain":
            if v == "layout":
                s.set_contain(Contain.LAYOUT)
            elif v == "paint":
                s.set_contain(Contain.PAINT)
            elif v == "size":
                s.set_contain(Contain.SIZE)
            elif v == "content":
                s.set_contain(Contain.CONTENT)
            elif v == "strict":
                s.set_contain(Contain.STRICT)
            else:
                s.set_contain(Contain.NONE)
        elif k == "flow":
            if v == "row":
                s.set_grid_auto_flow(GridAutoFlow.Row)
            elif v == "col":
                s.set_grid_auto_flow(GridAutoFlow.Column)
            elif v == "rowdense":
                s.set_grid_auto_flow(GridAutoFlow.RowDense)
            else:
                s.set_grid_auto_flow(GridAutoFlow.ColumnDense)
        else:
            raise Error("unknown prop " + k)
    if mar_set:
        s.set_margin(
            Rect[Len](mar[0], mar[1], mar[2], mar[3]),
        )
    return (s^, has_msz, mw, mh)


def rec(
    i: Int,
    nodes: List[NodeDef],
    mut store: LayoutStore,
    mut slots: List[SlotId],
) raises:
    for k in nodes[i].kids:
        rec(k, nodes, store, slots)
    var m = store.begin_children()
    for k in nodes[i].kids:
        store.push_child(slots[k])
    var res = store.sync_node(
        UInt64(i + 1), UInt32(i), nodes[i].style.copy(), nodes[i].has_msz, UInt64(i + 100), False, m, False
    )
    slots[i] = res.slot


def _cull_target(l: String, slots: List[SlotId]) raises -> ScrollCullTarget:
    var t = List[String]()
    for x in l.split(" "):
        if x.byte_length() > 0:
            t.append(String(x))
    if len(t) < 7:
        raise Error("cull line needs 6 fields: " + l)
    var pins = List[UInt32]()
    if t[6] != "-":
        for p in t[6].split(","):
            pins.append(UInt32(Int(String(p))))
    return ScrollCullTarget(
        slots[Int(t[1])], slots[Int(t[2])], f32_(t[3]), f32_(t[4]), t[5] == "1", pins^
    )


def _dump(store: LayoutStore, name: String, tag: String, slots: List[SlotId]) raises:
    print("scene " + name + tag)
    for i in range(len(slots)):
        var b = store.box_layout(slots[i])
        var cs = store.content_size(slots[i])
        var fb = store.first_baseline(slots[i])
        print(i, _f4(b.x), _f4(b.y), _f4(b.w), _f4(b.h), _f4(cs.width), _f4(cs.height), _f4(fb.v if fb.s else Float32(-9999.0)))
    if len(store.scroll_cull_targets) > 0 and store.scroll_cull_targets[0].has_result:
        var r = store.scroll_cull_targets[0].result
        print(
            "cullres", _f4(r.viewport_h), _f4(r.list_top), _f4(r.content_h), _f4(r.scroll_y), _f4(r.mat_y0),
            _f4(r.mat_y1), r.active_start, r.active_end, r.culled_count,
        )
    else:
        print("cullres -1 -1 -1 -1 -1 -1 -1 -1 -1")


def run(name: String, aw: String, ah: String, lines0: List[String]) raises:
    var nodes = List[NodeDef]()
    var cull1 = String("")
    var cull2 = String("")
    var lines = List[String]()
    for l0 in lines0:
        if l0.startswith("cull2 "):
            cull2 = l0
        elif l0.startswith("cull "):
            cull1 = l0
        else:
            lines.append(l0)
    for l in lines:
        var toks = List[String]()
        for t in l.split(" "):
            if t.byte_length() > 0:
                toks.append(String(t))
        if len(toks) < 3 or toks[0] != "node":
            raise Error("node line needs 'node ID PARENT': " + l)
        var parent = Int(f32_(toks[2]))
        if parent < -1 or parent >= len(nodes):
            raise Error("parent " + String(parent) + " out of range at node " + String(len(nodes)))
        var props = List[String]()
        for j in range(3, len(toks)):
            props.append(toks[j])
        var r = build_style(props)
        nodes.append(NodeDef(parent, r[0].copy(), r[1], r[2], r[3]))
    for i in range(len(nodes)):
        var p = nodes[i].parent
        if p >= 0:
            nodes[p].kids.append(i)
    var store = LayoutStore()
    store.begin_commit()
    var slots = List[SlotId]()
    for _ in range(len(nodes)):
        slots.append(SlotId(0))
    rec(0, nodes, store, slots)
    store.finish_flatten()
    for i in range(len(nodes)):
        if nodes[i].has_msz:
            store.set_measure_size(UInt64(i + 100), nodes[i].mw, nodes[i].mh)
    var t0 = perf_counter_ns()
    if cull1.byte_length() > 0:
        var tl = List[ScrollCullTarget]()
        tl.append(_cull_target(cull1, slots))
        store.set_scroll_cull_targets(tl^)
    compute_layout(store, slots[0], ASz(avail(aw), avail(ah)))
    var t1 = perf_counter_ns()
    if name.startswith("bench"):
        print("bench_ns " + name + " " + String(t1 - t0), file=stderr)
    _dump(store, name, "", slots)
    if cull2.byte_length() > 0:
        var tl2 = List[ScrollCullTarget]()
        tl2.append(_cull_target(cull2, slots))
        store.set_scroll_cull_targets(tl2^)
        var li = Int(String(cull2.split(" ")[1]))
        store.mark_dirty_and_ancestors(slots[li])
        compute_layout(store, slots[0], ASz(avail(aw), avail(ah)))
        _dump(store, name, "#2", slots)


def _f4(v: Float32) -> String:
    """Raw f32 bits as 8 hex digits (exact comparison with Rust `to_bits()`; name kept for the call sites)."""
    var u = bitcast[DType.uint32](v)
    var h = String("0123456789abcdef")
    var o = String("")
    for k in range(8):
        o += String(h[byte=Int((u >> UInt32(28 - 4 * k)) & 0xF)])
    return o


def main() raises:
    var args = argv()
    var path = String(args[1])
    var text: String
    with open(path, "r") as f:
        text = f.read()
    var name = String("")
    var aw = String("")
    var ah = String("")
    var cur = List[String]()
    var active = False
    var failed = False
    for raw in text.split("\n"):
        var l = String(String(raw).strip())
        if l.byte_length() == 0 or l.startswith("#"):
            continue
        if l.startswith("scene "):
            var t = l.split(" ")
            if len(t) < 4:
                raise Error("scene line needs name, width and height: " + l)
            name = String(t[1])
            aw = String(t[2])
            ah = String(t[3])
            cur = List[String]()
            active = True
        elif l == "end":
            try:
                run(name, aw, ah, cur)
            except e:
                print("golden error: scene " + name + ": " + String(e), file=stderr)
                failed = True
            active = False
        elif active:
            cur.append(l)
    if failed:
        raise Error("malformed scene input in " + path + " (see golden error lines above)")
