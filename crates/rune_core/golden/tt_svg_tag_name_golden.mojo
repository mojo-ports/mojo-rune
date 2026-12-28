from rune_core.svg_tag_name import scan_svg_tag_name


def main():
    var cases = [
        ("path d=\"M0 0\"", 0),
        ("aria-label=\"x\"", 0),
        ("svg:bad?name>", 0),
        ("8path>", 0),
        ("/path>", 0),
        ("path>", -7),
        ("path>", 99),
    ]
    for raw, start in cases:
        var result = scan_svg_tag_name(raw, start)
        print(result.end, result.valid)
