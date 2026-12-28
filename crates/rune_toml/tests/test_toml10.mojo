# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-toml/tests/toml10.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Positive-value, writer, depth and DocumentMut edit checks from toml10.rs.

The Rust assert_err_kind cases are covered by test_toml.mojo::test_assert_err_kind_table
(mechanically extracted). Differences: the Rust test reads the workspace Cargo.toml with
include_str!; the Mojo port uses an inline fixture with the same asserted keys, because the
upstream file is not part of the ported tree. Float bit checks use sign/zero/NaN predicates.
"""

from std.math import isnan, isinf
from std.memory import bitcast
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_toml.toml_datetime import Date, Datetime, Offset, Time
from rune_toml.toml_edit import DocumentMut
from rune_toml.toml_error import TomlErrorKind
from rune_toml.toml_parser import DEFAULT_MAX_DEPTH, ParseOptions, parse, parse_with
from rune_toml.toml_value import Value, value_eq
from rune_toml.toml_writer import format_value, to_string, try_to_string


def is_neg_zero(x: Float64) -> Bool:
    return x == 0.0 and (1.0 / x) < 0.0


def _nan_sign(x: Float64) -> Bool:
    return (bitcast[DType.uint64](x) >> 63) != 0


def has_sub(hay: String, needle: String) -> Bool:
    return needle in hay


def ints(v: Optional[Value]) -> Optional[Int64]:
    if not v:
        return None
    return v.value().as_integer()


def test_empty_and_comments() raises:
    assert_true(value_eq(parse(""), Value.table([], [])))
    assert_true(value_eq(parse("   \t\n# full-line comment\r\n\t# tab-indented\r\n"), Value.table([], [])))
    var doc = parse("a = 1 # trailing\nb = 2\t# trailing tab")
    assert_equal(doc.get("a").value().as_integer().value(), 1)
    assert_equal(doc.get("b").value().as_integer().value(), 2)


def test_keys_bare_quoted_and_dotted() raises:
    var ok = parse(
        "bare-key = 1\n"
        "bare_key = 2\n"
        "1234 = 3\n"
        "\"\" = \"empty\"\n"
        "\"127.0.0.1\" = \"loopback\"\n"
        "'quoted \"key\"' = true\n"
        "site.\"google.com\" = 1\n"
        "a . \"b\" . 'c' = 42\n"
        "1.2 = \"dotted-digits\"\n"
    )
    assert_equal(ok.get("bare-key").value().as_integer().value(), 1)
    assert_equal(ok.get("bare_key").value().as_integer().value(), 2)
    assert_equal(ok.get("1234").value().as_integer().value(), 3)
    assert_equal(ok.get("").value().as_str().value(), "empty")
    assert_equal(ok.get("127.0.0.1").value().as_str().value(), "loopback")
    assert_true(ok.get("quoted \"key\"").value().as_bool().value())
    assert_equal(ok.get_path(["site", "google.com"]).value().as_integer().value(), 1)
    assert_equal(ok.get_path(["a", "b", "c"]).value().as_integer().value(), 42)
    assert_equal(ok.get_path(["1", "2"]).value().as_str().value(), "dotted-digits")


def test_strings_basic_literal_and_multiline() raises:
    var doc = parse(
        "esc = \"\\b\\t\\n\\f\\r\\\"\\\\\\u0041\\U0001F600\"\n"
        "lit = 'C:\\tmp\\demo\\file.txt'\n"
        "tab = \"a\tb\"\n"
        "mlb_trim = \"\"\"\nline1\nline2\"\"\"\n"
        "mlb_crlf = \"\"\"\r\nhi\"\"\"\n"
        "mlb_keep_space = \"\"\" \nline\"\"\"\n"
        "mlb_cont = \"\"\"\nThe quick \\\n  \t  brown \\\r\n\n  fox\"\"\"\n"
        "mlb_q0 = \"\"\"\"\"\"\n"
        "mlb_q1 = \"\"\"a\"\"\"\"\n"
        "mlb_q2 = \"\"\"a\"\"\"\"\"\n"
        "mlb_q3 = \"\"\"a\\\"\"\"\"\"\"\n"
        "mll = '''\nno \\n escape'''\n"
        "mll_q2 = '''x'''''\n"
    )
    assert_equal(doc.get("esc").value().as_str().value(), "\u0008\t\n\u000C\r\"\\A\U0001F600")
    assert_equal(doc.get("lit").value().as_str().value(), "C:\\tmp\\demo\\file.txt")
    assert_equal(doc.get("tab").value().as_str().value(), "a\tb")
    assert_equal(doc.get("mlb_trim").value().as_str().value(), "line1\nline2")
    assert_equal(doc.get("mlb_crlf").value().as_str().value(), "hi")
    assert_equal(doc.get("mlb_keep_space").value().as_str().value(), " \nline")
    assert_equal(doc.get("mlb_cont").value().as_str().value(), "The quick brown fox")
    assert_equal(doc.get("mlb_q0").value().as_str().value(), "")
    assert_equal(doc.get("mlb_q1").value().as_str().value(), "a\"")
    assert_equal(doc.get("mlb_q2").value().as_str().value(), "a\"\"")
    assert_equal(doc.get("mlb_q3").value().as_str().value(), "a\"\"\"")
    assert_equal(doc.get("mll").value().as_str().value(), "no \\n escape")
    assert_equal(doc.get("mll_q2").value().as_str().value(), "x''")


def test_integers_floats_and_booleans() raises:
    var doc = parse(
        "zero = 0\npzero = +0\nnzero = -0\npos = +99\nneg = -17\nus = 1_000_000\n"
        "max = 9_223_372_036_854_775_807\nmin = -9_223_372_036_854_775_808\n"
        "hex = 0x00_de_AD_be_ef\noct = 0o0_755\nbin = 0b1101_0110\n"
        "f1 = 3.25\nf2 = -0.0\nf3 = +0.0\nf4 = 5e+22\nf5 = 1e06\nf6 = 6.626e-34\n"
        "f7 = 224_617.445_991_228\nf8 = 0e0\npinf = +inf\ninf = inf\nninf = -inf\n"
        "nan = nan\npnan = +nan\nnnan = -nan\nt = true\nf = false\n"
    )
    assert_equal(doc.get("zero").value().as_integer().value(), 0)
    assert_equal(doc.get("pzero").value().as_integer().value(), 0)
    assert_equal(doc.get("nzero").value().as_integer().value(), 0)
    assert_equal(doc.get("pos").value().as_integer().value(), 99)
    assert_equal(doc.get("neg").value().as_integer().value(), -17)
    assert_equal(doc.get("us").value().as_integer().value(), 1_000_000)
    assert_equal(doc.get("max").value().as_integer().value(), 9223372036854775807)
    assert_equal(doc.get("min").value().as_integer().value(), -9223372036854775807 - 1)
    assert_equal(doc.get("hex").value().as_integer().value(), 0xDEADBEEF)
    assert_equal(doc.get("oct").value().as_integer().value(), 0o755)
    assert_equal(doc.get("bin").value().as_integer().value(), 0b11010110)

    assert_equal(doc.get("f1").value().as_float().value(), 3.25)
    assert_true(is_neg_zero(doc.get("f2").value().as_float().value()))
    var f3 = doc.get("f3").value().as_float().value()
    assert_true(f3 == 0.0 and not is_neg_zero(f3))
    assert_true(doc.get("f4").value().as_float().value() > 4e22)
    assert_equal(doc.get("f5").value().as_float().value(), 1_000_000.0)
    assert_true(doc.get("f6").value().as_float().value() > 0.0)
    assert_true(doc.get("f7").value().as_float().value() > 224_617.0)
    var f8 = doc.get("f8").value().as_float().value()
    assert_true(f8 == 0.0 and not is_neg_zero(f8))
    assert_true(isinf(doc.get("pinf").value().as_float().value()))
    assert_true(doc.get("pinf").value().as_float().value() > 0.0)
    assert_true(isinf(doc.get("inf").value().as_float().value()))
    assert_true(doc.get("ninf").value().as_float().value() < 0.0)
    assert_true(isnan(doc.get("nan").value().as_float().value()))
    assert_true(isnan(doc.get("pnan").value().as_float().value()))
    var nnan = doc.get("nnan").value().as_float().value()
    assert_true(isnan(nnan) and _nan_sign(nnan))
    assert_true(doc.get("t").value().as_bool().value())
    assert_false(doc.get("f").value().as_bool().value())


def test_datetimes_rfc3339() raises:
    var doc = parse(
        "odt1 = 1979-05-27T07:32:00Z\n"
        "odt2 = 1979-05-27t00:32:00.999999-07:00\n"
        "odt3 = 1979-05-27 07:32:00.1234567899+05:30\n"
        "odt_unk = 1990-12-31T23:59:60-00:00\n"
        "odt_p0 = 1990-12-31T23:59:60+00:00\n"
        "ldt = 2024-02-29T23:59:59\n"
        "ld = 2000-02-29\n"
        "lt = 07:32:00.5\n"
        "leap = 23:59:60\n"
    )
    var odt1 = doc.get("odt1").value().as_datetime().value().copy()
    assert_true(odt1.is_offset_datetime())
    assert_true(odt1 == Datetime(Optional(Date(1979, 5, 27)), Optional(Time(7, 32, 0, 0)), Optional(Offset.z())))
    assert_equal(String(odt1), "1979-05-27T07:32:00Z")

    var odt2 = doc.get("odt2").value().as_datetime().value().copy()
    assert_equal(String(odt2), "1979-05-27T00:32:00.999999-07:00")
    assert_true(odt2.offset.value() == Offset.custom(-420))

    var odt3 = doc.get("odt3").value().as_datetime().value().copy()
    assert_equal(odt3.time.value().nanosecond, 123_456_789)
    assert_true(odt3.offset.value() == Offset.custom(330))

    var odt_unk = doc.get("odt_unk").value().as_datetime().value().copy()
    assert_true(odt_unk.offset.value() == Offset.unknown_utc())
    assert_equal(odt_unk.time.value().second, 60)
    assert_equal(String(odt_unk), "1990-12-31T23:59:60-00:00")

    var odt_p0 = doc.get("odt_p0").value().as_datetime().value().copy()
    assert_true(odt_p0.offset.value() == Offset.custom(0))
    assert_equal(String(odt_p0), "1990-12-31T23:59:60+00:00")
    assert_false(odt_unk.offset.value() == odt_p0.offset.value())
    assert_false(odt_unk.offset.value() == Offset.z())

    assert_equal(doc.get("leap").value().as_datetime().value().copy().time.value().second, 60)
    assert_true(doc.get("ldt").value().as_datetime().value().copy().is_local_datetime())
    assert_true(doc.get("ld").value().as_datetime().value().copy().is_local_date())
    var lt = doc.get("lt").value().as_datetime().value().copy()
    assert_true(lt.is_local_time())
    assert_equal(String(lt), "07:32:00.5")


def test_arrays_inline_tables_and_redefinition_rules() raises:
    var doc = parse(
        "arr = [\n  1, # inline\n  \"two\",\n  { a = 3, b.c = 4 },\n  [\n    true,\n  ],\n]\n"
        "empty_tbl = {}\n"
        "[a.b]\nx = 1\n"
        "[a]\ny = 2\n"
        "[[items]]\nname = \"first\"\n"
        "[items.meta]\nid = 1\n"
        "[[items]]\nname = \"second\"\n"
        "[fruit]\napple.color = \"red\"\napple.taste.sweet = true\n"
        "[fruit.apple.texture]\nsmooth = true\n"
    )
    assert_equal(len(doc.get("arr").value().copy().items), 4)
    assert_equal(doc.get_path(["a", "b", "x"]).value().as_integer().value(), 1)
    assert_equal(doc.get_path(["a", "y"]).value().as_integer().value(), 2)
    var items = doc.get("items").value().copy()
    assert_equal(len(items.items), 2)
    assert_equal(items.items[0].get_path(["meta", "id"]).value().as_integer().value(), 1)
    assert_equal(items.items[1].get("name").value().as_str().value(), "second")
    assert_true(doc.get_path(["fruit", "apple", "texture", "smooth"]).value().as_bool().value())

    assert_equal(parse("t = { a = 1, }").get_path(["t", "a"]).value().as_integer().value(), 1)
    assert_equal(parse("t = {\n a = 1 }").get_path(["t", "a"]).value().as_integer().value(), 1)
    assert_equal(parse("t = { a = 1 # c\n}").get_path(["t", "a"]).value().as_integer().value(), 1)


def test_depth_limit_and_error_location() raises:
    assert_equal(DEFAULT_MAX_DEPTH, 128)
    var ok_src = String("a = ") + "[" * 128 + "]" * 128
    _ = parse(ok_src)

    var deeper = String("a = ") + "[" * 2000 + "]" * 2000
    var val = parse_with(deeper, ParseOptions(2048))
    var cloned = val.copy()
    assert_true(value_eq(val, cloned))

    var err_kind = TomlErrorKind.InvalidRootValue
    var line = 0
    var col = 0
    var off = 0
    try:
        _ = parse("a = 1\nb = 2\nc = 01\n")
    except e:
        err_kind = e.kind
        line = e.line
        col = e.col
        off = e.offset
    assert_true(err_kind == TomlErrorKind.InvalidNumber)
    assert_equal(line, 3)
    assert_equal(col, 5)
    assert_equal(off, 16)


def test_writer_round_trip() raises:
    var src = String(
        "title = \"demo\"\nwhole = 4.0\nnzero = -0.0\ninf = inf\nempty_arr = []\nempty_tbl = {}\n\n"
        "[package]\nname = \"my-app\"\n\"spaced key\" = true\n\n"
        "[package.meta]\ncount = 7\n\n"
        "[[bin]]\nname = \"first\"\n\n"
        "[[bin]]\nname = \"second\"\n"
    )
    var parsed = parse(src)
    var written = to_string(parsed)
    assert_true(has_sub(written, "whole = 4.0"))
    assert_true(has_sub(written, "nzero = -0.0"))
    assert_true(value_eq(parse(written), parsed))
    assert_equal(
        format_value(Value.table(["git", "rev"], [Value.string("https://example.com"), Value.string("abc123")])),
        "{ git = \"https://example.com\", rev = \"abc123\" }",
    )
    var bad = False
    try:
        _ = to_string(Value.integer(1))
    except e:
        bad = e.kind == TomlErrorKind.InvalidRootValue
    assert_true(bad)


def test_document_mut_surgical_edits() raises:
    var original = String(
        "# Top file comment\n"
        "[package]\n"
        "name = \"demo\" # keep inline comment\n"
        "version = \"0.1.0\"\n"
        "\n"
        "# Dependencies section\n"
        "[dependencies]\n"
        "serde = \"1\"\n"
        "rune = { git = \"https://github.com/anomalyco/rune\", branch = \"dev\", tag = \"v0\" }\n"
        "\n"
        "[workspace]\n"
        "members = [\n"
        "    \"crates/a\",\n"
        "    \"crates/b\",\n"
        "] # workspace members\n"
    )
    var doc = DocumentMut.parse(original)
    assert_equal(doc.as_str(), original)

    assert_false(doc.set(["dependencies", "rune", "git"], Value.string("https://github.com/anomalyco/rune")))
    assert_equal(doc.as_str(), original)

    assert_true(doc.set(["dependencies", "rune", "rev"], Value.string("deadbeef")))
    assert_equal(doc.remove(["dependencies", "rune", "branch"]).value().as_str().value(), "dev")
    assert_equal(doc.remove(["dependencies", "rune", "tag"]).value().as_str().value(), "v0")

    assert_true(doc.set(["workspace", "members"], Value.array([Value.string("crates/a")])))

    var patch_val = Value.table(
        ["git", "rev"],
        [Value.string("https://github.com/anomalyco/rune"), Value.string("deadbeef")],
    )
    assert_true(doc.set_inline(["patch", "crates-io", "taffy"], patch_val^))

    assert_true(doc.set(["dependencies", "log"], Value.string("0.4")))

    assert_equal(doc.remove(["package", "version"]).value().as_str().value(), "0.1.0")

    var out = doc.as_str()
    assert_true(has_sub(out, "# Top file comment\n"))
    assert_true(has_sub(out, "name = \"demo\" # keep inline comment\n"))
    assert_false(has_sub(out, "version ="))
    assert_true(has_sub(out, "# Dependencies section\n"))
    assert_true(has_sub(out, "rune = { git = \"https://github.com/anomalyco/rune\", rev = \"deadbeef\" }\nlog = \"0.4\"\n\n[workspace]\n"))
    assert_true(has_sub(out, "members = [\"crates/a\"] # workspace members\n"))
    assert_false(has_sub(out, "[patch]\n"))
    assert_true(has_sub(out, "\n\n[patch.crates-io]\ntaffy = { git = \"https://github.com/anomalyco/rune\", rev = \"deadbeef\" }\n"))

    var reparsed = parse(out)
    assert_equal(reparsed.get_path(["dependencies", "rune", "rev"]).value().as_str().value(), "deadbeef")
    assert_false(reparsed.get_path(["dependencies", "rune", "branch"]))

    assert_true(doc.remove(["patch", "crates-io"]))
    assert_false(has_sub(doc.as_str(), "[patch.crates-io]"))
    assert_false(has_sub(doc.as_str(), "taffy"))
    assert_false(doc.contains(["patch", "crates-io"]))

    var e1 = False
    try:
        _ = doc.remove(List[String]())
    except e:
        e1 = e.kind == TomlErrorKind.InvalidPath
    assert_true(e1)
    var e2 = False
    try:
        _ = doc.set(["package", "name", "child"], Value.integer(1))
    except e:
        e2 = e.kind == TomlErrorKind.NotATable
    assert_true(e2)


def test_document_mut_dotted_super_inline_and_crlf() raises:
    var dotted = DocumentMut.parse("dot.a = 1\n[other]\nx = 2\n")
    assert_true(dotted.set(["dot", "b"], Value.integer(2)))
    assert_equal(dotted.as_str(), "dot.a = 1\ndot.b = 2\n[other]\nx = 2\n")

    var sup = DocumentMut.parse("[sup.sub]\nx = 1\n")
    assert_true(sup.set(["sup", "y"], Value.integer(2)))
    assert_equal(sup.as_str(), "[sup.sub]\nx = 1\n\n[sup]\ny = 2\n")

    var sole = DocumentMut.parse("t = { only = 1 }\n")
    assert_true(sole.remove(["t", "only"]))
    assert_equal(sole.as_str(), "t = {}\n")
    assert_true(sole.set(["t", "k"], Value.integer(2)))
    assert_equal(sole.as_str(), "t = { k = 2 }\n")

    var crlf = DocumentMut.parse("[pkg]\r\nname = \"a\"\r\n")
    assert_true(crlf.set(["pkg", "version"], Value.string("1.0")))
    assert_equal(crlf.as_str(), "[pkg]\r\nname = \"a\"\r\nversion = \"1.0\"\r\n")

    var ws = DocumentMut.parse("[workspace]\nmembers = [\"a\"]\n")
    var deps = Value.table(["serde"], [Value.string("1")])
    assert_false(ws.insert(["dependencies"], deps^))
    assert_equal(ws.as_str(), "[workspace]\nmembers = [\"a\"]\n\n[dependencies]\nserde = \"1\"\n")


def test_writer_order_preservation_neg_nan_and_validation() raises:
    var ordered = Value.table(
        ["a", "b", "c"],
        [Value.table([], []), Value.integer(1), Value.table(["x"], [Value.integer(2)])],
    )
    var written = try_to_string(ordered)
    assert_equal(written, "a = {}\nb = 1\n\n[c]\nx = 2\n")
    assert_true(value_eq(parse(written), ordered))

    var aot_before_scalar = Value.table(
        ["items", "after"],
        [Value.array([Value.table(["k"], [Value.integer(1)])]), Value.boolean(True)],
    )
    var aot_written = try_to_string(aot_before_scalar)
    assert_equal(aot_written, "items = [{ k = 1 }]\nafter = true\n")
    assert_true(value_eq(parse(aot_written), aot_before_scalar))

    var nan_doc = Value.table(["pos", "neg"], [Value.float(nan_value()), Value.float(-nan_value())])
    var nan_str = to_string(nan_doc)
    assert_equal(nan_str, "pos = nan\nneg = -nan\n")
    var reparsed_nan = parse(nan_str)
    assert_false(_nan_sign(reparsed_nan.get("pos").value().as_float().value()))
    assert_true(_nan_sign(reparsed_nan.get("neg").value().as_float().value()))

    var dup = Value.table(["k", "k"], [Value.integer(1), Value.integer(2)])
    var e1 = False
    try:
        _ = try_to_string(dup.copy())
    except e:
        e1 = e.kind == TomlErrorKind.DuplicateKey
    assert_true(e1)

    var big_keys = List[String]()
    var big_vals = List[Value]()
    for i in range(39):
        big_keys.append("k" + String(i))
        big_vals.append(Value.integer(Int64(i)))
    big_keys.append("k0")
    big_vals.append(Value.integer(99))
    var e2 = False
    try:
        _ = try_to_string(Value.table(big_keys^, big_vals^))
    except e:
        e2 = e.kind == TomlErrorKind.DuplicateKey
    assert_true(e2)

    var empty_dt = Datetime(None, None, None)
    var e3 = False
    try:
        _ = try_to_string(Value.table(["d"], [Value.datetime(empty_dt.copy())]))
    except e:
        e3 = e.kind == TomlErrorKind.InvalidDatetime
    assert_true(e3)

    var doc = DocumentMut()
    var e4 = False
    try:
        _ = doc.set(["d"], Value.datetime(empty_dt.copy()))
    except e:
        e4 = e.kind == TomlErrorKind.InvalidDatetime
    assert_true(e4)
    var e5 = False
    try:
        _ = doc.set(["t"], dup^)
    except e:
        e5 = e.kind == TomlErrorKind.DuplicateKey
    assert_true(e5)
    assert_true(doc.as_str() == "")


def nan_value() -> Float64:
    from std.math import nan
    return nan[DType.float64]()


def test_document_mut_remove_section_with_inline_and_aot_descendants() raises:
    var sec = DocumentMut.parse("[keep]\nk = 1\n\n[patch.crates-io]\ntaffy = { git = \"https://example.com\", rev = \"abc\" }\n")
    assert_true(sec.remove(["patch", "crates-io"]))
    assert_equal(sec.as_str(), "[keep]\nk = 1\n")

    var inner = DocumentMut.parse("foo = { a.b = { x = 1, y = 2 }, a.c = 3, d = 4 }\n")
    assert_true(inner.remove(["foo", "a"]))
    assert_equal(inner.as_str(), "foo = { d = 4 }\n")

    var aot = DocumentMut.parse("[a]\nx = 1\n[[a.items]]\ny = 2")
    assert_true(aot.remove(["a"]))
    assert_equal(aot.as_str(), "")

    var interleaved = DocumentMut.parse(
        "[keep]\nk = 0\n\n[a]\nx = 1\n\n[[a.items]]\ny = 2\n\n[a.items.meta]\nz = 3\n\n"
        "[other]\nm = 4\n\n[[a.items]]\ny = 5\n"
    )
    assert_true(interleaved.remove(["a"]))
    assert_equal(interleaved.as_str(), "[keep]\nk = 0\n\n[other]\nm = 4\n")
    assert_false(interleaved.contains(["a"]))

    var direct_aot = DocumentMut.parse("[[bin]]\nname = \"a\"\n\n[[bin]]\nname = \"b\"\n")
    assert_true(direct_aot.remove(["bin"]))
    assert_equal(direct_aot.as_str(), "")


def test_parse_workspace_fixture_manifest() raises:
    # Fixture with the keys the Rust test asserts on the workspace Cargo.toml.
    var root_toml = String(
        "[workspace]\n"
        "members = [\"crates/rune-toml\", \"crates/rune-http\"]\n"
        "[workspace.package]\n"
        "edition = \"2024\"\n"
        "[workspace.dependencies]\n"
        "rune-toml = { path = \"crates/rune-toml\" }\n"
        "[profile.dev.package.\"*\"]\n"
        "debug = false\n"
    )
    var doc = parse(root_toml)
    var members = doc.get_path(["workspace", "members"]).value().copy()
    var found = False
    for m in members.items:
        if m.as_str().value() == "crates/rune-toml":
            found = True
    assert_true(found)
    assert_equal(doc.get_path(["workspace", "dependencies", "rune-toml", "path"]).value().as_str().value(), "crates/rune-toml")
    assert_equal(doc.get_path(["workspace", "package", "edition"]).value().as_str().value(), "2024")
    assert_false(doc.get_path(["profile", "dev", "package", "*", "debug"]).value().as_bool().value())


def test_toml11_multiline_inline_tables_comments_and_trailing_commas() raises:
    var src = String(
        "[dependencies]\n"
        "empty = {\n    # intentionally empty\n}\n"
        "rune = {\n"
        "    # upstream pin\n"
        "    git = \"https://github.com/anomalyco/rune\",\n"
        "    branch = \"dev\", # replaced during pin sync\n"
        "    default-features = false,\n"
        "    features = [\"std\"],\n"
        "    meta = {\n"
        "        tier = 1,\n"
        "    },\n"
        "}\n"
    )
    var parsed = parse(src)
    assert_equal(len(parsed.get_path(["dependencies", "empty"]).value().copy().keys), 0)
    assert_equal(parsed.get_path(["dependencies", "rune", "git"]).value().as_str().value(), "https://github.com/anomalyco/rune")
    assert_equal(parsed.get_path(["dependencies", "rune", "meta", "tier"]).value().as_integer().value(), 1)

    var crlf_doc = parse("[deps]\r\na = {\r\n    x = 1, # comment\r\n    y = 2,\r\n}\r\n")
    assert_equal(crlf_doc.get_path(["deps", "a", "y"]).value().as_integer().value(), 2)

    var doc = DocumentMut.parse(src)
    assert_true(doc.set(["dependencies", "rune", "rev"], Value.string("deadbeef")))
    assert_equal(doc.remove(["dependencies", "rune", "branch"]).value().as_str().value(), "dev")
    var updated = doc.as_str()
    assert_true(has_sub(updated, "# upstream pin"))
    var reparsed = parse(updated)
    assert_equal(reparsed.get_path(["dependencies", "rune", "rev"]).value().as_str().value(), "deadbeef")
    assert_false(reparsed.get_path(["dependencies", "rune", "branch"]))
    assert_equal(reparsed.get_path(["dependencies", "rune", "meta", "tier"]).value().as_integer().value(), 1)


def test_document_mut_multiline_inline_table_preserves_comments() raises:
    var trailing = DocumentMut.parse("t = {\n    a = \"x # y\", # keep — first, ok\n    b = 2, # drop second\n}\n")
    assert_true(trailing.set(["t", "c"], Value.integer(3)))
    assert_equal(
        trailing.as_str(),
        "t = {\n    a = \"x # y\", # keep — first, ok\n    b = 2, # drop second\n    c = 3,\n}\n",
    )
    assert_equal(trailing.remove(["t", "c"]).value().as_integer().value(), 3)
    assert_equal(trailing.remove(["t", "b"]).value().as_integer().value(), 2)
    assert_equal(trailing.as_str(), "t = {\n    a = \"x # y\", # keep — first, ok\n}\n")
    assert_equal(parse(trailing.as_str()).get_path(["t", "a"]).value().as_str().value(), "x # y")

    var plain = DocumentMut.parse("t = {\n    a = 1 # keep, no comma\n}\n")
    assert_true(plain.set(["t", "b"], Value.integer(2)))
    assert_equal(plain.as_str(), "t = {\n    a = 1, # keep, no comma\n    b = 2\n}\n")
    assert_equal(plain.remove(["t", "b"]).value().as_integer().value(), 2)
    assert_equal(plain.as_str(), "t = {\n    a = 1, # keep, no comma\n}\n")

    var single = DocumentMut.parse("t = { a = 1, }\n")
    assert_true(single.set(["t", "b"], Value.integer(2)))
    assert_equal(single.as_str(), "t = { a = 1, b = 2, }\n")
    assert_equal(single.remove(["t", "b"]).value().as_integer().value(), 2)
    assert_equal(single.as_str(), "t = { a = 1, }\n")

    var same_brace = DocumentMut.parse("t = {\n    a = 1, # keep\n    b = 2 }\n")
    assert_equal(same_brace.remove(["t", "b"]).value().as_integer().value(), 2)
    assert_equal(same_brace.as_str(), "t = {\n    a = 1, # keep\n}\n")

    var lead = DocumentMut.parse("t = {\n    a = 1 # x, y\n    , b = 2 # drop\n}\n")
    assert_equal(lead.remove(["t", "b"]).value().as_integer().value(), 2)
    assert_equal(lead.as_str(), "t = {\n    a = 1 # x, y\n}\n")

    var own_comma = DocumentMut.parse("t = {\n    a = 1,\n    b = 2\n    # mid\n    ,\n}\n")
    assert_equal(own_comma.remove(["t", "b"]).value().as_integer().value(), 2)
    assert_equal(own_comma.as_str(), "t = {\n    a = 1,\n    # mid\n}\n")

    var sole = DocumentMut.parse("t = {\n    # keep\n    a = 1 # drop\n    ,\n}\n")
    assert_equal(sole.remove(["t", "a"]).value().as_integer().value(), 1)
    assert_equal(sole.as_str(), "t = {\n    # keep\n}\n")
    assert_true(sole.set(["t", "b"], Value.integer(2)))
    assert_equal(sole.as_str(), "t = {\n    # keep\n    b = 2\n}\n")

    var open_c = DocumentMut.parse("t = { # keep\n}\n")
    assert_true(open_c.set(["t", "a"], Value.integer(1)))
    assert_equal(open_c.as_str(), "t = { # keep\n    a = 1\n}\n")

    var crlf = DocumentMut.parse("t = {\r\n\ta = 1, # keep\r\n}\r\n")
    assert_true(crlf.set(["t", "b"], Value.integer(2)))
    assert_equal(crlf.as_str(), "t = {\r\n\ta = 1, # keep\r\n\tb = 2,\r\n}\r\n")
    assert_equal(crlf.remove(["t", "b"]).value().as_integer().value(), 2)
    assert_equal(crlf.as_str(), "t = {\r\n\ta = 1, # keep\r\n}\r\n")

    var inline_open = DocumentMut.parse("t = { a = 1\n}\n")
    assert_true(inline_open.set(["t", "b"], Value.integer(2)))
    assert_equal(inline_open.as_str(), "t = { a = 1,\n    b = 2\n}\n")


def test_document_mut_root_insert_preserves_header_comments() raises:
    var single = DocumentMut.parse("# header\n[package]\nname = \"a\"\n")
    assert_true(single.set(["title"], Value.string("demo")))
    assert_equal(single.as_str(), "# header\ntitle = \"demo\"\n[package]\nname = \"a\"\n")

    var split = DocumentMut.parse("# h1\n# h2\n\n# pkg comment\n[package]\nname = \"a\"\n")
    assert_true(split.set(["title"], Value.string("demo")))
    assert_true(split.set(["edition"], Value.string("2024")))
    assert_equal(split.as_str(), "# h1\n# h2\n\ntitle = \"demo\"\nedition = \"2024\"\n\n# pkg comment\n[package]\nname = \"a\"\n")

    var hdr_only = DocumentMut.parse("# license\n")
    assert_true(hdr_only.set(["title"], Value.string("demo")))
    assert_equal(hdr_only.as_str(), "# license\ntitle = \"demo\"\n")

    var hdr_no_nl = DocumentMut.parse("# license")
    assert_true(hdr_no_nl.set(["title"], Value.string("demo")))
    assert_equal(hdr_no_nl.as_str(), "# license\ntitle = \"demo\"\n")

    var hdr_blank = DocumentMut.parse("# license\n\n")
    assert_true(hdr_blank.set(["title"], Value.string("demo")))
    assert_equal(hdr_blank.as_str(), "# license\n\ntitle = \"demo\"\n")

    var crlf = DocumentMut.parse("# hdr\r\n\r\n# pkg\r\n[package]\r\n")
    assert_true(crlf.set(["title"], Value.string("demo")))
    assert_equal(crlf.as_str(), "# hdr\r\n\r\ntitle = \"demo\"\r\n\r\n# pkg\r\n[package]\r\n")

    var no_hdr = DocumentMut.parse("\n[package]\nname = \"a\"\n")
    assert_true(no_hdr.set(["title"], Value.string("demo")))
    assert_equal(no_hdr.as_str(), "title = \"demo\"\n\n[package]\nname = \"a\"\n")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
