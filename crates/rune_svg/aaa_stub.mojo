# STAND-IN (step 69 not ported). Mirrors crates/rune-svg/src/aaa/mod.rs `pub enum Rule { NonZero, EvenOdd }`
# so the compile module can carry fill and clip rules. Replace with the real aaa port in step 69.
# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/aaa/mod.rs (Rule only).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fill rule stand-in: RULE_NONZERO and RULE_EVENODD."""

comptime RULE_NONZERO: Int = 0
comptime RULE_EVENODD: Int = 1
