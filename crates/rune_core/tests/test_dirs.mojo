# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/dirs_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports the macOS folder tests and both Android directory-store tests from dirs_tests.rs. The
# process-wide Rust store is an explicit caller-owned AndroidDirs value in this port.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.dirs import (
    AppDirs,
    AndroidDirs,
    Bases,
    ROOT_ENV,
    config_base,
    validate_android_dir,
)

comptime _ABS_FILES = "/data/user/0/com.example/files"
comptime _ABS_CACHE = "/data/user/0/com.example/cache"
comptime _ABS_ROOT = "/scratch/root"


def _env(keys: List[String], vals: List[String]) -> Dict[String, String]:
    var d = Dict[String, String]()
    for i in range(len(keys)):
        d[keys[i]] = vals[i]
    return d^


def test_validate_android_dir_rejects_empty_nul_and_relative_paths() raises:
    assert_true(not validate_android_dir(""))
    assert_true(not validate_android_dir("files"))
    assert_true(not validate_android_dir("./files"))
    assert_true(not validate_android_dir("../files"))
    assert_true(not validate_android_dir("relative/nested/dir"))
    assert_true(not validate_android_dir(String(_ABS_FILES) + "\u0000tail"))
    assert_equal(validate_android_dir(_ABS_FILES).value(), _ABS_FILES)
    assert_equal(validate_android_dir(_ABS_CACHE).value(), _ABS_CACHE)


def test_android_bases_place_config_data_state_logs_under_files_dir_and_cache_under_cache_dir() raises:
    assert_true(not Bases.android(None, Optional[String](_ABS_CACHE), None))
    assert_true(not Bases.android(Optional[String](_ABS_FILES), None, None))

    var bases = Bases.android(
        Optional[String](_ABS_FILES), Optional[String](_ABS_CACHE), None
    ).value()
    var dirs = bases.app("com.example.notes")
    assert_equal(dirs.id(), "com.example.notes")
    assert_equal(dirs.config(), _ABS_FILES + "/config/com.example.notes")
    assert_equal(dirs.data(), _ABS_FILES + "/data/com.example.notes")
    assert_equal(dirs.state(), _ABS_FILES + "/state/com.example.notes")
    assert_equal(dirs.logs(), _ABS_FILES + "/logs/com.example.notes")
    assert_equal(dirs.cache(), _ABS_CACHE + "/com.example.notes")
    assert_true(not dirs.downloads())
    assert_true(not dirs.home())
    assert_false(dirs.is_rooted())

    var sibling = dirs.sibling("com.example/other")
    assert_equal(sibling.id(), "com.example_other")
    assert_equal(sibling.config(), _ABS_FILES + "/config/com.example_other")
    assert_equal(sibling.data(), _ABS_FILES + "/data/com.example_other")
    assert_equal(sibling.cache(), _ABS_CACHE + "/com.example_other")
    assert_equal(sibling.state(), _ABS_FILES + "/state/com.example_other")
    assert_equal(sibling.logs(), _ABS_FILES + "/logs/com.example_other")


def test_rooted_and_root_env_override_app_dirs_on_every_platform() raises:
    var env = _env([ROOT_ENV], [_ABS_ROOT])
    var via_env = AppDirs.from_env("com.example/notes", env).value()
    assert_true(via_env.is_rooted())
    assert_equal(via_env.id(), "com.example_notes")
    assert_equal(via_env.config(), _ABS_ROOT + "/config/com.example_notes")
    assert_equal(via_env.data(), _ABS_ROOT + "/data/com.example_notes")
    assert_equal(via_env.cache(), _ABS_ROOT + "/cache/com.example_notes")
    assert_equal(via_env.state(), _ABS_ROOT + "/state/com.example_notes")
    assert_equal(via_env.logs(), _ABS_ROOT + "/logs/com.example_notes")
    assert_equal(via_env.downloads().value(), _ABS_ROOT + "/downloads")

    var via_rooted = AppDirs.rooted(_ABS_ROOT, "com.example/notes")
    assert_true(via_rooted.is_rooted())
    assert_equal(via_rooted.config(), via_env.config())
    assert_equal(via_rooted.data(), via_env.data())
    assert_equal(via_rooted.cache(), via_env.cache())
    assert_equal(via_rooted.state(), via_env.state())
    assert_equal(via_rooted.logs(), via_env.logs())
    assert_equal(via_rooted.downloads().value(), via_env.downloads().value())


