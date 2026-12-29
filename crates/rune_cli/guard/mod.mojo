# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/guard.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Embedded Rust syntax-contract guard for live hot patching: outcome, error and check entry points.

The types and the three public checks: `contract`, `check_edit` and `check_edit_in_crate`, which delegate to
`guard/analyze` (part 144.6). The submodules `lex`, `parse` and `expr` are reached through `analyze`.

Deviations from Rust:
- `GuardOutcome` is a struct with an `kind` tag (`OUTCOME_*`) and a `message` used by `SyntaxError`, not an enum.
- `GuardError` is a value struct; the Rust `std::error::Error` impl is not needed.
"""

comptime OUTCOME_COMPATIBLE = 0
comptime OUTCOME_RESTART_NEEDED = 1
comptime OUTCOME_SYNTAX_ERROR = 2

from std.collections import Set

from rune_cli.`guard`.analyze import collect_crate_pinned, contract_with_pinned


struct GuardError(Copyable, Equatable, ImplicitlyCopyable, Movable, Writable):
    """Rust `GuardError`: a lexical or structural parse failure during guard checks."""

    var message: String

    def __init__(out self, var message: String):
        self.message = message^

    def __eq__(self, other: Self) -> Bool:
        return self.message == other.message

    def write_to(self, mut writer: Some[Writer]):
        """Rust `Display for GuardError`: the message only."""
        writer.write(self.message)


struct GuardOutcome(Copyable, Equatable, ImplicitlyCopyable, Movable):
    """Rust `GuardOutcome`: `kind` is OUTCOME_COMPATIBLE, OUTCOME_RESTART_NEEDED or OUTCOME_SYNTAX_ERROR;
    `message` is set only for OUTCOME_SYNTAX_ERROR."""

    var kind: Int
    var message: String

    def __init__(out self, kind: Int, var message: String):
        self.kind = kind
        self.message = message^

    def __eq__(self, other: Self) -> Bool:
        return self.kind == other.kind and self.message == other.message


def contract(src: String) raises -> String:
    """Rust `contract(src)`: the persistent layout/ABI contract fingerprint of one source file."""
    return contract_with_pinned(src, False, Set[String]())


def check_edit(before: String, after: String) -> GuardOutcome:
    """Rust `check_edit(before, after)`: single-file mode, no sibling crate files."""
    return _check_edit_with_pinned(before, after, False, Set[String]())


def check_edit_in_crate(before: String, after: String, other_sources: List[String]) -> GuardOutcome:
    """Rust `check_edit_in_crate`: also checks sibling crate `.rs` files for cross-file pinning."""
    var collected = collect_crate_pinned(other_sources)
    return _check_edit_with_pinned(before, after, collected[0], collected[1].copy())


def _check_edit_with_pinned(
    before: String, after: String, has_crate: Bool, pinned: Set[String]
) -> GuardOutcome:
    """Rust `check_edit_with_pinned`. The after-source error wins when both fail, as the Rust match arm
    `(_, Err(e)) | (Err(e), _)` reports it."""
    var before_ok = True
    var before_out = String()
    var before_err = String()
    try:
        before_out = contract_with_pinned(before, has_crate, pinned.copy())
    except e:
        before_ok = False
        before_err = String(e)
    var after_ok = True
    var after_out = String()
    var after_err = String()
    try:
        after_out = contract_with_pinned(after, has_crate, pinned.copy())
    except e:
        after_ok = False
        after_err = String(e)
    if not after_ok:
        return GuardOutcome(OUTCOME_SYNTAX_ERROR, after_err)
    if not before_ok:
        return GuardOutcome(OUTCOME_SYNTAX_ERROR, before_err)
    if before_out == after_out:
        return GuardOutcome(OUTCOME_COMPATIBLE, String())
    return GuardOutcome(OUTCOME_RESTART_NEEDED, String())
