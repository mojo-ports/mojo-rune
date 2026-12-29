# Golden driver for the streaming held branches of rune_mermaid.layout.layered on cluster-free
# graphs. Reads the corpus from gen_held.py: each `H` line sets the memo the next `G` layout is
# held to (`H 0`: none). Prints, line for line, what rust_driver_main.rs prints: floats as f32 bit
# patterns in hex. Run: mojo run ... driver.mojo <corpus>.
from std.sys import argv
from std.pathlib import Path
from std.memory import bitcast
from rune_mermaid.canvas.cut import Point, Rect
from rune_mermaid.layout.layered import GCluster, GEdge, Graph, LoopSlot, Spacing
from rune_mermaid.layout.layered.mod import place
from rune_mermaid.steady_mem import SteadyMemo
from rune_mermaid.layout.route.curve import (
    anchor_slopes, along, curve_with_slopes, sample_points, seg_dist, straddles,
)


def _hex8(v: Float32) -> String:
    var bits = bitcast[DType.uint32](v)
    var out = String("")
    var k = 7
    while k >= 0:
        var nib = Int((bits >> UInt32(4 * k)) & UInt32(0xF))
        var code = nib + 48 if nib < 10 else nib + 87
        out += String(chr(code))
        k -= 1
    return out


def _parse_hex(s: String) -> Float32:
    var v = UInt32(0)
    for b in s.as_bytes():
        var c = Int(b)
        var d = (c - 48) if (c >= 48 and c <= 57) else ((c - 97 + 10) if (c >= 97 and c <= 102) else (c - 65 + 10))
        v = (v << UInt32(4)) | UInt32(d)
    return bitcast[DType.float32](v)


def _parse_int(s: String) -> Int:
    var neg = False
    var v = 0
    for b in s.as_bytes():
        var c = Int(b)
        if c == 45:
            neg = True
        else:
            v = v * 10 + (c - 48)
    return -v if neg else v


def _tokens(line: String) -> List[String]:
    var out = List[String]()
    for part in line.split(" "):
        var t = String(part)
        if t.byte_length() > 0:
            out.append(t)
    return out^


