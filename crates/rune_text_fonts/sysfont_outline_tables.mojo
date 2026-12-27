# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

def is_supported_outline_table(tag: UInt32) -> Bool:
    return (
        tag == UInt32(0x676C7966)  # glyf
        or tag == UInt32(0x43464620)  # CFF space
        or tag == UInt32(0x43464632)  # CFF2
        or tag == UInt32(0x6876676C)  # hvgl
    )


def has_supported_outline_table(tags: List[UInt32]) -> Bool:
    for tag in tags:
        if is_supported_outline_table(tag):
            return True
    return False
