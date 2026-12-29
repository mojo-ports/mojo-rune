# Mojo golden driver for crates/rune_layout/store/slot.mojo. Prints the same lines as main.rs
# (the Rust printer built from upstream store/slot.rs) for the cases in cases.txt (argv[1]).
# Words are 8-digit lowercase hex of the bit pattern, as in the Rust printer.
from std.memory import bitcast
from std.pathlib import Path
from std.sys import argv
from rune_layout.store.slot import (
    CACHE_IGNORE_PW,
    CACHE_IGNORE_PH,
    CACHE_MAY_CLAMP_PW,
    STYLE_SIMPLE_BOX,
    DEFAULT_STYLE_FLAGS,
    DEFAULT_STYLE_FLAGS_U8,
    CHILD_LEN_MASK,
    STYLE_FLAGS_MASK,
    HAS_CTX_BIT,
    MUTATED_BIT,
    COMMIT_DIRTY_BIT,
    ANCESTORS_STALE_BIT,
    OOF_ONLY_DIRTY_BIT,
    HIDDEN_CLEARED_BIT,
    STYLE_FLAGS_SHIFT,
    STYLE_IGNORES_PH_BIT,
    STYLE_SIMPLE_BOX_BIT,
    SlotMeta,
    encode_style_flags,
    finite_inset_side,
    box_bit_eq,
    ceil_quarter_octave,
)
from rune_layout.types import BoxLayout


def _hv(b: Int) -> UInt32:
    if b >= 97:
        return UInt32(b - 87)
    if b >= 65:
        return UInt32(b - 55)
    return UInt32(b - 48)


def parse_hex(s: String) -> UInt32:
    var v = UInt32(0)
    for b in s.as_bytes():
        v = (v << 4) | _hv(Int(b))
    return v


def hex8(v: UInt32) -> String:
    var digits = "0123456789abcdef".as_bytes()
    var out = String()
    var shift = 28
    while shift >= 0:
        out += String(chr(Int(digits[Int((v >> UInt32(shift)) & UInt32(15))])))
        shift -= 4
    return out^


def _b(v: Bool) -> String:
    return "true" if v else "false"


def state(m: SlotMeta) -> String:
    return (
        "cs=" + hex8(m.child_start)
        + " lf=" + hex8(m.len_and_flags)
        + " cl=" + String(m.child_len())
        + " ctx=" + _b(m.has_context())
        + " mut=" + _b(m.has_mutated())
        + " cd=" + _b(m.is_commit_dirty())
        + " anc=" + _b(m.has_ancestors_stale())
        + " oof=" + _b(m.is_oof_only_dirty())
        + " hc=" + _b(m.is_hidden_cleared())
        + " sf=" + hex8(m.style_flags())
        + " cf=" + String(m.cache_flags())
        + " ip=" + _b(m.ignores_parent_height())
        + " sb=" + _b(m.is_simple_box())
    )


def run_case(line: String) raises -> String:
    var parts = List[String]()
    for p in line.split(" "):
        if String(p) != "":
            parts.append(String(p))
    var kind = parts[0]
    if kind == "K":
        var vals = List[UInt64]()
        vals.append(UInt64(DEFAULT_STYLE_FLAGS))
        vals.append(UInt64(CHILD_LEN_MASK))
        vals.append(UInt64(STYLE_FLAGS_MASK))
        vals.append(UInt64(HAS_CTX_BIT))
        vals.append(UInt64(MUTATED_BIT))
        vals.append(UInt64(COMMIT_DIRTY_BIT))
        vals.append(UInt64(ANCESTORS_STALE_BIT))
        vals.append(UInt64(OOF_ONLY_DIRTY_BIT))
        vals.append(UInt64(HIDDEN_CLEARED_BIT))
        vals.append(UInt64(STYLE_FLAGS_SHIFT))
        vals.append(UInt64(STYLE_IGNORES_PH_BIT))
        vals.append(UInt64(STYLE_SIMPLE_BOX_BIT))
        vals.append(UInt64(CACHE_IGNORE_PW))
        vals.append(UInt64(CACHE_IGNORE_PH))
        vals.append(UInt64(CACHE_MAY_CLAMP_PW))
        vals.append(UInt64(STYLE_SIMPLE_BOX))
        vals.append(UInt64(DEFAULT_STYLE_FLAGS_U8))
        var out = String("K")
        for v in vals:
            out += " " + String(v)
        return out^
    if kind == "D":
        return "D " + state(SlotMeta.empty())
    if kind == "M":
        var m = SlotMeta(parse_hex(parts[1]), parse_hex(parts[2]))
        var out = "M " + state(m)
        for i in range(3, len(parts)):
            var op = parts[i]
            if op == "C":
                m.clear_hidden_cleared()
                out += "\nC " + state(m)
            else:
                # Style-flag op "S<hex>": the hex mask is the part after the leading S.
                var hexs = String(op[byte=1:])
                m.set_style_flags(parse_hex(hexs))
                out += "\nS " + state(m)
        return out^
    if kind == "E":
        return "E " + hex8(encode_style_flags(UInt8(Int(parts[1]))))
    if kind == "I":
        var r = finite_inset_side(
            bitcast[DType.float32](parse_hex(parts[1])),
            bitcast[DType.float32](parse_hex(parts[2])),
        )
        return "I " + hex8(bitcast[DType.uint32](r))
    if kind == "B":
        var t = List[UInt32]()
        for i in range(1, 17):
            t.append(parse_hex(parts[i]))
        var a = BoxLayout(
            bitcast[DType.float32](t[0]),
            bitcast[DType.float32](t[1]),
            bitcast[DType.float32](t[2]),
            bitcast[DType.float32](t[3]),
            bitcast[DType.float32](t[4]),
            bitcast[DType.float32](t[5]),
            bitcast[DType.float32](t[6]),
            bitcast[DType.float32](t[7]),
        )
        var c = BoxLayout(
            bitcast[DType.float32](t[8]),
            bitcast[DType.float32](t[9]),
            bitcast[DType.float32](t[10]),
            bitcast[DType.float32](t[11]),
            bitcast[DType.float32](t[12]),
            bitcast[DType.float32](t[13]),
            bitcast[DType.float32](t[14]),
            bitcast[DType.float32](t[15]),
        )
        return "B " + _b(box_bit_eq(a, c))
    if kind == "Q":
        return "Q " + String(ceil_quarter_octave(Int(parts[1])))
    raise Error("unknown case " + kind)


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
    for line in text.split("\n"):
        var s = String(line)
        if s.strip() == "":
            continue
        print(run_case(s))
