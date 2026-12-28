# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-toml/src/edit_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Span-index path arena and single-pass dotted inline-table group removal in edit.

Differences from the Rust file: the Mojo SpanIndex keeps segments as seg_off/seg_len lists
(Rust: one seg_spans list of PathSpan), so the segment-count assertions use seg_off's length,
and the PathSpan size_of check is dropped (Mojo PathSpan is a two-Int struct, no size lock).
"""

from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_toml.toml_edit import DocumentMut
from rune_toml.toml_error import TomlErrorKind
from rune_toml.toml_parser import ParseOptions, parse, parse_indexed
from rune_toml.toml_span import PathSpan, SpanIndex
from rune_toml.toml_value import Value, value_eq


def strs(parts: List[String]) -> List[String]:
    return parts.copy()


def has_substr(hay: String, needle: String) -> Bool:
    return needle in hay


def test_path_span_layout_and_arena_reuse() raises:
    var src = String("[workspace.package.metadata.rune.build]\n")
    for i in range(20):
        var k = String(i) if i >= 10 else "0" + String(i)
        src += "key_" + k + " = " + String(i) + "\n"
    src += "inline_cfg = { a = 1, nested.x = 2, nested.y = 3 }\n"

    var parsed = parse_indexed(src, ParseOptions.default())
    var root = parsed[0].copy()
    var spans = parsed[1].copy()
    assert_true(value_eq(parse(src), root))
    assert_equal(len(spans.sections), 2)
    assert_equal(len(spans.inline_tables), 1)
    assert_equal(len(spans.entries), 24)

    # Header (33 B) + 20 * 6 B + "inline_cfg" (10 B) + "a" (1 B) + "nestedx" (7 B) + "nestedy" (7 B).
    var expected_arena_bytes = 33 + 20 * 6 + 10 + 1 + 7 + 7
    assert_equal(len(spans.key_arena), expected_arena_bytes)
    # Header (5) + 20 * 6 + inline_cfg (6) + a (7) + 2 * 8.
    assert_equal(len(spans.seg_off), 5 + 20 * 6 + 6 + 7 + 8 + 8)

    # InlineTableSpan shares the exact PathSpan of its owning EntrySpan (0 extra descriptors).
    assert_equal(spans.inline_tables[0].path.start, spans.entries[23].path.start)
    assert_equal(spans.inline_tables[0].path.len, spans.entries[23].path.len)

    # Every entry under the section reuses the exact ancestor (offset, len) descriptors.
    var sec_path = spans.sections[1].path.copy()
    assert_equal(sec_path.len, 5)
    for i in range(20):
        var es = spans.entries[i].path.start
        for j in range(5):
            assert_equal(spans.seg_off[es + j], spans.seg_off[sec_path.start + j])
            assert_equal(spans.seg_len[es + j], spans.seg_len[sec_path.start + j])

    # Path comparison and lookup helpers.
    assert_true(spans.path_eq(PathSpan(), []))
    assert_false(spans.path_eq(PathSpan(), ["workspace"]))
    assert_equal(spans.path_len(PathSpan()), 0)
    assert_true(spans.path_is_prefix(PathSpan(), []))
    assert_true(spans.path_is_prefix(PathSpan(), ["a"]))
    assert_true(spans.path_starts_with(sec_path, []))
    assert_true(spans.path_starts_with(sec_path, ["workspace", "package"]))
    assert_false(spans.path_starts_with(sec_path, ["workspace", "other"]))
    assert_true(spans.path_eq(sec_path, ["workspace", "package", "metadata", "rune", "build"]))
    assert_equal(spans.path_seg(sec_path.copy(), 0), "workspace")
    assert_equal(spans.path_seg(sec_path, 4), "build")
    var nested_x = spans.entries[21].path.copy()
    assert_equal(spans.path_len(nested_x), 8)
    assert_true(spans.path_is_prefix(sec_path, ["workspace", "package", "metadata", "rune", "build", "inline_cfg"]))
    assert_false(spans.path_is_prefix(nested_x, ["workspace", "package"]))
    var collected = spans.path_segs(nested_x)
    assert_equal(len(collected), 8)
    assert_equal(collected[0], "workspace")
    assert_equal(collected[5], "inline_cfg")
    assert_equal(collected[6], "nested")
    assert_equal(collected[7], "x")


def test_push_path_empty_suffix_and_decoded_segments() raises:
    var index = SpanIndex()
    var empty = index.push_path(PathSpan(), [])
    assert_true(empty.__bool__())
    assert_true(empty.value().copy().is_empty())
    assert_equal(len(index.key_arena), 0)
    assert_equal(len(index.seg_off), 0)

    var prefix = index.push_path(PathSpan(), ["alpha", "beta\ngamma"])
    assert_true(prefix.__bool__())
    var prefix_span = prefix.value().copy()
    var again = index.push_path(prefix_span.copy(), [])
    assert_true(again.__bool__())
    assert_equal(again.value().copy().start, prefix_span.start)
    assert_equal(again.value().copy().len, prefix_span.len)
    assert_equal(len(index.seg_off), 2)

    var child = index.push_path(prefix_span.copy(), ["leaf"])
    assert_true(child.__bool__())
    assert_equal(String(unsafe_from_utf8=index.key_arena), "alphabeta\ngammaleaf")
    assert_equal(len(index.seg_off), 5)
    assert_equal(index.seg_off[2], index.seg_off[0])
    assert_equal(index.seg_off[3], index.seg_off[1])
    assert_true(index.path_eq(child.value().copy(), ["alpha", "beta\ngamma", "leaf"]))


def test_escaped_empty_and_utf8_keys_round_trip() raises:
    var src = String(
        "bare_key = 1\n"
        "'lit.key' = 2\n"
        "\"escaped\\\"key\\n\" = 7\n"
        "\"\" = \"blank\"\n"
        "\"café\" = \"espresso\"\n"
        "\"日本語\" = 42\n"
        "bag = { \"escaped\\\"key\\n\".a = 1, \"escaped\\\"key\\n\".b = 2, \"\".\"sub\" = 3, keep = 4 }\n"
        "[\"sec\\\"quote\".\"café\"]\n"
        "\"\" = true\n"
        "val = 9\n"
    )
    var doc = DocumentMut.parse(src)
    assert_equal(doc.get(["escaped\"key\n"]).value().as_integer().value(), 7)
    assert_equal(doc.get([""]).value().as_str().value(), "blank")
    assert_equal(doc.get(["café"]).value().as_str().value(), "espresso")
    assert_equal(doc.get(["日本語"]).value().as_integer().value(), 42)
    assert_true(doc.get(["sec\"quote", "café", ""]).value().as_bool().value())

    assert_false(doc.set(["escaped\"key\n"], Value.integer(7)))
    assert_true(doc.set(["escaped\"key\n"], Value.integer(77)))
    assert_equal(doc.get(["escaped\"key\n"]).value().as_integer().value(), 77)

    var prev = doc.insert(["café"], Value.string("latte"))
    assert_true(prev.__bool__())
    assert_equal(prev.value().as_str().value(), "espresso")
    assert_true(doc.set(["sec\"quote", "café", "val"], Value.integer(10)))

    var removed_bag = doc.remove(["bag", "escaped\"key\n"])
    assert_true(removed_bag.__bool__())
    assert_true(value_eq(removed_bag.value(), Value.table(["a", "b"], [Value.integer(1), Value.integer(2)])))
    assert_true(has_substr(doc.as_str(), "bag = { \"\".\"sub\" = 3, keep = 4 }\n"))
    assert_true(value_eq(parse(doc.as_str()), doc.as_value()))

    var removed_empty = doc.remove(["bag", ""])
    assert_true(removed_empty.__bool__())
    assert_true(value_eq(removed_empty.value(), Value.table(["sub"], [Value.integer(3)])))
    assert_true(has_substr(doc.as_str(), "bag = { keep = 4 }\n"))
    assert_true(value_eq(parse(doc.as_str()), doc.as_value()))


struct InlineCase(Copyable):
    var input: String
    var path: List[String]
    var expected: String

    def __init__(out self, input: String, var path: List[String], expected: String):
        self.input = input
        self.path = path^
        self.expected = expected


def test_inline_dotted_group_removal_all_positions_and_layouts() raises:
    var cases = List[InlineCase]()
    cases.append(InlineCase("cfg = { p.a = 1, p.b = 2, x = 3 }\n", ["cfg", "p"], "cfg = { x = 3 }\n"))
    cases.append(InlineCase("cfg = { x = 1, p.a = 2, p.b = 3, y = 4 }\n", ["cfg", "p"], "cfg = { x = 1, y = 4 }\n"))
    cases.append(InlineCase("cfg = { x = 1, p.a = 2, p.b = 3 }\n", ["cfg", "p"], "cfg = { x = 1 }\n"))
    cases.append(InlineCase("cfg = { x = 1, p.a = 2, p.b = 3, }\n", ["cfg", "p"], "cfg = { x = 1, }\n"))
    cases.append(InlineCase("cfg = { p.a = 1, p.b = 2, p.c = 3 }\n", ["cfg", "p"], "cfg = {}\n"))
    cases.append(InlineCase("cfg = { p.a = 1, p.b = 2, }\n", ["cfg", "p"], "cfg = {}\n"))
    cases.append(InlineCase("cfg = { p.a = 1, x = 2, p.b = 3, y = 4, p.c = 5 }\n", ["cfg", "p"], "cfg = { x = 2, y = 4 }\n"))
    cases.append(InlineCase("cfg = { p.a = 1, p.b = 2, keep = 3, p.c = 4, p.d = 5 }\n", ["cfg", "p"], "cfg = { keep = 3 }\n"))
    cases.append(InlineCase("cfg = { p.a = 1, x = 2, \"p\".b = 3, 'p'.c = 4 }\n", ["cfg", "p"], "cfg = { x = 2 }\n"))
    cases.append(InlineCase("cfg = { p.a.x = 1, p.b = 2, p.a.y = 3 }\n", ["cfg", "p", "a"], "cfg = { p.b = 2 }\n"))
    cases.append(InlineCase("cfg = { sub = { p.a = 1, keep = 2, p.b = 3 }, top = 4 }\n", ["cfg", "sub", "p"], "cfg = { sub = { keep = 2 }, top = 4 }\n"))
    cases.append(InlineCase("cfg = { p.a = { m = 1, n = 2 }, keep = 3, p.b = { k = 4 } }\n", ["cfg", "p"], "cfg = { keep = 3 }\n"))
    cases.append(InlineCase("cfg = { x = 1, p.only = 2 }\n", ["cfg", "p"], "cfg = { x = 1 }\n"))
    cases.append(InlineCase(
        "cfg = {\n    # keep header\n    p.a = 1, # drop a\n    p.b = 2, # drop b\n}\n",
        ["cfg", "p"], "cfg = {\n    # keep header\n}\n"))
    cases.append(InlineCase(
        "cfg = {\n    # keep header\n    x = 1, # keep x\n    p.a = 2, # drop a\n    p.b = 3 # drop b\n    # keep mid\n    ,\n}\n",
        ["cfg", "p"], "cfg = {\n    # keep header\n    x = 1, # keep x\n    # keep mid\n}\n"))
    cases.append(InlineCase(
        "cfg = {\r\n\tx = 1, # keep\r\n\tp.a = 2, # drop a\r\n\tp.b = 3,\r\n}\r\n",
        ["cfg", "p"], "cfg = {\r\n\tx = 1, # keep\r\n}\r\n"))
    cases.append(InlineCase("cfg = { p.a = 1,\n p.b = 2 }\n", ["cfg", "p"], "cfg = {\n}\n"))

    for i in range(len(cases)):
        var c = cases[i].copy()
        var doc = DocumentMut.parse(c.input)
        var removed = doc.remove(c.path.copy())
        assert_true(removed.__bool__())
        assert_equal(doc.as_str(), c.expected)
        assert_false(doc.contains(c.path.copy()))
        assert_true(value_eq(parse(doc.as_str()), doc.as_value()))

    # Replacing a dotted group with a scalar removes all leaves and appends the replacement.
    var rep = DocumentMut.parse("cfg = { x = 1, p.a = 2, p.b = 3, y = 4 }\n")
    assert_true(rep.set(["cfg", "p"], Value.integer(99)))
    assert_equal(rep.as_str(), "cfg = { x = 1, y = 4, p = 99 }\n")
    assert_true(value_eq(parse(rep.as_str()), rep.as_value()))

    # Missing dotted group is a no-op and preserves text verbatim.
    assert_false(rep.remove(["cfg", "missing"]).__bool__())
    assert_equal(rep.as_str(), "cfg = { x = 1, y = 4, p = 99 }\n")

    # Leading-comma comment variant keeps opening newline.
    var lead = DocumentMut.parse("cfg = { p.a = 1 # c\n, p.b = 2 }\n")
    assert_true(lead.remove(["cfg", "p"]).__bool__())
    assert_equal(lead.as_str(), "cfg = {\n}\n")


def two_digit(i: Int) -> String:
    return String(i) if i >= 10 else "0" + String(i)


def test_realistic_150_entry_manifest_edits_and_aot() raises:
    var src = String(
        "# top-level manifest comment\n"
        "[package]\n"
        "name = \"demo-app\"\n"
        "version = \"0.1.0\"\n"
        "edition = \"2024\"\n"
        "description = \"realistic fixture\"\n"
        "\"escaped\\\"key\\n\" = \"v1\"\n"
        "'literal-meta' = 'raw'\n"
        "\"\" = 0\n"
        "\"café\" = true\n"
        "\n[dependencies]\n"
    )
    for i in range(24):
        src += "dep_" + two_digit(i) + " = { version = \"0." + String(i) + "\", opt.x = " + String(i) + ", features = [\"a\"], opt.y = " + String(i + 1) + " }\n"
    src += "\n[dev-dependencies]\n"
    for i in range(10):
        src += "dev_" + two_digit(i) + " = \"0.1." + String(i) + "\"\n"
    src += "\n[features]\n"
    for i in range(10):
        src += "feat_" + two_digit(i) + " = []\n"
    src += "\n[workspace.metadata.rune]\n"
    for i in range(16):
        src += "group_" + two_digit(i) + ".alpha = " + String(i) + "\n"
    src += (
        "\n[patch.crates-io]\n"
        "rune = {\n"
        "    # pin comment\n"
        "    git = \"https://example.invalid/rune\",\n"
        "    meta.a = 1, # drop\n"
        "    meta.b = 2, # drop\n"
        "}\n"
        "\n[profile.release]\n"
        "opt-level = \"s\"\n"
        "lto = \"thin\"\n"
        "codegen-units = 1\n"
        "\n[[bin]]\nname = \"one\"\npath = \"src/one.rs\"\n"
        "\n[[bin]]\nname = \"two\"\npath = \"src/two.rs\"\n"
        "\n[[bin]]\nname = \"three\"\npath = \"src/three.rs\"\n"
    )

    var parsed = parse_indexed(src, ParseOptions.default())
    var spans = parsed[1].copy()
    assert_true(len(spans.entries) >= 150)
    for i in range(len(spans.entries)):
        assert_false(spans.path_starts_with(spans.entries[i].path.copy(), ["bin"]))
    var aot_bin = 0
    for i in range(len(spans.sections)):
        if spans.sections[i].in_aot and spans.path_eq(spans.sections[i].path.copy(), ["bin"]):
            aot_bin += 1
    assert_equal(aot_bin, 3)

    var doc = DocumentMut.parse(src)
    assert_false(doc.set(["package", "version"], Value.string("0.1.0")))
    assert_equal(doc.as_str(), src)
    assert_true(doc.set(["package", "version"], Value.string("0.2.0")))
    assert_false(doc.insert(["package", "license"], Value.string("MIT")).__bool__())
    assert_true(doc.set_inline(
        ["dependencies", "extra"],
        Value.table(["version", "default-features"], [Value.string("1.0"), Value.boolean(False)]),
    ))
    assert_true(doc.remove(["dependencies", "dep_05", "opt"]).__bool__())
    assert_false(doc.contains(["dependencies", "dep_05", "opt"]))
    assert_true(has_substr(doc.as_str(), "dep_05 = { version = \"0.5\", features = [\"a\"] }\n"))
    assert_equal(doc.get(["dependencies", "dep_05", "version"]).value().as_str().value(), "0.5")
    assert_true(doc.remove(["patch", "crates-io", "rune", "meta"]).__bool__())
    assert_true(has_substr(doc.as_str(), "# pin comment"))
    assert_true(doc.remove(["dev-dependencies"]).__bool__())
    assert_false(doc.contains(["dev-dependencies"]))
    assert_true(doc.remove(["workspace", "metadata", "rune", "group_03"]).__bool__())
    assert_true(doc.remove(["bin"]).__bool__())
    assert_false(doc.contains(["bin"]))
    var bad = False
    try:
        _ = doc.remove(List[String]())
    except e:
        bad = e.kind == TomlErrorKind.InvalidPath
    assert_true(bad)

    assert_true(doc.as_str().startswith("# top-level manifest comment\n"))
    assert_equal(doc.get(["package", "version"]).value().as_str().value(), "0.2.0")
    assert_equal(doc.get(["package", "license"]).value().as_str().value(), "MIT")
    assert_equal(doc.get(["package", "escaped\"key\n"]).value().as_str().value(), "v1")
    assert_equal(doc.get(["package", ""]).value().as_integer().value(), 0)
    assert_true(doc.get(["package", "café"]).value().as_bool().value())
    assert_equal(doc.get(["dependencies", "extra", "version"]).value().as_str().value(), "1.0")
    assert_true(value_eq(parse(doc.as_str()), doc.as_value()))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
