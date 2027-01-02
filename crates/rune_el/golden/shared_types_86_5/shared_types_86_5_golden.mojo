# Golden driver: prints the same lines as golden/shared_types_86_5/main.rs (upstream rune-el
# window/system_chrome.rs, window/wide_color.rs, runtime/rect.rs, runtime/layout_read.rs,
# runtime/node_pack.rs, runtime/text_selection.rs). Floats are printed as hex bits.
from std.memory import bitcast

from rune_el.el_el import ElAlign
from rune_el.runtime.field_selection_keys import field_selection_bounds_key
from rune_el.shared_types_86_1 import Side
from rune_el.shared_types_86_5 import (
    AnchorPlacement,
    LayoutRects,
    seen_placement,
    seen_rect,
    F4,
    NodeKey,
    ResizeEdge,
    ScreenEdges,
    StatusBarStyle,
    SystemChrome,
    VirtualDocumentCopyRange,
    VirtualDocumentEndpoint,
    WideColorBlend,
    WideColorDepth,
    anchor_key,
    decode_user_key,
    encode_user_key,
    intersect,
    moved,
    scoped_key,
    size,
    window_key,
)


struct Lcg(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def nxt(mut self) -> UInt64:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s


def frand(mut r: Lcg) -> Float32:
    # Exact in f32: an integer below 2^20 divided by 64, minus 8192.
    return Float32(Int(r.nxt() % 1048576)) / 64.0 - 8192.0


def rect(mut r: Lcg) -> F4:
    var a = frand(r)
    var b = frand(r)
    var c = frand(r)
    var d = frand(r)
    return F4(a, b, c, d)


def hex_digits(v: UInt64, width: Int) -> String:
    var digits = String("0123456789abcdef")
    var out = String("")
    var shift = (width - 1) * 4
    while shift >= 0:
        var d = Int((v >> UInt64(shift)) & 0xF)
        out += String(digits[byte=d])
        shift -= 4
    return out


def hf(v: Float32) -> String:
    return hex_digits(UInt64(bitcast[DType.uint32](v)), 8)


def hrect(r: F4) -> String:
    return hf(r[0]) + " " + hf(r[1]) + " " + hf(r[2]) + " " + hf(r[3])


def hx(s: String) -> String:
    var out = String("")
    for b in s.as_bytes():
        out += hex_digits(UInt64(b), 2)
    return out


def b01(x: Bool) -> String:
    if x:
        return String("1")
    return String("0")


def keys() -> List[String]:
    return [
        String(""),
        String("a"),
        String("save"),
        String("\x01literal:x"),
        String("\x01window:q"),
        String("panel"),
        String("x\x02y"),
        String("\x01literal:"),
    ]


def children() -> List[String]:
    return [String(""), String("t"), String("t/u"), String("cell")]


def node_key_at(i: Int) -> NodeKey:
    if i == 0:
        return NodeKey.from_str(String(""))
    if i == 1:
        return NodeKey.from_str(String("row-1"))
    if i == 2:
        return NodeKey.from_str(String("row-1"))
    if i == 3:
        return NodeKey.from_str(String("a long key that exceeds fifteen bytes"))
    if i == 4:
        return NodeKey.from_str(String("b"))
    return NodeKey.none()


def style_code(s: StatusBarStyle) -> Int:
    if s == StatusBarStyle.Light:
        return 1
    if s == StatusBarStyle.Dark:
        return 2
    return 0


def edge_name(e: ResizeEdge) -> String:
    if e == ResizeEdge.North:
        return String("North")
    if e == ResizeEdge.South:
        return String("South")
    if e == ResizeEdge.East:
        return String("East")
    if e == ResizeEdge.West:
        return String("West")
    if e == ResizeEdge.NorthEast:
        return String("NorthEast")
    if e == ResizeEdge.NorthWest:
        return String("NorthWest")
    if e == ResizeEdge.SouthEast:
        return String("SouthEast")
    return String("SouthWest")


def blend_name(b: WideColorBlend) -> String:
    if b == WideColorBlend.Srgb:
        return String("Srgb")
    return String("Linear")


def depth_name(d: WideColorDepth) -> String:
    if d == WideColorDepth.Compact:
        return String("Compact")
    return String("Float16")


def main() raises:
    comptime N = 1200
    print("wide blend=" + blend_name(WideColorBlend.Linear) + " " + blend_name(WideColorBlend.Srgb))
    print("wide depth=" + depth_name(WideColorDepth.Float16) + " " + depth_name(WideColorDepth.Compact))
    var edges = List[ResizeEdge]()
    edges.append(ResizeEdge.North)
    edges.append(ResizeEdge.South)
    edges.append(ResizeEdge.East)
    edges.append(ResizeEdge.West)
    edges.append(ResizeEdge.NorthEast)
    edges.append(ResizeEdge.NorthWest)
    edges.append(ResizeEdge.SouthEast)
    edges.append(ResizeEdge.SouthWest)
    for e in edges:
        print("edge " + edge_name(e))

    # SystemChrome: packed round trip, and diff of two chromes.
    var r = Lcg(1)
    for _ in range(N):
        var raw = UInt16(r.nxt() % 65536)
        var c = SystemChrome.from_packed_u16(raw)
        var o = -1
        if c.orientations:
            o = Int(c.orientations.value().bits)
        print(
            "chrome " + hex_digits(UInt64(raw), 4)
            + " o=" + String(o)
            + " h=" + b01(c.status_bar_hidden)
            + " s=" + String(style_code(c.status_bar_style))
            + " home=" + b01(c.home_indicator_auto_hidden)
            + " e=" + String(Int(c.deferred_system_gesture_edges.bits))
            + " re=" + hex_digits(UInt64(c.to_packed_u16()), 4)
        )
        var raw2 = UInt16(r.nxt() % 65536)
        var c2 = SystemChrome.from_packed_u16(raw2)
        var d = c.diff(c2)
        print(
            "diff " + hex_digits(UInt64(raw), 4) + " " + hex_digits(UInt64(raw2), 4) + " "
            + b01(d.orientations) + b01(d.status_bar) + b01(d.home_indicator) + b01(d.deferred_edges)
        )

    # intersect over random boxes.
    var r2 = Lcg(2)
    for _ in range(N):
        var a = rect(r2)
        var b = rect(r2)
        print("isect " + hrect(intersect(a, b)))

    # Key helpers over a pool of keys.
    var r3 = Lcg(3)
    var pool = keys()
    for _ in range(N):
        var k = pool[Int(r3.nxt() % 8)]
        var s = pool[Int(r3.nxt() % 8)]
        print(
            "keys " + hx(window_key(k)) + " " + hx(anchor_key(k)) + " " + hx(scoped_key(s, k))
            + " " + hx(encode_user_key(k)) + " " + hx(decode_user_key(k))
        )

    # size and moved over random rects, with some absent.
    var r4 = Lcg(4)
    for _ in range(N):
        var a = rect(r4)
        var a_some = r4.nxt() % 4 != 0
        var a_opt = Optional[F4](a) if a_some else Optional[F4](None)
        var b = rect(r4)
        var b_some = r4.nxt() % 4 != 0
        var b_opt = Optional[F4](b) if b_some else Optional[F4](None)
        var sz = size(a)
        var mv = moved(a_opt, b_opt)
        print(
            "moved " + b01(a_some) + " " + b01(b_some) + " " + b01(mv)
            + " size " + hf(sz[0]) + " " + hf(sz[1])
        )

    # NodeKey: observable value and equality of two keys.
    var r5 = Lcg(5)
    for _ in range(N):
        var ia = Int(r5.nxt() % 6)
        var ib = Int(r5.nxt() % 6)
        var a = node_key_at(ia)
        var b = node_key_at(ib)
        var shown = String("none")
        if a.as_deref():
            shown = hx(a.as_deref().value())
        print("nk " + shown + " " + b01(a.is_none()) + " eq=" + b01(a == b))

    # Virtual document endpoints and copy ranges.
    var r6 = Lcg(6)
    var kp = keys()
    var cp = children()
    for _ in range(N):
        var srow = Int(r6.nxt() % 50)
        var skey = kp[Int(r6.nxt() % 8)]
        var spath = cp[Int(r6.nxt() % 4)]
        var soff = Int(r6.nxt() % 100)
        var start = VirtualDocumentEndpoint(srow, skey, spath, soff)
        var erow = Int(r6.nxt() % 50)
        var ekey = kp[Int(r6.nxt() % 8)]
        var epath = cp[Int(r6.nxt() % 4)]
        var eoff = Int(r6.nxt() % 100)
        var end = VirtualDocumentEndpoint(erow, ekey, epath, eoff)
        var backward = r6.nxt() % 2 == 1
        var list_path = cp[Int(r6.nxt() % 4)]
        var range_ = VirtualDocumentCopyRange(UInt64(7), start^, end^, backward, list_path)
        var anchor = range_.anchor()
        var focus = range_.focus()
        print(
            "range " + b01(backward)
            + " " + String(anchor.row_index) + " " + String(anchor.byte_offset)
            + " " + String(focus.row_index) + " " + String(focus.byte_offset)
            + " " + hx(range_.list_path) + " " + hx(anchor.row_key)
        )

    # encode_user_key with field-selection-bounds keys, seen_rect and seen_placement.
    var fsb = field_selection_bounds_key("composer")
    print("fsb " + hx(encode_user_key(fsb)) + " " + hx(encode_user_key("plain")))
    var lr = LayoutRects()
    lr.rects["save"] = Optional[F4](F4(1.0, 2.0, 3.0, 4.0))
    lr.rects["gone"] = Optional[F4](None)
    lr.rects[fsb] = Optional[F4](F4(5.0, 6.0, 7.0, 8.0))
    var probes = List[String]()
    probes.append("save")
    probes.append("gone")
    probes.append("missing")
    probes.append(fsb)
    probes.append(field_selection_bounds_key("other"))
    for i in range(len(probes)):
        var got = seen_rect(lr, probes[i])
        if got:
            print("seen " + hx(probes[i]) + " " + hrect(got.value()))
        else:
            print("seen " + hx(probes[i]) + " none")
    lr.placements["a"] = Optional[AnchorPlacement](AnchorPlacement(Side.Bottom, ElAlign.End))
    lr.placements["b"] = Optional[AnchorPlacement](None)
    var names = List[String]()
    names.append("a")
    names.append("b")
    names.append("c")
    for i in range(len(names)):
        var p = seen_placement(lr, names[i])
        if p:
            var sd = p.value().side
            var s = 0 if sd == Side.Top else (1 if sd == Side.Bottom else (2 if sd == Side.Left else 3))
            var al = 0
            if p.value().align == ElAlign.Center:
                al = 1
            elif p.value().align == ElAlign.End:
                al = 2
            print("placement " + names[i] + " " + String(s) + " " + String(al))
        else:
            print("placement " + names[i] + " none")
