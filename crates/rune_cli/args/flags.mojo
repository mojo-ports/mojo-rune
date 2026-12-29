# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/args/flags.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared flag-splitting and value helpers for the `rune` argument parsers.

Deviations from Rust:
- Rust `Result<_, CliError>` is `raises` with `Error(message)`. The usage/error split of
  `usage_fmt` / `error_fmt` is not carried yet; it returns when CliError (part 144.2) is ported.
- Rust borrows `&str` out of the argument slice; here `value_or_next` returns an owned `String`.
- `split_flag` returns `(key, value)` where `value` is `None` when there is no inline `=value`.
"""


def split_flag(arg: String) -> Tuple[String, Optional[String]]:
    """Splits `--flag=value` into `("--flag", Some("value"))`; any other argument is returned whole."""
    var eq = arg.find("=")
    if eq:
        var at = eq.value()
        var key = String(arg[byte=0:at])
        if key.startswith("--"):
            return (key, Optional[String](String(arg[byte=at + 1 :])))
    return (arg, None)


def value_or_next(
    args: List[String], mut i: Int, flag: String, inline: Optional[String]
) raises -> String:
    """Returns the inline value when present, otherwise advances `i` and returns the next argument."""
    if inline:
        return inline.value()
    i += 1
    if i < len(args):
        return args[i]
    raise Error(flag + " requires a value")


def parse_bool_flag(flag: String, value: String) raises -> Bool:
    """Parses exactly `true` or `false`."""
    if value == "true":
        return True
    if value == "false":
        return False
    raise Error("invalid " + flag + " '" + value + "'; expected true or false")
