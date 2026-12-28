# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/prefs_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports the file and memory tests of prefs_tests.rs that need no string store. Deferred (not
# ported here): the store-backed tests (`Prefs::in_store`, MemStore, prefs/store.rs, 57.12),
# `concurrent_writers_do_not_clobber_temp_files` and `prefs_cross_threads` (threads),
# `remove_clears_stale_siblings_when_backing_store_disappears` (its store half),
# `prefs_value_conversions_*` and `prefs_nested_maps_*` (tuples, Vec and maps are not ported). `values_round_trip_through_the_file`
# is partial: the tuple and Vec cases are not ported.
from std.ffi import external_call
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.dirs import sanitize, xdg_config_home
from rune_core.fs import write_atomic
from rune_core.prefs.mod import Prefs, ERR_IO, _config_dir

comptime _BASE = "/tmp/rune_prefs_mojo_test"


def _cstr(s: String) -> List[UInt8]:
    var b = List[UInt8]()
    for c in s.as_bytes():
        b.append(c)
    b.append(0)
    return b^


def _exists(path: String) -> Bool:
    var cp = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, num_fixed_args=2](
        Int(cp.unsafe_ptr()), Int32(0)
    )
    _ = cp^
    if fd < 0:
        return False
    _ = external_call["close", Int32, Int32](fd)
    return True


def _unlink(path: String):
    var cp = _cstr(path)
    _ = external_call["unlink", Int32, Int](Int(cp.unsafe_ptr()))
    _ = cp^


def _rmdir(path: String):
    var cp = _cstr(path)
    _ = external_call["rmdir", Int32, Int](Int(cp.unsafe_ptr()))
    _ = cp^


def _mkdir(path: String):
    var cp = _cstr(path)
    _ = external_call["mkdir", Int32, Int, Int32](Int(cp.unsafe_ptr()), Int32(0o755))
    _ = cp^


def _clean(name: String):
    """Removes the test's prefs file, its lock file and its quarantine file."""
    var p = _BASE + "/" + name
    _unlink(p)
    _unlink(p + ".lock")
    _unlink(p + ".bad")


def _purge(dir: String):
    """Removes the prefs files of one app folder (files or directories) and the folder itself."""
    for name in ["prefs.json", "prefs.json.lock", "prefs.json.bad", "prefs.json.tmp"]:
        _unlink(dir + "/" + name)
        _rmdir(dir + "/" + name)
    _rmdir(dir)


def _write_raw(path: String, text: String) raises:
    var bytes = List[UInt8]()
    for c in text.as_bytes():
        bytes.append(c)
    write_atomic(path, bytes)


def _read_bytes(path: String) raises -> List[UInt8]:
    var cp = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, num_fixed_args=2](
        Int(cp.unsafe_ptr()), Int32(0)
    )
    _ = cp^
    var out = List[UInt8]()
    if fd < 0:
        return out^
    var chunk = List[UInt8](length=4096, fill=0)
    while True:
        var n = external_call["read", Int, Int32, Int, Int](
            fd, Int(chunk.unsafe_ptr()), 4096
        )
        if n <= 0:
            break
        for i in range(n):
            out.append(chunk[i])
    _ = external_call["close", Int32, Int32](fd)
    return out^


def _same(bytes: List[UInt8], text: String) -> Bool:
    var expect = _cstr(text)
    if len(bytes) != len(text.as_bytes()):
        return False
    for i in range(len(bytes)):
        if bytes[i] != expect[i]:
            return False
    return True


