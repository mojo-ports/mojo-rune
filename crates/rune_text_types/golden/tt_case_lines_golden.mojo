# Exhaustive scalar oracle for the standalone mandatory-line-break helpers.
from rune_text_types.tt_case_lines import contains_hard_line_break, is_hard_line_break


def main():
    for cp in range(0, 0x110000):
        if cp >= 0xD800 and cp <= 0xDFFF:
            continue
        var hard = is_hard_line_break(UInt32(cp))
        var found = contains_hard_line_break(String(chr(cp)))
        if hard != found:
            print("mismatch", cp, hard, found)
        elif hard:
            print(cp)
