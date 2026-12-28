from rune_core.svg_attribute_safety import validate_svg_attribute_safety


def main():
    for tag, name, value in [
        ("path", "d", "M0 0"),
        ("svg", "ONLOAD", "alert(1)"),
        ("path", "svg:onClick", "x"),
        ("path", "xlink:href", "#x"),
        ("path", "aria-label", "java\tscript:alert(1)"),
        ("path", "style", "u r l (#paint)"),
        ("path", "aria-label", "safe text"),
    ]:
        var error = validate_svg_attribute_safety(tag, name, value)
        if error:
            print("error:" + error.value().display())
        else:
            print("ok")
