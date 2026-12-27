# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-toml/tests/toml10.rs, src/lex.rs, src/parser.rs, src/writer_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_toml.toml_datetime import Datetime, Date, Time, Offset, parse_datetime
from rune_toml.toml_edit import DocumentMut
from rune_toml.toml_error import TomlError, TomlErrorKind
from rune_toml.toml_lex import Lexer, find_basic_string_stop, find_comment_stop, find_literal_string_stop, find_non_bare_key, is_bare_key_byte
from rune_toml.toml_parser import ParseOptions, parse, parse_indexed, parse_with
from rune_toml.toml_value import Value, ValueKind, value_eq
from rune_toml.toml_writer import format_value, is_bare_key, to_string, try_to_string, write_string


def unhex(h: String) -> String:
    var b = h.as_bytes()
    var out = List[UInt8]()
    var i = 0
    while i < len(b):
        var hi = Int(b[i]) - (48 if b[i] <= 57 else 87)
        var lo = Int(b[i + 1]) - (48 if b[i + 1] <= 57 else 87)
        out.append(UInt8(hi * 16 + lo))
        i += 2
    return String(unsafe_from_utf8=out)


@fieldwise_init
struct ErrCase(Copyable):
    var input: String
    var kind: TomlErrorKind


def add(mut cases: List[ErrCase], h: String, kind: TomlErrorKind):
    cases.append(ErrCase(unhex(h), kind))


def err_of(input: String) -> Optional[TomlError]:
    try:
        _ = parse(input)
    except e:
        return e^
    return None


def indexed_err(input: String) -> Optional[TomlError]:
    try:
        _ = parse_indexed(input, ParseOptions.default())
    except e:
        return e^
    return None


def comment_err(input: String) -> Optional[TomlError]:
    var lex = Lexer(input)
    try:
        lex.skip_comment()
    except e:
        return e^
    return None


def remove_err(mut d: DocumentMut) -> Optional[TomlError]:
    try:
        _ = d.remove(List[String]())
    except e:
        return e^
    return None


def get_int(v: Value, key: String) -> Int64:
    return v.get(key).value().i


def path(*segs: String) -> List[String]:
    var p = List[String]()
    for s in segs:
        p.append(s)
    return p^


