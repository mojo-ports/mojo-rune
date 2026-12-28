# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/edit/hints.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Eight-slot, caller-owned edit-hint registry with upstream replacement semantics."""
from rune_text_types.tt_edit_hint_records import DisplaySplice, EditHintRecord, EditSplice
from rune_text_types.tt_edit_hint_certify import certify_edit_hint_shape

comptime EDIT_HINT_SLOTS: Int = 8
comptime EditTuple = Tuple[UInt64, UInt64, UInt64, UInt64, UInt32, UInt32, UInt32]


struct EditHintRegistry:
    var _slots: List[Optional[EditHintRecord]]
    var _next: Int

    def __init__(out self):
        self._slots = List[Optional[EditHintRecord]]()
        for _ in range(EDIT_HINT_SLOTS):
            self._slots.append(None)
        self._next = 0

    def _insert(mut self, hint: EditHintRecord):
        for i in range(EDIT_HINT_SLOTS):
            if self._slots[i] and self._slots[i].value().ptr == hint.ptr:
                self._slots[i] = Optional(hint)
                return
        for i in range(EDIT_HINT_SLOTS):
            if not self._slots[i]:
                self._slots[i] = Optional(hint)
                return
        self._slots[self._next] = Optional(hint)
        self._next = (self._next + 1) % EDIT_HINT_SLOTS

    def note_edit(
        mut self,
        ptr: UInt,
        length: UInt,
        model_id: UInt64,
        rev: UInt64,
        content_hash: UInt64,
        last_edit: Optional[EditTuple] = None,
    ):
        var splice: Optional[EditSplice] = None
        if last_edit:
            var item = last_edit.value()
            splice = Optional(EditSplice(item[0], item[1], item[2], item[3], item[4], item[5], item[6]))
        self._insert(EditHintRecord(ptr, length, model_id, rev, content_hash, None, None, None, splice))

    def note_preedit(
        mut self,
        ptr: UInt,
        length: UInt,
        model_id: UInt64,
        rev: UInt64,
        content_hash: UInt64,
        preedit: Tuple[UInt64, UInt32, UInt32, UInt32],
        last_edit: Optional[EditTuple] = None,
    ):
        var item = preedit
        var display = DisplaySplice(item[0], item[1], item[2], item[3])
        var splice: Optional[EditSplice] = None
        if last_edit:
            var edit = last_edit.value()
            splice = Optional(EditSplice(edit[0], edit[1], edit[2], edit[3], edit[4], edit[5], edit[6]))
        self._insert(EditHintRecord(ptr, length, model_id, rev, content_hash, Optional(display), None, None, splice))

    def note_previous_edit(
        mut self,
        ptr: UInt,
        length: UInt,
        model_id: UInt64,
        rev: UInt64,
        previous: Optional[EditTuple],
    ):
        var splice: Optional[EditSplice] = None
        if previous:
            var item = previous.value()
            splice = Optional(EditSplice(item[0], item[1], item[2], item[3], item[4], item[5], item[6]))
        for i in range(EDIT_HINT_SLOTS):
            if self._slots[i]:
                var hint = self._slots[i].value()
                if hint.ptr == ptr and hint.len == length and hint.model_id == model_id and hint.rev == rev:
                    hint.prev_edit = splice
                    hint.certified_shape_key = None
                    self._slots[i] = Optional(hint)
                    return

    def certify_shape(mut self, ptr: UInt, length: UInt, content_hash: UInt64, shape_key: UInt64):
        for i in range(EDIT_HINT_SLOTS):
            if self._slots[i]:
                var hint = self._slots[i].value()
                if hint.ptr == ptr and hint.len == length and hint.content_hash() == content_hash:
                    self._slots[i] = Optional(certify_edit_hint_shape(hint, ptr, length, content_hash, shape_key))
                    return

    def lookup(self, ptr: UInt, length: UInt) -> Optional[EditHintRecord]:
        for i in range(EDIT_HINT_SLOTS):
            if self._slots[i]:
                var hint = self._slots[i].value()
                if hint.ptr == ptr and hint.len == length:
                    return Optional(hint)
        return None

    def hint_content_hash(self, ptr: UInt, length: UInt) -> Optional[UInt64]:
        var hint = self.lookup(ptr, length)
        if hint:
            return Optional(hint.value().content_hash())
        return None

    def evict_model(mut self, model_id: UInt64):
        for i in range(EDIT_HINT_SLOTS):
            if self._slots[i] and self._slots[i].value().model_id == model_id:
                self._slots[i] = None

    def clear(mut self):
        for i in range(EDIT_HINT_SLOTS):
            self._slots[i] = None
        self._next = 0
