from rune_core.svg_scanner import SvgAttribute, SvgScanner, SvgToken, SvgTokenKind


def main():
    var scanner = SvgScanner.new(
        "<svg viewBox=\"0 0 2 2\"><path d='M0 0' title=\"a&amp;b\"/></svg>", 8
    )
    var token = SvgToken(SvgTokenKind.End, "", "", False, List[SvgAttribute]())
    while True:
        var error = scanner.next_token(token)
        if error:
            print("error:" + error.value().display())
            break
        if token.kind == SvgTokenKind.End:
            break
        if token.kind == SvgTokenKind.Open:
            print("open", token.name, token.self_closing, end="")
            for attr in token.attrs:
                print(" " + attr.name + "=" + attr.value, end="")
            print()
        elif token.kind == SvgTokenKind.Close:
            print("close", token.name)
        else:
            print("text", token.text)
    _emit_error("<path x='1' x='2'/>", 8)
    _emit_error("<path a='1' b='2'/>", 1)
    _emit_error("<path x=1/>", 8)
    _emit_error("<path x='a<b'/>", 8)
    _emit_error("<path x='a", 8)
    _emit_error("<!DOCTYPE svg>", 8)


def _emit_error(raw: String, max_attrs: UInt):
    var scanner = SvgScanner.new(raw, max_attrs)
    var token = SvgToken(SvgTokenKind.End, "", "", False, List[SvgAttribute]())
    var error = scanner.next_token(token)
    if error:
        print("error:" + error.value().display())
