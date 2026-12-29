# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/pins/lock.rs (plus rev_matches and toml_err from pins.rs)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`Cargo.lock` checks for `rune check`: Rune commit agreement, `[patch.crates-io]` leaks, and
`wasm-bindgen` CLI alignment.

Deviations from Rust:
- `rev_matches` and `toml_err` are defined here (pins.rs owns them upstream). pins/mod.mojo imports them
  from this module, so `lock` never imports `pins`: that import would be a cycle.
- `BTreeMap<&str, Vec<&str>>` is `OrderedNames`, a list of (key, values) kept sorted by key; `BTreeSet<T>`
  is a sorted, de-duplicated `List[String]` (`_sorted_unique`). Iteration order therefore matches Rust.
- Errors are `raises Error` with the Rust `String` message (the caller maps them to CliError).
- `&str` slices of the lockfile are owned `String`s.
"""

from rune_toml.toml_parser import parse as toml_parse
from rune_toml.toml_value import Value
from rune_cli.pins.entries import norm_url


def toml_err(what: String, err: String) -> String:
    """Rust `toml_err`: `invalid <what> TOML: <err>`."""
    return "invalid " + what + " TOML: " + err


def _find(s: String, sub: String) -> Int:
    """`str::find` returning -1 when absent (Mojo's `find` returns Optional[Int])."""
    var r = s.find(sub)
    if r:
        return r.value()
    return -1


def _ascii_lower(s: String) -> String:
    var out = List[UInt8]()
    for b in s.as_bytes():
        if b >= 65 and b <= 90:
            out.append(b + 32)
        else:
            out.append(b)
    return String(unsafe_from_utf8=Span(out))


def rev_matches(rev: String, commit: String) -> Bool:
    """Whether manifest `rev` (full, or abbreviated to at least 7 digits) names `commit`, ignoring case."""
    var rev_l = _ascii_lower(rev)
    var commit_l = _ascii_lower(commit)
    if rev_l == commit_l:
        return True
    var n = rev.byte_length()
    if n >= 7 and n <= commit.byte_length():
        return String(commit_l[byte=0:n]) == rev_l
    return False


def _sort_strings(mut items: List[String]):
    """Insertion sort (byte order), small lists only."""
    for i in range(1, len(items)):
        var j = i
        while j > 0 and items[j] < items[j - 1]:
            var tmp = items[j]
            items[j] = items[j - 1]
            items[j - 1] = tmp
            j -= 1


def _sorted_unique(items: List[String]) -> List[String]:
    """Rust `BTreeSet<String>` built from `items`: sorted, de-duplicated."""
    var out = items.copy()
    _sort_strings(out)
    var dedup = List[String]()
    for s in out:
        if len(dedup) == 0 or dedup[len(dedup) - 1] != s:
            dedup.append(s)
    return dedup^


def _contains(items: List[String], s: String) -> Bool:
    for x in items:
        if x == s:
            return True
    return False


def _csv(items: List[String]) -> String:
    """Rust `Csv`: items joined with `, `."""
    var out = String()
    for i in range(len(items)):
        if i > 0:
            out += ", "
        out += items[i]
    return out


struct OrderedNames(Copyable, Movable):
    """Rust `BTreeMap<&str, Vec<&str>>`: values per key, keys kept in sorted order."""

    var keys: List[String]
    var vals: List[List[String]]

    def __init__(out self):
        self.keys = List[String]()
        self.vals = List[List[String]]()

    def push(mut self, key: String, value: String):
        """Rust `entry(key).or_default().push(value)`."""
        var i = 0
        while i < len(self.keys) and self.keys[i] < key:
            i += 1
        if i < len(self.keys) and self.keys[i] == key:
            self.vals[i].append(value)
            return
        self.keys.insert(i, key)
        var fresh = List[String]()
        fresh.append(value)
        self.vals.insert(i, fresh^)

    def get(self, key: String) -> List[String]:
        """Rust `map.get(key).map_or(&[][..], Vec::as_slice)`: empty when absent."""
        for i in range(len(self.keys)):
            if self.keys[i] == key:
                return self.vals[i].copy()
        return List[String]()


struct LockedPatchSources(Copyable, Movable):
    var registry: OrderedNames
    var patched: OrderedNames
    var unused: OrderedNames

    def __init__(out self):
        self.registry = OrderedNames()
        self.patched = OrderedNames()
        self.unused = OrderedNames()


struct UnusedPatchLeak(Copyable, Movable):
    """Rust `UnusedPatchLeak`: a required-patch crate locked from crates.io beside an unused patch."""

    var name: String
    var registry_versions: List[String]
    var patch_version: String

    def __init__(out self, var name: String, var registry_versions: List[String], var patch_version: String):
        self.name = name^
        self.registry_versions = registry_versions^
        self.patch_version = patch_version^


def _is_crates_io_source(source: String) -> Bool:
    """Rust `is_crates_io_source`: a crates.io registry source (trailing `/` ignored)."""
    var n = source.byte_length()
    var end = n
    var bytes = source.as_bytes()
    while end > 0 and bytes[end - 1] == 47:
        end -= 1
    var trimmed = String(source[byte=0:end])
    return (
        trimmed == "registry+https://github.com/rust-lang/crates.io-index"
        or trimmed == "sparse+https://index.crates.io"
    )


def _git_source_base_url(source: String) -> Optional[String]:
    """Rust `git_source_base_url`: the normalized repository URL of a `git+...` lockfile source."""
    if not source.startswith("git+"):
        return None
    var rest = String(source[byte=4:])
    var url_part = rest
    var hash = _find(rest, "#")
    if hash >= 0:
        url_part = String(rest[byte=0:hash])
    var base_url = url_part
    var q = _find(url_part, "?")
    if q >= 0:
        base_url = String(url_part[byte=0:q])
    return Optional[String](norm_url(base_url))


def _is_rune_patch_source(source: String, urls: List[String]) -> Bool:
    """Rust `is_rune_patch_source`: empty (a local path patch) or Rune's configured git URL."""
    if source.byte_length() == 0:
        return True
    var base = _git_source_base_url(source)
    if base:
        return _contains(urls, base.value())
    return False


def _semver_compat_key(version: String) -> Optional[Tuple[UInt64, UInt64, UInt64]]:
    """Rust `semver_compat_key`: the cargo caret key of an `x.y.z` version (u64 parts), None when malformed."""
    var core = version
    var cut = -1
    var bytes = version.as_bytes()
    for i in range(len(bytes)):
        if bytes[i] == 45 or bytes[i] == 43:
            cut = i
            break
    if cut >= 0:
        core = String(version[byte=0:cut])
    var parts = core.split(".")
    if len(parts) != 3:
        return None
    var nums = List[UInt64]()
    for part in parts:
        var v = _parse_semver_part(String(part))
        if not v:
            return None
        nums.append(v.value())
    var major = nums[0]
    var minor = nums[1]
    var patch = nums[2]
    var zero = UInt64(0)
    if major > zero:
        return Optional[Tuple[UInt64, UInt64, UInt64]]((major, zero, zero))
    if minor > zero:
        return Optional[Tuple[UInt64, UInt64, UInt64]]((zero, minor, zero))
    return Optional[Tuple[UInt64, UInt64, UInt64]]((zero, zero, patch))


def _parse_semver_part(part: String) -> Optional[UInt64]:
    """Rust `parse_semver_part`: digits only, no leading zero unless the part is `0`, and it must fit u64."""
    var bytes = part.as_bytes()
    var n = len(bytes)
    if n == 0 or (n > 1 and bytes[0] == 48):
        return None
    var v = UInt64(0)
    var max_u64 = UInt64(18446744073709551615)
    for b in bytes:
        if b < 48 or b > 57:
            return None
        var d = UInt64(b - 48)
        if v > (max_u64 - d) // 10:
            return None
        v = v * 10 + d
    return Optional[UInt64](v)


def _semver_compatible(a: String, b: String) -> Bool:
    """Rust `semver_compatible`: cargo's caret rule; unparsable versions count as compatible."""
    var ka = _semver_compat_key(a)
    var kb = _semver_compat_key(b)
    if ka and kb:
        return ka.value() == kb.value()
    return True


def _registry_leaks(registry: List[String], patched: Optional[List[String]]) -> List[String]:
    """Rust `registry_leaks`: crates.io versions that a patch should have replaced."""
    var out = List[String]()
    for version in registry:
        if not patched:
            out.append(version)
            continue
        for p in patched.value():
            if _semver_compatible(version, p):
                out.append(version)
                break
    return out^


def _collect_unused_patches(
    doc: Value, urls: List[String], required: List[String], mut unused: OrderedNames
):
    var entries = doc.get_path(["patch", "unused"])
    if not entries or not entries.value().is_array():
        return
    var arr = entries.value().copy()
    for j in range(len(arr.items)):
        var entry = arr.items[j].copy()
        if not entry.is_table():
            continue
        var name = _str_or_empty(entry, "name")
        var version = _str_or_empty(entry, "version")
        var source = _str_or_empty(entry, "source")
        if name.byte_length() > 0 and _contains(required, name) and _is_rune_patch_source(source, urls):
            unused.push(name, version)


def _str_or_empty(item: Value, key: String) -> String:
    var v = item.get(key)
    if v:
        var s = v.value().as_str()
        if s:
            return s.value()
    return String()


def _collect_locked_patch_sources(
    doc: Value, urls: List[String], required: List[String]
) -> LockedPatchSources:
    var sources = LockedPatchSources()
    var packages = doc.get("package")
    if packages and packages.value().is_array():
        var arr = packages.value().copy()
        for j in range(len(arr.items)):
            var pkg = arr.items[j].copy()
            if not pkg.is_table():
                continue
            var name = _str_or_empty(pkg, "name")
            if name.byte_length() == 0 or not _contains(required, name):
                continue
            var source = _str_or_empty(pkg, "source")
            var version = _str_or_empty(pkg, "version")
            if _is_crates_io_source(source):
                sources.registry.push(name, version)
            elif _is_rune_patch_source(source, urls):
                sources.patched.push(name, version)
    _collect_unused_patches(doc, urls, required, sources.unused)
    return sources^


def find_unused_patch_leaks(
    lock_text: String, urls: List[String], required: List[String]
) raises Error -> List[UnusedPatchLeak]:
    """Rust `find_unused_patch_leaks`: required-patch crates still locked from crates.io beside an
    unused, semver-compatible Rune patch entry. Raises when the choice is ambiguous."""
    var leaks = List[UnusedPatchLeak]()
    if len(required) == 0:
        return leaks^
    var doc: Value
    try:
        doc = toml_parse(lock_text)
    except e:
        raise Error(toml_err("Cargo.lock", String(e)))
    var sources = _collect_locked_patch_sources(doc, urls, required)
    for idx in range(len(sources.registry.keys)):
        var name = sources.registry.keys[idx]
        var versions = sources.registry.vals[idx].copy()
        var unused = sources.unused.get(name)
        if len(unused) == 0:
            continue
        var has_unversioned = False
        var nonempty = List[String]()
        for v in unused:
            if v.byte_length() == 0:
                has_unversioned = True
            else:
                nonempty.append(v)
        var unique_unused = _sorted_unique(nonempty)
        if has_unversioned:
            raise Error(
                "Cargo.lock: "
                + name
                + " "
                + _csv(versions)
                + " resolves from crates.io beside an unused [patch.crates-io] entry without a version;"
                + " cannot pick a `--precise` target automatically"
            )
        var leaked = _registry_leaks(versions, Optional[List[String]](unique_unused.copy()))
        if len(leaked) == 0:
            continue
        if len(unique_unused) != 1:
            raise Error(
                "Cargo.lock: "
                + name
                + " "
                + _csv(leaked)
                + " resolves from crates.io beside multiple unused [patch.crates-io] versions ("
                + _csv(unique_unused)
                + "); run `cargo update -p "
                + name
                + "@<ver> --precise <patched>` by hand to pick the intended version"
            )
        var patch_version = unique_unused[0]
        var registry_versions = List[String]()
        for v in leaked:
            if v.byte_length() > 0:
                registry_versions.append(v)
        registry_versions = _sorted_unique(registry_versions)
        if len(registry_versions) > 0:
            leaks.append(UnusedPatchLeak(name, registry_versions^, patch_version))
    return leaks^


def check_lock(
    lock_text: String,
    urls: List[String],
    revs: List[String],
    required: List[String],
    wasm_bindgen_cli: Optional[String],
) raises Error -> List[String]:
    """Rust `check_lock`: the `Cargo.lock` problems for a manifest's Rune pins (empty when clean)."""
    var doc: Value
    try:
        doc = toml_parse(lock_text)
    except e:
        raise Error(toml_err("Cargo.lock", String(e)))
    var problems = List[String]()
    var commits = OrderedNames()
    var wasm_versions = List[String]()

    var packages = doc.get("package")
    if packages and packages.value().is_array():
        var arr = packages.value().copy()
        for j in range(len(arr.items)):
            var pkg = arr.items[j].copy()
            if not pkg.is_table():
                continue
            var name = _str_or_empty(pkg, "name")
            if name == "wasm-bindgen":
                var ver = pkg.get("version")
                if ver and ver.value().as_str():
                    wasm_versions.append(ver.value().as_str().value())
            var source = _str_or_empty(pkg, "source")
            if source.startswith("git+"):
                var rest = String(source[byte=4:])
                var hash = _find(rest, "#")
                if hash >= 0:
                    var url_part = String(rest[byte=0:hash])
                    var commit = String(rest[byte=hash + 1 :])
                    var base_url = url_part
                    var q = _find(url_part, "?")
                    if q >= 0:
                        base_url = String(url_part[byte=0:q])
                    if _contains(urls, norm_url(base_url)):
                        commits.push(commit, name)

    var sources = _collect_locked_patch_sources(doc, urls, required)
    for idx in range(len(sources.registry.keys)):
        var name = sources.registry.keys[idx]
        var versions = sources.registry.vals[idx].copy()
        var patched = sources.patched.get(name)
        var unused = sources.unused.get(name)
        var known = List[String]()
        for p in patched:
            known.append(p)
        for u in unused:
            known.append(u)
        var leaked: List[String]
        if len(known) == 0:
            leaked = _registry_leaks(versions, None)
        else:
            leaked = _registry_leaks(versions, Optional[List[String]](known^))
        if len(leaked) == 0:
            continue
        var has_unversioned = False
        var nonempty = List[String]()
        for v in unused:
            if v.byte_length() == 0:
                has_unversioned = True
            else:
                nonempty.append(v)
        var unique_unused = _sorted_unique(nonempty)
        var single_unused = Optional[String]()
        if not has_unversioned and len(unique_unused) == 1:
            single_unused = Optional[String](unique_unused[0])
        var handled = False
        if single_unused:
            var ver_to = single_unused.value()
            var all_compat = True
            for vf in leaked:
                if not _semver_compatible(vf, ver_to):
                    all_compat = False
            if all_compat:
                handled = True
                if len(leaked) == 1 and leaked[0].byte_length() > 0:
                    var ver_from = leaked[0]
                    problems.append(
                        "Cargo.lock: "
                        + name
                        + " "
                        + ver_from
                        + " resolves from crates.io, not its [patch.crates-io] entry; run `cargo update -p "
                        + name
                        + "@"
                        + ver_from
                        + " --precise "
                        + ver_to
                        + "` (or `rune pins sync`) to pin the lockfile to the patched version"
                    )
                else:
                    problems.append(
                        "Cargo.lock: "
                        + name
                        + " "
                        + _csv(leaked)
                        + " resolves from crates.io, not its [patch.crates-io] entry; run `cargo update -p "
                        + name
                        + " --precise "
                        + ver_to
                        + "` (or `rune pins sync`) to pin the lockfile to the patched version"
                    )
        if not handled:
            problems.append(
                "Cargo.lock: "
                + name
                + " "
                + _csv(leaked)
                + " resolves from crates.io, not its [patch.crates-io] entry; check that entry's git URL and rev, then run `rune pins sync`"
            )

    if len(commits.keys) == 0:
        problems.append("Cargo.lock: no package from the Rune git URL; run `cargo update -p rune`")
    elif len(commits.keys) > 1:
        problems.append("Cargo.lock: Rune's crates resolve to more than one commit (two copies of Rune):")
        for c in range(len(commits.keys)):
            var names = commits.vals[c].copy()
            _sort_strings(names)
            problems.append("  " + commits.keys[c] + ": " + _csv(names))

    if len(revs) > 0:
        for commit in commits.keys:
            var matched = False
            for rev in revs:
                if rev_matches(rev, commit):
                    matched = True
            if not matched:
                problems.append(
                    "Cargo.lock: Rune is locked at "
                    + commit
                    + ", not the manifest's rev; run `cargo update -p rune`"
                )

    if wasm_bindgen_cli:
        var expected_cli = wasm_bindgen_cli.value()
        var wasm_unique = _sorted_unique(wasm_versions)
        if len(wasm_unique) == 0:
            problems.append(
                "Cargo.lock: no wasm-bindgen package to compare with --wasm-bindgen-cli"
            )
        elif len(wasm_unique) != 1 or wasm_unique[0] != expected_cli:
            problems.append(
                "wasm-bindgen: Cargo.lock has "
                + _csv(wasm_unique)
                + ", the CLI pin is "
                + expected_cli
                + "; make them match"
            )
    return problems^
