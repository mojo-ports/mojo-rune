from std.sys import argv

from rune_font.hebrew_stage import (
    HEBREW_FEATURE_MASK,
    hebrew_gpos_feature_stage,
    hebrew_gsub_feature_stage,
)


def _stage_text(stage: Optional[UInt8]) -> String:
    if not stage:
        return "- "
    return String(stage.value()) + " " + String(HEBREW_FEATURE_MASK) + " "


def main() raises:
    with open(argv()[1], "r") as fixture:
        var tags = fixture.read()
        for part in tags.split("\n"):
            if part.byte_length() != 4:
                continue
            var tag = String(part)
            print(
                _stage_text(hebrew_gsub_feature_stage(tag, False))
                + _stage_text(hebrew_gsub_feature_stage(tag, True))
                + _stage_text(hebrew_gpos_feature_stage(tag))
                + "."
            )
