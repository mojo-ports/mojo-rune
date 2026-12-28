from rune_font.hangul_lookup_stage import hangul_gpos_lookup_entry, hangul_gsub_lookup_entry
from rune_font.otl import LookupEntry


def _print_entry(tag: String, gpos: Bool):
    var entry = LookupEntry(7, 3, True, 99, 0x1234, 9)
    var decision = hangul_gpos_lookup_entry(tag, entry) if gpos else hangul_gsub_lookup_entry(tag, entry)
    if not decision:
        print("none")
        return
    var lookup = decision.value()
    print(
        String(Int(lookup.index)) + ":" + String(Int(lookup.value)) + ":1:"
        + String(Int(lookup.mask)) + ":" + String(Int(lookup.feat_mask)) + ":"
        + String(Int(lookup.stage))
    )


def main():
    for tag in ["ccmp", "locl", "ljmo", "vjmo", "tjmo", "rlig", "rclt", "liga", "clig", "calt"]:
        _print_entry(tag, False)
    for tag in ["kern", "mark", "mkmk"]:
        _print_entry(tag, True)
    _print_entry("xxxx", False)
