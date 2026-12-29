# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/preview/cli_args.rs (fn parse_preview and its helpers text, path, positive, checked)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`rune preview` argument parser (Rust `parse_preview`).

Deviations from Rust:
- Lives here, not in preview/cli_args.mojo: it returns `Command`, which args/mod.mojo defines, and
  args/mod.mojo imports `PreviewArgs` from cli_args.mojo. Putting it in cli_args would be an import cycle.
- Errors are `raises CliError` (the same convention as args/commands.mojo).
- `str::parse::<u32>` / `<u64>`: an optional leading '+' and digits only, overflow rejected (as Rust).
- `str::parse::<f32>` / `<f64>` use Mojo's float parser; `is_finite` is checked as `x - x == 0`.
- `text` / `path` return `Optional[String]` in Rust; here they are plain `String` assigned into the Optional field.
"""

from rune_cli.args.flags import parse_bool_flag, split_flag, value_or_next
from rune_cli.args.mod import Command, usage_fmt
from rune_cli.lib import CliError
from rune_cli.preview.cli_args import PreviewArgs


def _value(
    args: List[String], mut i: Int, flag: String, inline: Optional[String]
) raises CliError -> String:
    """Rust `value_or_next` with the CliError usage error."""
    try:
        return value_or_next(args, i, flag, inline)
    except e:
        raise CliError.usage(String(e))


def _bool(flag: String, value: String) raises CliError -> Bool:
    try:
        return parse_bool_flag(flag, value)
    except e:
        raise CliError.usage(String(e))


def _parse_uint(v: String, limit: UInt64) -> Optional[UInt64]:
    """Rust `str::parse::<uN>` for N <= 64: optional '+', digits only, `None` on overflow."""
    var b = v.as_bytes()
    var start = 0
    if len(b) > 0 and b[0] == 43:
        start = 1
    if start >= len(b):
        return None
    var acc = UInt64(0)
    for k in range(start, len(b)):
        var c = b[k]
        if c < 48 or c > 57:
            return None
        var d = UInt64(c - 48)
        if acc > (limit - d) // 10:
            return None
        acc = acc * 10 + d
    return acc


def _parse_f64(v: String) -> Optional[Float64]:
    try:
        return Optional[Float64](Float64(v))
    except:
        return None


def _positive(flag: String, v: String) raises CliError -> UInt32:
    """Rust `positive`: a u32 greater than zero."""
    var n = _parse_uint(v, 4294967295)
    if not n:
        raise usage_fmt("invalid " + flag + " '" + v + "': expected positive integer")
    if n.value() == 0:
        raise usage_fmt("invalid " + flag + " '0': expected positive integer")
    return UInt32(n.value())


def _checked(flag: String, v: String, expect: String, ok: Bool) raises CliError -> String:
    """Rust `checked`: `v` when `ok`, else `invalid <flag> '<v>': expected <expect>`."""
    if ok:
        return v
    raise usage_fmt("invalid " + flag + " '" + v + "': expected " + expect)


def _trimmed(s: String) -> String:
    return String(s.strip())


def parse_preview(args: List[String]) raises CliError -> Command:
    var opts = PreviewArgs()
    var i = 0
    while i < len(args):
        var split = split_flag(args[i])
        var flag = split[0]
        var inline = split[1]
        if flag == "-h" or flag == "--help":
            return Command.Help(Optional[String]("preview"))
        elif flag == "--story":
            opts.story = Optional[String](_value(args, i, flag, inline))
        elif flag == "--title":
            opts.title = Optional[String](_value(args, i, flag, inline))
        elif flag == "--scene":
            opts.scene = Optional[String](_value(args, i, flag, inline))
        elif flag == "--variant":
            opts.variant = Optional[String](_value(args, i, flag, inline))
        elif flag == "--head":
            opts.head = Optional[String](_value(args, i, flag, inline))
        elif flag == "--baseline":
            opts.baseline = Optional[String](_value(args, i, flag, inline))
        elif flag == "--width":
            var before = len(opts.widths)
            var raw = _value(args, i, flag, inline)
            for part in raw.split(","):
                var t = _trimmed(String(part))
                if t.byte_length() > 0:
                    opts.widths.append(_positive(flag, t))
            if len(opts.widths) == before:
                raise CliError.usage("--width requires at least one positive integer")
        elif flag == "--height":
            opts.height = Optional[UInt32](_positive(flag, _value(args, i, flag, inline)))
        elif flag == "--scale":
            var v = _value(args, i, flag, inline)
            var s = _parse_f64(v)
            var ok = False
            if s:
                var x = s.value()
                ok = x - x == 0 and x > 0.0 and x <= 16.0
            opts.scale = Optional[String](_checked(flag, v, "finite number in (0, 16]", ok))
        elif flag == "--theme":
            var v = _value(args, i, flag, inline)
            opts.theme = Optional[String](
                _checked(flag, v, "'dark' or 'light'", v == "dark" or v == "light")
            )
        elif flag == "--out":
            opts.out = Optional[String](_value(args, i, flag, inline))
        elif flag == "--interactive":
            opts.interactive = Optional[String](_value(args, i, flag, inline))
        elif flag == "--requires-jspi":
            if inline:
                opts.requires_jspi = _bool("--requires-jspi", inline.value())
            elif i + 1 < len(args) and (args[i + 1] == "true" or args[i + 1] == "false"):
                i += 1
                opts.requires_jspi = args[i] == "true"
            else:
                opts.requires_jspi = True
        elif flag == "--no-webgpu":
            opts.no_webgpu = True
        elif flag == "--webgl2":
            opts.webgl2 = True
        elif flag == "--font-pack":
            opts.font_pack = Optional[String](_value(args, i, flag, inline))
        elif flag == "--fixture":
            opts.fixture = Optional[String](_value(args, i, flag, inline))
        elif flag == "--seed":
            var v = _value(args, i, flag, inline)
            var n = _parse_uint(v, 18446744073709551615)
            if not n:
                raise usage_fmt("invalid --seed '" + v + "': expected unsigned integer")
            opts.seed = n.value()
        elif flag == "--clock":
            opts.clock = Optional[String](_value(args, i, flag, inline))
        elif flag == "--script":
            opts.script = Optional[String](_value(args, i, flag, inline))
        elif flag == "--base-rev":
            opts.base_rev = Optional[String](_value(args, i, flag, inline))
        elif flag == "--head-rev":
            opts.head_rev = Optional[String](_value(args, i, flag, inline))
        elif flag == "--base-ref":
            opts.base_ref = Optional[String](_value(args, i, flag, inline))
        elif flag == "--head-ref":
            opts.head_ref = Optional[String](_value(args, i, flag, inline))
        elif flag == "--no-git":
            opts.no_git = True
        elif flag == "--handoff-displacement":
            var v = _value(args, i, flag, inline)
            var d = _parse_f64(v)
            var ok = False
            if d:
                var x = d.value()
                ok = x - x == 0 and x >= 0.0
            opts.handoff_displacement = Optional[String](
                _checked(flag, v, "finite number >= 0", ok)
            )
        elif flag == "--app-bin":
            opts.app_bin = Optional[String](_value(args, i, flag, inline))
        elif flag == "--manifest-path":
            opts.manifest_path = Optional[String](_value(args, i, flag, inline))
        elif flag == "-p" or flag == "--package":
            opts.package = Optional[String](_value(args, i, "--package", inline))
        elif flag == "--bin":
            opts.bin = Optional[String](_value(args, i, flag, inline))
        elif flag == "-F" or flag == "--features":
            var v = _value(args, i, "--features", inline)
            for feat in v.split(","):
                var t = _trimmed(String(feat))
                if t.byte_length() > 0:
                    opts.features.append(t)
        elif flag == "--verify":
            opts.verify = Optional[String](_value(args, i, flag, inline))
        elif flag == "--force":
            opts.force = True
        elif flag == "--json":
            opts.json = True
        else:
            raise usage_fmt("unknown argument for `rune preview`: " + flag)
        i += 1

    if opts.verify:
        if (
            opts.story
            or opts.head
            or opts.baseline
            or opts.interactive
            or opts.out
            or opts.app_bin
            or opts.manifest_path
        ):
            raise CliError.usage("--verify cannot be combined with preview bundle build flags")
        return Command.Preview(opts^)

    if opts.story:
        if _trimmed(opts.story.value()).byte_length() > 0:
            return Command.Preview(opts^)
        raise CliError.usage("--story must not be empty")
    raise CliError.usage("`rune preview` requires --story <name> (or --verify <bundle-dir>)")
