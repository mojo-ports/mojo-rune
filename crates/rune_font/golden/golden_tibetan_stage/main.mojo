from std.sys import argv

from rune_font.tibetan_stage import (
    TIBETAN_FEATURE_MASK,
    tibetan_gpos_feature_stage,
    tibetan_gsub_feature_stage,
)


def _stage_text(stage: Optional[UInt8]) -> String:
    if not stage:
        return "- "
    return String(stage.value()) + " " + String(TIBETAN_FEATURE_MASK) + " "


def main() raises:
    with open(argv()[1], "r") as fixture:
        var tags = fixture.read()
        for part in tags.split("\n"):
            if part.byte_length() != 4:
                continue
            var tag = String(part)
            print(
                _stage_text(tibetan_gsub_feature_stage(tag))
                + _stage_text(tibetan_gpos_feature_stage(tag))
                + "."
            )
