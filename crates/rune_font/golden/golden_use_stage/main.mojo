from std.sys import argv

from rune_font.use_stage import (
    UseFeatureStage,
    is_use_script,
    use_gpos_feature_stage,
    use_gsub_feature_stage,
    use_has_arabic_joining,
)


def _stage_text(value: Optional[UseFeatureStage]) -> String:
    if not value:
        return "- "
    var item = value.value()
    return String(item.stage) + " " + String(item.mask) + " "


def main() raises:
    with open(argv()[1], "r") as input:
        var tags = input.read()
        for part in tags.split("\n"):
            if part.byte_length() != 4:
                continue
            var tag = String(part)
            var line = (
                String(Int(is_use_script(tag))) + " "
                + String(Int(use_has_arabic_joining(tag))) + " "
                + _stage_text(use_gsub_feature_stage(tag, False))
                + _stage_text(use_gsub_feature_stage(tag, True))
                + _stage_text(use_gpos_feature_stage(tag))
                + "."
            )
            print(line)
