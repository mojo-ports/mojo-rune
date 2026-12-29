# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/breaker/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from rune_text.engine.breaker.align import TotalFitConfig
from rune_text.engine.breaker.mod import BreakParams, BreakerScratch, LineConstraint, LineSink
from rune_text.engine.breaker.step import break_lines
from rune_text.engine.shaped.mod import ShapedCluster, ShapedParagraph, ShapedRun
from rune_text.engine.unicode import Whitespace
from rune_text_types.engine_types import BidiLevel, BreakReason


def shape(text_len: Int, advances: List[Float32], whitespace: List[Whitespace], soft_before: List[Bool]) -> ShapedParagraph:
    var shaped = ShapedParagraph(UInt32(text_len), BidiLevel(0), False)
    for idx in range(len(advances)):
        shaped.clusters.append(
            ShapedCluster.new(
                UInt32(idx), 1, advances[idx], UInt32(idx), 1, True,
                whitespace[idx], soft_before[idx], False, False, True,
            )
        )
    var total = Float32(0.0)
    for advance in advances:
        total += advance
    shaped.runs.append(
        ShapedRun(
            0, UInt32(text_len), 0, UInt32(len(advances)), 0, UInt32(len(advances)),
            0, 0, 12.0, total, 0.0, 0, 0, 0, BidiLevel(0), False, 0,
        )
    )
    shaped.run_style_indices.append(0)
    return shaped^


def reason_name(reason: BreakReason) -> String:
    match reason:
        case BreakReason.Regular:
            return String("Regular")
        case BreakReason.Explicit:
            return String("Explicit")
        case BreakReason.Emergency:
            return String("Emergency")
        case _:
            return String("None")


def print_lines(name: String, sink: LineSink):
    for idx in range(len(sink.lines)):
        var line = sink.lines[idx]
        print(
            String(
                name, "|", idx, "|", reason_name(line.break_reason()), "|",
                line.advance.to_bits(), "|", line.byte_start, "|", line.byte_end,
            )
        )


def main() raises:
    var greedy_advances: List[Float32] = [2.0, 2.0, 1.0, 2.0, 2.0]
    var greedy_ws: List[Whitespace] = [
        Whitespace.None_, Whitespace.None_, Whitespace.Space,
        Whitespace.None_, Whitespace.None_,
    ]
    var greedy_soft: List[Bool] = [False, False, False, True, False]
    var greedy_shape = shape(5, greedy_advances, greedy_ws, greedy_soft)
    var params = BreakParams.default()
    params.max_width = Optional[Float32](6.0)
    var scratch = BreakerScratch()
    var greedy = break_lines(greedy_shape, params, scratch)
    print_lines(String("greedy"), greedy)

    var fit_shape = shape(5, greedy_advances, greedy_ws, greedy_soft)
    var fit_params = BreakParams.default()
    fit_params.max_width = Optional[Float32](6.0)
    fit_params.total_fit_text = Optional[String](String("aa bb"))
    var fit_ranges = List[Tuple[Int, Int]]()
    var fit_config = TotalFitConfig(0.0, fit_ranges^)
    fit_params.total_fit = Optional[TotalFitConfig](fit_config^)
    var fit_scratch = BreakerScratch()
    var fitted = break_lines(fit_shape, fit_params, fit_scratch)
    print_lines(String("total-fit"), fitted)

    var capped_advances: List[Float32] = [1.0, 1.0, 1.0, 1.0, 1.0, 1.0]
    var capped_ws: List[Whitespace] = [
        Whitespace.None_, Whitespace.None_, Whitespace.None_,
        Whitespace.None_, Whitespace.None_, Whitespace.None_,
    ]
    var capped_soft: List[Bool] = [False, False, False, False, False, False]
    var capped_shape = shape(6, capped_advances, capped_ws, capped_soft)
    var capped_params = BreakParams.default()
    var cap0 = LineConstraint.default()
    cap0.char_cap = Optional[UInt32](2)
    capped_params.line_constraints.append((0, 0, cap0))
    var cap1 = LineConstraint.default()
    cap1.char_cap = Optional[UInt32](2)
    capped_params.line_constraints.append((0, 1, cap1))
    var cap2 = LineConstraint.default()
    cap2.char_cap = Optional[UInt32](2)
    capped_params.line_constraints.append((0, 2, cap2))
    var capped_scratch = BreakerScratch()
    var capped = break_lines(capped_shape, capped_params, capped_scratch)
    print_lines(String("char-cap"), capped)

    var newline_advances: List[Float32] = [0.1, 0.25, 0.0]
    var newline_ws: List[Whitespace] = [Whitespace.None_, Whitespace.Newline, Whitespace.Newline]
    var newline_soft: List[Bool] = [False, False, False]
    var newline_shape = shape(3, newline_advances, newline_ws, newline_soft)
    var newline_scratch = BreakerScratch()
    var newlines = break_lines(newline_shape, BreakParams.default(), newline_scratch)
    print_lines(String("explicit"), newlines)
