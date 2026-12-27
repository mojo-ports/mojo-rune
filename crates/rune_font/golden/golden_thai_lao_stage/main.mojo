from std.sys import argv

from rune_font.thai_lao_stage import (
    THAI_LAO_FEATURE_MASK,
    thai_lao_gpos_feature_stage,
    thai_lao_gsub_feature_stage,
)


def _stage_text(stage: Optional[UInt8]) -> String:
    if not stage:
        return "- "
    return String(stage.value()) + " " + String(THAI_LAO_FEATURE_MASK) + " "


def main() raises:
    with open(argv()[1], "r") as fixture:
        var tags = fixture.read()
        for part in tags.split("\n"):
            if part.byte_length() != 4:
                continue
            var tag = String(part)
            print(
                _stage_text(thai_lao_gsub_feature_stage(tag))
                + _stage_text(thai_lao_gpos_feature_stage(tag))
                + "."
            )
