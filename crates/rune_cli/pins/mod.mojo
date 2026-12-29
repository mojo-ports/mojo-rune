# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/pins.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Verification of Rune git URLs, revisions, `[patch.crates-io]` entries, and `Cargo.lock`.

Deviations from Rust:
- `Result<_, CliError>` is `raises CliError`; `Result<_, String>` is `raises Error` with the same message.
- `Option<T>` is `Optional[T]`; `Vec<T>` is `List[T]`; `BTreeSet` is a sorted, de-duplicated `List[String]`.
- `RunePin::render` / `RunePin::parse` / `check_pins` etc. are free functions or methods with the Rust names.
- `#[cold]` / `#[inline(never)]` error builders are plain functions.
- Rust `std::env::current_dir` is `$PWD` (Mojo 1.3 has no getcwd; see capture/mod.mojo).
- `collect_dep_entries`, `DEP_TABLES` and `DepEntry` are re-exported by importing them from pins/entries.mojo;
  `check_lock`, `find_unused_patch_leaks`, `rev_matches` and `toml_err` from pins/lock.mojo.
  pins/entries.mojo and pins/lock.mojo are ported here as prerequisites (parts 144.25 and 144.14); see the plan note.
- `Command::new(cargo)` with `status()` is `spawn` + polling `try_wait` (dev/proc.mojo).
- The JSON pin parse uses rune_cli.json.parse_slice; its parse-error text differs from serde_json's.
"""

from std.os import getenv
from std.os.path import isfile
from std.pathlib import Path
from std.sys import stderr
from std.time import sleep

from rune_json.value import Value as JsonValue
from rune_toml.toml_edit import DocumentMut
from rune_toml.toml_parser import parse as toml_parse
from rune_toml.toml_value import Value
from rune_cli.args.mod import CheckArgs, error_fmt
from rune_cli.config import find_manifest, find_workspace_root, parse_toml
from rune_cli.dev.proc import spawn
from rune_cli.git_rev import is_upstream_rune_url
from rune_cli.json import parse_slice
from rune_cli.lib import CliError, DEFAULT_REPO_URL, cargo_program, default_patches
from rune_cli.pins.entries import DepEntry, collect_dep_entries, norm_url
from rune_cli.pins.lock import check_lock, find_unused_patch_leaks, rev_matches, toml_err, UnusedPatchLeak


comptime RUNE_PIN_FILE = ".rune-pin.json"


def _sorted_unique(items: List[String]) -> List[String]:
    var out = items.copy()
    for i in range(1, len(out)):
        var j = i
        while j > 0 and out[j] < out[j - 1]:
            var tmp = out[j]
            out[j] = out[j - 1]
            out[j - 1] = tmp
            j -= 1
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


def _join(base: String, rel: String) -> String:
    """Rust `Path::join` for the relative names used here."""
    if base.byte_length() == 0:
        return rel
    if base.as_bytes()[base.byte_length() - 1] == 47:
        return base + rel
    return base + "/" + rel


def _parent(path: String) -> String:
    """Rust `Path::parent` for a file path: the text before the last `/` (`/` for a root child)."""
    var bytes = path.as_bytes()
    var i = len(bytes) - 1
    while i >= 0:
        if bytes[i] == 47:
            if i == 0:
                return "/"
            return String(path[byte=0:i])
        i -= 1
    return ""


def _is_rune_crate(name: String) -> Bool:
    return name == "rune" or name == "rune-ui" or name.startswith("rune-") or name.startswith("rune_")


def _is_full_git_sha(sha: String) -> Bool:
    """Rust `is_full_git_sha`: exactly 40 hexadecimal bytes."""
    if sha.byte_length() != 40:
        return False
    for b in sha.as_bytes():
        var hex_digit = (b >= 48 and b <= 57) or (b >= 65 and b <= 70) or (b >= 97 and b <= 102)
        if not hex_digit:
            return False
    return True


def _ascii_lower(s: String) -> String:
    var out = List[UInt8]()
    for b in s.as_bytes():
        if b >= 65 and b <= 90:
            out.append(b + 32)
        else:
            out.append(b)
    return String(unsafe_from_utf8=Span(out))


def _hex_digit(v: Int) -> UInt8:
    if v < 10:
        return UInt8(48 + v)
    return UInt8(97 + v - 10)


def _append(mut out: List[UInt8], s: String):
    for b in s.as_bytes():
        out.append(b)


def _json_str(s: String) -> String:
    """Rust `JsonStr` (Display): a JSON string literal with the escapes serde_json would write."""
    var out = List[UInt8]()
    out.append(34)
    for b in s.as_bytes():
        if b == 34:
            _append(out, "\\\"")
        elif b == 92:
            _append(out, "\\\\")
        elif b == 8:
            _append(out, "\\b")
        elif b == 12:
            _append(out, "\\f")
        elif b == 10:
            _append(out, "\\n")
        elif b == 13:
            _append(out, "\\r")
        elif b == 9:
            _append(out, "\\t")
        elif b < 32:
            _append(out, "\\u00")
            out.append(_hex_digit(Int(b) // 16))
            out.append(_hex_digit(Int(b) % 16))
        else:
            out.append(b)
    out.append(34)
    return String(unsafe_from_utf8=Span(out))


def _pin_err(err: String) -> Error:
    """Rust `pin_err`: `invalid .rune-pin.json: <err>`."""
    return Error("invalid " + RUNE_PIN_FILE + ": " + err)


def _pin_field_err(detail: String) -> Error:
    """Rust `pin_field_err`: `.rune-pin.json <detail>`."""
    return Error(RUNE_PIN_FILE + " " + detail)


struct RunePin(Copyable, Movable):
    """Rust `RunePin`: offline record of a workspace's Rune commit and the patches that commit requires."""

    var rev: String
    var required_patches: List[String]

    def __init__(out self, var rev: String, var required_patches: List[String]):
        self.rev = rev^
        self.required_patches = required_patches^

    @staticmethod
    def new(rev: String, required_patches: List[String]) -> RunePin:
        """Rust `RunePin::new`: patch names sorted and de-duplicated."""
        return RunePin(rev, _sorted_unique(required_patches))

    def render(self) -> String:
        """Rust `RunePin::render`: stable field order, sorted patches, trailing newline."""
        var out = String("{\n")
        out += "  \"repo\": " + _json_str(DEFAULT_REPO_URL) + ",\n"
        out += "  \"rev\": " + _json_str(self.rev) + ",\n"
        out += "  \"required_patches\": ["
        if len(self.required_patches) == 0:
            out += "]\n}\n"
            return out^
        out += "\n"
        for i in range(len(self.required_patches)):
            out += "    " + _json_str(self.required_patches[i])
            if i + 1 < len(self.required_patches):
                out += ","
            out += "\n"
        out += "  ]\n}\n"
        return out^

    @staticmethod
    def parse(text: String) raises Error -> RunePin:
        """Rust `RunePin::parse`: validates `repo`, `rev` and `required_patches`."""
        var doc: JsonValue
        try:
            doc = parse_slice(List[UInt8](text.as_bytes()))
        except e:
            raise _pin_err(String(e))
        if not doc.is_object():
            raise _pin_field_err("must be a JSON object")
        var repo_v = doc.get("repo")
        if not repo_v or not repo_v.value().as_str():
            raise _pin_field_err("is missing \"repo\"")
        var repo = repo_v.value().as_str().value()
        if not is_upstream_rune_url(repo):
            raise Error(
                RUNE_PIN_FILE + " \"repo\" is " + repo + "; expected " + DEFAULT_REPO_URL
            )
        var rev_v = doc.get("rev")
        if not rev_v or not rev_v.value().as_str():
            raise _pin_field_err("is missing \"rev\"")
        var rev = rev_v.value().as_str().value()
        if not _is_full_git_sha(rev):
            raise Error(
                RUNE_PIN_FILE + " \"rev\" is not a full 40-character commit: " + rev
            )
        var patches_v = doc.get("required_patches")
        if not patches_v or not patches_v.value().is_array():
            raise _pin_field_err("is missing \"required_patches\"")
        var patches = patches_v.value().copy()
        var names = List[String]()
        for i in range(patches.len()):
            var item = patches.index(i)
            var name = item.value().as_str() if item else None
            if not name:
                raise _pin_field_err("\"required_patches\" must be strings")
            names.append(name.value())
        return RunePin.new(rev, names)


