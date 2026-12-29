# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/new.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Project scaffolding for `rune new <path>`.

Deviations from Rust:
- `Result<_, CliError>` is `raises CliError`; `PathBuf` is `String` (joined with `/`).
- `--android` scaffolding is not ported: Android is outside the rune-cli port (see the plan note of 144.11).
  `run` raises a usage error for `--android`; `android_package_id` and `render_android_manifest` are not ported.
- Rust's `git init -q` runs through `git_rev.run_capture` (`git -C <dir> init -q`, status ignored). `cargo
  generate-lockfile` needs the network (git dependencies), so it stays a one-line marker in `run`.
- The remote `ls-remote` revision lookup (network) is a marker: `run` uses the default rev or the local
  checkout rev only, and otherwise tracks `dev`.
- The Rust `#[test]` functions in new.rs are inside the generated templates, not real tests; the
  template checks live in tests/test_new.mojo.
- `format!` templates are string concatenation; `{{` / `}}` in Rust templates are single braces here.
"""

from std.os import getenv, listdir, makedirs
from std.os.path import exists, isdir, realpath
from std.pathlib import Path

from rune_cli.args.mod import NewArgs, error_fmt, usage_fmt
from rune_cli.git_rev import resolve_local_upstream_dev_rev, run_capture
from rune_cli.lib import CliError, DEFAULT_REPO_URL, default_patches, default_rev
from rune_cli.pins.mod import required_patches_from_manifest


def rust_keywords() -> List[String]:
    """Rust `RUST_KEYWORDS`."""
    var out = List[String]()
    for w in [
        "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum", "extern",
        "false", "fn", "for", "if", "impl", "in", "let", "loop", "match", "mod", "move", "mut", "pub",
        "ref", "return", "self", "Self", "static", "struct", "super", "trait", "true", "type",
        "unsafe", "use", "where", "while", "abstract", "become", "box", "do", "final", "macro",
        "override", "priv", "try", "typeof", "unsized", "virtual", "yield", "gen",
    ]:
        out.append(String(w))
    return out^


struct RuneSource(Copyable, Movable):
    """Rust `RuneSource`: a git URL with an optional revision, or a local Rune checkout."""

    var is_git: Bool
    var url: String
    var rev: Optional[String]
    var local_root: String

    def __init__(out self, is_git: Bool, var url: String, var rev: Optional[String], var local_root: String):
        self.is_git = is_git
        self.url = url^
        self.rev = rev^
        self.local_root = local_root^


def validate_package_name(name: String) raises CliError:
    """Rust `validate_package_name`."""
    if name.byte_length() == 0:
        raise CliError.usage("package name cannot be empty")
    var bytes = name.as_bytes()
    var first = bytes[0]
    var reason = String()
    if not (_is_ascii_alpha(first) or first == UInt8(ord("_"))):
        reason = "must start with an ASCII letter or '_'"
    else:
        var bad = False
        for i in range(len(bytes)):
            var b = bytes[i]
            if not (_is_ascii_alpha(b) or _is_ascii_digit(b) or b == UInt8(ord("-")) or b == UInt8(ord("_"))):
                bad = True
        if bad:
            reason = "only ASCII letters, digits, '-' and '_' are allowed"
        else:
            for kw in rust_keywords():
                if kw == name:
                    reason = "Rust keyword cannot be used as a package name"
    if reason.byte_length() > 0:
        raise usage_fmt("invalid package name '" + name + "': " + reason)


def _is_ascii_alpha(b: UInt8) -> Bool:
    return (b >= UInt8(ord("a")) and b <= UInt8(ord("z"))) or (b >= UInt8(ord("A")) and b <= UInt8(ord("Z")))


def _is_ascii_digit(b: UInt8) -> Bool:
    return b >= UInt8(ord("0")) and b <= UInt8(ord("9"))


def display_title(pkg_name: String) -> String:
    """Rust `display_title`: split on `-` and `_`, capitalize each word, join with spaces."""
    var out = String()
    var word = String()
    var parts = List[String]()
    for ch in pkg_name.codepoint_slices():
        if ch == "-" or ch == "_":
            parts.append(word)
            word = String()
        else:
            word += ch
    parts.append(word)
    for part in parts:
        if part.byte_length() == 0:
            continue
        if out.byte_length() > 0:
            out += " "
        var first = True
        for ch in part.codepoint_slices():
            if first:
                out += _ascii_upper(String(ch))
                first = False
            else:
                out += ch
    return out


def _ascii_upper(ch: String) -> String:
    var s = ch
    if s.byte_length() == 1:
        var b = s.as_bytes()[0]
        if b >= UInt8(ord("a")) and b <= UInt8(ord("z")):
            return String(chr(Int(b) - 32))
    return s


def render_rune_toml(pkg_name: String) -> String:
    """Rust `render_rune_toml`."""
    return (
        "[dev]\npatch = [\"src/view.rs\", \"src/ui/**/*.rs\"]\nfeatures = []\nbin = \"" + pkg_name + "\"\n"
    )


def _git_spec(url: String, rev: Optional[String]) -> String:
    if rev:
        return "{ git = \"" + url + "\", rev = \"" + rev.value() + "\" }"
    return "{ git = \"" + url + "\", branch = \"dev\" }"


def _toml_path(path: String) -> String:
    var out = String()
    for ch in path.codepoint_slices():
        if ch == "\\":
            out += "/"
        else:
            out += ch
    return out


def render_cargo_toml(pkg_name: String, source: RuneSource, patches: List[String]) -> String:
    """Rust `render_cargo_toml_with_options` with `android = false`."""
    var out = String(
        "[package]\nname = \"" + pkg_name + "\"\nversion = \"0.1.0\"\nedition = \"2024\"\n\n"
    )
    out += "[features]\nhot = [\"rune/hot\"]\n\n[dependencies]\n"
    if source.is_git:
        var spec = _git_spec(source.url, source.rev)
        out += "rune = " + spec + "\n\n"
        if not source.rev:
            out += "# Tip: pin a specific `dev` commit with `rev = \"<sha>\"` so builds stay reproducible.\n"
        if len(patches) > 0:
            out += (
                "# Cargo does not inherit [patch.crates-io] from dependencies; keep these on the same URL and rev as `rune`.\n"
                + "[patch.crates-io]\n"
            )
            for patch in patches:
                out += patch + " = " + spec + "\n"
    else:
        var rune_crate = source.local_root + "/crates/rune"
        out += "rune = { path = \"" + _toml_path(rune_crate) + "\" }\n\n"
        if len(patches) > 0:
            out += (
                "# Cargo does not inherit [patch.crates-io] from dependencies; match Rune's root Cargo.toml.\n"
                + "[patch.crates-io]\n"
            )
            for patch in patches:
                var vendor = source.local_root + "/vendor/" + patch
                out += patch + " = { path = \"" + _toml_path(vendor) + "\" }\n"
    out += (
        "\n[profile.rune-hot]\ninherits = \"dev\"\ndebug = 0\nincremental = true\n\n"
        + "[profile.rune-hot.package.png]\nopt-level = 3\n\n"
        + "[profile.rune-hot.package.fdeflate]\nopt-level = 3\n"
    )
    return out^


def render_main_rs(title: String) -> String:
    """Rust `render_main_rs`: the desktop `main.rs` with its switch test."""
    return (
        "#![forbid(unsafe_code)]\n\nmod view;\n\nuse rune::AppSpec;\n\n"
        + "#[derive(Default)]\npub struct State {\n    pub on: bool,\n}\n\n"
        + "fn main() {\n    rune::run(AppSpec::<State> {\n"
        + "        scenes: &[(\"on\", |s| s.on = true)],\n"
        + "        ..AppSpec::new(\"" + title + "\", (360.0, 220.0), State::default, view::view)\n"
        + "    });\n}\n\n"
        + "#[cfg(test)]\nmod tests {\n    use super::*;\n    use rune::{Env, Runtime};\n\n"
        + "    #[test]\n    fn tapping_the_switch_springs_the_knob_across() {\n"
        + "        let env = Env {\n            system_dark: true,\n            scale: 2.0,\n        };\n"
        + "        let mut rt = Runtime::new(State::default(), view::view, (360.0, 220.0), env);\n"
        + "        rt.frame(0.0);\n"
        + "        let knob_x = |rt: &Runtime<State>| rt.presented(\"knob\").unwrap().0[0];\n"
        + "        let off = knob_x(&rt);\n\n"
        + "        let (x, y) = rt.find(\"switch\").unwrap();\n"
        + "        rt.pointer_down(x, y);\n        rt.pointer_up(x, y);\n"
        + "        for _ in 0..6 {\n            rt.frame(1.0 / 60.0);\n        }\n"
        + "        assert!(rt.state.on);\n"
        + "        let mid = knob_x(&rt);\n"
        + "        for _ in 0..60 {\n            rt.frame(1.0 / 60.0);\n        }\n"
        + "        let on = knob_x(&rt);\n"
        + "        assert!(off < mid && mid < on, \"knob travels: {off} -> {mid} -> {on}\");\n"
        + "        assert!((on - off - 16.0).abs() < 0.01);\n    }\n}\n"
    )


def render_view_rs() -> String:
    """Rust `RENDER_VIEW_RS`: the desktop `view.rs` template."""
    return RENDER_VIEW_RS_TEXT


comptime RENDER_VIEW_RS_TEXT = r"""//! View function for the app.
//! Under `rune dev`, edits to function bodies in this file patch live without restarting.

