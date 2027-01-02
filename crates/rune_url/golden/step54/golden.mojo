# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/tests/whatwg.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: the same 50,000 deterministic cases and record format as the scratch Rust
driver (scratchpad step54url/rust). Run: `... golden.mojo > out.txt` and diff with the Rust output.
"""
from std.pathlib import Path
from std.sys import argv

from rune_url.error import ParseError
from rune_url.file_path import (
    from_directory_path,
    from_file_path,
    from_unix_file_path,
    from_windows_file_path,
    to_unix_file_path,
    to_windows_file_path,
)
from rune_url.form import FormPair, Serializer, byte_serialize, form_parse
from rune_url.host import Host, host_display, parse_host
from rune_url.lib import join, parse, parse_with_params
from rune_url.mutate import (
    commit_query,
    path_segments_mut,
    query_pairs_mut,
    set_fragment,
    set_host,
    set_password,
    set_path,
    set_port,
    set_query,
    set_scheme,
    set_username,
)
from rune_url.parser.mod import parse_url
from rune_url.url import Url, origin_ascii

comptime TOKEN_FILE = "scratch/step54url/tokens.txt"
comptime BASE_FILE = "scratch/step54url/bases.txt"
comptime CASES = 50000


struct Rng(Movable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next(mut self) -> UInt64:
        var x = self.state
        x ^= x >> 12
        x ^= x << 25
        x ^= x >> 27
        self.state = x
        return x * UInt64(0x2545F4914F6CDD1D)

    def below(mut self, n: Int) -> Int:
        return Int(self.next() % UInt64(n))


def _hex_digit(v: Int) -> String:
    var digits = "0123456789abcdef".as_bytes()
    return String(unsafe_from_utf8=digits[v : v + 1])


def hx(s: String) -> String:
    var out = String()
    var b = s.as_bytes()
    for i in range(len(b)):
        out += _hex_digit(Int(b[i]) >> 4)
        out += _hex_digit(Int(b[i]) & 15)
    return out^


def _hex_bytes_to_string(line: String) -> String:
    var b = line.as_bytes()
    var out = List[UInt8]()
    var i = 0
    while i + 1 < len(b):
        out.append(UInt8(_hex_val(b[i]) * 16 + _hex_val(b[i + 1])))
        i += 2
    return String(unsafe_from_utf8=Span(out))


def _hex_val(c: UInt8) -> Int:
    if c >= 48 and c <= 57:
        return Int(c) - 48
    return Int(c) - 97 + 10


def load_tokens(path: String) raises -> List[String]:
    var out = List[String]()
    var text = Path(path).read_text()
    for line in text.split("\n"):
        if line.byte_length() > 0:
            out.append(_hex_bytes_to_string(String(line)))
    return out^


def rand_str(mut r: Rng, toks: List[String], max: Int) raises -> String:
    var n = 1 + r.below(max)
    var v = List[UInt8]()
    for _ in range(n):
        var t = toks[r.below(len(toks))].as_bytes()
        for k in range(len(t)):
            v.append(t[k])
    return String(unsafe_from_utf8=Span(v))


def os(o: Optional[String]) -> String:
    if o:
        return "S" + hx(o.value())
    return "-"


def oport(p: Optional[UInt16]) -> String:
    if p:
        return String(Int(p.value()))
    return "-"


def summ(u: Url) -> String:
    var kind = String("none")
    var hv = u.host_value()
    if hv:
        match hv.value():
            case Host.Domain(_):
                kind = "dom"
            case Host.Ipv4(_):
                kind = "v4"
            case Host.Ipv6(_):
                kind = "v6"
    var pseg = String("-")
    var segs = u.path_segments()
    if segs:
        pseg = ""
        var items = segs.value().copy()
        for i in range(len(items)):
            if i > 0:
                pseg += ","
            pseg += hx(items[i])
    var out = String("OK ser=") + hx(u.serialization)
    out += " sch=" + hx(u.scheme())
    out += " user=" + hx(u.username())
    out += " pw=" + os(u.password())
    out += " auth=" + hx(u.authority())
    out += " kind=" + kind
    out += " hs=" + os(u.host_str())
    out += " port=" + oport(u.port)
    out += " known=" + oport(u.port_or_known_default())
    out += " path=" + hx(u.path())
    out += " query=" + os(u.query())
    out += " frag=" + os(u.fragment())
    out += " opaque=" + ("1" if u.has_opaque_path else "0")
    out += " hasauth=" + ("1" if u.has_authority() else "0")
    out += " hashost=" + ("1" if u.has_host() else "0")
    out += " domain=" + os(u.domain())
    out += " origin=" + hx(origin_ascii(u.origin()))
    out += " pseg=" + pseg
    return out^


def err_text(e: Error) -> String:
    return "ERR " + String(e)


def unit_result(ok: Bool, e: Optional[Error]) -> String:
    if ok:
        return "ok"
    return err_text(e.value())


def url_line(r: Url, ok: Bool) -> String:
    return summ(r) if ok else ""


def main() raises:
    var toks = load_tokens(TOKEN_FILE)
    var bases = load_tokens(BASE_FILE)
    var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
    if len(argv()) > 2:
        seed = UInt64(Int(String(argv()[2])))
    var r = Rng(seed)
    for i in range(CASES):
        var kind = i % 10
        print("C", i, kind)
        if kind == 0:
            var s = rand_str(r, toks, 12)
            try:
                print(summ(parse(s)))
            except e:
                print(err_text(e))
        elif kind == 1:
            var s = bases[r.below(len(bases))] + rand_str(r, toks, 6)
            try:
                print(summ(parse(s)))
            except e:
                print(err_text(e))
        elif kind == 2:
            var base = parse(bases[r.below(len(bases))])
            var s = rand_str(r, toks, 6)
            try:
                print(summ(join(base, s)))
            except e:
                print(err_text(e))
        elif kind == 3:
            var u = parse(bases[r.below(len(bases))])
            var op = r.below(8)
            var v = rand_str(r, toks, 5)
            var res: String
            if op == 0:
                try:
                    set_scheme(u, v)
                    res = "ok"
                except e:
                    res = err_text(e)
            elif op == 1:
                try:
                    set_username(u, v)
                    res = "ok"
                except e:
                    res = err_text(e)
            elif op == 2:
                var pw: Optional[String] = None
                if r.below(2) == 0:
                    pw = Optional[String](v)
                try:
                    set_password(u, pw)
                    res = "ok"
                except e:
                    res = err_text(e)
            elif op == 3:
                var arg: Optional[String] = None
                if r.below(4) != 0:
                    arg = Optional[String](v)
                try:
                    set_host(u, arg)
                    res = "ok"
                except e:
                    res = err_text(e)
            elif op == 4:
                var port: Optional[UInt16] = None
                if r.below(3) != 0:
                    port = Optional[UInt16](UInt16(r.next() % 65536))
                try:
                    set_port(u, port)
                    res = "ok"
                except e:
                    res = err_text(e)
            elif op == 5:
                set_path(u, v)
                res = "ok"
            elif op == 6:
                var arg: Optional[String] = None
                if r.below(3) != 0:
                    arg = Optional[String](v)
                set_query(u, arg)
                res = "ok"
            else:
                var arg: Optional[String] = None
                if r.below(3) != 0:
                    arg = Optional[String](v)
                set_fragment(u, arg)
                res = "ok"
            print("R", op, res)
            print(summ(u))
        elif kind == 4:
            var s = rand_str(r, toks, 10)
            for pair in form_parse(s.as_bytes()):
                print("P", hx(pair.name), hx(pair.value))
            print("PEND")
        elif kind == 5:
            var s = rand_str(r, toks, 8)
            print("BS", hx(byte_serialize(s.as_bytes())))
            var ser = Serializer(String(), 0)
            var n = r.below(4)
            for _ in range(n):
                var a = rand_str(r, toks, 4)
                if r.below(3) == 0:
                    ser.append_key_only(a)
                else:
                    var b = rand_str(r, toks, 4)
                    ser.append_pair(a, b)
            print("SER", hx(ser.finish()))
        elif kind == 6:
            var s = rand_str(r, toks, 8)
            for opaque_i in range(2):
                var opaque = opaque_i == 1
                try:
                    var h = parse_host(s, opaque)
                    match h:
                        case Host.Domain(d):
                            print("H", opaque_i, "dom", hx(d))
                        case Host.Ipv4(_):
                            print("H", opaque_i, "v4", host_display(h))
                        case Host.Ipv6(_):
                            print("H", opaque_i, "v6", hx(host_display(h)))
                except e:
                    print("H", opaque_i, err_text(e))
        elif kind == 7:
            var s = rand_str(r, toks, 6)
            try:
                var u = from_unix_file_path(s)
                print("UF", summ(u))
                try:
                    print("TU OK", hx(to_unix_file_path(u)))
                except e2:
                    print("TU", err_text(e2))
            except e:
                print("UF", err_text(e))
            try:
                var w = from_windows_file_path(s)
                print("WF", summ(w))
                try:
                    print("TW OK", hx(to_windows_file_path(w)))
                except e3:
                    print("TW", err_text(e3))
            except e:
                print("WF", err_text(e))
            try:
                print("FP", summ(from_file_path(s)))
            except e:
                print("FP", err_text(e))
            try:
                print("DP", summ(from_directory_path(s)))
            except e:
                print("DP", err_text(e))
        elif kind == 8:
            var u = parse(bases[r.below(len(bases))])
            try:
                var seg = path_segments_mut(u)
                var n = 1 + r.below(5)
                for _ in range(n):
                    var k = r.below(5)
                    if k == 0:
                        seg.pop()
                    elif k == 1:
                        seg.pop_if_empty()
                    elif k == 2:
                        var t = rand_str(r, toks, 2)
                        seg.push(t)
                    elif k == 3:
                        var t = rand_str(r, toks, 2)
                        var pair = List[String]()
                        pair.append(t)
                        pair.append("x")
                        seg.extend(pair)
                    else:
                        if r.below(4) == 0:
                            seg.clear()
                        else:
                            seg.push(".")
                seg.commit(u)
            except e:
                print("PS", err_text(e))
            print(summ(u))
            var q = query_pairs_mut(u)
            var nq = r.below(3)
            for _ in range(nq):
                var a = rand_str(r, toks, 3)
                var b = rand_str(r, toks, 3)
                q.append_pair(a, b)
            commit_query(u, q)
            print(summ(u))
        else:
            var s = rand_str(r, toks, 8)
            var n = r.below(3)
            var pairs = List[FormPair]()
            for _ in range(n):
                var a = rand_str(r, toks, 3)
                var b = rand_str(r, toks, 3)
                pairs.append(FormPair(a, b))
            try:
                print(summ(parse_with_params(s, pairs)))
            except e:
                print(err_text(e))
            var base = parse(bases[r.below(len(bases))])
            print("OG", hx(origin_ascii(base.origin())))
