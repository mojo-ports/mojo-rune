# Golden driver for the long-text port (part 84.5). Mirrors golden_rust.rs line for line: same
# generator, same draw order, same output format. Run by run.sh in this directory.
from std.collections import Optional

from rune_a11y.long_text.drawn import (
    DrawnState,
    drawn_state,
    is_visual_line_end,
    page_next_at,
    page_prev_at,
    page_start_at,
    spelling_run_at,
    spelling_spans,
)
from rune_a11y.long_text.mod import Text, Unit, long_text, long_text_selection
from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind
from rune_a11y.model.props import (
    new_node,
    set_author_id,
    set_children,
    set_class_name,
    set_is_spelling_error,
    set_next_on_line,
    set_previous_on_line,
    set_text_selection,
    set_value,
)
from rune_a11y.roles import Role
from rune_a11y.tree.node_ref import node_by_id
from rune_a11y.tree.store import A11yTree


struct G(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def n(mut self) -> UInt64:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s


def b(v: Bool) -> String:
    return "true" if v else "false"


def dbg(s: String) -> String:
    var out = String('"')
    for cp in s.codepoints():
        var c = String(cp)
        if c == "\n":
            out += "\\n"
        elif c == "\t":
            out += "\\t"
        elif c == "\r":
            out += "\\r"
        elif c == '"':
            out += '\\"'
        elif c == "\\":
            out += "\\\\"
        else:
            out += c
    out += '"'
    return out^


def pair(t: Tuple[Int, Int]) -> String:
    return "(" + String(t[0]) + ", " + String(t[1]) + ")"


def opt(o: Optional[Int]) -> String:
    if o:
        return String(o.value())
    return "none"


def probe(t: Text, i: Int, key: UInt64, units: List[Unit]):
    var line = (
        "off " + String(i) + " u" + String(t.utf16_with(i, key)) + " s" + String(t.usv_with(i, key))
        + " fu" + String(t.from_utf16_with(i, key)) + " fs" + String(t.from_usv_with(i, key))
        + " cu" + opt(t.checked_from_usv_with(i, key))
    )
    var span = t.utf16_span_with(i // 2, i, key)
    var uspan = t.usv_span_with(i // 2, i, key)
    line += " sp" + String(span[0]) + "," + String(span[1]) + " up" + String(uspan[0]) + "," + String(uspan[1])
    for k in range(len(units)):
        var unit = units[k]
        line += (
            " | " + b(t.is_start(i, unit)) + " " + String(t.start_of(i, unit)) + " " + String(t.next(i, unit))
            + " " + String(t.prev(i, unit))
        )
    print(line)


def main() raises:
    var units: List[Unit] = [Unit.Character, Unit.Word, Unit.Line, Unit.Paragraph, Unit.Document]
    var pool: List[String] = [
        "ab cd\n",
        "\u00e9 \u00fc",
        "\u65e5\u672c\u8a9e ",
        "\U0001F600",
        "\n\n",
        "  word.",
        "x",
        "tab\there",
        "a\r\nb",
        "",
        "end",
    ]
    var g = G(20260103)
    for cs in range(60):
        var parts = Int(g.n() % 9)
        var s = String()
        for _ in range(parts):
            s += pool[Int(g.n() % UInt64(len(pool)))]
        var t = Text(s.copy())
        print("text " + String(cs) + " len " + String(t.len()) + " " + dbg(s))
        print("usvcount " + String(t.usv_count_with(0)) + " " + String(t.usv_count_with(5)))
        for i in range(t.len() + 3):
            probe(t, i, UInt64(0) if cs % 2 == 0 else UInt64(7), units)
            print("slice " + String(i) + " " + dbg(t.slice(i // 2, i)) + " " + String(t.clamp(i)))
    # One string past the 64 KiB checkpoint stride.
    var big = String()
    var k = 0
    while big.byte_length() < 150000:
        big += pool[k % len(pool)]
        big += String(k)
        k += 1
    var bt = Text(big.copy())
    print("big len " + String(bt.len()) + " usv " + String(bt.usv_count_with(42)))
    var offs: List[Int] = [
        0, 1, 65535, 65536, 65537, 70000, 131071, 131072, 140000,
        bt.len() // 2, bt.len() - 1, bt.len(), bt.len() + 9,
    ]
    for q in range(len(offs)):
        probe(bt, offs[q], 42, units)
    var us: List[Int] = [0, 1, 65535, 65536, 70000, 100000, 140000]
    for q in range(len(us)):
        var u = us[q]
        print("big_from " + String(u) + " " + String(bt.from_utf16_with(u, 42)) + " " + String(bt.from_usv_with(u, 42)))

    # Drawn lines over random line boxes.
    var values: List[String] = [
        "hello wrld\nnext",
        "a b c d e f\ng h\n\ni",
        "\u00e9\u00e9 \u65e5\u672c\nx",
        "one\ntwo\nthree\nfour\nfive",
        "",
    ]
    for cs in range(200):
        var value = values[Int(g.n() % UInt64(len(values)))]
        var n = value.byte_length()
        var kids = List[NodeId]()
        var nodes = List[Tuple[NodeId, Node]]()
        var count = Int(g.n() % 6)
        var cursor = 0
        for i in range(count):
            var a: Int
            var bb: Int
            if g.n() % 5 == 0:
                a = Int(g.n()) % (n + 3)
                bb = Int(g.n()) % (n + 3)
            else:
                a = min(cursor, n)
                bb = min(a + Int(g.n()) % 8, n)
                cursor = bb
            var id = UInt64(10 + i)
            var line = new_node(Role.GenericContainer)
            set_class_name(line, "\x1frune-line")
            if g.n() % 7 == 0:
                set_author_id(line, "bad")
            else:
                set_author_id(line, String(a) + ":" + String(bb))
            if g.n() % 3 == 0:
                set_is_spelling_error(line)
            if g.n() % 4 == 0:
                set_next_on_line(line, NodeId(id + 1))
            if g.n() % 4 == 0 and i > 0:
                set_previous_on_line(line, NodeId(id - 1))
            kids.append(NodeId(id))
            nodes.append((NodeId(id), line^))
        var hex_digits = "0123456789abcdef"
        var kv = g.n() % 50
        var key = String()
        if kv >= 16:
            key += String(hex_digits[byte=Int(kv // 16)])
        key += String(hex_digits[byte=Int(kv % 16)])
        key += ":" + String(g.n() % 2)
        var bx = new_node(Role.GenericContainer)
        set_class_name(bx, "\x1frune-lines")
        set_author_id(bx, key)
        set_children(bx, kids)
        nodes.append((NodeId(2), bx^))
        var field = new_node(Role.MultilineTextInput)
        set_value(field, value)
        var caret = Int(g.n()) % (n + 2)
        set_text_selection(field, long_text_selection(NodeId(1), caret, caret))
        var fk: List[NodeId] = [NodeId(2)]
        set_children(field, fk)
        nodes.append((NodeId(1), field^))
        var win = new_node(Role.Window)
        var wk: List[NodeId] = [NodeId(1)]
        set_children(win, wk)
        nodes.append((NodeId(0), win^))
        var tree = A11yTree.new(
            TreeUpdate(nodes^, Optional[TreeInfo](TreeInfo.new(NodeId(0))), TreeId.root(), NodeId(1), UpdateKind.Full),
            True,
        )
        var fnode = node_by_id(tree, NodeId(1)).value()
        var lt_opt = long_text(fnode)
        if not lt_opt:
            print("dcase " + String(cs) + " no long_text")
            continue
        var lt = lt_opt.value().text.copy()
        var state = drawn_state(fnode, lt)
        print(
            "dcase " + String(cs) + " key " + String(state.content_key) + " caret " + String(state.caret_byte)
            + " up " + b(state.upstream_caret) + " lines " + String(len(state.lines))
        )
        for d in state.lines:
            print("  line " + String(d.start) + " " + String(d.end))
        var spans = spelling_spans(state.lines)
        var sp = String("[")
        for q in range(len(spans)):
            if q > 0:
                sp += ", "
            sp += pair(spans[q])
        sp += "]"
        print("  spans " + sp)
        for at in range(n + 2):
            var run = spelling_run_at(state.lines, n, at)
            var li = lt.line_in(at, state)
            var line = (
                "  at " + String(at) + " sp" + String(run[0]) + "," + String(run[1]) + "," + b(run[2])
                + " vle" + b(is_visual_line_end(state.lines, at)) + " lof" + String(lt.line_of_in(at, state))
                + " lin" + ("Some(" + pair(li.value()) + ")" if li else String("None"))
            )
            for q in range(len(units)):
                var unit = units[q]
                var rr = lt.range_at_offset(at, unit, state)
                line += (
                    " | " + b(lt.is_start_in(at, unit, state)) + " " + String(lt.start_of_in(at, unit, state))
                    + " " + String(lt.next_in(at, unit, state.lines)) + " " + String(lt.prev_in(at, unit, state.lines))
                    + " " + pair(rr)
                )
                var fw = lt.step_in(at, unit, 2, state.lines)
                var bw = lt.step_in(at, unit, -2, state.lines)
                line += " " + pair(fw) + " " + pair(bw)
            line += (
                " pg " + String(page_start_at(lt, state, at, 2)) + " " + String(page_next_at(lt, state, at, 2))
                + " " + String(page_prev_at(lt, state, at, 2))
            )
            print(line)
        print("  count " + String(tree.node_count()))
