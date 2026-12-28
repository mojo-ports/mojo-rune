from rune_text_types.tt_owned_icon_value import OwnedIconValue


def main():
    var icon = OwnedIconValue.from_parts(9, "star", 24.0, "<path/>")
    print("value", icon.id(), icon.view(), icon.content_hash(), icon.approx_bytes())
    print("name", icon.name())
    print("body", icon.body())
    var same = OwnedIconValue.from_parts(10, "star", 24.0, "<path/>")
    print("compare", UInt8(icon.same_identity(same)), UInt8(icon.same_content(same)))
    var positive_zero = OwnedIconValue.from_parts(11, "z", 0.0, "x")
    var negative_zero = OwnedIconValue.from_parts(12, "z", -0.0, "x")
    print("zero", UInt8(positive_zero.same_content(negative_zero)))
    var svg = OwnedIconValue.svg(33, "raw", "<svg/>")
    print("svg", svg.id(), svg.view(), svg.content_hash(), svg.approx_bytes())
