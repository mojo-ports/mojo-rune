# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/script_summary.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Golden driver: parses each input with parse_action_script_json and prints "ok N" with one
# "step ..." line per ActionStep, or "err <msg>", same layout as script_summary_ref.rs.
# Run: pixi run mojo run --Werror --fp-mode contract=off -I crates crates/rune_preview/golden/script_summary/golden.mojo > mojo_out.txt; diff rust_out.txt mojo_out.txt
from std.collections import Optional
from std.pathlib import Path
from rune_preview.script_summary import parse_action_script_json, rust_debug_str

comptime DIR = "crates/rune_preview/golden/script_summary/inputs/"


def _opt(v: Optional[String]) -> String:
    if v:
        return "Some(" + rust_debug_str(v.value()) + ")"
    return "None"


def main() raises:
    var names = List[String]()
    names.append("01_upstream_array.json")
    names.append("02_events_object.json")
    names.append("03_empty_array.json")
    names.append("04_err_negative_t.json")
    names.append("05_err_no_events.json")
    names.append("06_err_scalar_root.json")
    names.append("07_err_non_object_event.json")
    names.append("08_err_t_string.json")
    names.append("09_err_t_range.json")
    names.append("10_kind_fallback.json")
    names.append("11_focus_key_delta.json")
    names.append("12_size_round_half_even.json")
    names.append("13_window.json")
    names.append("14_text_escapes.json")
    names.append("15_shortcut_non_string.json")
    names.append("16_name_before_chord.json")
    names.append("17_err_events_not_array.json")
    names.append("18_xy_round_half_even.json")
    names.append("19_nul_in_mark.json")
    names.append("20_long_text.json")
    names.append("21_too_many_events.json")
    names.append("22_err_bad_json.json")
    names.append("23_key_name_over_detail.json")
    for name in names:
        print("== " + name)
        var raw = Path(DIR + name).read_text()
        try:
            var steps = parse_action_script_json(raw)
            print("ok " + String(len(steps)))
            for s in steps:
                print(
                    "step "
                    + String(s.index)
                    + " t="
                    + String(s.t_secs)
                    + " kind="
                    + rust_debug_str(s.kind)
                    + " target="
                    + _opt(s.target)
                    + " detail="
                    + _opt(s.detail)
                )
        except e:
            print("err " + String(e))