def _pt(a: String, b: String) -> Point:
    return Point(_parse_hex(a), _parse_hex(b))


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
    var out = String("")
    var lines = text.splitlines()
    var held_on = False
    var held = SteadyMemo()
    for idx in range(len(lines)):
        var tok = _tokens(String(lines[idx]))
        if len(tok) == 0:
            continue
        var p = 1
        if tok[0] == "H":
            if _parse_int(tok[p]) == 0:
                held_on = False
                held = SteadyMemo()
            else:
                held_on = True
                var memo = SteadyMemo()
                p = 2
                var nr = _parse_int(tok[p]); p += 1
                for _ in range(nr):
                    memo.rank.append(_parse_int(tok[p])); p += 1
                var na = _parse_int(tok[p]); p += 1
                for _ in range(na):
                    var has = _parse_int(tok[p]) != 0; p += 1
                    memo.along.append(_parse_hex(tok[p])); p += 1
                    memo.along_has.append(has)
                var nd = _parse_int(tok[p]); p += 1
                for _ in range(nd):
                    memo.depth.append(_parse_hex(tok[p])); p += 1
                held = memo^
        elif tok[0] == "G":
            var n = _parse_int(tok[p]); p += 1
            var across = _parse_int(tok[p]) != 0; p += 1
            var flip = _parse_int(tok[p]) != 0; p += 1
            var turned = _parse_int(tok[p]) != 0; p += 1
            var sizes = List[Point]()
            var node_cluster = List[Int]()
            for _ in range(n):
                sizes.append(_pt(tok[p], tok[p + 1]))
                p += 2
                node_cluster.append(_parse_int(tok[p]))
                p += 1
            var k = _parse_int(tok[p]); p += 1
            var clusters = List[GCluster]()
            for _ in range(k):
                var parent = _parse_int(tok[p]); p += 1
                var lead = _pt(tok[p], tok[p + 1]); p += 2
                var min_span = _pt(tok[p], tok[p + 1]); p += 2
                clusters.append(GCluster(parent, lead, min_span))
            var sp = Spacing(_parse_hex(tok[p]), _parse_hex(tok[p + 1]), _parse_hex(tok[p + 2]))
            p += 3
            var e_count = _parse_int(tok[p]); p += 1
            var edges = List[GEdge]()
            for _ in range(e_count):
                var src = _parse_int(tok[p]); p += 1
                var dst = _parse_int(tok[p]); p += 1
                var has_label = _parse_int(tok[p]) != 0; p += 1
                var label = _pt(tok[p], tok[p + 1]); p += 2
                var minlen = _parse_int(tok[p]); p += 1
                var invisible = _parse_int(tok[p]) != 0; p += 1
                var on0 = _parse_int(tok[p]) != 0; p += 1
                var on1 = _parse_int(tok[p]) != 0; p += 1
                edges.append(GEdge(src, dst, has_label, label, minlen, invisible, on0, on1))
            var g = Graph(sizes^, edges^, node_cluster^, clusters^, across, flip, turned)
            out += "G " + String(idx) + "\n"
            var res = place(g, sp, held_on, held)
            if not res.ok:
                out += "NONE\n"
                continue
            var placed = res.placed.copy()
            out += "C"
            for c in placed.centers:
                out += " " + _hex8(c[0]) + " " + _hex8(c[1])
            out += "\n"
            for i in range(len(placed.paths)):
                var path = placed.paths[i].copy()
                out += "P " + String(i) + " " + String(len(path))
                for q in path:
                    out += " " + _hex8(q[0]) + " " + _hex8(q[1])
                out += "\n"
            for i in range(len(placed.labels)):
                if placed.labels[i]:
                    var q = placed.labels[i].value()
                    out += "L " + String(i) + " 1 " + _hex8(q[0]) + " " + _hex8(q[1]) + "\n"
                else:
                    out += "L " + String(i) + " 0\n"
            for i in range(len(placed.loops)):
                if placed.loops[i]:
                    out += "O " + String(i) + " 1 " + String(placed.loops[i].value().side) + " " + _hex8(placed.loops[i].value().offset) + " " + _hex8(placed.loops[i].value().rail) + "\n"
                else:
                    out += "O " + String(i) + " 0\n"
            for i in range(len(placed.clusters)):
                var b = placed.clusters[i]
                out += "B " + String(i) + " " + _hex8(b[0]) + " " + _hex8(b[1]) + " " + _hex8(b[2]) + " " + _hex8(b[3]) + "\n"
        elif tok[0] == "C":
            var k = _parse_int(tok[p]); p += 1
            var anchors = List[Point]()
            for _ in range(k):
                anchors.append(_pt(tok[p], tok[p + 1]))
                p += 2
            var slopes = anchor_slopes(anchors)
            out += "S"
            for s in slopes:
                out += " " + _hex8(s)
            out += "\n"
            var pts = curve_with_slopes(anchors, slopes)
            out += "K"
            for q in pts:
                out += " " + _hex8(q[0]) + " " + _hex8(q[1])
            out += "\n"
            var yq = _parse_hex(tok[p]); p += 1
            var found_x = along(pts, yq)
            if found_x[0]:
                out += "A 1 " + _hex8(found_x[1]) + "\n"
            else:
                out += "A 0\n"
            var r = Rect(_parse_hex(tok[p]), _parse_hex(tok[p + 1]), _parse_hex(tok[p + 2]), _parse_hex(tok[p + 3]))
            p += 4
            var c = Rect(_parse_hex(tok[p]), _parse_hex(tok[p + 1]), _parse_hex(tok[p + 2]), _parse_hex(tok[p + 3]))
            p += 4
            out += "T " + String(1 if straddles(r, c) else 0) + "\n"
            var pp = _pt(tok[p], tok[p + 1]); p += 2
            var aa = _pt(tok[p], tok[p + 1]); p += 2
            var bb = _pt(tok[p], tok[p + 1]); p += 2
            out += "D " + _hex8(seg_dist(pp, aa, bb)) + "\n"
            var m0 = _parse_hex(tok[p]); p += 1
            var m1 = _parse_hex(tok[p]); p += 1
            var seen = sample_points(anchors[0], anchors[k - 1], m0, m1)
            out += "M 1"
            for q in seen:
                out += " " + _hex8(q[0]) + " " + _hex8(q[1])
            out += "\n"
    print(out, end="")
