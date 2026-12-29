# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/main.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Process entry point: runs the CLI and maps a `CliError` to a message on stderr and an exit code.

Deviation: `rune_cli::run_os` (args, bundle and every subcommand, parts 144.9 and later) is not ported, so
`main` reports that gap as a `CliError` with exit code 2 instead of dispatching.
"""

from std.sys import exit, stderr

from rune_cli.lib import CliError, exit_code_for_error


def report_error(err: CliError) -> Int32:
    """Rust `main` error arm: prints `rune: <message>` to stderr when the message is non-empty; returns the exit code."""
    if err.message.byte_length() > 0:
        print("rune: " + err.message, file=stderr)
    return exit_code_for_error(err)


def main():
    var err = CliError.usage("run_os is not ported yet (part 144.9 and later)")
    exit(Int(report_error(err)))
