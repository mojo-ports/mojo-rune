from rune_core.svg_prolog import validate_xml_declaration


def main():
    for input in [
        "xml version=\"1.0\"",
        "xml version='1.1' encoding=\"UTF-8\" standalone='yes'",
        "xml version=\"1.0\" encoding='ascii'",
        "xml-stylesheet href='x'",
        "xml encoding='utf-8'",
        "xml version='1.0' version='1.1'",
        "xml version=1.0",
        "xml version='1.0",
    ]:
        var error = validate_xml_declaration(input)
        if error:
            print("error:" + error.value().display())
        else:
            print("ok")