def test_assert_err_kind_table() raises:
    """Every assert_err_kind(input, kind) and `for bad in [...]` pair of tests/toml10.rs (extracted mechanically)."""
    var cases = List[ErrCase]()
    add(cases, "61203d20312023206261642000206374726c0a", TomlErrorKind.InvalidControlChar)
    add(cases, "61203d2031202320626164207f2064656c0a", TomlErrorKind.InvalidControlChar)
    add(cases, "61203d2031202320626172652063720d62203d2032", TomlErrorKind.BareCarriageReturn)
    add(cases, "61203d20310d62203d2032", TomlErrorKind.BareCarriageReturn)
    add(cases, "61203d20312062203d2032", TomlErrorKind.ExpectedNewline)
    add(cases, "2222226d756c7469222222203d2031", TomlErrorKind.MultilineKey)
    add(cases, "2727276d756c7469272727203d2031", TomlErrorKind.MultilineKey)
    add(cases, "3d2031", TomlErrorKind.ExpectedKey)
    add(cases, "2e61203d2031", TomlErrorKind.ExpectedKey)
    add(cases, "612e203d2031", TomlErrorKind.ExpectedKey)
    add(cases, "612e2e62203d2031", TomlErrorKind.ExpectedKey)
    add(cases, "61203d20", TomlErrorKind.ExpectedValue)
    add(cases, "61203d2023206e6f7065", TomlErrorKind.ExpectedValue)
    add(cases, "73203d2022756e7465726d696e61746564", TomlErrorKind.UnterminatedString)
    add(cases, "73203d20226c696e650a627265616b22", TomlErrorKind.UnterminatedString)
    add(cases, "73203d20276c696e650a627265616b27", TomlErrorKind.UnterminatedString)
    add(cases, "73203d20225c6122", TomlErrorKind.InvalidEscape)
    add(cases, "73203d20225c6522", TomlErrorKind.InvalidEscape)
    add(cases, "73203d20225c78343122", TomlErrorKind.InvalidEscape)
    add(cases, "73203d20225c7530303422", TomlErrorKind.InvalidUnicodeEscape)
    add(cases, "73203d20225c754438303022", TomlErrorKind.InvalidUnicodeEscape)
    add(cases, "73203d20225c55303031313030303022", TomlErrorKind.InvalidUnicodeEscape)
    add(cases, "73203d2022626164016374726c22", TomlErrorKind.InvalidControlChar)
    add(cases, "73203d20276261647f6374726c27", TomlErrorKind.InvalidControlChar)
    add(cases, "73203d2022222261222222222222", TomlErrorKind.InvalidMultilineQuote)
    add(cases, "73203d2027272761272727272727", TomlErrorKind.InvalidMultilineQuote)
    add(cases, "73203d20222222626164205c202320636f6d6d656e740a222222", TomlErrorKind.InvalidEscape)
    add(cases, "73203d20222222626172650d6372222222", TomlErrorKind.BareCarriageReturn)
    add(cases, "78203d2039323233333732303336383534373735383038", TomlErrorKind.NumberOutOfRange)
    add(cases, "78203d202d39323233333732303336383534373735383039", TomlErrorKind.NumberOutOfRange)
    add(cases, "78203d203078383030305f303030305f303030305f30303030", TomlErrorKind.NumberOutOfRange)
    add(cases, "78203d2054727565", TomlErrorKind.InvalidLiteral)
    add(cases, "78203d204e614e", TomlErrorKind.InvalidLiteral)
    add(cases, "78203d20496e66", TomlErrorKind.InvalidLiteral)
    add(cases, "64203d20323032342d30312d30310930303a30303a3030", TomlErrorKind.ExpectedNewline)
    add(cases, "74203d207b202c207d", TomlErrorKind.ExpectedKey)
    add(cases, "74203d207b2061203d20312c202c2062203d2032207d", TomlErrorKind.ExpectedKey)
    add(cases, "74203d207b2061203d20310a2062203d2032207d", TomlErrorKind.ExpectedCommaOrEnd)
    add(cases, "74203d207b2061203d0a2031207d", TomlErrorKind.NewlineInInlineTable)
    add(cases, "74203d207b2061203d202320630a2031207d", TomlErrorKind.NewlineInInlineTable)
    add(cases, "74203d207b2061203d2031207d0a742e62203d2032", TomlErrorKind.ImmutableInlineTable)
    add(cases, "74203d207b2061203d2031207d0a5b742e7375625d0a78203d2032", TomlErrorKind.ImmutableInlineTable)
    add(cases, "74203d207b2061203d207b2062203d2031207d2c20612e63203d2032207d", TomlErrorKind.ImmutableInlineTable)
    add(cases, "74203d207b2061203d20312c2061203d2032207d", TomlErrorKind.DuplicateKey)
    add(cases, "61203d205b2c5d", TomlErrorKind.ExpectedValue)
    add(cases, "61203d205b312c202c20325d", TomlErrorKind.ExpectedValue)
    add(cases, "61203d205b3120325d", TomlErrorKind.ExpectedCommaOrEnd)
    add(cases, "61203d205b31", TomlErrorKind.UnexpectedEof)
    add(cases, "61203d20310a61203d2032", TomlErrorKind.DuplicateKey)
    add(cases, "5b615d0a5b615d", TomlErrorKind.DuplicateTable)
    add(cases, "612e62203d20310a5b615d0a63203d2032", TomlErrorKind.DuplicateTable)
    add(cases, "5b612e625d0a78203d20310a5b615d0a622e79203d2032", TomlErrorKind.DuplicateKey)
    add(cases, "61203d205b5d0a5b5b615d5d", TomlErrorKind.RedefinedTable)
    add(cases, "5b5b615d5d0a5b615d", TomlErrorKind.RedefinedTable)
    add(cases, "5b615d0a5b5b615d5d", TomlErrorKind.RedefinedTable)
    add(cases, "5b615d0a62203d20310a5b612e625d", TomlErrorKind.RedefinedTable)
    add(cases, "5b5d", TomlErrorKind.ExpectedKey)
    add(cases, "5b5b615d", TomlErrorKind.ExpectedTableClose)
    add(cases, "5b615d2062203d2031", TomlErrorKind.ExpectedNewline)
    add(cases, "78203d203030", TomlErrorKind.InvalidNumber)
    add(cases, "78203d203031", TomlErrorKind.InvalidNumber)
    add(cases, "78203d202b3031", TomlErrorKind.InvalidNumber)
    add(cases, "78203d202d3030", TomlErrorKind.InvalidNumber)
    add(cases, "78203d20305f30", TomlErrorKind.InvalidNumber)
    add(cases, "78203d205f31", TomlErrorKind.InvalidNumber)
    add(cases, "78203d20315f", TomlErrorKind.InvalidNumber)
    add(cases, "78203d20315f5f32", TomlErrorKind.InvalidNumber)
    add(cases, "78203d202b307831", TomlErrorKind.InvalidNumber)
    add(cases, "78203d202d306231", TomlErrorKind.InvalidNumber)
    add(cases, "78203d20305831", TomlErrorKind.InvalidNumber)
    add(cases, "78203d2030785f31", TomlErrorKind.InvalidNumber)
    add(cases, "78203d203078315f", TomlErrorKind.InvalidNumber)
    add(cases, "78203d20306f38", TomlErrorKind.InvalidNumber)
    add(cases, "78203d20306232", TomlErrorKind.InvalidNumber)
    add(cases, "78203d202e35", TomlErrorKind.InvalidNumber)
    add(cases, "78203d20312e", TomlErrorKind.InvalidNumber)
    add(cases, "78203d20312e6535", TomlErrorKind.InvalidNumber)
    add(cases, "78203d203165", TomlErrorKind.InvalidNumber)
    add(cases, "78203d2031652b", TomlErrorKind.InvalidNumber)
    add(cases, "78203d2030312e35", TomlErrorKind.InvalidNumber)
    add(cases, "78203d20315f2e35", TomlErrorKind.InvalidNumber)
    add(cases, "78203d20312e5f35", TomlErrorKind.InvalidNumber)
    add(cases, "78203d20312e355f", TomlErrorKind.InvalidNumber)
    add(cases, "78203d2031655f35", TomlErrorKind.InvalidNumber)
    add(cases, "78203d20312e322e33", TomlErrorKind.InvalidNumber)
    add(cases, "64203d20323032332d30322d3239", TomlErrorKind.InvalidDatetime)
    add(cases, "64203d20313930302d30322d3239", TomlErrorKind.InvalidDatetime)
    add(cases, "64203d20323032342d31332d3031", TomlErrorKind.InvalidDatetime)
    add(cases, "64203d20323032342d30342d3331", TomlErrorKind.InvalidDatetime)
    add(cases, "64203d20323032342d30312d30315a", TomlErrorKind.InvalidDatetime)
    add(cases, "64203d2030373a3332", TomlErrorKind.InvalidDatetime)
    add(cases, "64203d2030373a33323a30305a", TomlErrorKind.InvalidDatetime)
    add(cases, "64203d2032343a30303a3030", TomlErrorKind.InvalidDatetime)
    add(cases, "64203d2032333a35393a3631", TomlErrorKind.InvalidDatetime)
    add(cases, "64203d20323032342d30312d30315430303a30303a30302e", TomlErrorKind.InvalidDatetime)
    add(cases, "64203d20323032342d30312d30315430303a30303a30302b32343a3030", TomlErrorKind.InvalidDatetime)
    add(cases, "64203d20323032342d30312d30315430303a30303a30302b30303a3630", TomlErrorKind.InvalidDatetime)

    for c in cases:
        var e = err_of(c.input)
        assert_true(Bool(e))
        assert_true(e.value().kind == c.kind)


