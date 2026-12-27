# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/edit/hints.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Copyable edit and IME display splice records used to validate text-layout hints."""


@fieldwise_init
struct EditSplice(Copyable, ImplicitlyCopyable, Equatable):
    var prev_rev: UInt64
    var new_rev: UInt64
    var prev_hash: UInt64
    var new_hash: UInt64
    var at: UInt32
    var removed: UInt32
    var inserted: UInt32


@fieldwise_init
struct DisplaySplice(Copyable, ImplicitlyCopyable, Equatable):
    var display_hash: UInt64
    var at: UInt32
    var removed: UInt32
    var inserted: UInt32


@fieldwise_init
struct EditHintRecord(Copyable, ImplicitlyCopyable):
    var ptr: UInt
    var len: UInt
    var model_id: UInt64
    var rev: UInt64
    var text_hash: UInt64
    var preedit: Optional[DisplaySplice]
    var certified_shape_key: Optional[UInt64]
    var prev_edit: Optional[EditSplice]
    var last_edit: Optional[EditSplice]

    def content_hash(self) -> UInt64:
        if self.preedit:
            return self.preedit.value().display_hash
        return self.text_hash
