from rune_core.svg_entities import validate_svg_entities


def main():
    for raw in [
        "plain text",
        "&amp;&lt;&gt;&quot;&apos;",
        "A&amp;B",
        "&custom;",
        "&#106;",
        "&#x6a;",
        "unfinished&",
        "&amp; then &unknown;",
    ]:
        var error = validate_svg_entities(raw)
        if error:
            print("error:" + error.value())
        else:
            print("ok")
