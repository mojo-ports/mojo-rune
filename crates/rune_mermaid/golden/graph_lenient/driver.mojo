# Golden driver: prints, for each corpus case, the same fields as rust_driver_main.rs through
# rune_mermaid.graph.lenient. Fields are tab-separated: the status (O, or I<limit>:<hex kind> when
# the item limit stops the read), the hex-encoded items joined by commas, and the first
# unrecognized statement (N<line>:<hex statement>, or N- when there is none).
# Corpus: gen_corpus.py (python3 -I gen_corpus.py <out>). Run: mojo run ... driver.mojo <corpus>.
from std.sys import argv
from std.pathlib import Path
from rune_mermaid.error import ParseFail
from rune_mermaid.graph.lenient import Lenient, Reader
from rune_mermaid.syntax import push_hex_byte


def _is_alnum_byte(b: UInt8) -> Bool:
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


struct Words(Lenient):
    """The test-only parser of lenient_tests.rs: keeps statements that are words."""

    var items: List[String]
    var limit_count: Int

    def __init__(out self, limit: Int):
        self.items = List[String]()
        self.limit_count = limit

    def mark(self) -> Int:
        return len(self.items)

    def undo(mut self, mark: Int):
        while len(self.items) > mark:
            _ = self.items.pop()

    def read_statement(mut self, s: String) -> Bool:
        self.items.append(s)
        if s.startswith("!"):
            return False
        for b in s.as_bytes():
            if not (_is_alnum_byte(b) or b == 123 or b == 125 or b == 32):
                return False
        return True

    def limit(self) -> Optional[ParseFail]:
        if self.limit_count > 0 and len(self.items) > self.limit_count:
            return ParseFail(0, self.limit_count, String("items"))
        return None


def hx(s: String) -> String:
    var out = String("")
    for b in s.as_bytes():
        push_hex_byte(out, b)
    return out


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
    for line in text.splitlines():
        var fields = String(line).split(String(chr(31)))
        var limit = Int(String(fields[0]))
        var r = Reader()
        var p = Words(limit)
        var status = String("O")
        for idx in range(1, len(fields)):
            var fail = r.read(p, idx, String(fields[idx]))
            if fail:
                status = "I" + String(fail.value().limit) + ":" + hx(fail.value().item_kind)
                break
        var items = String("")
        for k in range(len(p.items)):
            if k > 0:
                items += ","
            items += hx(p.items[k])
        var skipped = r.into_no_items()
        var no_items = String("N-")
        if skipped.has_first:
            no_items = "N" + String(skipped.first_line) + ":" + hx(skipped.first_statement)
        print(status + "\t" + items + "\t" + no_items)