def test_empty_and_comments() raises:
    assert_true(value_eq(parse(""), Value()))
    assert_true(value_eq(parse("   \t\n# full-line comment\r\n\t# tab-indented\r\n"), Value()))
    var doc = parse("a = 1 # trailing\nb = 2\t# trailing tab")
    assert_equal(get_int(doc, "a"), 1)
    assert_equal(get_int(doc, "b"), 2)


def test_keys() raises:
    var ok = parse("bare-key = 1\nbare_key = 2\n1234 = 3\n\"\" = \"empty\"\n\"127.0.0.1\" = \"loopback\"\n'quoted \"key\"' = true\nsite.\"google.com\" = 1\na . \"b\" . 'c' = 42\n1.2 = \"dotted-digits\"\n")
    assert_equal(get_int(ok, "bare-key"), 1)
    assert_equal(get_int(ok, "1234"), 3)
    assert_equal(ok.get("").value().s, "empty")
    assert_equal(ok.get("127.0.0.1").value().s, "loopback")
    assert_true(ok.get("quoted \"key\"").value().b)
    assert_equal(ok.get_path(path("site", "google.com")).value().i, 1)
    assert_equal(ok.get_path(path("a", "b", "c")).value().i, 42)
    assert_equal(ok.get_path(path("1", "2")).value().s, "dotted-digits")


