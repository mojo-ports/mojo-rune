# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/src/lib.rs (Token)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A token type: an index into Highlights' Zed capture names (`0` is `Token::NONE`).

Only the type is ported here; the capture-name table lives in `langs` (not yet ported).
"""


@fieldwise_init
struct Token(Copyable, ImplicitlyCopyable, Equatable):
    var id: UInt8

    def __eq__(self, other: Token) -> Bool:
        return self.id == other.id

    def __ne__(self, other: Token) -> Bool:
        return self.id != other.id


def token_none() -> Token:
    """`Token::NONE`: text no lexer rule matched (also used as `None` by the lookups)."""
    return Token(0)
