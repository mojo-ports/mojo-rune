from std.sys import argv

from rune_font.arabic_stage import ArabicFeatureStage, arabic_gpos_feature_stage, arabic_gsub_feature_stage


def _stage_text(stage: Optional[ArabicFeatureStage]) -> String:
    if not stage:
        return "- "
    var value = stage.value()
    return String(value.stage) + " " + String(value.mask) + " "


def main() raises:
    with open(argv()[1], "r") as fixture:
        var tags = fixture.read()
        for part in tags.split("\n"):
            if part.byte_length() != 4:
                continue
            var tag = String(part)
            var line = String()
            for syriac in range(2):
                for rtl in range(2):
                    line += _stage_text(arabic_gsub_feature_stage(tag, syriac == 1, rtl == 1))
            print(line + _stage_text(arabic_gpos_feature_stage(tag)) + ".")
