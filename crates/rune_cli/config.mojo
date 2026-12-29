# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/config.rs (manifest discovery and rune.toml / [package.metadata.rune.dev] loading)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Manifest discovery and `rune.toml` / `[package.metadata.rune.dev]` configuration loading.

Deviations from Rust:
- `PathBuf` / `&Path` are `String`. `Path::pop`, `join` and `is_absolute` are `_pop`, `_join` and `_is_absolute` on strings.
- `Result<T, CliError>` is `raises CliError -> T`. `error_fmt(format_args!(..))` is `CliError.new(message)`
  inline: args/mod.rs's `error_fmt` is not ported yet (part 144.2 owns the CliError helpers).
- `DevMode::parse` is `dev_mode_parse` from args/mod.mojo; its `Error` is rewrapped as `CliError`.
- `fs::canonicalize` is `realpath`; on failure the path is kept, as in Rust.
- `strip_windows_verbatim` is the identity: the verbatim path prefix only exists on Windows.
- Environment values: an unset or empty variable is `None` (Rust `var_os(..).filter(non-empty)`).
- Tests in tests/test_config.mojo. The golden diff under golden/config/ is deferred (no driver yet).
"""

from std.os import getenv
from std.os.path import exists, isfile, isdir, realpath
from std.pathlib import Path
from std.sys.info import num_logical_cores

from rune_toml.toml_edit import DocumentMut
from rune_toml.toml_value import Value
from rune_cli.lib import CliError
from rune_cli.args.mod import DevArgs, DevMode, dev_mode_parse


comptime DEFAULT_PORT: UInt16 = 18745


def default_patch_globs() -> List[String]:
    """Rust `default_patch_globs`."""
    var out = List[String]()
    out.append("src/view.rs")
    out.append("src/ui/**/*.rs")
    out.append("src/main.rs")
    return out^


struct FileDevConfig(Copyable, Movable):
    """Rust `FileDevConfig`: every field optional, as read from one `[dev]` table."""

    var patch: Optional[List[String]]
    var features: Optional[List[String]]
    var bin: Optional[String]
    var package: Optional[String]
    var port: Optional[UInt16]
    var mode: Optional[DevMode]
    var interactive: Optional[Bool]

    def __init__(out self):
        self.patch = None
        self.features = None
        self.bin = None
        self.package = None
        self.port = None
        self.mode = None
        self.interactive = None


@fieldwise_init
struct CrateMeta(Copyable, Movable):
    var manifest_path: String
    var crate_dir: String
    var workspace_root: String
    var package_name: String
    var package_version: Optional[String]
    var has_hot_feature: Bool
    var has_hot_profile: Bool
    var metadata_dev: FileDevConfig

    def package_spec(self) -> String:
        """Rust `CrateMeta::package_spec`: `name@version`, or `name` without a non-empty version."""
        if self.package_version:
            var ver = self.package_version.value()
            if ver.byte_length() > 0:
                return self.package_name + "@" + ver
        return self.package_name


struct ResolvedDevConfig(Copyable, Movable):
    var meta: CrateMeta
    var config_source: Optional[String]
    var package: String
    var bin: Optional[String]
    var features: List[String]
    var patch: List[String]
    var port: UInt16
    var mode: DevMode
    var interactive: Optional[Bool]
    var jobs: Int
    var target_dir: Optional[String]
    var app_args: List[String]


def _error(message: String) -> CliError:
    """Rust `error_fmt`: a CliError with exit code 1."""
    return CliError.new(message)


def _is_absolute(path: String) -> Bool:
    return path.byte_length() > 0 and path.as_bytes()[0] == 47


def _join(base: String, rel: String) -> String:
    """Rust `Path::join`: an absolute `rel` replaces `base`."""
    if _is_absolute(rel) or base.byte_length() == 0:
        return rel
    if base.as_bytes()[base.byte_length() - 1] == 47:
        return base + rel
    return base + "/" + rel


def _pop(mut path: String) -> Bool:
    """Rust `PathBuf::pop`: drops the last component; False when there is no parent."""
    var bytes = path.as_bytes()
    var n = len(bytes)
    if n == 0:
        return False
    if n == 1 and bytes[0] == 47:
        return False
    # Ignore trailing separators (other than a lone root).
    var end = n
    while end > 1 and bytes[end - 1] == 47:
        end -= 1
    var cut = -1
    var i = end - 1
    while i >= 0:
        if bytes[i] == 47:
            cut = i
            break
        i -= 1
    if cut < 0:
        path = String("")
        return True
    if cut == 0:
        path = String("/")
    else:
        var head = String(path[byte=0:cut])
        path = head^
    return True


def _canonical_or_self(path: String) -> String:
    """Rust `canonical_or_self`: realpath, or the input when canonicalization fails."""
    try:
        return realpath(path)
    except:
        return path


def _read_text(path: String) raises CliError -> String:
    try:
        return Path(path).read_text()
    except e:
        raise _error("failed to read " + path + ": " + String(e))


def parse_toml(text: String, path: String) raises CliError -> DocumentMut:
    """Rust `parse_toml`."""
    try:
        return DocumentMut.parse(text)
    except e:
        raise _error("invalid TOML in " + path + ": " + String(e))


def _invalid_field(path: String, key: String, rule: String) -> CliError:
    """Rust `invalid_field`: error for a mistyped `[dev]` field."""
    return _error(path + ": `" + key + "` " + rule)


def find_manifest(explicit: Optional[String], start_dir: String) raises CliError -> String:
    """Locates `Cargo.toml` from an explicit `--manifest-path` or by walking up from `start_dir`."""
    if explicit:
        var resolved = _join(start_dir, explicit.value())
        if not isfile(resolved):
            raise _error("manifest not found: " + resolved)
        return _canonical_or_self(resolved)

    var dir = start_dir
    while True:
        var candidate = _join(dir, "Cargo.toml")
        if isfile(candidate):
            return _canonical_or_self(candidate)
        if not _pop(dir):
            raise _error(
                "could not find Cargo.toml in " + start_dir
                + " or any parent directory (pass --manifest-path)"
            )


def find_workspace_root(crate_dir: String) raises CliError -> String:
    """Finds the enclosing workspace root for `crate_dir`, or `crate_dir` itself if standalone."""
    var manifest_path = _join(crate_dir, "Cargo.toml")
    var text = _read_text(manifest_path)
    var doc = parse_toml(text, manifest_path)

    var explicit = doc.get(["package", "workspace"])
    if explicit:
        var s = explicit.value().as_str()
        if s:
            return _canonical_or_self(_join(crate_dir, s.value()))

    if doc.get_key("workspace"):
        return _canonical_or_self(crate_dir)

    var dir = crate_dir
    while _pop(dir):
        var candidate = _join(dir, "Cargo.toml")
        if isfile(candidate):
            try:
                var cdoc = DocumentMut.parse(Path(candidate).read_text())
                if cdoc.get_key("workspace"):
                    return _canonical_or_self(dir)
            except:
                pass
    return _canonical_or_self(crate_dir)


def _resolve_version(package: Value, ws_doc: DocumentMut) -> Optional[String]:
    """Rust `resolve_version`: a literal version, or `version.workspace = true`."""
    var ver_item = package.get("version")
    if not ver_item:
        return None
    var item = ver_item.value().copy()
    var s = item.as_str()
    if s:
        return s.value()
    var ws = item.get("workspace")
    if ws:
        var wb = ws.value().as_bool()
        if wb and wb.value():
            var v = ws_doc.get(["workspace", "package", "version"])
            if v:
                return v.value().as_str()
    return None


def _parse_string_array(item: Value, key: String, path: String) raises CliError -> List[String]:
    if not item.is_array():
        raise _invalid_field(path, key, "must be an array of strings")
    var values = List[String]()
    for i in range(item.len()):
        var elem = item.index(i)
        var s: Optional[String] = None
        if elem:
            s = elem.value().as_str()
        if not s:
            raise _error(path + ": every entry in `" + key + "` must be a string")
        values.append(s.value())
    return values^


def _parse_dev_table(table: Value, path: String) raises CliError -> FileDevConfig:
    """Rust `parse_dev_table`: reads the optional fields of a `[dev]` table, validating each."""
    var cfg = FileDevConfig()

    var patch = table.get("patch")
    if patch:
        cfg.patch = _parse_string_array(patch.value(), "patch", path)

    var features = table.get("features")
    if features:
        cfg.features = _parse_string_array(features.value(), "features", path)

    var bin = table.get("bin")
    if bin:
        var s = bin.value().as_str()
        if not s:
            raise _invalid_field(path, "bin", "must be a string")
        cfg.bin = s.value()

    var package = table.get("package")
    if package:
        var s = package.value().as_str()
        if not s:
            raise _invalid_field(path, "package", "must be a string")
        cfg.package = s.value()

    var port = table.get("port")
    if port:
        var n = port.value().as_integer()
        if not n:
            raise _invalid_field(path, "port", "must be an integer")
        var p = n.value()
        if p < 1 or p > 65535:
            raise _invalid_field(path, "port", "must be between 1 and 65535")
        cfg.port = UInt16(p)

    var mode = table.get("mode")
    if mode:
        var s = mode.value().as_str()
        if not s:
            raise _invalid_field(path, "mode", "must be a string")
        try:
            cfg.mode = dev_mode_parse(s.value())
        except e:
            raise _error(String(e))

    var interactive = table.get("interactive")
    if interactive:
        var b = interactive.value().as_bool()
        if not b:
            raise _invalid_field(path, "interactive", "must be a boolean")
        cfg.interactive = b.value()

    return cfg^


def load_crate_meta(manifest_path_in: String) raises CliError -> CrateMeta:
    """Reads crate and workspace metadata from `manifest_path`."""
    var manifest_path = _canonical_or_self(manifest_path_in)
    var crate_dir = manifest_path
    if not _pop(crate_dir):
        raise _error("manifest path has no parent directory")

    var text = _read_text(manifest_path)
    var doc = parse_toml(text, manifest_path)

    var package_opt = doc.get_key("package")
    if not package_opt or not package_opt.value().is_table():
        raise _error(
            manifest_path
            + " has no [package] table (pass --manifest-path to an app crate's Cargo.toml)"
        )
    var package = package_opt.value().copy()

    var name_opt = package.get("name")
    var package_name = name_opt.value().as_str() if name_opt else None
    if not package_name:
        raise _error(manifest_path + " is missing [package].name")

    var workspace_root = find_workspace_root(crate_dir)
    var ws_manifest = _join(workspace_root, "Cargo.toml")
    # Rust: ws_doc is None when the workspace manifest is this manifest or unreadable/unparsable.
    var profile_doc = doc.copy()
    if ws_manifest != manifest_path:
        try:
            profile_doc = DocumentMut.parse(Path(ws_manifest).read_text())
        except:
            profile_doc = doc.copy()
    var package_version = _resolve_version(package, profile_doc)

    var has_hot_feature = False
    var features_opt = doc.get_key("features")
    if features_opt:
        has_hot_feature = features_opt.value().contains_key("hot")

    var has_hot_profile = False
    var prof_opt = profile_doc.get_key("profile")
    if prof_opt:
        has_hot_profile = prof_opt.value().contains_key("rune-hot")

    var metadata_dev = FileDevConfig()
    var dev_opt = package.get_path(["metadata", "rune", "dev"])
    if dev_opt and dev_opt.value().is_table():
        metadata_dev = _parse_dev_table(dev_opt.value(), manifest_path)

    return CrateMeta(
        manifest_path,
        crate_dir,
        workspace_root,
        package_name.value(),
        package_version,
        has_hot_feature,
        has_hot_profile,
        metadata_dev^,
    )


def _read_optional_toml_file(path: String) raises CliError -> Optional[String]:
    """Rust `read_optional_toml_file`: None when the path is missing or a directory."""
    if not exists(path) or isdir(path):
        return None
    return _read_text(path)


def load_rune_toml(
    crate_dir: String, workspace_root: String
) raises CliError -> Optional[Tuple[String, FileDevConfig]]:
    """Loads `rune.toml` beside the crate manifest, falling back to the workspace root."""
    var crate_cfg = _join(crate_dir, "rune.toml")
    var found_path: String
    var found_text: String
    var crate_text = _read_optional_toml_file(crate_cfg)
    if crate_text:
        found_path = crate_cfg
        found_text = crate_text.value()
    elif workspace_root != crate_dir:
        var ws_cfg = _join(workspace_root, "rune.toml")
        var ws_text = _read_optional_toml_file(ws_cfg)
        if not ws_text:
            return None
        found_path = ws_cfg
        found_text = ws_text.value()
    else:
        return None

    var doc = parse_toml(found_text, found_path)
    var dev = FileDevConfig()
    var dev_opt = doc.get_key("dev")
    if dev_opt and dev_opt.value().is_table():
        dev = _parse_dev_table(dev_opt.value(), found_path)
    return Optional[Tuple[String, FileDevConfig]]((found_path, dev^))


def _env_opt(name: String) -> Optional[String]:
    """`env::var_os(name)` filtered to non-empty values."""
    var v = getenv(name, "")
    if v.byte_length() == 0:
        return None
    return v


def _parse_jobs(raw: Optional[String]) -> Optional[Int]:
    """Rust `raw.trim().parse::<usize>()` that also requires a value > 0."""
    if not raw:
        return None
    try:
        var n = Int(String(raw.value().strip()))
        if n > 0:
            return n
    except:
        pass
    return None


def default_jobs_from(rune_dev_jobs: Optional[String], cargo_build_jobs: Optional[String]) -> Int:
    """Rust `default_jobs_from`: the first valid positive env override, else the logical core count."""
    var first = _parse_jobs(rune_dev_jobs)
    if first:
        return first.value()
    var second = _parse_jobs(cargo_build_jobs)
    if second:
        return second.value()
    var cores = num_logical_cores()
    if cores > 0:
        return cores
    return 4


def default_jobs() -> Int:
    """Rust `default_jobs`: `RUNE_DEV_JOBS`, then `CARGO_BUILD_JOBS`, then the host's parallelism."""
    return default_jobs_from(_env_opt("RUNE_DEV_JOBS"), _env_opt("CARGO_BUILD_JOBS"))


