# Ported from Rune's layout/rich/widths.rs pure helpers.
from std.memory import bitcast
from rune_text.layout.rich.widths import AsciiWidthAcc, scan_padded_code_inner, scan_printable_ascii_mask


def main() raises:
    var mask = scan_printable_ascii_mask("Hello!")
    var bad_mask = scan_printable_ascii_mask("bad\ntext")
    print(String("ascii|", mask.value(), "|", Int(not bad_mask)))

    var text = String("ab cd")
    var acc = AsciiWidthAcc(False)
    for i in range(text.byte_length()):
        var byte = text.as_bytes()[i]
        var advance = Float32(1.0) + Float32(byte % UInt8(4)) * Float32(0.25)
        if not acc.push(text, i, advance):
            print("width|invalid")
            return
    var widths = acc.finish().value()
    print(String("width|", bitcast[DType.uint32](widths[0]), "|", bitcast[DType.uint32](widths[1])))

    var anywhere_text = String("abc")
    var anywhere_acc = AsciiWidthAcc(True)
    for i in range(anywhere_text.byte_length()):
        if not anywhere_acc.push(anywhere_text, i, Float32(1.0)):
            print("wrap|invalid")
            return
    var anywhere = anywhere_acc.finish().value()
    print(
        String(
            "wrap|",
            bitcast[DType.uint32](anywhere[0]),
            "|",
            bitcast[DType.uint32](anywhere[1]),
        )
    )

    var open = String("\u202F\u202F\u2066")
    var close = String("\u2069\u202F\u202F")
    var padded = String(open, "abc42", close)
    var scanned = scan_padded_code_inner(padded)
    var reject_space = scan_padded_code_inner(String(open, "a b", close))
    var reject_edge = scan_padded_code_inner(String(open, "-abc", close))
    print(
        String(
            "padded|",
            Int(Bool(scanned)),
            "|",
            scanned.value().text,
            "|",
            scanned.value().mask,
            "|",
            Int(not reject_space),
            "|",
            Int(not reject_edge),
        )
    )
