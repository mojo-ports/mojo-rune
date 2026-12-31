# Ported from Rune, crates/rune-transfer/src/clipboard/x11.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Platform independent X11 clipboard target and INCR helpers.

The live XCB protocol and wire modules remain separate platform modules. This module contains the
bounded atom cache, MIME target conversion, selection bookkeeping, and incremental transfer state
used by those adapters.

Deviations:
- Atom names are owned Strings in bounded lists instead of Arc string map keys. The cache holds at
  most the pinned core names and 512 dynamic names.
"""

from std.memory import ArcPointer
from rune_thread.sync import Condvar, Mutex
from rune_transfer.clipboard.mime import MIME_TEXT_PLAIN, MIME_TEXT_UTF8, is_plain_text, match_offered
from rune_transfer.clipboard.offer import (
    ClipboardOffer,
    MIME_PASSWORD_HINT,
    SelectionKind,
    normalize_offered_types,
)
from rune_transfer.clipboard.html import push_utf8, utf8_decode_at
from rune_transfer.clipboard.uri_list import _valid_utf8

comptime MAX_DYNAMIC_ATOMS = 512
comptime X11_TEXT_PROBE_ORDER = (
    "UTF8_STRING",
    MIME_TEXT_UTF8,
    MIME_TEXT_PLAIN,
    "STRING",
    "TEXT",
)
def _is_core_atom(atoms: List[UInt32], atom: UInt32) -> Bool:
    for known in atoms:
        if known == atom:
            return True
    return False


def _is_metadata_atom(name: String) -> Bool:
    return (
        name == "TARGETS"
        or name == "TIMESTAMP"
        or name == "MULTIPLE"
        or name == "SAVE_TARGETS"
        or name == "DELETE"
        or name == "INSERT_SELECTION"
        or name == "INSERT_PROPERTY"
        or name == "ATOM_PAIR"
    )


struct AtomCache(Movable):
    """Bounded bidirectional atom cache. Core protocol atoms are pinned."""

    var _core_atoms: List[UInt32]
    var _names: List[String]
    var _atoms: List[UInt32]
    var _dynamic_atoms: List[UInt32]

    def __init__(out self):
        self._core_atoms = List[UInt32]()
        self._names = List[String]()
        self._atoms = List[UInt32]()
        self._dynamic_atoms = List[UInt32]()

    @staticmethod
    def with_core(core: List[Tuple[String, UInt32]]) -> AtomCache:
        var cache = AtomCache()
        for pair in core:
            if pair[1] == 0:
                continue
            cache._core_atoms.append(pair[1])
            cache._names.append(pair[0].copy())
            cache._atoms.append(pair[1])
        return cache^

    def get_atom(self, name: String) -> Optional[UInt32]:
        for i in range(len(self._names)):
            if self._names[i] == name:
                return self._atoms[i]
        return None

    def get_name(self, atom: UInt32) -> Optional[String]:
        for i in range(len(self._atoms)):
            if self._atoms[i] == atom:
                return self._names[i].copy()
        return None

    def _remove_dynamic_atom(mut self, atom: UInt32):
        var i = 0
        while i < len(self._dynamic_atoms):
            if self._dynamic_atoms[i] == atom:
                _ = self._dynamic_atoms.pop(i)
            else:
                i += 1

    def _remove_mapping_for_name(mut self, name: String):
        var i = 0
        while i < len(self._names):
            if self._names[i] == name and not _is_core_atom(self._core_atoms, self._atoms[i]):
                var removed = self._atoms[i]
                _ = self._names.pop(i)
                _ = self._atoms.pop(i)
                self._remove_dynamic_atom(removed)
            else:
                i += 1

    def _remove_mapping_for_atom(mut self, atom: UInt32):
        if _is_core_atom(self._core_atoms, atom):
            return
        var i = 0
        while i < len(self._atoms):
            if self._atoms[i] == atom:
                _ = self._names.pop(i)
                _ = self._atoms.pop(i)
            else:
                i += 1
        self._remove_dynamic_atom(atom)

    def insert(mut self, var name: String, atom: UInt32):
        if atom == 0 or _is_core_atom(self._core_atoms, atom):
            return
        var old = self.get_atom(name)
        if old and old.value() == atom:
            var reverse = self.get_name(atom)
            if reverse and reverse.value() == name:
                return
        if old and _is_core_atom(self._core_atoms, old.value()):
            return
        if old:
            self._remove_mapping_for_name(name)
        self._remove_mapping_for_atom(atom)
        while len(self._dynamic_atoms) >= MAX_DYNAMIC_ATOMS:
            var evicted = self._dynamic_atoms.pop(0)
            self._remove_mapping_for_atom(evicted)
        self._names.append(name^)
        self._atoms.append(atom)
        self._dynamic_atoms.append(atom)

    def dynamic_len(self) -> Int:
        return len(self._dynamic_atoms)


def x11_offered_target_names(offer_mimes: List[String], secret: Bool) -> List[String]:
    """Deduplicated offered MIME targets, plain-text aliases, and optional secret hint."""
    var out = List[String]()
    var has_plain = False
    for name in offer_mimes:
        if name.byte_length() > 0:
            var found = False
            for old in out:
                if old == name:
                    found = True
                    break
            if not found:
                out.append(name.copy())
        if is_plain_text(name):
            has_plain = True
    if has_plain:
        var aliases: List[String] = ["UTF8_STRING", "STRING", "TEXT"]
        for alias in aliases:
            var found = False
            for old in out:
                if old == alias:
                    found = True
                    break
            if not found:
                out.append(alias.copy())
    if secret:
        var found_hint = False
        for old in out:
            if old == MIME_PASSWORD_HINT:
                found_hint = True
                break
        if not found_hint:
            out.append(String(MIME_PASSWORD_HINT))
    return out^


def x11_save_targets_names(offer_mimes: List[String]) -> List[String]:
    """Data targets to hand off at exit, excluding X11 metadata and password hints."""
    var out = List[String]()
    for name in x11_offered_target_names(offer_mimes, False):
        if name != MIME_PASSWORD_HINT and not _is_metadata_atom(name):
            out.append(name.copy())
    return out^


def x11_resolve_target_mime(requested: String, offer_mimes: List[String]) -> Optional[String]:
    return match_offered(offer_mimes, requested)


def x11_filter_advertised_targets(names: List[String]) -> List[String]:
    var data_names = List[String]()
    for name in names:
        if not _is_metadata_atom(name):
            data_names.append(name.copy())
    return normalize_offered_types(data_names)


def x11_selection_atom(kind: SelectionKind, clipboard_atom: UInt32, primary_atom: UInt32) -> UInt32:
    if kind == SelectionKind.Clipboard:
        return clipboard_atom
    return primary_atom


def x11_text_probe_order() -> List[String]:
    var out = List[String]()
    out.append("UTF8_STRING")
    out.append(String(MIME_TEXT_UTF8))
    out.append(String(MIME_TEXT_PLAIN))
    out.append("STRING")
    out.append("TEXT")
    return out^


def x11_display_available(display: Optional[String]) -> Bool:
    return Bool(display) and display.value().byte_length() > 0


def x11_should_save_targets(kind: SelectionKind, secret: Bool) -> Bool:
    return kind == SelectionKind.Clipboard and not secret


def x11_advertised_metadata_atoms(
    kind: SelectionKind,
    secret: Bool,
    targets: UInt32,
    timestamp: UInt32,
    multiple: UInt32,
    save_targets: UInt32,
) -> List[UInt32]:
    var out: List[UInt32] = [targets, timestamp, multiple]
    if x11_should_save_targets(kind, secret):
        out.append(save_targets)
    return out^


def x11_reply_type_atom(requested_target: UInt32, text_atom: UInt32, utf8_string_atom: UInt32) -> UInt32:
    if requested_target == text_atom:
        return utf8_string_atom
    return requested_target


def x11_encode_string_target(bytes: List[UInt8]) -> Optional[List[UInt8]]:
    """Encodes UTF-8 as X11 STRING (Latin-1); returns None for invalid or non-Latin-1 input."""
    if not _valid_utf8(bytes):
        return None
    var out = List[UInt8]()
    var i = 0
    while i < len(bytes):
        var decoded = utf8_decode_at(bytes, i)
        if decoded[0] > 0xFF:
            return None
        out.append(UInt8(decoded[0]))
        i += decoded[1]
    return Optional[List[UInt8]](out^)


def x11_normalize_text_bytes(
    requested: String,
    matched_target: String,
    reply_is_string: Bool,
    var bytes: List[UInt8],
) -> List[UInt8]:
    """Converts legacy Latin-1 STRING/TEXT replies to UTF-8 for plain-text reads."""
    if not is_plain_text(requested) or requested.lower() == "string":
        return bytes^
    if _valid_utf8(bytes):
        return bytes^
    if (
        matched_target.lower() != "string"
        and matched_target.lower() != "text"
        and not reply_is_string
    ):
        return bytes^
    var out = List[UInt8]()
    for byte in bytes:
        push_utf8(out, Int(byte))
    return out^


def x11_should_clear_ownership(
    selection: UInt32, owned_selection: UInt32, owner: UInt32, our_window: UInt32
) -> Bool:
    return selection == owned_selection and owner == our_window


def x11_matches_selection_notify(
    requestor: UInt32,
    selection: UInt32,
    target: UInt32,
    property: UInt32,
    expected_requestor: UInt32,
    expected_selection: UInt32,
    expected_target: UInt32,
    expected_property: UInt32,
    none_atom: UInt32,
) -> Optional[Bool]:
    if requestor != expected_requestor or selection != expected_selection or target != expected_target:
        return None
    if property == none_atom:
        return False
    if property == expected_property:
        return True
    return None


def x11_unwatched_incr_windows(
    our_window: UInt32, removed_windows: List[UInt32], remaining_windows: List[UInt32]
) -> List[UInt32]:
    var out = List[UInt32]()
    for window in removed_windows:
        if window == our_window:
            continue
        var found = False
        for old in out:
            if old == window:
                found = True
                break
        if not found:
            out.append(window)
    var filtered = List[UInt32]()
    for window in out:
        var active = False
        for remaining in remaining_windows:
            if remaining == window:
                active = True
                break
        if not active:
            filtered.append(window)
    var i = 1
    while i < len(filtered):
        var j = i
        while j > 0 and filtered[j - 1] > filtered[j]:
            var before = filtered[j - 1]
            filtered[j - 1] = filtered[j]
            filtered[j] = before
            j -= 1
        i += 1
    return filtered^


enum IncrReceiveStep(Copyable, ImplicitlyCopyable, Equatable):
    case NeedMore
    case Complete
    case TooLarge


struct IncrSender(Movable):
    """Chunk sender for an X11 INCR transfer; the final chunk is empty."""

    var _bytes: List[UInt8]
    var _offset: Int
    var _chunk_size: Int
    var _sent_terminator: Bool

    def __init__(out self, var bytes: List[UInt8], chunk_size: Int):
        self._bytes = bytes^
        self._offset = 0
        self._chunk_size = max(1, chunk_size)
        self._sent_terminator = False

    def next_chunk(mut self) -> List[UInt8]:
        if self._offset >= len(self._bytes):
            self._sent_terminator = True
            return List[UInt8]()
        var end = min(self._offset + self._chunk_size, len(self._bytes))
        var chunk = List[UInt8]()
        chunk.extend(self._bytes[self._offset : end])
        self._offset = end
        return chunk^

    def is_done(self) -> Bool:
        return self._sent_terminator


struct IncrReceiver(Movable):
    """Bounded buffer for an X11 INCR receive."""

    var _bytes: List[UInt8]
    var _max_bytes: Int

    def __init__(out self, max_bytes: Int):
        self._bytes = List[UInt8]()
        self._max_bytes = max_bytes

    def push_chunk(mut self, chunk: List[UInt8]) -> IncrReceiveStep:
        if len(chunk) == 0:
            return IncrReceiveStep.Complete
        if len(self._bytes) + len(chunk) > self._max_bytes:
            return IncrReceiveStep.TooLarge
        self._bytes.extend(chunk.copy())
        return IncrReceiveStep.NeedMore

    def into_bytes(var self) -> List[UInt8]:
        var out = List[UInt8]()
        swap(out, self._bytes)
        return out^


struct X11WriteResult(Copyable, Movable):
    """Result delivered by an X11 clipboard worker after a write attempt."""

    var ok: Bool
    var message: String

    def __init__(out self, ok: Bool, var message: String):
        self.ok = ok
        self.message = message^

    @staticmethod
    def success() -> X11WriteResult:
        return X11WriteResult(True, String(""))

    @staticmethod
    def failure(message: String) -> X11WriteResult:
        return X11WriteResult(False, message)


struct _X11WriteState(Movable):
    var lock: Mutex
    var ready: Condvar
    var phase: Int
    var result: X11WriteResult

    def __init__(out self):
        self.lock = Mutex()
        self.ready = Condvar()
        self.phase = 0
        self.result = X11WriteResult.failure(String(""))


struct X11WriteReply(Copyable, Movable):
    """Shared reply cell for one write handed to an X11 worker.

    Call claim before the worker starts writing. If it returns false, a waiter timed out and
    cancelled the unclaimed write. Complete publishes the definitive result for a claimed write.
    """

    var _inner: ArcPointer[_X11WriteState]

    def __init__(out self):
        self._inner = ArcPointer[_X11WriteState](_X11WriteState())

    def __init__(out self, *, copy: Self):
        self._inner = copy._inner

    def claim(self) -> Bool:
        self._inner[].lock.lock()
        var claimed = self._inner[].phase == 0
        if claimed:
            self._inner[].phase = 1
        self._inner[].lock.unlock()
        return claimed

    def complete(mut self, var result: X11WriteResult):
        self._inner[].lock.lock()
        if self._inner[].phase == 0 or self._inner[].phase == 1:
            self._inner[].result = result^
            self._inner[].phase = 3
            self._inner[].ready.notify_all()
        self._inner[].lock.unlock()

    def close(mut self):
        self.complete(X11WriteResult.failure(String("X11 clipboard write channel closed")))

    def wait(mut self, offer: ClipboardOffer, timeout_ns: Int) -> X11WriteResult:
        self._inner[].lock.lock()
        while self._inner[].phase == 0:
            if self._inner[].ready.wait_timeout(self._inner[].lock, timeout_ns):
                if self._inner[].phase == 0:
                    self._inner[].phase = 2
                    self._inner[].lock.unlock()
                    offer.fire_lost()
                    return X11WriteResult.failure(String("X11 clipboard write timed out"))
        if self._inner[].phase == 2:
            self._inner[].lock.unlock()
            return X11WriteResult.failure(String("X11 clipboard write timed out"))
        while self._inner[].phase == 1:
            self._inner[].ready.wait(self._inner[].lock)
        var result = self._inner[].result.copy()
        self._inner[].lock.unlock()
        if not result.ok and result.message == "X11 clipboard write channel closed":
            offer.fire_lost()
        return result^


def x11_wait_write_reply(
    offer: ClipboardOffer, mut reply: X11WriteReply, timeout_ns: Int
) -> X11WriteResult:
    """Cancels an unclaimed timeout; waits for a definitive result after a worker claims it."""
    return reply.wait(offer, timeout_ns)
