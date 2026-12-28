# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/dev/fingerprint.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Selective Cargo fingerprint invalidation after manifest or config edits.

Deviations from Rust:
- `io::Error` kinds are not modelled: a removal that fails is simply not counted, which matches the
  Rust counting (NotFound and other errors are both uncounted).
- `remove_dir_all` is a small recursive walk over `std.os` (`listdir`, `remove`, `rmdir`) that does
  not follow symlinks, like the Rust one."""

from std.os import listdir, remove, rmdir
from std.os.path import exists, isdir, islink


def _split_both(s: String) -> List[String]:
    """Splits on '/' and '\\' keeping empty segments, like Rust `rsplit` with both separators."""
    var out = List[String]()
    var cur = String()
    for b in s.as_bytes():
        if b == 47 or b == 92:
            out.append(cur)
            cur = String()
        else:
            cur += String(chr(Int(b)))
    out.append(cur)
    return out^


def is_manifest_change(changed_keys: List[String]) -> Bool:
    """True if any changed mirror key is a Cargo manifest, lockfile, or Cargo config file."""
    for key in changed_keys:
        var parts = _split_both(key)
        var n = len(parts)
        var last = parts[n - 1]
        if last == "Cargo.toml" or last == "Cargo.lock":
            return True
        if (last == "config.toml" or last == "config") and n >= 2 and parts[n - 2] == ".cargo":
            return True
    return False


def _eq_crate_ident(a: String, b: String) -> Bool:
    var ab = a.as_bytes()
    var bb = b.as_bytes()
    if len(ab) != len(bb):
        return False
    for i in range(len(ab)):
        var x = Int(ab[i])
        var y = Int(bb[i])
        if x == 45:
            x = 95
        if y == 45:
            y = 95
        if x != y:
            return False
    return True


def should_bust_crate(crate_name: String, app_package: String) -> Bool:
    """True if `crate_name` is the app package itself or any `rune` / `rune-*` crate."""
    if _eq_crate_ident(crate_name, app_package):
        return True
    if not crate_name.startswith("rune"):
        return False
    var b = crate_name.as_bytes()
    if len(b) == 4:
        return True
    return b[4] == 95 or b[4] == 45


def remove_dir_all(path: String) raises:
    """Removes a file, a symlink, or a directory tree without following symlinks."""
    if islink(path) or not isdir(path):
        remove(path)
        return
    for name in listdir(path):
        remove_dir_all(path + "/" + name)
    rmdir(path)


def remove_dir_all_ok(path: String) -> Bool:
    try:
        remove_dir_all(path)
        return True
    except:
        return False


def _entry_is_dir(path: String) -> Bool:
    return isdir(path)


def _strip_hex_hash_suffix(dir_name: String) -> Optional[String]:
    """`prefix` of `prefix-<hex>` (split at the last '-'), or None."""
    var b = dir_name.as_bytes()
    var idx = -1
    for i in range(len(b)):
        if b[i] == 45:
            idx = i
    if idx <= 0 or idx == len(b) - 1:
        return Optional[String]()
    for i in range(idx + 1, len(b)):
        var c = Int(b[i])
        var hexd = (c >= 48 and c <= 57) or (c >= 97 and c <= 102) or (c >= 65 and c <= 70)
        if not hexd:
            return Optional[String]()
    return Optional[String](String(dir_name[byte=0:idx]))


def _is_legacy_build_script_unit(fp_dir: String) -> Bool:
    var names: List[String]
    try:
        names = listdir(fp_dir)
    except:
        return False
    var saw_any = False
    for name in names:
        saw_any = True
        var ok = name == "invoked.timestamp"
        if name.startswith("run-build-script") or name.startswith("build-script-") or name.startswith(
            "dep-build-script-"
        ):
            ok = True
        if not ok:
            return False
    return saw_any


def _clear_legacy_fingerprints(fp_root: String, app_package: String) -> Int:
    var names: List[String]
    try:
        names = listdir(fp_root)
    except:
        return 0
    var removed = 0
    for name in names:
        var pkg_opt = _strip_hex_hash_suffix(name)
        if not pkg_opt:
            continue
        var pkg = pkg_opt.value()
        var path = fp_root + "/" + name
        if not should_bust_crate(pkg, app_package) or not _entry_is_dir(path):
            continue
        if not _is_legacy_build_script_unit(path) and remove_dir_all_ok(path):
            removed += 1
    return removed


def _clear_build_dir_fingerprints(build_root: String, app_package: String) -> Int:
    var pkg_names: List[String]
    try:
        pkg_names = listdir(build_root)
    except:
        return 0
    var removed = 0
    for pkg in pkg_names:
        var pkg_path = build_root + "/" + pkg
        if not should_bust_crate(pkg, app_package) or not _entry_is_dir(pkg_path):
            continue
        var hash_names: List[String]
        try:
            hash_names = listdir(pkg_path)
        except:
            continue
        for hash_name in hash_names:
            var hash_path = pkg_path + "/" + hash_name
            if not _entry_is_dir(hash_path):
                continue
            # Build-script execution units carry a sibling `run` directory: keep those cached.
            if isdir(hash_path + "/run"):
                continue
            var probe = hash_path + "/fingerprint"
            if not exists(probe) and not islink(probe):
                continue
            if remove_dir_all_ok(probe):
                removed += 1
    return removed


def clear_manifest_fingerprints(target_dir: String, profile: String, app_package: String) -> Int:
    """Removes Cargo fingerprint entries for `app_package` and Rune crates under
    `<target_dir>/<profile>`, for both the legacy `.fingerprint/<pkg>-<hash>` layout and the
    `build/<pkg>/<hash>/fingerprint` layout. Returns the number of removed entries."""
    var profile_dir = target_dir + "/" + profile
    return _clear_legacy_fingerprints(profile_dir + "/.fingerprint", app_package) + _clear_build_dir_fingerprints(
        profile_dir + "/build", app_package
    )
