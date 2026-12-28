from rune_core.svg_scan import check_svg_control_bytes


def main():
    for raw in [
        "tab\t newline\n return\r",
        "unicode: λ",
        String(unsafe_from_utf8=[65, 0, 66]),
        String(unsafe_from_utf8=[65, 7, 1]),
        String(unsafe_from_utf8=[0x1F]),
    ]:
        var error = check_svg_control_bytes(raw)
        if error:
            print("error:" + error.value())
        else:
            print("ok")
