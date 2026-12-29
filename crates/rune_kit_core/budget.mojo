# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-kit-core/src/budget.rs (part 141.1).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cache budget (budget.rs). Not ported yet: blocked.

Blocker: budget.rs reads `rune::commit_generation`, `rune::runtime_commit_generation`,
`rune::is_live_commit` and `rune::time::now` (rune-runtime `cx.rs` and `companion.rs`, not ported;
no plan step covers them). Port those (or an injected clock and generation source) first."""