def test_strings() raises:
    var doc = parse("esc = \"\\b\\t\\n\\f\\r\\\"\\\\\\u0041\\U0001F600\"\nlit = 'C:\\tmp\\demo\\file.txt'\nmlb_trim = \"\"\"\nline1\nline2\"\"\"\nmlb_q1 = \"\"\"a\"\"\"\"\nmlb_q3 = \"\"\"a\\\"\"\"\"\"\"\nmll_q2 = '''x'''''\nmlb_cont = \"\"\"\nThe quick \\\n  \t  brown \\\r\n\n  fox\"\"\"\n")
    assert_equal(doc.get("esc").value().s, "\u0008\t\n\u000C\r\"\\A\U0001F600")
    assert_equal(doc.get("lit").value().s, "C:\\tmp\\demo\\file.txt")
    assert_equal(doc.get("mlb_trim").value().s, "line1\nline2")
    assert_equal(doc.get("mlb_q1").value().s, "a\"")
    assert_equal(doc.get("mlb_q3").value().s, "a\"\"\"")
    assert_equal(doc.get("mll_q2").value().s, "x''")
    assert_equal(doc.get("mlb_cont").value().s, "The quick brown fox")


def test_numbers() raises:
    var doc = parse("zero = 0\nmax = 9_223_372_036_854_775_807\nmin = -9_223_372_036_854_775_808\nhex = 0x00_de_AD_be_ef\noct = 0o0_755\nbin = 0b1101_0110\nf2 = -0.0\nf5 = 1e06\npinf = +inf\nnnan = -nan\n")
    assert_equal(get_int(doc, "max"), Int64.max)
    assert_equal(get_int(doc, "min"), Int64.min)
    assert_equal(get_int(doc, "hex"), 0xDEADBEEF)
    assert_equal(get_int(doc, "oct"), 0o755)
    assert_equal(get_int(doc, "bin"), 0b11010110)
    assert_equal(doc.get("f5").value().f, 1000000.0)
    assert_true(doc.get("f2").value().f == 0.0)
    assert_true(doc.get("nnan").value().f != doc.get("nnan").value().f)


