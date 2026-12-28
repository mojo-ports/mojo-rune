# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/codec/read.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Golden driver: parses each input with manifest_from_json_str and prints either "ERR <msg>" or
# "OK" plus the pretty JSON from manifest_to_json_pretty, same layout as rust_ref.rs.
# Diff: pixi run mojo run ... golden.mojo > mojo_out.txt; diff rust_out.txt mojo_out.txt
from std.pathlib import Path
from rune_preview.codec.read import manifest_from_json_str
from rune_preview.codec.write import manifest_to_json_pretty

comptime DIR = "crates/rune_preview/golden/codec_read/inputs/"


def main() raises:
    var names = List[String]()
    names.append("err_bad_role.json")
    names.append("err_bad_theme.json")
    names.append("err_missing_format.json")
    names.append("err_viewport_not_object.json")
    names.append("err_width_u32.json")
    names.append("viewport_actions.json")
    for name in names:
        print("== " + name)
        var raw = Path(DIR + name).read_text()
        try:
            var m = manifest_from_json_str(raw)
            print("OK")
            print(manifest_to_json_pretty(m), end="")
        except e:
            print("ERR " + String(e))
