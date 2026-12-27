# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/edit/hints.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_edit_hint_records import DisplaySplice, EditHintRecord, EditSplice


def main():
    var edit = EditSplice(10, 11, 101, 202, 3, 2, 4)
    print("edit", edit.prev_rev, edit.new_rev, edit.prev_hash, edit.new_hash, edit.at, edit.removed, edit.inserted)
    var display = DisplaySplice(303, 1, 0, 5)
    print("display", display.display_hash, display.at, display.removed, display.inserted)
    var committed = EditHintRecord(7, 20, 3, 4, 111, None, None, None, None)
    var preedit = EditHintRecord(7, 20, 3, 4, 111, Optional(display), None, None, None)
    print("record", committed.ptr, committed.len, committed.model_id, committed.rev, committed.text_hash,
          UInt8(Bool(committed.certified_shape_key)), UInt8(Bool(committed.prev_edit)), UInt8(Bool(committed.last_edit)))
    print("committed", committed.content_hash())
    print("record", preedit.ptr, preedit.len, preedit.model_id, preedit.rev, preedit.text_hash,
          UInt8(Bool(preedit.certified_shape_key)), UInt8(Bool(preedit.prev_edit)), UInt8(Bool(preedit.last_edit)))
    print("preedit", preedit.content_hash())
