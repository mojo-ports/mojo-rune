# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_text_stage import TextStage
from rune_text_types.tt_text_stage_totals import TextStageTotals


def main():
    var totals = TextStageTotals.default()
    totals.record(TextStage.Shape, UInt64(12))
    totals.record(TextStage.Shape, UInt64(8))
    totals.record(TextStage.GlyphAtlas, UInt64(30))
    totals.record(TextStage.SystemFallback, UInt64(5))
    totals.record(TextStage.Warm, UInt64.max - UInt64(4))
    totals.record(TextStage.Warm, UInt64(10))
    for stage in [TextStage.Shape, TextStage.GlyphAtlas, TextStage.Warm, TextStage.SystemFallback]:
        print(totals.count(stage), totals.elapsed_ns(stage))
