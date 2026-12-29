from rune_core.prefs.mod import Prefs
from rune_core.prefs.store import key, StringStore
from rune_core.prefs.value import (
    PrefsEntries,
    decode_string_u8_map,
    encode_optional_u32,
    encode_placement,
    encode_string_u8_map,
    encode_strings,
    parse_map_str,
    write_map_compact,
)
from rune_json.value import Value
from rune_json.writer import to_string


def main() raises:
    var placement: Tuple[
        Tuple[Int32, Int32],
        Tuple[UInt32, UInt32],
        Float64,
        Bool,
        Bool,
        Optional[Tuple[Tuple[Int32, Int32], Tuple[UInt32, UInt32]]],
    ] = (
        (Int32(-12), Int32(48)),
        (UInt32(1280), UInt32(720)),
        Float64(2.0),
        False,
        True,
        Optional[Tuple[Tuple[Int32, Int32], Tuple[UInt32, UInt32]]](
            ((Int32(0), Int32(0)), (UInt32(800), UInt32(600)))
        ),
    )
    print("placement", to_string(encode_placement(placement)))

    var folds: List[String] = ["Sidebar", "Buttons"]
    print("folds", to_string(encode_strings(folds)))

    var labels = Dict[String, UInt8]()
    labels["b"] = UInt8(2)
    labels["a"] = UInt8(1)
    print("labels", to_string(encode_string_u8_map(labels)))

    var duplicate_opt = parse_map_str('{"a":"old","a":2,"b":9}')
    var duplicate = duplicate_opt.take()
    var duplicate_value = Value.object(duplicate.keys.copy(), duplicate.vals.copy())
    print("duplicate", to_string(duplicate_value))
    var invalid_opt = parse_map_str('{"a":2,"a":"bad","b":9}')
    var invalid = invalid_opt.take()
    var invalid_value = Value.object(invalid.keys.copy(), invalid.vals.copy())
    print("invalid_last_a", Int(Bool(decode_string_u8_map(invalid_value))))

    var raw_keys: List[String] = ["ok", "n"]
    var raw_values = List[Value]()
    raw_values.append(Value.boolean(True))
    raw_values.append(Value.int(42))
    var raw = Value.object(raw_keys^, raw_values^)
    print("raw", to_string(raw))
    print("none_opt", to_string(encode_optional_u32(None)))

    var prefs = Prefs.in_store("demo", StringStore())
    _ = prefs.set_i64("count", 42)
    _ = prefs.set_strings("folds", folds)
    _ = prefs.set_u8_map("labels", labels)
    _ = prefs.set_placement("placement", placement)
    _ = prefs.set_optional_u32("none_opt", None)
    _ = prefs.set_value("raw", raw.copy())
    var app_key = key("demo")
    var saved = prefs.store_snapshot().get(app_key).value()
    print("store_key", app_key)
    print("store_entry", saved)

    var refresh = prefs.store_snapshot()
    refresh.set(app_key, '{"reload":7}')
    print("reload", Int(prefs.reload_from_store(refresh^)), prefs.get_i64("reload").value())
    _ = prefs.clear()
    print("clear_empty_object", Int(prefs.store_snapshot().get(app_key).value() == "{}"))

    var malformed_store = StringStore()
    malformed_store.set(key("bad"), "{\"broken\":")
    var malformed_prefs = Prefs.in_store("bad", malformed_store^)
    var quarantined = malformed_prefs.store_snapshot()
    print(
        "quarantine",
        Int(not quarantined.contains(key("bad"))),
        quarantined.get(key("bad") + ".bad").value(),
    )
    _ = malformed_prefs.clear()
    var cleared_bad = malformed_prefs.store_snapshot()
    print(
        "clear_corrupt",
        cleared_bad.get(key("bad") + ".bad").value(),
        cleared_bad.get(key("bad")).value(),
    )
