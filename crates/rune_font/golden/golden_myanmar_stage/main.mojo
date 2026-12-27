from std.sys import argv

from rune_font.myanmar_stage import (
    MYANMAR_FEATURE_MASK,
    myanmar_gpos_feature_stage,
    myanmar_gsub_feature_stage,
)


def _stage_text(stage: Optional[UInt8]) -> String:
    if not stage:
        return "- "
    return String(stage.value()) + " " + String(MYANMAR_FEATURE_MASK) + " "


def main() raises:
    with open(argv()[1], "r") as fixture:
        var tags = fixture.read()
        for part in tags.split("\n"):
            if part.byte_length() != 4:
                continue
            var tag = String(part)
            var line = String()
            for mode in range(2):
                line += _stage_text(myanmar_gsub_feature_stage(tag, mode == 1))
                line += _stage_text(myanmar_gpos_feature_stage(tag, mode == 1))
            print(line + ".")