def read_rune_pin(path: String) raises CliError -> Optional[RunePin]:
    """Rust `read_rune_pin`: `.rune-pin.json` when present; absence is not an error."""
    if not isfile(path):
        return None
    var text: String
    try:
        text = Path(path).read_text()
    except e:
        raise CliError.new("failed to read " + path + ": " + String(e))
    try:
        return Optional[RunePin](RunePin.parse(text))
    except e:
        raise error_fmt(path + ": " + String(e))


def _toml_doc(text: String, what: String) raises Error -> Value:
    try:
        return toml_parse(text)
    except e:
        raise Error(toml_err(what, String(e)))


def check_pinned_rev(app_manifest_text: String, pin_rev: String) raises Error -> List[String]:
    """Rust `check_pinned_rev`: Rune revs declared by the app (dependencies and patches) against the pin."""
    var entries = collect_dep_entries(_doc_of(app_manifest_text))
    var revs = List[String]()
    for entry in entries:
        if entry.git_url:
            if is_upstream_rune_url(entry.git_url.value()) and entry.rev:
                revs.append(entry.rev.value())
    var problems = List[String]()
    for rev in _sorted_unique(revs):
        if not rev_matches(rev, pin_rev):
            problems.append(
                "Rune rev "
                + rev
                + " does not match "
                + RUNE_PIN_FILE
                + "'s "
                + _ascii_lower(pin_rev)
                + "; run `rune pins sync`"
            )
    return problems^


