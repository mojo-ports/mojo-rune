# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/lib.rs (CliError, constants, default_patches, cargo_program)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Crate root of rune-cli: structured CLI error, build metadata and environment-derived constants.

Deviations from Rust:
- `env!("RUNE_BUILD_REV")`, `env!("RUNE_DEFAULT_REV")` and `env!("RUNE_DEFAULT_PATCHES")` are compile-time
  in Rust; here they are read at run time with `getenv` through `build_rev()`, `default_rev()` and
  `default_patches()`, which return "" or an empty list when unset.
- `CliError` is a plain value struct, not a `std::error::Error`; `run` / `run_os` (need args, bundle and
  the subcommand modules) are deferred to later parts of 144.
- `Vec<String>` is `List[String]`; `Option` results are `Optional`.
"""

from std.os import getenv


comptime DEFAULT_REPO_URL = "https://github.com/anomalyco/rune"
comptime REQUIRED_DX_VERSION = "0.7.10"


struct CliError(Copyable, Equatable, ImplicitlyCopyable, Writable):
    """Rust `CliError`: user-facing message and process exit code."""

    var message: String
    var exit_code: Int32

    def __init__(out self, var message: String, exit_code: Int32):
        self.message = message^
        self.exit_code = exit_code

    @staticmethod
    def new(var message: String) -> CliError:
        """Rust `CliError::new`: exit code 1."""
        return CliError(message^, 1)

    @staticmethod
    def usage(var message: String) -> CliError:
        """Rust `CliError::usage`: exit code 2."""
        return CliError(message^, 2)

    @staticmethod
    def with_code(var message: String, exit_code: Int32) -> CliError:
        """Rust `CliError::with_code`."""
        return CliError(message^, exit_code)

    def __eq__(self, other: Self) -> Bool:
        return self.message == other.message and self.exit_code == other.exit_code

    def write_to(self, mut writer: Some[Writer]):
        """Rust `Display for CliError`: the message only."""
        writer.write(self.message)


def exit_code_for_error(err: CliError) -> Int32:
    """Rust `exit_code_for_error`: maps a 0 code to 1, keeps every other code."""
    if err.exit_code == 0:
        return 1
    return err.exit_code


def build_rev() -> String:
    """Rust `BUILD_REV`: git commit this CLI was built from ("" outside a git checkout).

    Deviation: read at run time from RUNE_BUILD_REV, since Mojo has no `env!`.
    """
    return getenv("RUNE_BUILD_REV", "")


def default_rev() -> String:
    """Rust `DEFAULT_REV`: verified upstream revision captured at build time ("" when unknown).

    Deviation: read at run time from RUNE_DEFAULT_REV.
    """
    return getenv("RUNE_DEFAULT_REV", "")


def default_patches() -> List[String]:
    """Rust `default_patches`: comma-separated RUNE_DEFAULT_PATCHES, trimmed, empties dropped."""
    var out = List[String]()
    for part in getenv("RUNE_DEFAULT_PATCHES", "").split(","):
        var s = String(part.strip())
        if s.byte_length() > 0:
            out.append(s)
    return out^


def cargo_program() -> String:
    """Rust `cargo_program`: `$CARGO` when set, else `cargo`."""
    return getenv("CARGO", "cargo")


# Deferred (need unported parts; one-line markers):
# - run, run_os, run_command: need args::parse_os_with_extras (144.9), bundle and every subcommand module.