def resolve_dev_config(args: DevArgs, cwd: String) raises CliError -> ResolvedDevConfig:
    """Resolves effective `rune dev` settings with precedence:
    built-in defaults < `Cargo.toml` metadata < `rune.toml` < CLI flags."""
    var manifest_path = find_manifest(args.manifest_path, cwd)
    var meta = load_crate_meta(manifest_path)
    var rune_toml = load_rune_toml(meta.crate_dir, meta.workspace_root)

    var merged = meta.metadata_dev.copy()
    var config_source: Optional[String] = None
    if rune_toml:
        var pair = rune_toml.value().copy()
        var path = pair[0]
        var file_cfg = pair[1].copy()
        if file_cfg.patch:
            merged.patch = file_cfg.patch
        if file_cfg.features:
            merged.features = file_cfg.features
        if file_cfg.bin:
            merged.bin = file_cfg.bin
        if file_cfg.package:
            merged.package = file_cfg.package
        if file_cfg.port:
            merged.port = file_cfg.port
        if file_cfg.mode:
            merged.mode = file_cfg.mode
        if file_cfg.interactive:
            merged.interactive = file_cfg.interactive
        config_source = path

    var package = meta.package_name
    if args.package:
        package = args.package.value()
    elif merged.package:
        package = merged.package.value()

    var bin: Optional[String] = None
    if args.bin:
        bin = args.bin.value()
    elif merged.bin:
        bin = merged.bin.value()

    var features = List[String]()
    if merged.features:
        features = merged.features.value().copy()
    for f in args.features:
        var seen = False
        for have in features:
            if have == f:
                seen = True
                break
        if not seen:
            features.append(f)

    var patch: List[String]
    if len(args.patch) > 0:
        patch = args.patch.copy()
    elif merged.patch:
        patch = merged.patch.value().copy()
    else:
        patch = default_patch_globs()

    var port: UInt16 = DEFAULT_PORT
    if args.port:
        port = args.port.value()
    elif merged.port:
        port = merged.port.value()

    var mode = DevMode.Auto
    if args.mode:
        mode = args.mode.value()
    elif merged.mode:
        mode = merged.mode.value()

    var interactive: Optional[Bool] = None
    if args.interactive:
        interactive = args.interactive.value()
    elif merged.interactive:
        interactive = merged.interactive.value()

    var jobs = default_jobs()
    if args.jobs:
        jobs = args.jobs.value()

    var target_dir: Optional[String] = None
    if args.target_dir:
        target_dir = args.target_dir.value()
    else:
        target_dir = _env_opt("RUNE_DEV_TARGET_DIR")

    return ResolvedDevConfig(
        meta^,
        config_source,
        package,
        bin,
        features^,
        patch^,
        port,
        mode,
        interactive,
        jobs,
        target_dir,
        args.app_args.copy(),
    )