def required_patches_from_manifest(rune_manifest_text: String) raises Error -> List[String]:
    """Rust `required_patches_from_manifest`: the keys of `[patch.crates-io]` in a Rune root manifest."""
    var doc = _toml_doc(rune_manifest_text, "Rune manifest")
    var out = List[String]()
    var table = doc.get_path(["patch", "crates-io"])
    if table and table.value().is_table():
        var t = table.value().copy()
        for key in t.keys:
            out.append(key)
    return out^


def check_pins(
    app_manifest_text: String,
    required_patches: List[String],
    lock_text: Optional[String],
    wasm_bindgen_cli: Optional[String],
) raises Error -> List[String]:
    """Rust `check_pins`: Rune dependencies and `[patch.crates-io]` pins in the app manifest, plus the
    optional `Cargo.lock` consistency and `wasm-bindgen` CLI alignment checks."""
    var doc = _doc_of(app_manifest_text)
    var wanted = _sorted_unique(required_patches)
    var entries = collect_dep_entries(doc)

    var git_urls = List[String]()
    for e in entries:
        if _is_rune_crate(e.crate_name) and e.git_url:
            git_urls.append(e.git_url.value())
    git_urls = _sorted_unique(git_urls)

    var git_rune_lines = List[DepEntry]()
    for e in entries:
        if not e.git_url:
            continue
        var url = e.git_url.value()
        if _is_rune_crate(e.crate_name) or _contains(git_urls, url) or (
            e.where_key == "patch.crates-io" and _contains(wanted, e.crate_name)
        ):
            git_rune_lines.append(e.copy())

    var path_rune_count = 0
    for e in entries:
        if e.is_path and _is_rune_crate(e.crate_name):
            path_rune_count += 1

    if len(git_rune_lines) == 0:
        if path_rune_count > 0:
            var patched_names = List[String]()
            for e in entries:
                if e.where_key == "patch.crates-io":
                    patched_names.append(e.crate_name)
            patched_names = _sorted_unique(patched_names)
            var problems = List[String]()
            for name in wanted:
                if not _contains(patched_names, name):
                    problems.append(
                        "patch.crates-io." + name + ": missing; Rune patches it at this rev"
                    )
            return problems^
        var none = List[String]()
        none.append("no Rune dependency found in the manifest")
        return none^

    var problems = List[String]()
    for line in git_rune_lines:
        if not line.rev:
            problems.append(line.where_key + "." + line.crate_name + ": no `rev`; pin a `dev` rev")

    var pin_keys = List[String]()
    for line in git_rune_lines:
        var rev_key = "N"
        if line.rev:
            rev_key = "S" + line.rev.value()
        var key = line.git_url.value() + "\u0001" + rev_key
        if not _contains(pin_keys, key):
            pin_keys.append(key)
    if len(pin_keys) > 1:
        problems.append("Rune git lines differ; use one `git` URL and one `rev` on all of them:")
        for line in git_rune_lines:
            var url = line.git_url.value() if line.git_url else "<none>"
            var rev = line.rev.value() if line.rev else "<none>"
            problems.append(
                "  " + line.where_key + "." + line.crate_name + ": git = " + url + " rev = " + rev
            )

    var patched = List[String]()
    var all_rune_urls = List[String]()
    for line in git_rune_lines:
        if line.where_key == "patch.crates-io":
            patched.append(line.crate_name)
        all_rune_urls.append(line.git_url.value())
    all_rune_urls = _sorted_unique(all_rune_urls)

    var patch_table = doc.get(["patch", "crates-io"])
    if patch_table and patch_table.value().is_table():
        var t = patch_table.value().copy()
        for i in range(len(t.keys)):
            var item = t.items[i].copy()
            var git = item.get("git")
            if git and git.value().as_str():
                if _contains(all_rune_urls, norm_url(git.value().as_str().value())):
                    patched.append(t.keys[i])
    patched = _sorted_unique(patched)

    for name in wanted:
        if not _contains(patched, name):
            problems.append("patch.crates-io." + name + ": missing; Rune patches it at this rev")
    for name in patched:
        if not _contains(wanted, name):
            problems.append(
                "patch.crates-io." + name + ": Rune no longer patches it at this rev; remove it"
            )

    if lock_text:
        var revs = List[String]()
        for line in git_rune_lines:
            if line.rev:
                revs.append(line.rev.value())
        problems.extend(
            check_lock(lock_text.value(), all_rune_urls, _sorted_unique(revs), wanted, wasm_bindgen_cli)
        )
    return problems^


