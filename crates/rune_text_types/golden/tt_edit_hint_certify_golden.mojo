# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/edit/hints.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_edit_hint_certify import certify_edit_hint_shape
from rune_text_types.tt_edit_hint_records import DisplaySplice, EditHintRecord


def emit(hint: EditHintRecord, ptr: UInt, length: UInt, hash: UInt64, key: UInt64):
    var result = certify_edit_hint_shape(hint, ptr, length, hash, key)
    var certified_key: UInt64 = 0
    if result.certified_shape_key:
        certified_key = result.certified_shape_key.value()
    print(UInt8(Bool(result.certified_shape_key)), certified_key)

def main():
    var base = EditHintRecord(10, 20, 3, 4, 111, None, None, None, None)
    emit(base, UInt(10), UInt(20), UInt64(111), UInt64(999))
    emit(base, UInt(11), UInt(20), UInt64(111), UInt64(9))
    emit(base, UInt(10), UInt(21), UInt64(111), UInt64(9))
    emit(base, UInt(10), UInt(20), UInt64(112), UInt64(9))
    var preedit = EditHintRecord(5, 9, 3, 4, 111, Optional(DisplaySplice(222, 2, 1, 3)), None, None, None)
    var display = preedit.preedit.value()
    print("snapshot", preedit.model_id, preedit.rev, display.at, display.removed, display.inserted)
    emit(preedit, UInt(5), UInt(9), UInt64(222), UInt64(77))
    emit(preedit, UInt(5), UInt(9), UInt64(111), UInt64(77))