def test_app_dirs_resolves_for_the_current_platform() raises:
    # macOS branch (the only native branch Mojo targets here).
    assert_true(not AppDirs.from_env("com.example.notes", _env([], [])))
    var dirs = AppDirs.from_env(
        "com.example.notes", _env(["HOME"], ["/h"])
    ).value()
    assert_false(dirs.is_rooted())
    assert_equal(dirs.config(), "/h/Library/Application Support/com.example.notes")
    assert_equal(dirs.data(), "/h/Library/Application Support/com.example.notes")
    assert_equal(dirs.cache(), "/h/Library/Caches/com.example.notes")
    assert_equal(dirs.state(), "/h/Library/Application Support/com.example.notes")
    assert_equal(dirs.logs(), "/h/Library/Logs/com.example.notes")
    assert_equal(dirs.downloads().value(), "/h/Downloads")
    assert_equal(dirs.home().value(), "/h")
    assert_equal(config_base(_env(["HOME"], ["/h"])).value(), "/h/Library/Application Support")


def test_android_dir_store_round_trips_independent_slots() raises:
    var dirs = AndroidDirs()
    assert_true(not dirs.files())
    assert_true(not dirs.cache())
    assert_true(not dirs.home())
    assert_false(dirs.is_set())
    assert_true(dirs.set_files(Optional[String](_ABS_FILES)))
    assert_true(dirs.set_cache(Optional[String](_ABS_CACHE)))
    assert_true(dirs.set_home(Optional[String]("/data/user/0/com.example")))
    assert_equal(dirs.files().value(), _ABS_FILES)
    assert_equal(dirs.cache().value(), _ABS_CACHE)
    assert_equal(dirs.home().value(), "/data/user/0/com.example")
    var app = dirs.app("com.example.notes").value()
    assert_equal(app.data(), _ABS_FILES + "/data/com.example.notes")
    assert_equal(app.cache(), _ABS_CACHE + "/com.example.notes")


def test_android_dir_store_validates_atomic_updates_and_fills_unset_slots() raises:
    var dirs = AndroidDirs()
    assert_false(dirs.set_files(Optional[String]("relative/files")))
    assert_false(dirs.set_cache(Optional[String](String("/cache\u0000bad"))))
    assert_true(dirs.set_files(Optional[String](_ABS_FILES)))

    # The host bootstrap fills missing slots independently and returns only a newly installed cache.
    assert_equal(
        dirs.set_if_unset(
            Optional[String]("/ignored/files"),
            Optional[String](_ABS_CACHE),
            Optional[String]("/data/user/0/com.example"),
        ).value(),
        _ABS_CACHE,
    )
    assert_equal(dirs.files().value(), _ABS_FILES)
    assert_equal(dirs.cache().value(), _ABS_CACHE)
    assert_equal(dirs.home().value(), "/data/user/0/com.example")
    assert_true(not dirs.set_if_unset(Optional[String]("/other/files"), Optional[String]("/other/cache"), None))
    assert_equal(dirs.files().value(), _ABS_FILES)
    assert_equal(dirs.cache().value(), _ABS_CACHE)

    # set_dirs is transactional: one invalid field leaves every stored slot untouched.
    assert_false(dirs.set_dirs(Optional[String]("relative"), Optional[String]("/new/cache"), None))
    assert_equal(dirs.files().value(), _ABS_FILES)
    assert_equal(dirs.cache().value(), _ABS_CACHE)
    assert_true(dirs.set_dirs(Optional[String]("/new/files"), Optional[String]("/new/cache"), None))
    assert_equal(dirs.files().value(), "/new/files")
    assert_equal(dirs.cache().value(), "/new/cache")
    assert_true(not dirs.home())
    dirs.clear()
    assert_false(dirs.is_set())
    assert_true(not dirs.files())
    assert_true(not dirs.cache())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
