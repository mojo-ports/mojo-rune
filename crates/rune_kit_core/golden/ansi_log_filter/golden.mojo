# Golden driver for the ansi_log/filter port (step 138.1). Mirrors golden_rust.rs line for line: same
# generator, same call order, same output format. Run by run.sh in this directory.
from rune_kit_core.ansi_log.filter import (
    LogLevel,
    Osc8Kind,
    detect_file_paths,
    detect_log_level,
    detect_timestamp,
    parse_osc8,
)


def _pieces() -> List[String]:
    var l = List[String]()
    l.append("INFO")
    l.append("warn")
    l.append("WARNING")
    l.append("err")
    l.append("Error")
    l.append("fatal")
    l.append("PANIC")
    l.append("dbg")
    l.append("trace")
    l.append("x_INFO")
    l.append("INFO2")
    l.append("2024-01-02T03:04:05.123Z")
    l.append("2024-01-02 03:04:05,5+02:00")
    l.append("[12:34:56.7]")
    l.append("12:34:56")
    l.append("1234")
    l.append("src/main.rs:12:3")
    l.append("a/b.txt")
    l.append("dir\\file.rs:7")
    l.append("C:\\x\\y.py")
    l.append("https://example.com/a.rs:1")
    l.append("file.ext")
    l.append(".hidden")
    l.append("a/b.")
    l.append("d/x.verylongextensionnnnnn")
    l.append("/")
    l.append(chr(233))
    l.append(chr(252) + "/" + chr(246) + ".md")
    l.append("+5")
    l.append("99999999999")
    l.append("x.y/z:")
    l.append(":")
    l.append("(")
    l.append(")")
    l.append("[")
    l.append("]")
    l.append("<")
    l.append(">")
    l.append("\"")
    l.append("'")
    l.append("`")
    l.append(",")
    l.append(";")
    l.append("\t")
    l.append(" ")
    l.append("a/b.c:+3:4")
    l.append("p/q.r:1:2:3")
    l.append("::")
    l.append("_a/b.c")
    l.append("word.js")
    l.append("2024-01-02")
    l.append("T")
    l.append("ERR:")
    return l^


def _seps() -> List[String]:
    var l = List[String]()
    l.append("")
    l.append(" ")
    l.append(":")
    l.append("/")
    l.append("\\")
    l.append(".")
    l.append("\t")
    l.append("-")
    l.append("_")
    l.append("T")
    l.append("[")
    l.append("(")
    return l^


def _params() -> List[String]:
    var l = List[String]()
    l.append("")
    l.append("id=1")
    l.append("a:b")
    return l^


def _uris() -> List[String]:
    var l = List[String]()
    l.append("https://a.b/c")
    l.append("javascript:alert(1)")
    l.append("JavaScript:x")
    l.append("data:text/html,x")
    l.append("VBSCRIPT:y")
    l.append("ftp://h/p")
    l.append("mailto:a@b")
    l.append(chr(1) + "bad")
    l.append("a" + chr(127) + "b")
    l.append(chr(233) + "t" + chr(233))
    l.append("")
    l.append("relative/path")
    l.append("x:y")
    return l^


struct G(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def n(mut self) -> UInt64:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s


def _slice(s: String, start: Int, end: Int) -> String:
    return String(unsafe_from_utf8=s.as_bytes()[start:end])


def _push(mut v: List[UInt8], s: String):
    for c in s.as_bytes():
        v.append(c)


def gen_line(mut g: G, pieces: List[String], seps: List[String]) -> String:
    var k = 1 + Int(g.n() % 6)
    var s = String()
    for j in range(k):
        if j > 0:
            s += seps[Int(g.n() % UInt64(len(seps)))]
        s += pieces[Int(g.n() % UInt64(len(pieces)))]
    return s


def gen_osc(mut g: G, params_list: List[String], uris: List[String]) -> List[UInt8]:
    var v = List[UInt8]()
    var prefix = String(chr(27)) + "]8;"
    if g.n() % 12 == 0:
        prefix = String(chr(27)) + "]7;"
    _push(v, prefix)
    var params = params_list[Int(g.n() % UInt64(len(params_list)))]
    _push(v, params)
    if g.n() % 10 != 0:
        v.append(59)
    var uri = uris[Int(g.n() % UInt64(len(uris)))]
    _push(v, uri)
    if g.n() % 9 == 0:
        v.append(255)
        v.append(97)
    return v^


def opt(v: Optional[UInt32]) -> String:
    if v:
        return String(v.value())
    return "-"


def main():
    var levels = List[LogLevel]()
    levels.append(LogLevel.Trace)
    levels.append(LogLevel.Debug)
    levels.append(LogLevel.Info)
    levels.append(LogLevel.Warn)
    levels.append(LogLevel.Error)
    levels.append(LogLevel.Fatal)
    for l in levels:
        print("LV " + l.text())

    var pieces = _pieces()
    var seps = _seps()
    var g = G(7)
    for i in range(400):
        var line = gen_line(g, pieces, seps)
        var lvl = String("-")
        var level = detect_log_level(line)
        if level:
            lvl = level.value().text()
        var ts = String("-")
        var r = detect_timestamp(line)
        if r:
            var span = r.value().copy()
            ts = String(span.start) + ".." + String(span.end) + ":" + _slice(line, span.start, span.end)
        var paths = detect_file_paths(line)
        print("L" + String(i) + " " + lvl + " " + ts + " " + String(len(paths)))
        for p in paths:
            print(
                "F " + String(p.start) + " " + String(p.end) + " " + p.path + " " + opt(p.line) + " "
                + opt(p.column)
            )

    var params = _params()
    var uris = _uris()
    var g2 = G(99)
    for i in range(200):
        var v = gen_osc(g2, params, uris)
        var res = parse_osc8(Span(v))
        if res.kind == Osc8Kind.NotOsc8:
            print("O" + String(i) + " none")
        elif res.kind == Osc8Kind.Close:
            print("O" + String(i) + " close")
        else:
            print("O" + String(i) + " open " + res.uri)
