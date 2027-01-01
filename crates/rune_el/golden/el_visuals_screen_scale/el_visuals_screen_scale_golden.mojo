# Golden for crates/rune_el/el/visuals/screen_scale.mojo: prints the same table as main.rs.
from rune_el.el.visuals.screen_scale import ScreenScale, ScreenUnitOverride


def b2i(v: Bool) -> Int:
    if v:
        return 1
    return 0


def main() raises:
    var inherits = List[ScreenScale]()
    inherits.append(ScreenScale(False, False))
    inherits.append(ScreenScale(True, False))
    inherits.append(ScreenScale(False, True))
    inherits.append(ScreenScale(True, True))
    for b in range(16):
        for i in range(4):
            var o = ScreenUnitOverride.inherit()
            o.bits = UInt8(b)
            var inh = inherits[i]
            var r = o.resolve(inh)
            print(
                b, b2i(inh.non_scaling_strokes), b2i(inh.screen_text), "->",
                b2i(r.non_scaling_strokes), b2i(r.screen_text),
            )
