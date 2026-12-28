from rune_core.svg_element import SvgTagCategory, classify_svg_element


def main():
    for name in [
        "svg", "g", "path", "circle", "ellipse", "rect", "line", "polyline",
        "polygon", "animate", "animateTransform", "set", "title", "desc", "script", "SCRIPT",
    ]:
        var kind = classify_svg_element(name)
        if kind:
            var category = kind.value().category()
            var category_name = "root"
            if category == SvgTagCategory.Group:
                category_name = "group"
            elif category == SvgTagCategory.Shape:
                category_name = "shape"
            elif category == SvgTagCategory.Animation:
                category_name = "animation"
            elif category == SvgTagCategory.Skip:
                category_name = "skip"
            print(name, kind.value().tag(), category_name)
        else:
            print(name, "disallowed")
