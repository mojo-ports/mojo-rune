# Golden driver: prints the same lines as golden/runtime_elements_inspect/driver.rs (upstream
# runtime/elements/inspect.rs and text_hit.rs) for the cases in cases.txt (argv[1]). Floats are printed as
# 8-digit lowercase hex bit patterns.
#
# Line formats (one case per line; tokens separated by single spaces):
#   E <dir|wrap|align|justify> <index>        enum conversion from the Taffy enum at index
#   D [W <reason>|I <scale> <rect>...|U <scale> <rect>...] [; ...]   damage ops, then to_public
#   T <path> <key|-> <4 rect bits> <2 local bits> <offset>          TextHit accessors and equality
#   F <commit> <rebuilt|-> <repainted|-> <presented>                FrameDamage::from_parts
#   G                                                                FrameDamage::default
#   X                                                                FlexInfo::default
from std.memory import bitcast
from std.pathlib import Path
from std.sys import argv

from rune_el.runtime.elements.inspect import (
    FlexAlign,
    FlexDirection,
    FlexInfo,
    FlexJustify,
    FlexWrap,
    FrameDamage,
    LastDamage,
    PresentedDamage,
    PresentedKind,
    DamageRect,
    flex_align_from,
    flex_direction_from,
    flex_justify_from,
    flex_wrap_from,
)
from rune_el.runtime.elements.text_hit import TextHit
from rune_layout.types import (
    AlignContentKeyword,
    AlignItemsKeyword,
    FlexDirection as TaffyFlexDirection,
    FlexWrap as TaffyFlexWrap,
)


def hexval(b: Int) -> Int:
    if b >= 97:
        return b - 87
    if b >= 65:
        return b - 55
    return b - 48


def parse_hex(s: String) -> UInt32:
    var v = UInt32(0)
    for b in s.as_bytes():
        v = v * UInt32(16) + UInt32(hexval(Int(b)))
    return v


def parse_int(s: String) -> Int:
    var neg = False
    var v = 0
    var first = True
    for b in s.as_bytes():
        if first and b == 45:
            neg = True
            first = False
            continue
        first = False
        v = v * 10 + (Int(b) - 48)
    return -v if neg else v


def hex8(v: UInt32) -> String:
    var digits = "0123456789abcdef".as_bytes()
    var out = String()
    var shift = 28
    while shift >= 0:
        var nib = Int((v >> UInt32(shift)) & UInt32(15))
        out += String(chr(Int(digits[nib])))
        shift -= 4
    return out^


def fb(f: Float32) -> String:
    return hex8(bitcast[DType.uint32](f))


def f_of(s: String) -> Float32:
    return bitcast[DType.float32](parse_hex(s))


def tokens(s: String) -> List[String]:
    var out = List[String]()
    for part in s.split(" "):
        if part.byte_length() > 0:
            out.append(String(part))
    return out^


def reason_of(i: Int) -> String:
    if i == 0:
        return "first"
    if i == 1:
        return "size"
    if i == 2:
        return "alpha"
    if i == 3:
        return "image"
    if i == 4:
        return "kept behind"
    return "drag resize sync"


def rect_bits(r: DamageRect) -> String:
    return fb(r[0]) + "," + fb(r[1]) + "," + fb(r[2]) + "," + fb(r[3])


def presented_str(p: Optional[PresentedDamage]) -> String:
    if not p:
        return "none"
    var v = p.value().copy()
    if v.kind == PresentedKind.Whole:
        return "whole " + v.reason
    var s = String("rects")
    for r in v.rects:
        s += " " + rect_bits(r)
    return s^


def joined(v: List[String]) -> String:
    if len(v) == 0:
        return "-"
    var s = String()
    for i in range(len(v)):
        if i > 0:
            s += ","
        s += v[i]
    return s^


def frame_str(letter: String, fd: FrameDamage) -> String:
    return (
        letter
        + " "
        + String(fd.commit)
        + " "
        + joined(fd.rebuilt)
        + " "
        + joined(fd.repainted)
        + " "
        + presented_str(fd.presented)
    )