def _doc_of(text: String) raises Error -> DocumentMut:
    try:
        return DocumentMut.parse(text)
    except e:
        raise Error(toml_err("app manifest", String(e)))


def _read_failed(path: String, err: String) -> CliError:
    return CliError.new("failed to read " + path + ": " + err)


def _read_file(path: String) raises CliError -> String:
    try:
        return Path(path).read_text()
    except e:
        raise _read_failed(path, String(e))


def resolve_required_patches(rune_manifest: Optional[String]) raises CliError -> List[String]:
    """Rust `resolve_required_patches`: `--rune-manifest` when given, else the CLI's built-in list."""
    if not rune_manifest:
        return default_patches()
    var text = _read_file(rune_manifest.value())
    try:
        return required_patches_from_manifest(text)
    except e:
        raise CliError.new(String(e))


def combine_workspace_and_crate_if_needed(
    ws_manifest: String, ws_text: String, crate_manifest: String, crate_text: String
) raises CliError -> String:
    """Rust `combine_workspace_and_crate_if_needed`: when the workspace manifest lacks
    `[dependencies]` and the member has one, copy the member's table into the in-memory workspace copy."""
    if ws_manifest == crate_manifest:
        return ws_text
    var ws_doc = parse_toml(ws_text, ws_manifest)
    var crate_doc = parse_toml(crate_text, crate_manifest)
    var deps = crate_doc.get_key("dependencies")
    if not ws_doc.get_key("dependencies") and deps:
        try:
            _ = ws_doc.insert(["dependencies"], deps.value().copy())
        except e:
            raise error_fmt("invalid TOML in " + ws_manifest + ": " + String(e))
    return ws_doc.as_str()


def run_check(opts: CheckArgs) raises CliError:
    """Rust `run_check`: `rune check`. Validates pins (offline when `.rune-pin.json` exists) and then runs
    `cargo check` unless `--pins-only`."""
    var cwd = getenv("PWD", "")
    if cwd.byte_length() == 0:
        raise error_fmt("cannot read current directory: PWD is unset")
    var manifest_path = find_manifest(opts.manifest_path, cwd)
    var crate_dir = _parent(manifest_path)
    var ws_root = find_workspace_root(crate_dir)
    var ws_manifest = _join(ws_root, "Cargo.toml")

    var ws_text = _read_file(ws_manifest)
    var crate_text = ws_text
    if ws_manifest != manifest_path:
        crate_text = _read_file(manifest_path)

    # A workspace pin file makes CI checks fully offline and independent of this binary's
    # compile-time Rune patch list. An explicit --rune-manifest always wins.
    var pin = Optional[RunePin]()
    if not opts.rune_manifest:
        pin = read_rune_pin(_join(ws_root, RUNE_PIN_FILE))
    var required: List[String]
    if pin:
        required = pin.value().required_patches.copy()
    else:
        required = resolve_required_patches(opts.rune_manifest)
    var lock_path = _join(ws_root, "Cargo.lock")
    if opts.lock_path:
        lock_path = opts.lock_path.value()
    var lock_text = Optional[String]()
    if isfile(lock_path):
        lock_text = Optional[String](_read_file(lock_path))

    var check_text = combine_workspace_and_crate_if_needed(
        ws_manifest, ws_text, manifest_path, crate_text
    )
    var problems: List[String]
    try:
        problems = check_pins(check_text, required, lock_text, opts.wasm_bindgen_cli)
        if pin:
            problems.extend(check_pinned_rev(check_text, pin.value().rev))
    except e:
        raise CliError.new(String(e))

    if len(problems) > 0:
        for problem in problems:
            print("rune check: " + problem, file=stderr)
        raise error_fmt("found " + String(len(problems)) + " Rune pin issue(s)")
    print("rune check: Rune pins agree")

    if opts.pins_only:
        return

    var argv = List[String]()
    argv.append(cargo_program())
    argv.append("check")
    argv.append("--manifest-path")
    argv.append(manifest_path)
    for arg in opts.cargo_args:
        argv.append(arg)
    var status: Int32 = 1
    try:
        var child = spawn(argv, List[Tuple[String, String]]())
        while True:
            var done = child.try_wait()
            if done:
                status = done.value()
                break
            sleep(0.01)
    except e:
        raise error_fmt("failed to invoke cargo check: " + String(e))
    # Rust `status.code().unwrap_or(1)`: a signal-terminated child has no exit code.
    var code = Int32(1)
    if (status & 0x7F) == 0:
        code = (status >> 8) & 0xFF
    if code != 0:
        raise CliError.with_code("", code)
