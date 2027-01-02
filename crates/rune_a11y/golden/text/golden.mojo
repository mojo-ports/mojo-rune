# Golden driver for the text port (parts 84.6 and 84.8). Mirrors golden_rust.rs line for line: same
# generator, same draw order, same output format. Run by run.sh in this directory.
from std.collections import Optional

from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind
from rune_a11y.model.props import (
    new_node,
    set_character_lengths,
    set_children,
    set_next_on_line,
    set_value,
    set_word_starts,
)
from rune_a11y.roles import Role
from rune_a11y.text.mod import TextPosition
from rune_a11y.text.node import (
    document_end,
    document_range,
    document_start,
    line_range_from_index,
    supports_text_ranges,
    text_position_from_global_usv_index,
    text_position_from_global_utf16_index,
    usv_count_of,
    utf16_count_of,
)
from rune_a11y.tree.node_ref import root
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


def raw(p: TextPosition) -> String:
    var r = p.to_raw()
    return String(r.node.value) + ":" + String(r.character_index)


def dbg(s: String) -> String:
    var out = String('"')
    for cp in s.codepoints():
        var c = String(cp)
        if c == "\n":
            out += "\\n"
        elif c == '"':
            out += '\\"'
        elif c == "\\":
            out += "\\\\"
        else:
            out += c
    out += '"'
    return out^


def main() raises:
    var pool: List[String] = [
        "hello world",
        "a\nb",
        "\u00e9 \u00fc x",
        "\u65e5\u672c \u8a9e",
        "\U0001F600 ok",
        "",
        "x",
        "one two  three",
        " lead",
        "end ",
    ]
    var g = G(20260102)
    for ci in range(300):
        var runs = Int(g.n() % 4 + 1)
        var nodes = List[Tuple[NodeId, Node]]()
        var kids = List[NodeId]()
        for r in range(runs):
            var id = UInt64(10 + r)
            kids.append(NodeId(id))
            var value = pool[Int(g.n() % UInt64(len(pool)))]
            var run = new_node(Role.TextRun)
            set_value(run, value)
            var lens = List[UInt8]()
            var starts = List[UInt8]()
            var prev_space = True
            var i = 0
            var ends_nl = False
            for cp in value.codepoints():
                lens.append(UInt8(cp.utf8_byte_length()))
                var c = String(cp)
                var sp = c == " " or c == "\n"
                if not sp and prev_space:
                    starts.append(UInt8(i))
                prev_space = sp
                ends_nl = c == "\n"
                i += 1
            set_character_lengths(run, lens)
            set_word_starts(run, starts)
            if r + 1 < runs and g.n() % 2 == 0 and not ends_nl:
                set_next_on_line(run, NodeId(id + 1))
            nodes.append((NodeId(id), run^))
        var doc = new_node(Role.Document)
        set_children(doc, kids)
        nodes.append((NodeId(0), doc^))
        var tree = A11yTree.new(
            TreeUpdate(nodes^, Optional[TreeInfo](TreeInfo.new(NodeId(0))), TreeId.root(), NodeId(0), UpdateKind.Full),
            True,
        )
        var rt = root(tree)
        print("case " + String(ci) + " supports " + b(supports_text_ranges(rt)))
        var all = document_range(rt).text()
        print("text " + dbg(all))
        var usv = usv_count_of(all)
        var utf16 = utf16_count_of(all)
        var ds = document_start(rt)
        var de = document_end(rt)
        print(
            "doc " + raw(ds) + " " + raw(de) + " " + String(de.to_global_usv_index()) + " "
            + String(de.to_global_utf16_index())
        )
        for i in range(usv + 2):
            var found = text_position_from_global_usv_index(rt, i)
            if not found:
                print("usv " + String(i) + " none")
                continue
            var p = found.value()
            print(
                "usv " + String(i) + " " + raw(p) + " u" + String(p.to_global_usv_index())
                + " w" + String(p.to_global_utf16_index()) + " l" + String(p.to_line_index())
                + " ws" + b(p.is_word_start()) + " ls" + b(p.is_line_start()) + " le" + b(p.is_line_end())
                + " ps" + b(p.is_paragraph_start()) + " pe" + b(p.is_paragraph_end())
                + " sep" + b(p.is_paragraph_separator()) + " fs" + b(p.is_format_start())
                + " ds" + b(p.is_document_start()) + " de" + b(p.is_document_end())
            )
            print(
                "nav " + raw(p.forward_to_character_start()) + " " + raw(p.forward_to_character_end())
                + " " + raw(p.backward_to_character_start()) + " " + raw(p.forward_to_word_start())
                + " " + raw(p.forward_to_word_end()) + " " + raw(p.backward_to_word_start())
                + " " + raw(p.forward_to_line_start()) + " " + raw(p.forward_to_line_end())
                + " " + raw(p.backward_to_line_start()) + " " + raw(p.forward_to_paragraph_start())
                + " " + raw(p.forward_to_paragraph_end()) + " " + raw(p.backward_to_paragraph_start())
                + " " + raw(p.forward_to_format_start()) + " " + raw(p.forward_to_format_end())
                + " " + raw(p.backward_to_format_start())
            )
            print("bias " + raw(p.biased_to_start()) + " " + raw(p.biased_to_end()))
            var r = p.to_degenerate_range()
            print("deg " + b(r.is_degenerate()) + " " + dbg(r.text()))
        for i in range(utf16 + 2):
            var found = text_position_from_global_utf16_index(rt, i)
            if not found:
                print("u16 " + String(i) + " none")
            else:
                print("u16 " + String(i) + " " + raw(found.value()))
        for li in range(6):
            var lr = line_range_from_index(rt, li)
            if not lr:
                print("line " + String(li) + " none")
            else:
                var r = lr.value()
                print(
                    "line " + String(li) + " " + raw(r.start_position()) + " " + raw(r.end_position())
                    + " " + dbg(r.text())
                )
        print("count " + String(tree.node_count()))
