from std.sys import argv

from rune_font.khmer_stage import KhmerFeatureStage, khmer_gpos_feature_stage, khmer_gsub_feature_stage


def _stage_text(stage: Optional[KhmerFeatureStage]) -> String:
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
            print(_stage_text(khmer_gsub_feature_stage(tag)) + _stage_text(khmer_gpos_feature_stage(tag)) + ".")
