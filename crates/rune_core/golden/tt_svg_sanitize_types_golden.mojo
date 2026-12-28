from rune_core.svg_sanitize_types import SanitizedSvg, SvgDiagnostic, SvgDiagnosticKind


def main():
    var empty = SvgDiagnostic.new(SvgDiagnosticKind.Empty, "empty SVG")
    print(empty.display(), empty.element == None, empty.attribute == None)
    var element = SvgDiagnostic.on_element(
        SvgDiagnosticKind.DisallowedElement, "script", "element <script> is not allowed"
    )
    print(element.display(), element.element.value())
    var attribute = SvgDiagnostic.on_attribute(
        SvgDiagnosticKind.DisallowedAttribute, "path", "onload", "attribute onload is not allowed"
    )
    print(attribute.display(), attribute.element.value(), attribute.attribute.value())
    var clean = SanitizedSvg(24.0, "<path d=\"M0 0\"/>", True, False)
    var same = SanitizedSvg(24.0, "<path d=\"M0 0\"/>", True, False)
    var different = SanitizedSvg(24.0, "<path d=\"M0 0\"/>", False, False)
    print(clean.body, clean.animated, clean.is_color, clean == same and clean != different)
