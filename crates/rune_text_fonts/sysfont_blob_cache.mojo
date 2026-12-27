# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/blobs.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.ffi import external_call
from std.memory import ArcPointer, Pointer
from std.sys import size_of

from rune_text_fonts.fonts_blob import BlobIds
from rune_text_fonts.sysfont_dirs import _path_key
from rune_text_fonts.sysfont_file_loader import SystemFontFile, load_file


comptime MAX_BLOB_ENTRIES = 256
comptime MAX_BLOB_BYTES = 512 * 1024 * 1024
comptime IDLE_BLOB_ENTRIES = 8
comptime IDLE_BLOB_BYTES = 4 * 1024 * 1024


struct _BlobBacking(Movable):
    var file: SystemFontFile
    var counter: Pointer[UInt, MutUntrackedOrigin]

    def __init__(out self, var file: SystemFontFile):
        self.file = file^
        var address = external_call["malloc", UInt](UInt(size_of[UInt]()))
        if not address:
            external_call["abort", NoneType]()
        self.counter = Pointer[UInt, MutUntrackedOrigin](unsafe_from_address=Int(address))
        self.counter[] = 1

    def __deinit__(deinit self):
        external_call["free", NoneType](UInt(Int(self.counter)))


struct SystemFontBlob(Copyable):
    """A shared immutable file handle whose cache uses a single-threaded reference count."""

    var _backing: ArcPointer[_BlobBacking]
    var _id: UInt64

    def __init__(out self, var file: SystemFontFile, mut ids: BlobIds):
        self._backing = ArcPointer(_BlobBacking(file^))
        self._id = ids.take()

    def __init__(out self, *, copy: Self):
        var counter = copy._backing[].counter
        counter[] += 1
        self._backing = copy._backing.copy()
        self._id = copy._id

    def __deinit__(deinit self):
        # Keep the backing alive until after updating its counter.
        var backing = self._backing^
        var counter = backing[].counter
        counter[] -= 1
        backing^.__deinit__()

    def id(self) -> UInt64:
        return self._id

    def strong_count(self) -> UInt:
        return self._backing[].counter[]

    def as_bytes(self) -> Span[UInt8, origin_of(self)]:
        var bytes = self._backing[].file.as_bytes()
        var pointer = Pointer[UInt8, origin_of(self)](unsafe_from_address=Int(bytes.unsafe_ptr()))
        return Span(unsafe_ptr=pointer, length=len(bytes))

    def len(self) -> UInt:
        return UInt(len(self._backing[].file.as_bytes()))


@fieldwise_init
struct PreloadedSystemFont(Copyable):
    var path: String
    var blob: SystemFontBlob


@fieldwise_init
struct _Entry(Copyable):
    var path: String
    var blob: Optional[SystemFontBlob]


def _key(path: String) -> String:
    return _path_key(path) if path else String("")


def _blob_bytes(blob: Optional[SystemFontBlob]) -> UInt:
    return blob.value().len() if blob else UInt(0)


struct SystemFontBlobCache(Movable):
    """A bounded FIFO cache shared by the callers holding this instance."""

    var _map: Dict[String, _Entry]
    var _order: List[String]
    var _bytes: UInt
    var _file_bytes: UInt
    var _max_entries: UInt
    var _max_bytes: UInt

    def __init__(out self, max_entries: UInt = MAX_BLOB_ENTRIES, max_bytes: UInt = MAX_BLOB_BYTES):
        self._map = {}
        self._order = []
        self._bytes = 0
        self._file_bytes = 0
        self._max_entries = max_entries
        self._max_bytes = max_bytes

    def len(self) -> UInt:
        return UInt(len(self._order))

    def bytes(self) -> UInt:
        return self._bytes

    def mapped_file_bytes(self) -> UInt:
        return self._file_bytes

    def try_cached_blob(self, path: String) -> Optional[Optional[SystemFontBlob]]:
        try:
            return Optional[Optional[SystemFontBlob]](self._map[_key(path)].blob.copy())
        except:
            return None

    def _remove(mut self, index: Int):
        var key = self._order.pop(index)
        var entry = self._map.pop(key, _Entry("", None))
        var bytes = _blob_bytes(entry.blob)
        self._bytes -= min(self._bytes, UInt(entry.path.byte_length()) + bytes)
        self._file_bytes -= min(self._file_bytes, bytes)

    def insert(mut self, var path: String, var blob: Optional[SystemFontBlob]):
        var key = _key(path)
        if key in self._map:
            try:
                if self._map[key].blob or not blob:
                    return
            except:
                return
            _ = self._map.pop(key, _Entry("", None))
            # Upstream subtracts the spelling used by the upgrade call.
            self._bytes -= min(self._bytes, UInt(path.byte_length()))
            for i in range(len(self._order)):
                if self._order[i] == key:
                    _ = self._order.pop(i)
                    break
        var size = _blob_bytes(blob)
        var path_bytes = UInt(path.byte_length())
        if self._max_entries == 0 or path_bytes > self._max_bytes or size > self._max_bytes - path_bytes:
            return
        var cost = path_bytes + size
        while self._order and (
            self.len() >= self._max_entries
            or self._bytes > self._max_bytes - cost
        ):
            self._remove(0)
        self._bytes += min(cost, UInt.max - self._bytes)
        self._file_bytes += min(size, UInt.max - self._file_bytes)
        self._map[key.copy()] = _Entry(path^, blob^)
        self._order.append(key^)

    def load_blob(mut self, path: String, mut ids: BlobIds) -> Optional[SystemFontBlob]:
        var cached = self.try_cached_blob(path)
        if cached:
            return cached.value().copy()
        var file = load_file(path)
        var loaded = Optional[SystemFontBlob]()
        if file:
            loaded = SystemFontBlob(file.take(), ids)
        self.insert(path.copy(), loaded.copy())
        return loaded^

    def preload_paths(mut self, paths: List[String], mut ids: BlobIds) -> List[PreloadedSystemFont]:
        var results = List[PreloadedSystemFont]()
        for path in paths:
            var blob = self.load_blob(path, ids)
            if blob:
                results.append(PreloadedSystemFont(path.copy(), blob.take()))
        return results^

    def try_cached_paths(self, paths: List[String]) -> Optional[List[PreloadedSystemFont]]:
        var results = List[PreloadedSystemFont]()
        for path in paths:
            var cached = self.try_cached_blob(path)
            if not cached:
                return None
            ref blob = cached.value()
            if blob:
                results.append(PreloadedSystemFont(path.copy(), blob.value().copy()))
        return results^

    def path_for_blob(self, blob_id: UInt64) -> Optional[String]:
        var best = Optional[String]()
        var best_key = String("")
        for key in self._order:
            try:
                ref entry = self._map[key]
                if entry.blob and entry.blob.value().id() == blob_id and (not best or key < best_key):
                    best = entry.path.copy()
                    best_key = key.copy()
            except:
                pass
        return best^

    def trim_idle(mut self, max_entries: UInt = IDLE_BLOB_ENTRIES, max_bytes: UInt = IDLE_BLOB_BYTES):
        var i = 0
        while i < len(self._order) and (self.len() > max_entries or self._bytes > max_bytes):
            try:
                ref blob = self._map[self._order[i]].blob
                if blob and blob.value().strong_count() > 1:
                    i += 1
                    continue
            except:
                pass
            self._remove(i)

    def rest(mut self):
        self.trim_idle(0, 0)
        if not self._order:
            self._map = {}
            self._order = []
