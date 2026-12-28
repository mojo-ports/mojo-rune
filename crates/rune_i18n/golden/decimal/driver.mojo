# Golden driver for decimal.mojo. Prints the same lines as rust/src/main.rs.
# Diff: pixi run mojo run --Werror --fp-mode contract=off -I crates driver.mojo > mojo.txt; diff rust.txt mojo.txt
from rune_i18n.decimal import Decimal, FloatPrecision, Sign


def _b(x: Bool) -> String:
    if x:
        return String("true")
    return String("false")


def _debug(d: Decimal) -> String:
    return String('Decimal { text: "') + d.text + String('", fraction_digits: ') + String(Int(d.fraction_digits)) + String(" }")


def _summarize(s: String) -> String:
    var n = s.byte_length()
    if n <= 200:
        return s
    var bs = s.as_bytes()
    var head = String(StringSpan(unsafe_from_utf8=bs[0:60]))
    var tail = String(StringSpan(unsafe_from_utf8=bs[n - 60 : n]))
    return String("LONG ") + String(n) + " " + head + " " + tail


def _sign_name(s: Sign) -> String:
    if s == Sign.Negative:
        return String("Negative")
    if s == Sign.Positive:
        return String("Positive")
    return String("None")


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _q(s: String) -> String:
    return String('"') + s + String('"')


def main() raises:
    var parse_in: List[String] = [
        "", "-", "+", "0", "-0", "+0", "001.20", "1.0", "-1234.50", ".5", "5.", "-9000E-10", "100e-2",
        "1e3", "1E+3", "1e-0", "-0e-5", "1.2.3", "1e", "1e+", "abc", "1_0", "12e1000", "12e1001",
        "1e-1001", "1.5e-1000", "007", "000", "-.5", ".", "+.5e1", "123.456e-2", "9.99e2", "0.0050",
        "1234.5e-3", " 1", "1 ", "1.5e+2", "00.00e5", "5e0000", "e5", "-e5", "1e5e5", "1.e5",
        "99999999999e-5", "0.000e3", "-0.0e-4", "12345e-2", "1e-1000", "1e-999", "10e-1000",
    ]
    for s in parse_in:
        try:
            var d = Decimal.try_from_str(s)
            print("parse " + _q(s) + " => " + _summarize(_debug(d)))
        except:
            print("parse " + _q(s) + " => ERR")

    var utf8_in: List[String] = ["1.25", "-", "0x"]
    for s in utf8_in:
        try:
            var d = Decimal.try_from_utf8(_bytes(s))
            print("utf8 " + _q(s) + " => " + _debug(d))
        except:
            print("utf8 " + _q(s) + " => ERR")

    var zero = 0.0
    var nan = zero / zero
    var inf = 1.0 / zero
    var ninf = -1.0 / zero
    var float_labels: List[String] = [
        "0.0", "-0.0", "1.0", "-1.5", "0.1", "0.30000000000000004", "1e16", "1e21", "1.5e-7", "5e-324",
        "123456.789", "1e300", "-2.5e-10", "3.0", "9007199254740993", "NaN", "inf", "-inf", "2.675",
        "1/3", "-1e-5", "max", "65536.5", "0.001",
    ]
    var float_vals: List[Float64] = [
        0.0, -0.0, 1.0, -1.5, 0.1, 0.30000000000000004, 1e16, 1e21, 1.5e-7, 5e-324,
        123456.789, 1e300, -2.5e-10, 3.0, 9007199254740993.0, nan, inf, ninf, 2.675,
        1.0 / 3.0, -1e-5, 1.7976931348623157e308, 65536.5, 0.001,
    ]
    for i in range(len(float_vals)):
        try:
            var d = Decimal.try_from_f64(float_vals[i], FloatPrecision.RoundTrip)
            print("f64 " + float_labels[i] + " => " + _debug(d))
        except:
            print("f64 " + float_labels[i] + " => ERR")

    var round_in: List[String] = [
        "1234.5678", "-1234.5678", "0.5", "-0.5", "0.4999", "-0.0001", "9.995", "99.5", "-99.5", "0",
        "0.000", "-7", "123", "0.05", "-0.05", "999.999", "1.5", "2.5", "-2.5", "0.0050", "007.25",
        "-0.9", "9",
    ]
    var positions: List[Int] = [-3, -2, -1, 0, 1, 2, 3, 5]
    for s in round_in:
        for p in positions:
            var base = Decimal.try_from_str(s)
            var d = base.copy()
            d.round(p)
            print("round " + s + " " + String(p) + " => " + _debug(d))
            d = base.copy()
            d.round_half_expand(p)
            print("round_half_expand " + s + " " + String(p) + " => " + _debug(d))
            d = base.copy()
            d.trunc(p)
            print("trunc " + s + " " + String(p) + " => " + _debug(d))
            d = base.copy()
            d.ceil(p)
            print("ceil " + s + " " + String(p) + " => " + _debug(d))
            d = base.copy()
            d.floor(p)
            print("floor " + s + " " + String(p) + " => " + _debug(d))

    var mul_in: List[String] = ["1.5", "-0.25", "0", "00.10", "123", "-0.0"]
    var mul_delta: List[Int] = [-5, -2, -1, 0, 1, 2, 5, 12, -32768, 32767]
    var chk_delta: List[Int] = [-5, -1, 0, 3, -131072, -131073, 131072, 131073, 2147483647, -2147483648]
    for s in mul_in:
        for dl in mul_delta:
            var d = Decimal.try_from_str(s)
            d.multiply_pow10(dl)
            print("mul " + s + " " + String(dl) + " => " + _summarize(_debug(d)))
        for dl in chk_delta:
            var d = Decimal.try_from_str(s)
            var ok = d.checked_multiply_pow10(dl)
            print("chk " + s + " " + String(dl) + " => " + _b(ok) + " " + _summarize(_debug(d)))

    var trim_in: List[String] = ["1.500", "-0.000", "7", "+0.10", "0.0", "-12.3400", "000.000", "-0.5"]
    for s in trim_in:
        var base = Decimal.try_from_str(s)
        var t = base.copy()
        t.trim_end()
        var neg = base.copy()
        neg.set_sign(Sign.Negative)
        var pos = base.copy()
        pos.set_sign(Sign.Positive)
        var none = base.copy()
        none.set_sign(Sign.Unsigned)
        var line = String("ops ") + s + " sign=" + _sign_name(base.sign())
        line += " trim=" + _debug(t) + " abs=" + _debug(base.absolute())
        line += " neg=" + _debug(neg) + " pos=" + _debug(pos) + " none=" + _debug(none)
        line += " zero=" + _b(base.is_zero()) + " mstart=" + String(base.nonzero_magnitude_start())
        line += " mend=" + String(base.nonzero_magnitude_end())
        print(line)

    var ints: List[Int] = [0, -1, 42, -9223372036854775807 - 1, 9223372036854775807]
    for v in ints:
        print("int " + String(v) + " => " + _debug(Decimal.from_int(v)))
    var uints: List[UInt64] = [0, 18446744073709551615]
    for v in uints:
        print("uint " + String(v) + " => " + _debug(Decimal.from_uint(v)))
    print("default => " + _debug(Decimal()))
