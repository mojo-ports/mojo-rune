# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/pins/entries.rs (and the DEP_TABLES / DepEntry / norm_url items of pins.rs)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Collects the git and path dependency entries a manifest declares.

Deviations from Rust:
- `DEP_TABLES` is `dep_tables()` (a `List[String]`), not a `const` slice.
- `norm_url` and `DepEntry` live here rather than in pins/mod.mojo: pins/lock.mojo imports `norm_url`, and
  pins/mod.mojo imports both modules, so a leaf module avoids an import cycle.
- `Option<&str>` and `Option<String>` are `Optional[String]`; `Vec<DepEntry>` is `List[DepEntry]`.
- Rust `str::trim` is ASCII-whitespace trim.
- Rust BTreeMap-free iteration: tables are walked by index over `Value.keys` / `Value.items`, in document order.
"""

from rune_toml.toml_edit import DocumentMut
from rune_toml.toml_value import Value


def dep_tables() -> List[String]:
    """Rust `DEP_TABLES`: the dependency tables a manifest (or a `[target.<cfg>]` table) can hold."""
    var out = List[String]()
    out.append("dependencies")
    out.append("dev-dependencies")
    out.append("build-dependencies")
    return out^


struct DepEntry(Copyable, Movable):
    """Rust `DepEntry`: one git or path dependency (or patch) line of a manifest."""

    var where_key: String
    var crate_name: String
    var git_url: Optional[String]
    var rev: Optional[String]
    var is_path: Bool

    def __init__(
        out self,
        var where_key: String,
        var crate_name: String,
        var git_url: Optional[String],
        var rev: Optional[String],
        is_path: Bool,
    ):
        self.where_key = where_key^
        self.crate_name = crate_name^
        self.git_url = git_url^
        self.rev = rev^
        self.is_path = is_path


def _is_ws(b: UInt8) -> Bool:
    return b == 32 or (b >= 9 and b <= 13)


def _trim_ws(s: String) -> String:
    """Rust `str::trim` for ASCII whitespace."""
    var bytes = s.as_bytes()
    var start = 0
    var end = len(bytes)
    while start < end and _is_ws(bytes[start]):
        start += 1
    while end > start and _is_ws(bytes[end - 1]):
        end -= 1
    return String(s[byte=start:end])


def norm_url(url: String) -> String:
    """Rust `norm_url`: trims, drops trailing `/` and a trailing `.git`."""
    var trimmed = _trim_ws(url)
    var n = trimmed.byte_length()
    var end = n
    var bytes = trimmed.as_bytes()
    while end > 0 and bytes[end - 1] == 47:
        end -= 1
    var base = String(trimmed[byte=0:end])
    if base.byte_length() >= 4 and base.endswith(".git"):
        return String(base[byte=0 : base.byte_length() - 4])
    return base


def _push_table_entries(mut entries: List[DepEntry], where_key: String, tbl: Value):
    """Rust `push_table_entries`: one entry per table item that is a git or path dependency."""
    for i in range(len(tbl.keys)):
        var key = tbl.keys[i]
        var item = tbl.items[i].copy()
        if not item.is_table():
            continue
        var crate_name = key
        var package = item.get("package")
        if package:
            var pkg_name = package.value().as_str()
            if pkg_name:
                crate_name = pkg_name.value()
        var git_url = Optional[String]()
        var git = item.get("git")
        if git:
            var git_str = git.value().as_str()
            if git_str:
                git_url = Optional[String](norm_url(git_str.value()))
        var rev = Optional[String]()
        var rev_item = item.get("rev")
        if rev_item:
            rev = rev_item.value().as_str()
        var is_path = False
        var path_item = item.get("path")
        if path_item:
            is_path = path_item.value().as_str().__bool__()
        if git_url or is_path:
            entries.append(DepEntry(where_key, crate_name, git_url^, rev^, is_path))


def collect_dep_entries(doc: DocumentMut) -> List[DepEntry]:
    """Rust `collect_dep_entries`: git and path dependencies, workspace dependencies, target-specific
    dependencies and `[patch.<source>]` tables, in document order."""
    var entries = List[DepEntry]()
    for table_name in dep_tables():
        var tbl = doc.get_key(table_name)
        if tbl and tbl.value().is_table():
            _push_table_entries(entries, table_name, tbl.value())
    var ws_deps = doc.get(["workspace", "dependencies"])
    if ws_deps and ws_deps.value().is_table():
        _push_table_entries(entries, "workspace.dependencies", ws_deps.value())
    var targets = doc.get_key("target")
    if targets and targets.value().is_table():
        var targets_v = targets.value().copy()
        for c in range(len(targets_v.keys)):
            var cfg = targets_v.keys[c]
            var item = targets_v.items[c].copy()
            for dep_table in dep_tables():
                var tbl = item.get(dep_table)
                if tbl and tbl.value().is_table():
                    _push_table_entries(
                        entries, "target." + cfg + "." + dep_table, tbl.value()
                    )
    var patches = doc.get_key("patch")
    if patches and patches.value().is_table():
        var patches_v = patches.value().copy()
        for p in range(len(patches_v.keys)):
            var source = patches_v.keys[p]
            var item = patches_v.items[p].copy()
            if item.is_table():
                _push_table_entries(entries, "patch." + source, item)
    return entries^
