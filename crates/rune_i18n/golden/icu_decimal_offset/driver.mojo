# Golden driver for icu/decimal_offset.mojo. Prints the same lines as rust/src/main.rs.
# Diff: pixi run mojo run --Werror --fp-mode contract=off -I crates driver.mojo > mojo.txt; diff rust.txt mojo.txt
from rune_i18n.decimal import Decimal
from rune_i18n.icu.decimal_offset import subtract_decimal_offset


def _debug(d: Decimal) -> String:
    return String('Decimal { text: "') + d.text + String('", fraction_digits: ') + String(Int(d.fraction_digits)) + String(" }")


def _q(s: String) -> String:
    return String('"') + s + String('"')


def main() raises:
    var texts: List[String] = [
        "2.1234567890123456789012345678901234567890",
        "5",
        "5",
        "5",
        "5",
        "0",
        "0.0",
        "0.5",
        "-0.5",
        "-0",
        "-0.0",
        "-1",
        "-1.25",
        "-1.25",
        "1.0",
        "1.50",
        "1.05",
        "0.05",
        "0.95",
        "0.00",
        "-0.00",
        "007.25",
        "007.25",
        "00.00",
        "+3.5",
        "+0.5",
        "-3",
        "-3.001",
        "-3.100",
        "-9",
        "-9.9",
        "-10.5",
        "",
        "-",
        "+",
        "1e3",
        "1E3",
        "abc",
        "1.2.3",
        " 2.5 ",
        "2.5 ",
        "1_0",
        ".5",
        "5.",
        ".",
        "-.5",
        "1.5e2",
        "99999999999999999999999999999999.5",
        "123456789012345678901234567890",
        "0",
        "-1",
        "-18446744073709551615.5",
        "12345678901234567890.5",
        "1.5",
        "-0.1",
    ]
    var offsets: List[UInt64] = [
        1,
        0,
        1,
        5,
        6,
        1,
        1,
        1,
        1,
        1,
        1,
        1,
        3,
        0,
        1,
        1,
        1,
        1,
        1,
        1,
        2,
        3,
        8,
        1,
        1,
        1,
        10,
        10,
        10,
        9,
        9,
        9,
        1,
        1,
        1,
        1,
        1,
        1,
        1,
        1,
        1,
        1,
        1,
        1,
        1,
        1,
        0,
        1,
        12345678901234567891,
        18446744073709551615,
        18446744073709551615,
        1,
        12345678901234567891,
        0,
        0,
    ]
    for i in range(len(texts)):
        var text = texts[i]
        var offset = offsets[i]
        var r = subtract_decimal_offset(text, offset)
        var out = String("None")
        if r:
            out = String("Some(") + _debug(r.value()) + String(")")
        print("subtract " + _q(text) + " " + String(offset) + " => " + out)
