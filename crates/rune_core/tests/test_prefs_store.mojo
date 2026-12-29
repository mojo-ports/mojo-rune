# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/prefs_store_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.prefs.mod import Prefs
from rune_core.prefs.store import Keyed, StringStore, key


def test_string_store_and_keyed_round_trip() raises:
    var store = StringStore()
    assert_true(store.is_empty())
    store.set("z", "last")
    store.set("a", "first")
    store.set("z", "updated")
    assert_equal(store.len(), 2)
    assert_equal(store.get("z").value(), "updated")
    assert_equal(store.keys[0], "a")
    assert_equal(store.remove("missing").__bool__(), False)
    assert_equal(store.remove("a").value(), "first")

    var keyed = Keyed(store^, "com.example/app")
    assert_equal(keyed.entry_key(), "rune.prefs.com.example_app")
    keyed.set("{\"x\":1}")
    assert_equal(keyed.get().value(), "{\"x\":1}")
    var snapshot = keyed.snapshot()
    assert_equal(snapshot.get("rune.prefs.com.example_app").value(), "{\"x\":1}")
    keyed.clear()
    assert_equal(keyed.get().value(), "{}")

    var corrupt_store = StringStore()
    corrupt_store.set(key("clear_bad"), "[1,2]")
    var corrupt_keyed = Keyed(corrupt_store^, "clear_bad")
    corrupt_keyed.clear()
    var corrupt_snapshot = corrupt_keyed.snapshot()
    assert_equal(corrupt_snapshot.get(key("clear_bad") + ".bad").value(), "[1,2]")
    assert_equal(corrupt_snapshot.get(key("clear_bad")).value(), "{}")


def test_prefs_store_mutate_remove_and_clear_are_keyed() raises:
    var store = StringStore()
    store.set("rune.prefs.other", "{\"keep\":true}")
    store.set("rune.prefs.demo", "{\"seed\":1}")
    var prefs = Prefs.in_store("demo", store^)
    assert_false(prefs.path())
    assert_true(prefs.is_persistent())
    assert_equal(prefs.get_i64("seed").value(), 1)
    assert_false(prefs.set_i64("count", 42))
    assert_false(prefs.set_string("name", "rune"))
    var current = prefs.store_snapshot()
    assert_equal(current.get("rune.prefs.demo").value(), "{\"count\":42,\"name\":\"rune\",\"seed\":1}")
    assert_equal(current.get("rune.prefs.other").value(), "{\"keep\":true}")

    assert_false(prefs.remove("seed"))
    assert_true(not prefs.contains("seed"))
    assert_false(prefs.clear())
    assert_true(not prefs.contains("count"))
    var after_clear = prefs.store_snapshot()
    assert_equal(after_clear.get("rune.prefs.demo").value(), "{}")
    assert_equal(after_clear.get("rune.prefs.other").value(), "{\"keep\":true}")


def test_prefs_store_reload_observes_replaced_owned_snapshots() raises:
    var prefs = Prefs.in_store("demo", StringStore())
    assert_false(prefs.set_i64("old", 1))
    var external = prefs.store_snapshot()
    external.set("rune.prefs.demo", "{\"fresh\":7}")
    assert_true(prefs.reload_from_store(external^))
    assert_true(not prefs.contains("old"))
    assert_equal(prefs.get_i64("fresh").value(), 7)
    assert_false(prefs.reload())

    var missing = StringStore()
    assert_true(prefs.reload_from_store(missing^))
    assert_true(not prefs.contains("fresh"))


def test_prefs_store_handles_malformed_and_missing_values() raises:
    var malformed = StringStore()
    malformed.set(key("demo"), "[1,2]")
    var prefs = Prefs.in_store("demo", malformed^)
    assert_true(not prefs.contains("x"))
    assert_true(prefs.last_save_ok())
    var quarantined = prefs.store_snapshot()
    assert_true(not quarantined.contains(key("demo")))
    assert_equal(quarantined.get(key("demo") + ".bad").value(), "[1,2]")
    assert_true(not prefs.reload())
    assert_true(prefs.last_save_ok())

    var clear_store = StringStore()
    clear_store.set(key("clear_bad"), "{\"broken\":")
    var clear_prefs = Prefs.in_store("clear_bad", clear_store^)
    assert_false(clear_prefs.clear())
    var after_corrupt_clear = clear_prefs.store_snapshot()
    assert_equal(after_corrupt_clear.get(key("clear_bad") + ".bad").value(), "{\"broken\":")
    assert_equal(after_corrupt_clear.get(key("clear_bad")).value(), "{}")

    var absent = Prefs.in_store("demo", StringStore())
    assert_true(not absent.contains("x"))
    assert_false(absent.reload())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