def _same_bytes(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def _is_empty_object(bytes: List[UInt8]) -> Bool:
    """True when the file holds `{}` with only whitespace around it."""
    var chars = List[UInt8]()
    for b in bytes:
        if b != 32 and b != 9 and b != 10 and b != 13:
            chars.append(b)
    return len(chars) == 2 and chars[0] == 123 and chars[1] == 125


def _env0() -> Dict[String, String]:
    return Dict[String, String]()


def _env1(k: String, v: String) -> Dict[String, String]:
    var d = Dict[String, String]()
    d[k] = v
    return d^


def _env2(k1: String, v1: String, k2: String, v2: String) -> Dict[String, String]:
    var d = Dict[String, String]()
    d[k1] = v1
    d[k2] = v2
    return d^


def test_memory_stores_touch_no_file() raises:
    var prefs = Prefs.memory()
    assert_false(prefs.path())
    assert_false(prefs.is_persistent())
    assert_false(prefs.set_i64("n", 7))
    assert_equal(prefs.get_i64("n").value(), 7)
    assert_true(prefs.last_save_ok())
    assert_true(prefs.contains("n"))
    assert_false(prefs.remove("n"))
    assert_false(prefs.contains("n"))


def test_values_round_trip_through_the_file() raises:
    _clean("roundtrip.json")
    var path = _BASE + "/roundtrip.json"
    var prefs = Prefs.at(path)
    assert_true(prefs.is_persistent())
    assert_false(prefs.set_i64("count", 42))
    assert_false(prefs.set_string("name", "rune"))
    assert_false(prefs.set_bool("on", True))
    assert_false(prefs.set_f64("ratio", 0.5))

    var again = Prefs.at(path)
    assert_equal(again.get_i64("count").value(), 42)
    assert_equal(again.get_string("name").value(), "rune")
    assert_true(again.get_bool("on").value())
    assert_equal(again.get_f64("ratio").value(), 0.5)
    _clean("roundtrip.json")


def test_remove_and_clear_write_through() raises:
    _clean("clear.json")
    var path = _BASE + "/clear.json"
    var prefs = Prefs.at(path)
    assert_false(prefs.set_i64("a", 1))
    assert_false(prefs.set_i64("b", 2))
    assert_false(prefs.remove("a"))
    var after_remove = Prefs.at(path)
    assert_false(after_remove.contains("a"))
    assert_true(after_remove.contains("b"))
    assert_false(prefs.clear())
    var after_clear = Prefs.at(path)
    assert_false(after_clear.contains("b"))
    _clean("clear.json")


def test_a_corrupt_file_starts_empty_and_is_kept_as_bad() raises:
    _clean("corrupt.json")
    var path = _BASE + "/corrupt.json"
    _write_raw(path, "{ this is not json")
    var prefs = Prefs.at(path)
    assert_false(prefs.contains("anything"))
    assert_true(_exists(path + ".bad"))
    assert_true(_same(_read_bytes(path + ".bad"), "{ this is not json"))

    _write_raw(path, "[1, 2]")
    assert_false(Prefs.at(path).contains("k"), "a file that isn't an object is corrupt too")
    assert_true(_same(_read_bytes(path + ".bad"), "[1, 2]"))
    _clean("corrupt.json")


def test_reload_pulls_in_changes_from_another_handle() raises:
    _clean("reload.json")
    var path = _BASE + "/reload.json"
    var a = Prefs.at(path)
    var b = Prefs.at(path)
    assert_false(a.set_i64("k", 5))
    assert_false(b.contains("k"))
    assert_true(b.reload())
    assert_equal(b.get_i64("k").value(), 5)
    _clean("reload.json")


def test_app_ids_stay_inside_the_config_directory() raises:
    assert_equal(sanitize("com.example.notes"), "com.example.notes")
    assert_equal(sanitize("../evil/id"), ".._evil_id")
    assert_equal(sanitize(".."), "app")
    assert_equal(sanitize("..."), "app")
    assert_equal(sanitize("com.example."), "com.example")
    assert_equal(sanitize(""), "app")


def test_the_config_directory_follows_the_platform_and_the_override() raises:
    # macOS branch only (the target here); the Linux, Windows and Android branches don't apply.
    assert_equal(
        _config_dir(_env2("RUNE_PREFS_DIR", "/scratch", "HOME", "/home/x")).value(),
        "/scratch",
    )
    assert_true(not _config_dir(_env0()))
    assert_equal(
        _config_dir(_env1("HOME", "/h")).value(),
        "/h/Library/Application Support",
    )


def test_xdg_config_home_fallback_requires_a_non_empty_absolute_path() raises:
    assert_equal(xdg_config_home(_env1("XDG_CONFIG_HOME", "/xdg")).value(), "/xdg")
    assert_true(not xdg_config_home(_env1("XDG_CONFIG_HOME", "rel")))
    assert_true(not xdg_config_home(_env1("XDG_CONFIG_HOME", "")))
    assert_true(not xdg_config_home(_env0()))


def test_noop_remove_and_clear_on_missing_file_create_nothing() raises:
    var d = _BASE + "/noop-missing"
    _purge(d + "/nested")
    _purge(d)
    var prefs = Prefs.at(d + "/nested/prefs.json")
    assert_true(not prefs.remove("absent"))
    assert_true(not prefs.clear())
    assert_false(prefs.reload())
    assert_false(_exists(d), "no directory or lockfile should be created for no-op ops")

    var mem = Prefs.memory()
    assert_false(mem.set_i64("k", 1))
    assert_false(mem.reload())
    assert_true(not mem.clear())
    assert_false(mem.contains("k"))


def test_native_write_lock_failure_fails_closed_without_overwriting() raises:
    var d = _BASE + "/lock-fail"
    _purge(d + "/app")
    _purge(d)
    var path = d + "/app/prefs.json"
    var lock = d + "/app/prefs.json.lock"
    var seed = Prefs.at(path)
    assert_true(not seed.set_i64("keep", 1))
    var before = _read_bytes(path)

    var prefs = Prefs.at(path)
    _unlink(lock)
    # A directory at the lockfile path forces write-open to fail.
    _mkdir(lock)

    var set_err = prefs.set_i64("new", 2)
    assert_true(set_err)
    assert_equal(set_err.value().kind, ERR_IO)
    assert_equal(prefs.get_i64("new").value(), 2, "failed set still updates in-memory state")
    assert_true(_same_bytes(_read_bytes(path), before),
                "file on disk must remain untouched when write lock fails")

    var remove_err = prefs.remove("keep")
    assert_true(remove_err)
    assert_equal(remove_err.value().kind, ERR_IO)
    assert_false(prefs.contains("keep"), "failed remove still updates in-memory state")
    assert_true(_same_bytes(_read_bytes(path), before),
                "file on disk must remain untouched when remove cannot lock")

    var clear_err = prefs.clear()
    assert_true(clear_err)
    assert_equal(clear_err.value().kind, ERR_IO)
    assert_false(prefs.contains("new"), "failed clear still empties in-memory state")
    assert_true(_same_bytes(_read_bytes(path), before),
                "file on disk must remain untouched when clear cannot lock")

    _rmdir(lock)
    _purge(d + "/app")
    _purge(d)


def test_native_corrupt_backup_failure_preserves_original_file() raises:
    var d = _BASE + "/corrupt-backup-fail"
    _purge(d)
    var path = d + "/prefs.json"
    var bad_path = d + "/prefs.json.bad"
    _write_raw(path, "{ corrupt")
    # A directory at `.bad` makes the quarantine rename fail.
    _mkdir(bad_path)

    var prefs = Prefs.at(path)
    assert_false(prefs.contains("k"))
    assert_true(_same(_read_bytes(path), "{ corrupt"),
                "corrupt file must be preserved when .bad backup cannot be written on load")

    var err = prefs.set_i64("k", 1)
    assert_true(err)
    assert_equal(err.value().kind, ERR_IO)
    assert_equal(prefs.get_i64("k").value(), 1)
    assert_true(_same(_read_bytes(path), "{ corrupt"),
                "corrupt file must not be overwritten when .bad backup fails on set")
    assert_false(prefs.reload(), "reload must fail cleanly when .bad backup cannot be written")
    assert_true(_same(_read_bytes(path), "{ corrupt"))

    _rmdir(bad_path)
    _purge(d)


def test_clear_quarantines_corrupt_file_before_overwriting() raises:
    var d = _BASE + "/clear-corrupt"
    _purge(d + "/app")
    _purge(d)
    var path = d + "/app/prefs.json"
    var bad_path = d + "/app/prefs.json.bad"
    var prefs = Prefs.at(path)
    assert_true(not prefs.set_i64("k", 1))

    # Backing file becomes corrupt after opening the handle.
    _write_raw(path, "{ corrupt")
    assert_true(not prefs.clear())
    assert_false(prefs.contains("k"))
    assert_true(_same(_read_bytes(bad_path), "{ corrupt"))
    assert_true(_is_empty_object(_read_bytes(path)))
    assert_false(Prefs.at(path).contains("k"))

    # Non-object JSON is also corrupt and backed up before clearing.
    _write_raw(path, "[1, 2]")
    assert_true(not prefs.clear())
    assert_true(_same(_read_bytes(bad_path), "[1, 2]"))
    assert_true(_is_empty_object(_read_bytes(path)))

    # When .bad cannot be written, clear() fails closed without overwriting the corrupt file.
    var fail = d + "/clear-fail"
    _purge(fail)
    var fail_path = fail + "/prefs.json"
    var fail_prefs = Prefs.at(fail_path)
    assert_true(not fail_prefs.set_i64("k", 1))
    _write_raw(fail_path, "{ corrupt")
    _mkdir(fail + "/prefs.json.bad")

    var err = fail_prefs.clear()
    assert_true(err)
    assert_equal(err.value().kind, ERR_IO)
    assert_false(fail_prefs.contains("k"), "failed clear still empties in-memory state")
    assert_true(_same(_read_bytes(fail_path), "{ corrupt"),
                "corrupt file must not be overwritten when .bad backup fails on clear")

    _rmdir(fail + "/prefs.json.bad")
    _purge(fail)
    _purge(d + "/app")
    _purge(d)


def test_concurrent_file_handles_merge_sibling_keys_on_write() raises:
    var d = _BASE + "/merge-file"
    _purge(d + "/app")
    _purge(d)
    var path = d + "/app/prefs.json"
    var seed = Prefs.at(path)
    assert_true(not seed.set_u64("old", 1))

    var a = Prefs.at(path)
    var b = Prefs.at(path)
    assert_equal(a.get_u32("old").value(), 1)
    assert_equal(b.get_u32("old").value(), 1)

    assert_true(not a.set_u64("sidebar_width", 280))
    assert_true(not b.set_u64("text_size", 16))
    assert_equal(b.get_u32("sidebar_width").value(), 280)
    assert_equal(b.get_u32("text_size").value(), 16)
    assert_equal(b.get_u32("old").value(), 1)

    assert_true(not a.remove("old"))
    assert_equal(a.get_u32("sidebar_width").value(), 280)
    assert_equal(a.get_u32("text_size").value(), 16)
    assert_false(a.contains("old"))

    assert_true(b.reload(), "reload should report external removal")
    assert_equal(b.get_u32("sidebar_width").value(), 280)
    assert_equal(b.get_u32("text_size").value(), 16)
    assert_false(b.contains("old"))
    assert_false(b.reload(), "second reload with no changes reports false")

    # Removing a key written only by handle B still removes it from disk.
    assert_true(not b.set_bool("ephemeral", True))
    assert_true(not a.remove("ephemeral"))
    var fresh = Prefs.at(path)
    assert_equal(fresh.get_u32("sidebar_width").value(), 280)
    assert_equal(fresh.get_u32("text_size").value(), 16)
    assert_false(fresh.contains("old"))
    assert_false(fresh.contains("ephemeral"))

    # Explicit clear removes every persisted key across handles.
    assert_true(not a.clear())
    assert_false(a.contains("sidebar_width"))
    assert_false(a.contains("text_size"))
    assert_true(b.reload())
    assert_false(b.contains("sidebar_width"))
    assert_false(b.contains("text_size"))
    assert_false(Prefs.at(path).contains("sidebar_width"))
    assert_false(Prefs.at(path).contains("text_size"))

    _purge(d + "/app")
    _purge(d)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
