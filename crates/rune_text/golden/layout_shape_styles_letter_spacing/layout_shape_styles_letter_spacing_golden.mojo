from std.collections import List
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.shaped.mod import ShapedFace
from rune_text.layout.shape_styles.letter_spacing import (
    GivenSpacing,
    PredictedTrak,
    RunTrak,
    SpanLetterSpacings,
)


struct Predict(Copyable, PredictedTrak):
    def __init__(out self):
        pass

    def predicted_trak(self, byte_index: Int) -> Float32:
        return Float32(0.25) if byte_index < 8 else Float32(0.5)


struct Given(Copyable, GivenSpacing):
    def __init__(out self):
        pass

    def given_spacing(self, byte_index: Int) -> Float32:
        return Float32(0.125)


struct Trak(Copyable, RunTrak):
    def __init__(out self):
        pass

    def run_trak(
        mut self,
        face: Pointer[ShapedFace, ImmUntrackedOrigin],
        run_size: Float32,
    ) -> Float32:
        return Float32(0.0)


def main():
    var overrides = List[Tuple[Tuple[Int, Int], Float32]]()
    overrides.append(((0, 4), Float32(0.5)))
    overrides.append(((2, 7), Float32(0.75)))
    overrides.append(((8, 10), Float32(1.0)))
    var spacings = SpanLetterSpacings.new(overrides, Predict())

    var pushed = String("pushed ") + String(len(spacings.pushed))
    for item in spacings.pushed:
        pushed += (
            " "
            + String(item[0][0])
            + ":"
            + String(item[0][1])
            + ":"
            + String(item[1])
        )
    print(pushed)

    var one = spacings.map.get(1)
    var five = spacings.map.get(5)
    var seven = spacings.given_at(7, 0.125)
    print(
        "at "
        + String(one.value()[0])
        + " "
        + String(one.value()[1])
        + " "
        + String(seven)
    )
    print(
        "override "
        + String(spacings.override_at(1).value())
        + " "
        + String(five.value()[0])
    )

    var zeros = List[Tuple[Int, Int]]()
    zeros.append((3, 4))
    zeros.append((8, 9))
    var subranges = spacings.visit_run_subranges((0, 10), zeros)
    var sub = String("sub")
    for item in subranges:
        if item.entry:
            sub += (
                " "
                + String(item.start)
                + ":"
                + String(item.end)
                + ":"
                + String(item.entry.value()[0])
                + ":"
                + String(item.entry.value()[1])
            )
        else:
            sub += " " + String(item.start) + ":" + String(item.end) + ":none"
    print(sub)

    var layout = BrokenParagraph.empty()
    var tracker = Trak()
    var exact = spacings.exact_spacings(
        layout, zeros, 0.0, 1.0, Given(), tracker
    )
    print("exact " + String(len(exact)))
    var pre = List[Tuple[Tuple[Int, Int], Float32]]()
    print(
        "preselected "
        + String(
            Int(
                spacings.matches_preselected(
                    layout, 0, zeros, 0.0, 0.0, 1.0, pre, tracker
                )
            )
        )
    )
