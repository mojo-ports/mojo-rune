# Golden driver: prints the same lines as golden/memo_cached_vrow/main.rs (upstream memo/cached/vrow.rs)
# for the cases in crates/rune_el/golden/memo_cached_vrow/cases.txt.
from std.pathlib import Path

from rune_el.memo.cached.vrow import (
    VirtualRowState,
    VirtualRowScope,
    current_virtual_row,
    enter_eager,
    enter_lazy_bytes,
    restore_active_virtual_row,
    virtual_list_seed_bytes,
)


def _hv(b: Int) -> Int:
    if b >= 97:
        return b - 87
    return b - 48


def unhex(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    if s == "-":
        return out^
    var b = s.as_bytes()
    var i = 0
    while i + 1 < len(b):
        out.append(UInt8(_hv(Int(b[i])) * 16 + _hv(Int(b[i + 1]))))
        i += 2
    return out^


def parse_u64(s: String) -> UInt64:
    """Decimal text to UInt64 (wrapping arithmetic through UInt128, since Int is 64-bit)."""
    var v: UInt64 = 0
    for b in s.as_bytes():
        v = UInt64(UInt128(v) * 10 + UInt128(Int(b) - 48))
    return v


def enter_spec(mut state: VirtualRowState, kind: String, tag: UInt64, path: String, key: String) -> VirtualRowScope:
    if kind == "E":
        return enter_eager(state, tag)
    var seed = virtual_list_seed_bytes(unhex(path))
    return enter_lazy_bytes(state, seed, unhex(key))


def main() raises:
    var text = Path("crates/rune_el/golden/memo_cached_vrow/cases.txt").read_text()
    var state = VirtualRowState()
    for line in text.splitlines():
        var f = line.split("\t")
        var prev_outer = enter_spec(
            state, String(f[0]), parse_u64(String(f[1])), String(f[2]), String(f[3])
        )
        var a = current_virtual_row(state)
        var prev_inner = enter_spec(
            state, String(f[4]), parse_u64(String(f[5])), String(f[6]), String(f[7])
        )
        var b = current_virtual_row(state)
        restore_active_virtual_row(state, prev_inner^)
        var c = current_virtual_row(state)
        restore_active_virtual_row(state, prev_outer^)
        var d = current_virtual_row(state)
        print(a, b, c, d)