def test_datetimes() raises:
    var d = parse_datetime("1979-05-27t00:32:00.999999-07:00")
    assert_equal(String(d), "1979-05-27T00:32:00.999999-07:00")
    assert_true(d.offset.value() == Offset.custom(-420))
    var u = parse_datetime("1990-12-31T23:59:60-00:00")
    assert_true(u.offset.value() == Offset.unknown_utc())
    assert_equal(String(u), "1990-12-31T23:59:60-00:00")
    assert_true(u.offset.value() != Offset.z())
    assert_true(parse_datetime("2000-02-29").is_local_date())
    assert_equal(String(parse_datetime("07:32:00.5")), "07:32:00.5")
    assert_equal(String(parse_datetime("1979-05-27T07:32:00Z")), "1979-05-27T07:32:00Z")
    assert_true(parse_datetime("2024-02-29T23:59:59").is_local_datetime())


def test_tables_arrays() raises:
    var doc = parse("arr = [\n  1, # inline\n  \"two\",\n  { a = 3, b.c = 4 },\n  [\n    true,\n  ],\n]\nempty_tbl = {}\n[a.b]\nx = 1\n[a]\ny = 2\n[[items]]\nname = \"first\"\n[items.meta]\nid = 1\n[[items]]\nname = \"second\"\n[fruit]\napple.color = \"red\"\napple.taste.sweet = true\n[fruit.apple.texture]\nsmooth = true\n")
    assert_equal(len(doc.get("arr").value().items), 4)
    assert_equal(doc.get_path(path("a", "b", "x")).value().i, 1)
    var items = doc.get("items").value().copy()
    assert_equal(len(items.items), 2)
    assert_equal(items.items[0].get_path(path("meta", "id")).value().i, 1)
    assert_equal(items.items[1].get("name").value().s, "second")
    assert_true(doc.get_path(path("fruit", "apple", "texture", "smooth")).value().b)
    assert_equal(parse("t = { a = 1, }").get_path(path("t", "a")).value().i, 1)
    assert_equal(parse("t = {\n a = 1 }").get_path(path("t", "a")).value().i, 1)
    assert_equal(parse("t = { a = 1 # c\n}").get_path(path("t", "a")).value().i, 1)


def test_depth_limit() raises:
    var ok_src = String("a = ", "[" * 128, "]" * 128)
    _ = parse(ok_src)
    var deep_src = String("a = ", "[" * 129, "]" * 129)
    var e = err_of(deep_src)
    assert_true(e.value().kind == TomlErrorKind.MaxDepthExceeded)
    var deeper = String("a = ", "[" * 2000, "]" * 2000)
    _ = parse_with(deeper, ParseOptions(2048))


def test_dotted_key_and_header_error_parity() raises:
    var inputs: List[String] = ["a.b = 1\na.b = 2\n", "[a.b]\n[a.b]\n", "a = { b = 1 }\na.c = 2\n", "a = 1\n[a.b]\n", "\"\"\"a\"\"\" = 1\n"]
    var kinds: List[TomlErrorKind] = [TomlErrorKind.DuplicateKey, TomlErrorKind.DuplicateTable, TomlErrorKind.ImmutableInlineTable, TomlErrorKind.RedefinedTable, TomlErrorKind.MultilineKey]
    var offs: List[Int] = [8, 6, 14, 6, 0]
    for i in range(5):
        var e = err_of(inputs[i])
        assert_true(e.value().kind == kinds[i])
        assert_equal(e.value().offset, offs[i])
        assert_true(indexed_err(inputs[i]).value() == e.value())


def test_parse_indexed_parity() raises:
    var doc = String("alpha = 1\na.b.c = 1\na.b.d = 2\nempty_inline = {}\ncfg = { x = 1, p.q = 2, p.r = 3, nested = { deep = 'ok' } }\n[pkg.meta.one]\nk = 11\n[[items]]\nname = \"first\"\n[[items]]\nname = \"second\"\n")
    var plain = parse(doc)
    var r = parse_indexed(doc, ParseOptions.default())
    assert_true(value_eq(plain, r[0]))
    var spans = r[1].copy()
    assert_equal(len(spans.sections), 4)
    assert_true(spans.sections[3].in_aot)
    assert_equal(len(spans.inline_tables), 3)
    assert_equal(len(spans.inline_tables[1].entries), 4)
    assert_equal(len(spans.inline_tables[2].entries), 1)
    var bytes = doc.as_bytes()
    for it in spans.inline_tables:
        assert_equal(bytes[it.open_brace], 123)
        assert_equal(bytes[it.close_brace], 125)


