# Golden driver: prints the same lines as golden/runtime_node_pack_path/main.rs (upstream
# runtime/node_pack/path.rs and pool.rs) for the cases in cases.txt (argv[1]). The op list is in
# main.rs. Block addresses are not printed: "same" compares live slots, and "owner" compares bytes.
from std.pathlib import Path
from std.sys import argv

from rune_el.runtime.node_pack.path import NodePath
from rune_el.runtime.node_pack.pool import RetiredPathBatch, RetiredPathScratch

comptime SLOTS = 8


def _hv(b: Int) -> Int:
    if b >= 97:
        return b - 87
    return b - 48


def unhex(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    var b = s.as_bytes()
    var i = 0
    while i + 1 < len(b):
        out.append(UInt8(_hv(Int(b[i])) * 16 + _hv(Int(b[i + 1]))))
        i += 2
    return out^


def hex_of(s: String) -> String:
    var b = s.as_bytes()
    if len(b) == 0:
        return "-"
    var digits = "0123456789abcdef".as_bytes()
    var out = String()
    for i in range(len(b)):
        var v = Int(b[i])
        out += String(chr(Int(digits[v // 16])))
        out += String(chr(Int(digits[v % 16])))
    return out^


def _flag(v: Bool) -> String:
    return "1" if v else "0"


def _owner(slots: List[NodePath], text: String) -> Int:
    for k in range(SLOTS):
        if slots[k].as_str() == text:
            return k
    return -1


def run_case(line: String, mut out: String) raises:
    var scratch = RetiredPathScratch()
    var slots = List[NodePath]()
    for _ in range(SLOTS):
        slots.append(NodePath())
    var batch = RetiredPathBatch()
    var has_batch = False
    for op in line.split(";"):
        var toks = List[String]()
        for p in String(op).split(" "):
            toks.append(String(p))
        var code = toks[0]
        if code == "N":
            var i = Int(toks[1])
            var text = String(unsafe_from_utf8=unhex(toks[2])) if len(toks) > 2 else String()
            var value = NodePath.from_str(text)
            slots[i].note_drop(scratch)
            slots[i] = value^
        elif code == "C":
            var d = Int(toks[1])
            var s = Int(toks[2])
            var c = slots[s].copy()
            slots[d].note_drop(scratch)
            slots[d] = c^
        elif code == "D":
            var i = Int(toks[1])
            slots[i].note_drop(scratch)
            slots[i] = NodePath()
        elif code == "DS":
            var i = Int(toks[1])
            scratch.begin_suppress()
            slots[i].note_drop(scratch)
            slots[i] = NodePath()
            scratch.end_suppress()
        elif code == "Q":
            var i = Int(toks[1])
            out += "Q " + String(i) + " count=" + String(slots[i].strong_count())
            out += " len=" + String(slots[i].byte_len()) + " fx=" + String(slots[i].fx_hash())
            out += " hex=" + hex_of(slots[i].as_str()) + "\n"
        elif code == "E":
            var i = Int(toks[1])
            var j = Int(toks[2])
            var cmp = slots[i].cmp_str(slots[j].as_str())
            out += "E " + String(i) + " " + String(j)
            out += " eq=" + _flag(slots[i] == slots[j])
            out += " cmp=" + String(cmp)
            out += " same=" + _flag(slots[i].ptr_addr() == slots[j].ptr_addr()) + "\n"
        elif code == "T":
            batch = scratch.take()
            has_batch = True
            out += "T len=" + String(batch.count()) + " overflowed=" + _flag(batch.overflowed) + "\n"
            for k in range(batch.count()):
                out += "R " + hex_of(batch.path_at(k))
                out += " owner=" + String(_owner(slots, batch.path_at(k))) + "\n"
        elif code == "R":
            if has_batch:
                scratch.recycle(batch^)
                batch = RetiredPathBatch()
                has_batch = False
        elif code == "K":
            scratch.clear_retired()
        else:
            raise Error("unknown op " + code)


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
    var out = String()
    for line in text.split("\n"):
        var s = String(line)
        if s == "":
            continue
        run_case(s, out)
    print(out, end="")
