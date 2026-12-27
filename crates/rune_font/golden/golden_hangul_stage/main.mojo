from std.sys import argv

from rune_font.hangul_stage import HangulFeatureStage, hangul_gpos_feature_stage, hangul_gsub_feature_stage


def _stage_text(stage: Optional[HangulFeatureStage]) -> String:
    if not stage:
        return "- "
    var feature = stage.value()
    return String(feature.stage) + " " + String(feature.mask) + " "


def main() raises:
    with open(argv()[1], "r") as fixture:
        var tags = fixture.read()
        for part in tags.split("\n"):
            if part.byte_length() != 4:
                continue
            var tag = String(part)
            print(_stage_text(hangul_gsub_feature_stage(tag)) + _stage_text(hangul_gpos_feature_stage(tag)) + ".")