def apply_op(mut ld: LastDamage, toks: List[String]) raises:
    if toks[0] == "W":
        ld.record_whole(reason_of(parse_int(toks[1])))
        return
    var scale = f_of(toks[1])
    if toks[0] == "I":
        var rs = List[SIMD[DType.int32, 4]]()
        for i in range(2, len(toks)):
            var c = toks[i].split(",")
            rs.append(
                SIMD[DType.int32, 4](
                    Int32(parse_int(String(c[0]))),
                    Int32(parse_int(String(c[1]))),
                    Int32(parse_int(String(c[2]))),
                    Int32(parse_int(String(c[3]))),
                )
            )
        ld.record_i32_bounds(rs, scale)
        return
    var rs = List[SIMD[DType.uint32, 4]]()
    for i in range(2, len(toks)):
        var c = toks[i].split(",")
        rs.append(
            SIMD[DType.uint32, 4](
                UInt32(parse_int(String(c[0]))),
                UInt32(parse_int(String(c[1]))),
                UInt32(parse_int(String(c[2]))),
                UInt32(parse_int(String(c[3]))),
            )
        )
    ld.record_u32_bounds(rs, scale)


def run_d(t: List[String]) raises -> String:
    var ld = LastDamage()
    var cur = List[String]()
    for i in range(1, len(t)):
        if t[i] == ";":
            apply_op(ld, cur)
            cur = List[String]()
        else:
            cur.append(t[i].copy())
    if len(cur) > 0:
        apply_op(ld, cur)
    return "D " + presented_str(ld.to_public())


def run_t(t: List[String]) raises -> String:
    var key = Optional[String]()
    if t[2] != "-":
        key = Optional[String](String(t[2]))
    var rect = SIMD[DType.float32, 4](f_of(t[3]), f_of(t[4]), f_of(t[5]), f_of(t[6]))
    var local = SIMD[DType.float32, 2](f_of(t[7]), f_of(t[8]))
    var offset = parse_int(t[9])
    var hit = TextHit(String(t[1]), key^, rect, local, offset)
    var same = hit == hit.copy()
    var moved = TextHit(hit.path(), hit.key(), hit.rect(), hit.local(), hit.offset() + 1)
    var differs = hit == moved
    var keyout = String("-")
    var hk = hit.key()
    if hk:
        keyout = hk.value().copy()
    var r = hit.rect()
    var l = hit.local()
    var line = "T " + hit.path() + " " + keyout + " r "
    line += fb(r[0]) + " " + fb(r[1]) + " " + fb(r[2]) + " " + fb(r[3])
    line += " l " + fb(l[0]) + " " + fb(l[1])
    line += " o " + String(hit.offset())
    line += " eq " + ("true" if same else "false") + " " + ("true" if differs else "false")
    return line^


def parse_presented(tok: String) -> Optional[PresentedDamage]:
    if tok == "none":
        return Optional[PresentedDamage]()
    if tok.startswith("w"):
        var idx = parse_int(String(tok[byte=1:]))
        return Optional[PresentedDamage](PresentedDamage.from_whole(reason_of(idx)))
    var body = String(tok[byte=1:])
    var rs = List[DamageRect]()
    if body.byte_length() > 0:
        for one in body.split(";"):
            var c = String(one).split(",")
            rs.append(
                DamageRect(
                    f_of(String(c[0])),
                    f_of(String(c[1])),
                    f_of(String(c[2])),
                    f_of(String(c[3])),
                )
            )
    return Optional[PresentedDamage](PresentedDamage.from_rects(rs^))


def list_of(s: String) -> List[String]:
    var out = List[String]()
    if s == "-":
        return out^
    for part in s.split(","):
        out.append(String(part))
    return out^


def run_f(t: List[String]) raises -> String:
    var fd = FrameDamage.from_parts(
        UInt64(parse_int(t[1])),
        list_of(t[2]),
        list_of(t[3]),
        parse_presented(t[4]),
    )
    return frame_str("F", fd)


def taffy_dir(i: Int) -> TaffyFlexDirection:
    if i == 0:
        return TaffyFlexDirection.Row
    if i == 1:
        return TaffyFlexDirection.Column
    if i == 2:
        return TaffyFlexDirection.RowReverse
    return TaffyFlexDirection.ColumnReverse


def taffy_wrap(i: Int) -> TaffyFlexWrap:
    if i == 0:
        return TaffyFlexWrap.NoWrap
    if i == 1:
        return TaffyFlexWrap.Wrap
    return TaffyFlexWrap.WrapReverse


