# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import Set
from std.hash import hash
from std.memory import bitcast
from rune_text_types.tt_icon import Icon
from rune_text_types.tt_icon_data import IconCacheKey, IconData
from rune_text_types.tt_icon_view_box import ViewBox


def _view(v: Optional[ViewBox]) -> String:
    if not v:
        return "-"
    var r = v.value()
    var row = String()
    for j in range(4):
        row += String(bitcast[DType.uint32](r[j])) + ","
    return row^


def main():
    var icon = Icon.svg("mark", "<svg viewBox='-2 3 20 8'/>")
    var static_data = IconData.from_icon(icon)
    print(static_data.name, static_data.body, _view(static_data.view_box()))
    var state = UInt64(44)
    var seen = Set[IconCacheKey]()
    var previous = IconCacheKey.Static(0)
    var names: List[String] = ["demo", "Étiquette", "鍵", "", "🌅"]
    var bodies: List[String] = ["<path/>", "<svg viewBox='0 0 16 24'/>", "<svg viewBox='0 0 0 18'/>", "<svg/>", "bad"]
    for i in range(4096):
        state = state * 6364136223846793005 + 1
        var payload = state
        if i % 3 == 0:
            payload %= 17
        var key = IconCacheKey.Static(UInt(payload)) if i % 2 == 0 else IconCacheKey.Dynamic(payload)
        var twin = IconCacheKey.Static(UInt(payload)) if i % 2 == 0 else IconCacheKey.Dynamic(payload)
        var other = IconCacheKey.Dynamic(payload) if i % 2 == 0 else IconCacheKey.Static(UInt(payload))
        var had = key in seen
        seen.add(key)
        ref name = names[i % len(names)]
        ref body = bodies[(i // len(names)) % len(bodies)]
        var fallback = bitcast[DType.float32](UInt32(state >> 32))
        if i % 4 == 0:
            fallback = Float32(i % 4097)
        var data = IconData(StringSpan(name), fallback, StringSpan(body))
        print(i, Int(key == previous), Int(key == twin), Int(key == other), Int(hash(key) == hash(twin)),
              Int(had), len(seen), data.name.byte_length(), data.body.byte_length(), _view(data.view_box()))
        previous = key
