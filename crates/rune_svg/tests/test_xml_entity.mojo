from std.testing import TestSuite, assert_equal

from rune_svg.xml_entity import XmlEntityTable, decode_xml_text


def test_first_declaration_wins() raises:
    var table = XmlEntityTable()
    var expanded: UInt = 0
    table.declare(String("a"), String("😀"))
    table.declare(String("a"), String("other"))
    assert_equal(decode_xml_text(String("&a;"), table, 100, expanded), "😀")
    assert_equal(expanded, UInt(4))


def test_upstream_rust_golden() raises:
    var table = XmlEntityTable()
    table.declare(String("a"), String("😀"))
    table.declare(String("b"), String("&a;&amp;"))
    table.declare(String("unit"), String("x"))
    table.declare(String("empty"), String(""))
    table.declare(String("cycle"), String("&cycle;"))
    table.declare(String("invalid"), String("&missing;"))
    table.declare(String("é"), String("漢"))
    table.declare(String("x") * 256, String("long"))
    for i in range(10):
        table.declare(String("d", i), String("&d", i + 1, ";"))
    table.declare(String("d10"), String("ok"))

    var fixture = open("crates/rune_svg/xml_entity_expected.tsv", "r").read()
    var checked = 0
    for row in fixture.split("\n"):
        var line = String(row)
        if not line or line.as_bytes()[0] == 35:
            continue
        var fields = line.split("\t")
        assert_equal(len(fields), 6)
        var expanded = _parse_uint(String(fields[0]))
        var budget = _parse_uint(String(fields[1]))
        var status = String("ok")
        var result: String
        try:
            result = decode_xml_text(String(fields[2]), table, budget, expanded)
        except error:
            status = "err"
            result = String(error)
        assert_equal(expanded, _parse_uint(String(fields[3])), msg=line)
        assert_equal(status, String(fields[4]), msg=line)
        assert_equal(result, String(fields[5]), msg=line)
        checked += 1
    assert_equal(checked, 39)


def _parse_uint(value: String) -> UInt:
    var result: UInt = 0
    for digit in value.as_bytes():
        result = result * 10 + UInt(digit - 48)
    return result


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