def taffy_align(i: Int) -> AlignItemsKeyword:
    if i == 0:
        return AlignItemsKeyword.Normal
    if i == 1:
        return AlignItemsKeyword.Start
    if i == 2:
        return AlignItemsKeyword.End
    if i == 3:
        return AlignItemsKeyword.FlexStart
    if i == 4:
        return AlignItemsKeyword.FlexEnd
    if i == 5:
        return AlignItemsKeyword.SelfStart
    if i == 6:
        return AlignItemsKeyword.SelfEnd
    if i == 7:
        return AlignItemsKeyword.Center
    if i == 8:
        return AlignItemsKeyword.Baseline
    return AlignItemsKeyword.Stretch


def taffy_justify(i: Int) -> AlignContentKeyword:
    if i == 0:
        return AlignContentKeyword.Normal
    if i == 1:
        return AlignContentKeyword.Start
    if i == 2:
        return AlignContentKeyword.End
    if i == 3:
        return AlignContentKeyword.FlexStart
    if i == 4:
        return AlignContentKeyword.FlexEnd
    if i == 5:
        return AlignContentKeyword.Center
    if i == 6:
        return AlignContentKeyword.Stretch
    if i == 7:
        return AlignContentKeyword.SpaceBetween
    if i == 8:
        return AlignContentKeyword.SpaceEvenly
    return AlignContentKeyword.SpaceAround


def dir_name(d: FlexDirection) -> String:
    match d:
        case FlexDirection.Row:
            return "Row"
        case FlexDirection.Column:
            return "Column"
        case FlexDirection.RowReverse:
            return "RowReverse"
        case _:
            return "ColumnReverse"


def wrap_name(w: FlexWrap) -> String:
    match w:
        case FlexWrap.NoWrap:
            return "NoWrap"
        case FlexWrap.Wrap:
            return "Wrap"
        case _:
            return "WrapReverse"


def align_name(a: FlexAlign) -> String:
    match a:
        case FlexAlign.Normal:
            return "Normal"
        case FlexAlign.Start:
            return "Start"
        case FlexAlign.End:
            return "End"
        case FlexAlign.FlexStart:
            return "FlexStart"
        case FlexAlign.FlexEnd:
            return "FlexEnd"
        case FlexAlign.SelfStart:
            return "SelfStart"
        case FlexAlign.SelfEnd:
            return "SelfEnd"
        case FlexAlign.Center:
            return "Center"
        case FlexAlign.Baseline:
            return "Baseline"
        case _:
            return "Stretch"


def justify_name(j: FlexJustify) -> String:
    match j:
        case FlexJustify.Normal:
            return "Normal"
        case FlexJustify.Start:
            return "Start"
        case FlexJustify.End:
            return "End"
        case FlexJustify.FlexStart:
            return "FlexStart"
        case FlexJustify.FlexEnd:
            return "FlexEnd"
        case FlexJustify.Center:
            return "Center"
        case FlexJustify.Stretch:
            return "Stretch"
        case FlexJustify.SpaceBetween:
            return "SpaceBetween"
        case FlexJustify.SpaceEvenly:
            return "SpaceEvenly"
        case _:
            return "SpaceAround"


def run_e(t: List[String]) -> String:
    # t = ["E", kind, index]
    var i = parse_int(t[2])
    var name: String
    if t[1] == "dir":
        name = dir_name(flex_direction_from(taffy_dir(i)))
    elif t[1] == "wrap":
        name = wrap_name(flex_wrap_from(taffy_wrap(i)))
    elif t[1] == "align":
        name = align_name(flex_align_from(taffy_align(i)))
    else:
        name = justify_name(flex_justify_from(taffy_justify(i)))
    return "E " + t[1] + " " + t[2] + " " + name


def run_x() -> String:
    var f = FlexInfo.default()
    var align_self: String
    if f.align_self:
        align_self = align_name(f.align_self.value())
    else:
        align_self = "None"
    return (
        "X "
        + dir_name(f.direction)
        + " "
        + wrap_name(f.wrap)
        + " "
        + fb(f.gap[0])
        + ","
        + fb(f.gap[1])
        + " "
        + align_name(f.align)
        + " "
        + align_self
        + " "
        + justify_name(f.justify)
        + " "
        + fb(f.grow)
        + " "
        + fb(f.shrink)
    )


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
    for line in text.split("\n"):
        var s = String(line)
        if s == "":
            continue
        var t = tokens(s)
        var kind = t[0]
        if kind == "E":
            print(run_e(t))
        elif kind == "D":
            print(run_d(t))
        elif kind == "T":
            print(run_t(t))
        elif kind == "F":
            print(run_f(t))
        elif kind == "G":
            print(frame_str("G", FrameDamage.default()))
        elif kind == "X":
            print(run_x())
