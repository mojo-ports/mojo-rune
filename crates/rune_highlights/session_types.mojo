# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/src/session/types.rs (LineEnding)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Original line terminator of a line (only the enum; the session is not ported yet)."""


enum LineEnding(Copyable, ImplicitlyCopyable):
    case NoEnding
    case Lf
    case Crlf
    case Cr