def test_scanner_stops() raises:
    var stops: List[UInt8] = [0x00, 0x08, 0x09, 0x0A, 0x0D, 0x1F, 34, 39, 92, 0x7F, 0x80, 0xFF]
    for length in range(33):
        var clean = List[UInt8](length=length, fill=97)
        assert_equal(find_comment_stop(clean, 0), length)
        assert_equal(find_non_bare_key(clean, 0), length)
        for pos in range(length):
            for st in stops:
                var buf = clean.copy()
                buf[pos] = st
                var c_exp = length if (st >= 0x20 and st <= 0x7E) else pos
                var b_exp = pos if (st == 34 or st == 92) else c_exp
                var l_exp = pos if st == 39 else c_exp
                assert_equal(find_comment_stop(buf, 0), c_exp)
                assert_equal(find_basic_string_stop(buf, 0), b_exp)
                assert_equal(find_literal_string_stop(buf, 0), l_exp)
                assert_equal(find_non_bare_key(buf, 0), pos)


def test_lexer_errors_and_keys() raises:
    var e1 = comment_err("# ok123456789\x7fend\n")
    assert_true(e1.value().kind == TomlErrorKind.InvalidControlChar and e1.value().offset == 13)
    var e2 = comment_err("# ok123456789\rx")
    assert_true(e2.value().kind == TomlErrorKind.BareCarriageReturn and e2.value().offset == 13)
    var lex3 = Lexer("bare_0123456789 . 'lit_key' . \"basic_key\" . \"esc\\nkey\"")
    var keys = List[String]()
    lex3.scan_key_into(keys)
    assert_equal(len(keys), 4)
    assert_equal(keys[3], "esc\nkey")


def test_writer() raises:
    assert_false(is_bare_key(""))
    for b in range(128):
        var s = String(unsafe_from_utf8=[UInt8(b)])
        assert_equal(is_bare_key(s), is_bare_key_byte(UInt8(b)))
    var out = String()
    write_string(out, String(unsafe_from_utf8=[UInt8(0), 8, 9, 10, 12, 13, 34, 92, 0x1F, 0x7F]))
    assert_equal(out, "\"\\u0000\\b\\t\\n\\f\\r\\\"\\\\\\u001F\\u007F\"")
    assert_equal(format_value(Value.string("")), "\"\"")
    var ks: List[String] = ["msg"]
    var its = List[Value]()
    its.append(Value.string("héllo\n世界\t\"ok\"\\🦀"))
    var mixed = Value.table(ks^, its^)
    var enc = to_string(mixed)
    assert_equal(enc, "msg = \"héllo\\n世界\\t\\\"ok\\\"\\\\🦀\"\n")
    assert_true(value_eq(parse(enc), mixed))


def test_edit_basic() raises:
    var d = DocumentMut.parse("# c\n[package]\nname = \"x\" # n\n\n[deps]\nrune = { git = \"u\", branch = \"b\" }\n")
    _ = d.set(path("package", "version"), Value.string("1"))
    _ = d.set(path("deps", "rune", "rev"), Value.string("abc"))
    _ = d.remove(path("deps", "rune", "branch"))
    assert_equal(d.as_str(), "# c\n[package]\nname = \"x\" # n\nversion = \"1\"\n\n[deps]\nrune = { git = \"u\", rev = \"abc\" }\n")
    var same = DocumentMut.parse("a = 1 # keep\n")
    assert_false(same.set(path("a"), Value.integer(1)))
    assert_equal(same.as_str(), "a = 1 # keep\n")
    assert_true(remove_err(same).value().kind == TomlErrorKind.InvalidPath)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