use rune::tok::{self, motion, type_};
use rune::{Cx, El, col, el, text};

use crate::State;

pub fn view(s: &State, cx: &mut Cx<State>) -> El {
    let dark = cx.system_dark();
    let t = tok::theme(dark);

    let title = text(if s.on { "Lights on" } else { "Lights off" })
        .font(type_::TITLE)
        .color(t.text);

    let knob = el()
        .key("knob")
        .size(18.0, 18.0)
        .radius(9.0)
        .fill(t.knob)
        .absolute(if s.on { 18.0 } else { 2.0 }, 2.0);

    let switch = el()
        .key("switch")
        .role("switch")
        .label("Lights")
        .checked(s.on)
        .focusable(true)
        .size(38.0, 22.0)
        .radius(11.0)
        .fill(if s.on {
            tok::accent(0, dark)
        } else {
            t.control_off
        })
        .motion(motion::SNAPPY)
        .on_press(|s: &mut State| s.on = !s.on)
        .child(knob);

    col()
        .w_full()
        .h_full()
        .center()
        .gap(16.0)
        .fill(t.bg)
        .child(title)
        .child(switch)
}
"""


def render_readme(pkg_name: String, source: RuneSource) -> String:
    """Rust `render_readme`, desktop branch."""
    var pin_note: String
    if source.is_git and source.rev:
        var rev = source.rev.value()
        var short = rev
        if rev.byte_length() > 12:
            short = String(unsafe_from_utf8=rev.as_bytes()[0:12])
        pin_note = (
            "Pinned to Rune `dev` revision `" + short
            + "`. Update `rune` and every `[patch.crates-io]` entry together, then run `rune check --pins-only`.\n"
        )
    elif source.is_git:
        pin_note = (
            "Tracks Rune `dev`. Pin a specific `rev = \"<sha>\"` on `rune` and every `[patch.crates-io]` entry"
            " before shipping, then verify with `rune check --pins-only`.\n"
        )
    else:
        pin_note = "Configured against a local Rune checkout via `path` dependencies.\n"
    return (
        "# " + pkg_name + "\n\nA Rune desktop application.\n\n## Develop\n\n```sh\nrune dev\n```\n\n"
        + "Edit `src/view.rs` to see live updates. Struct/state or signature changes automatically trigger a rebuild and relaunch.\n\n"
        + "## Verify\n\n```sh\nrune check\ncargo test\ncargo run -- --snap preview.png --scene on\n```\n\n"
        + "## Rune pin\n\n" + pin_note
    )


def _write_file(path: String, content: String) raises CliError:
    try:
        with open(path, "w") as f:
            f.write(content)
    except e:
        raise error_fmt("failed to write " + path + ": " + String(e))


def _join(base: String, rel: String) -> String:
    if rel.startswith("/"):
        return rel
    return base + "/" + rel


def run(opts: NewArgs) raises CliError:
    """Rust `run`, desktop path: writes the project files. `git init` and the lockfile are markers."""
    if opts.android:
        raise usage_fmt("rune new --android is not supported by this port (Android is outside rune-cli)")
    var cwd = getenv_pwd()
    var target_dir = _join(cwd, opts.target)

    var pkg_name: String
    if opts.name:
        pkg_name = opts.name.value()
    else:
        var base = target_dir
        while base.endswith("/") and base.byte_length() > 1:
            base = String(base[0 : base.byte_length() - 1])
        var idx = base.rfind("/")
        var leaf = String(unsafe_from_utf8=base.as_bytes()[idx + 1 :]) if idx >= 0 else base
        if leaf.byte_length() == 0:
            raise usage_fmt("could not infer package name from path; pass --name <package>")
        pkg_name = leaf
    validate_package_name(pkg_name)

    if not opts.force and exists(target_dir):
        if isdir(target_dir):
            var entries = listdir(target_dir)
            if len(entries) > 0:
                raise error_fmt(
                    "destination " + target_dir + " already exists and is not empty (pass --force to overwrite)"
                )

    var source: RuneSource
    if opts.rune_path:
        var resolved = _canonical_or_self(_join(cwd, opts.rune_path.value()))
        if not exists(resolved + "/crates/rune/Cargo.toml"):
            raise error_fmt(
                "--path " + resolved + " does not look like a Rune repository (missing crates/rune/Cargo.toml)"
            )
        source = RuneSource(False, String(""), None, resolved)
    else:
        var url = opts.git.value() if opts.git else String(DEFAULT_REPO_URL)
        var rev = _resolve_rev(opts.rev, url, cwd)
        source = RuneSource(True, url, rev, String(""))

    var patches = default_patches()
    if not source.is_git:
        patches = _local_patches(source.local_root)

    var manifest = render_cargo_toml(pkg_name, source, patches)
    var src_dir = target_dir + "/src"
    try:
        makedirs(src_dir, exist_ok=True)
    except e:
        raise error_fmt("failed to create " + src_dir + ": " + String(e))

    _write_file(target_dir + "/Cargo.toml", manifest)
    _write_file(target_dir + "/rune.toml", render_rune_toml(pkg_name))
    _write_file(src_dir + "/main.rs", render_main_rs(display_title(pkg_name)))
    _write_file(src_dir + "/view.rs", render_view_rs())
    _write_file(target_dir + "/.gitignore", "/target\n")
    _write_file(target_dir + "/README.md", render_readme(pkg_name, source))
    if not opts.no_git and not _inside_git_repo(target_dir):
        # Rust `Command::new("git").args(["init", "-q"]).current_dir(target).status().ok()`; errors are ignored.
        var argv = List[String]()
        argv.append("git")
        argv.append("-C")
        argv.append(target_dir)
        argv.append("init")
        argv.append("-q")
        _ = run_capture(argv)
    # MARKER: `cargo generate-lockfile` (live process, network) is not run; Rust runs it unless --no-lockfile.

    print(
        "Created Rune app `" + pkg_name + "` in " + opts.target + "\n\nNext steps:\n  cd " + opts.target
        + "\n  rune dev"
    )


def _inside_git_repo(target_dir: String) -> Bool:
    """Rust `target_dir.ancestors().any(|d| d.join(".git").exists())`."""
    var dir = target_dir
    while True:
        if exists(dir + "/.git"):
            return True
        if dir == "/" or dir.byte_length() == 0:
            return False
        var idx = dir.rfind("/")
        if idx <= 0:
            dir = "/"
        else:
            dir = String(dir[0:idx])


def getenv_pwd() -> String:
    """Rust `current_dir`: `$PWD` (Mojo 1.3 has no getcwd)."""
    return getenv("PWD", "")


def _canonical_or_self(path: String) -> String:
    try:
        return realpath(path)
    except:
        return path


def _resolve_rev(explicit: Optional[String], url: String, cwd: String) raises CliError -> Optional[String]:
    """Rust `resolve_git_rev_with_local`, without the network step (see the module note)."""
    if explicit:
        return explicit
    var default = default_rev()
    if url == DEFAULT_REPO_URL and default.byte_length() > 0:
        return Optional[String](default)
    var candidates = List[String]()
    candidates.append(cwd)
    var local = resolve_local_upstream_dev_rev(candidates)
    if local:
        return local
    # MARKER: the remote `ls-remote` lookup of `dev` (network) is not run: the project tracks `dev`.
    return None


def _local_patches(root: String) -> List[String]:
    """Rust `required_patches_from_manifest` of the local checkout's Cargo.toml, else the defaults."""
    try:
        var text = Path(root + "/Cargo.toml").read_text()
        var found = required_patches_from_manifest(text)
        if len(found) > 0:
            return found^
    except:
        pass
    return default_patches()
