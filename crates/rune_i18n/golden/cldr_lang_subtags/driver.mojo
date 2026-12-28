# Golden driver for cldr/lang_subtags.mojo and codegen/sha256.mojo. Prints the same lines as rust/src/main.rs.
# Diff: pixi run mojo run --Werror --fp-mode contract=off -I crates driver.mojo > mojo.txt; diff rust.txt mojo.txt
from rune_i18n.cldr.lang_subtags import L_COUNT, l_data, l_pair_region, l_pair_script
from rune_i18n.codegen.sha256 import sha256, sha256_16

comptime HEX_DIGITS = "0123456789abcdef"


def hex(bytes: List[UInt8]) -> String:
    var hb = HEX_DIGITS.as_bytes()
    var out = List[UInt8](capacity=2 * len(bytes))
    for b in bytes:
        out.append(hb[Int(b >> UInt8(4))])
        out.append(hb[Int(b & UInt8(0x0F))])
    return String(unsafe_from_utf8=out)


def main() raises:
    print("L_COUNT", L_COUNT)
    var data = l_data()
    print("L_DATA_LEN", len(data))
    print("L_DATA", hex(data))
    var script = l_pair_script()
    var s_line = String("L_PAIR_SCRIPT")
    for v in script:
        s_line += " " + String(Int(v))
    print(s_line)
    var region = l_pair_region()
    var r_line = String("L_PAIR_REGION")
    for v in region:
        r_line += " " + String(Int(v))
    print(r_line)

    var lens: List[Int] = [0, 1, 3, 55, 56, 63, 64, 65, 119, 120, 127, 128, 129, 1000, 4096]
    for n in lens:
        var msg = List[UInt8](capacity=n)
        for i in range(n):
            msg.append(UInt8(((i * 7 + n) & 255)))
        print("sha256 len=" + String(n) + " " + hex(sha256(msg)))
        print("sha256_16 len=" + String(n) + " " + sha256_16(msg))
