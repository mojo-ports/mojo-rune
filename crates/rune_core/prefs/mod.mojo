# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/prefs.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A small store for an app's settings (JSON in a platform config directory or string store).

The native file backend uses an advisory flock sibling lock (prefs.json.lock); every change
re-reads the file under that lock, applies only its key, and rewrites through a temp file and
rename. A file that does not parse is moved to prefs.json.bad. The portable StringStore backend
uses a caller-owned value and the same per-app JSON key.

Ported backends are memory, a native file, and a caller-owned StringStore value bound through Keyed.
The latter models local-storage key semantics without the unavailable wasm localStorage API or a
trait object. Errors are PrefsError values, not Result: setters return Optional[PrefsError].
Generic Rust conversion traits are represented by scalar helpers and explicit JSON-container APIs.
"""

from std.collections import Optional
from std.ffi import external_call
from rune_core.dirs import config_base, sanitize
from rune_core.env import var_
from rune_core.fs import rename_replace, write_atomic, create_dir_all
from rune_core.prefs.value import (
    PrefsEntries,
    contains_non_finite,
    decode_entries,
    decode_pair,
    decode_optional_value,
    decode_values,
    decode_bool,
    decode_f32,
    decode_f64,
    decode_optional_u32,
    decode_placement,
    decode_string_u8_map,
    decode_strings,
    decode_i16,
    decode_i32,
    decode_i64,
    decode_i8,
    decode_string,
    decode_u16,
    decode_u32,
    decode_u64,
    decode_u8,
    encode_entries,
    encode_pair,
    encode_optional_value,
    encode_values,
    encode_bool,
    encode_f32,
    encode_f64,
    encode_optional_u32,
    encode_placement,
    encode_string_u8_map,
    encode_strings,
    encode_i64,
    encode_string,
    encode_u64,
    parse_map_bytes,
    write_map_compact,
    write_map_pretty,
)
from rune_core.prefs.store import Keyed, StringStore
from rune_json.value import Value

comptime FILE = "prefs.json"

comptime ERR_SERIALIZE = 0
comptime ERR_QUOTA = 1
comptime ERR_BLOCKED = 2
comptime ERR_IO = 3

comptime BACKEND_MEMORY = 0
comptime BACKEND_FILE = 1
comptime BACKEND_STORE = 2

comptime _O_RDONLY: Int32 = 0
comptime _O_RDWR: Int32 = 2
comptime _O_CREAT: Int32 = 0x200
comptime _MODE_FILE: Int32 = 0o666
comptime _LOCK_SH: Int32 = 1
comptime _LOCK_EX: Int32 = 2
comptime _LOCK_UN: Int32 = 8


struct PrefsError(Copyable, ImplicitlyCopyable, Movable):
    """Why a change couldn't be saved. The value is still set in memory. `kind` is one of ERR_*."""

    var kind: Int
    var message: String

    def __init__(out self, kind: Int, message: String):
        self.kind = kind
        self.message = message


# macOS errno values (upstream reads libc::ENOSPC and libc::EDQUOT).
comptime _ENOSPC: Int32 = 28
comptime _EDQUOT: Int32 = 69


def classify_io_error(storage_full: Bool, raw_os: Optional[Int32], message: String) -> PrefsError:
    """Upstream `classify_io_error`: a full disk (ErrorKind::StorageFull, or raw ENOSPC/EDQUOT)
    is ERR_QUOTA; every other I/O error is ERR_IO. Takes the parts of `io::Error` it reads."""
    if storage_full:
        return PrefsError(ERR_QUOTA, message)
    if raw_os:
        var code = raw_os.value()
        if code == _ENOSPC or code == _EDQUOT:
            return PrefsError(ERR_QUOTA, message)
    return PrefsError(ERR_IO, message)


def _cstr(s: String) -> List[UInt8]:
    var b = List[UInt8]()
    for c in s.as_bytes():
        b.append(c)
    b.append(0)
    return b^


def lock_path_for(path: String) -> String:
    return path + ".lock"


def _open_fd(path: String, flags: Int32) -> Int32:
    var cp = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, Int32, num_fixed_args=2](
        Int(cp.unsafe_ptr()), flags, _MODE_FILE
    )
    _ = cp^
    return fd


def _flock(fd: Int32, op: Int32) -> Int32:
    return external_call["flock", Int32, Int32, Int32](fd, op)


def _close(fd: Int32):
    _ = external_call["close", Int32, Int32](fd)


def _release(fd: Int32):
    """Unlocks and closes a lock descriptor (fd < 0 means no lock was taken)."""
    if fd >= 0:
        _ = _flock(fd, _LOCK_UN)
        _close(fd)


def _acquire_write_lock(path: String) raises -> Int32:
    """Exclusive lock on the sibling lock file, creating it and the folder. Raises on failure."""
    var slash = -1
    var b = path.as_bytes()
    for i in range(len(b)):
        if b[i] == 47:
            slash = i
    if slash > 0:
        create_dir_all(String(path[byte=0:slash]))
    var fd = _open_fd(lock_path_for(path), _O_RDWR | _O_CREAT)
    if fd < 0:
        raise Error("can't open the prefs lock file")
    if _flock(fd, _LOCK_EX) != 0:
        _close(fd)
        raise Error("can't lock the prefs file")
    return fd


def _try_write_lock(path: String) -> Int32:
    """As `_acquire_write_lock`, but -1 instead of raising."""
    try:
        return _acquire_write_lock(path)
    except:
        return -1


def _acquire_read_lock(path: String) -> Int32:
    """Shared lock if the lock file exists, else -1 (no lock needed)."""
    var fd = _open_fd(lock_path_for(path), _O_RDONLY)
    if fd < 0:
        return -1
    if _flock(fd, _LOCK_SH) != 0:
        _close(fd)
        return -1
    return fd


def _read_file(path: String) raises -> Optional[List[UInt8]]:
    """The bytes of `path`, None when it doesn't exist. Raises on any other error."""
    var cp = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, num_fixed_args=2](
        Int(cp.unsafe_ptr()), _O_RDONLY
    )
    _ = cp^
    if fd < 0:
        return None
    var out = List[UInt8]()
    var chunk = List[UInt8](length=4096, fill=0)
    while True:
        var n = external_call["read", Int, Int32, Int, Int](
            fd, Int(chunk.unsafe_ptr()), 4096
        )
        if n < 0:
            _close(fd)
            raise Error("can't read the prefs file")
        if n == 0:
            break
        for i in range(n):
            out.append(chunk[i])
    _close(fd)
    return Optional[List[UInt8]](out^)


def _quarantine(path: String) raises:
    """Moves a corrupt file to `<path>.bad`."""
    rename_replace(path, path + ".bad")


def _read_file_map_locked(path: String) raises -> Optional[PrefsEntries]:
    """Reads and parses `path` (caller holds the write lock). A file that doesn't parse is moved
    aside and the result is None."""
    var bytes_opt = _read_file(path)
    if not bytes_opt:
        return None
    var parsed = parse_map_bytes(bytes_opt.value().copy())
    if parsed:
        return parsed^
    _quarantine(path)
    return None


def _try_load_shared(path: String) raises -> Optional[PrefsEntries]:
    """Loads `path` under a shared lock; a corrupt file takes the write lock to be moved aside."""
    var rlock = _acquire_read_lock(path)
    var bytes_opt = _read_file(path)
    _release(rlock)
    if not bytes_opt:
        return None
    var parsed = parse_map_bytes(bytes_opt.value().copy())
    if parsed:
        return parsed^
    var wlock = _acquire_write_lock(path)
    try:
        var out = _read_file_map_locked(path)
        _release(wlock)
        return out^
    except e:
        _release(wlock)
        raise e^


struct Mutation(Movable):
    """A single-key change: set `key` to `value`, or remove it."""

    var is_set: Bool
    var key: String
    var value: Value

    def __init__(out self, is_set: Bool, key: String, var value: Value):
        self.is_set = is_set
        self.key = key
        self.value = value^

    def apply(self, mut values: PrefsEntries) -> Bool:
        """Applies this delta to `values`; True when the map needs saving."""
        if self.is_set:
            values.insert(self.key, self.value.copy())
            return True
        var removed = values.remove(self.key)
        return Bool(removed)


def _apply_fallback(
    is_set: Bool, key: String, mut merged: PrefsEntries, mut values: PrefsEntries
):
    if is_set:
        var v = merged.remove(key)
        if v:
            values.insert(key, v.value().copy())
    else:
        _ = values.remove(key)


def _mutate_file(
    path: String, mut values: PrefsEntries, op: Mutation
) -> Optional[PrefsError]:
    """Applies `op` to the file under the write lock, merging the latest file contents first."""
    if not op.is_set and values.is_empty():
        if not _file_exists(path):
            return None
    var lock: Int32
    try:
        lock = _acquire_write_lock(path)
    except e:
        _ = op.apply(values)
        return PrefsError(ERR_IO, String(e))
    var existing: Optional[PrefsEntries]
    try:
        existing = _read_file_map_locked(path)
    except e:
        # Upstream: a read or backup failure applies the change in memory only, as ERR_IO.
        _ = op.apply(values)
        _release(lock)
        return PrefsError(ERR_IO, String(e))
    try:
        var merged: PrefsEntries
        if existing:
            merged = existing.value().copy()
        else:
            if not op.is_set:
                values.clear()
                _release(lock)
                return None
            merged = PrefsEntries()
        if not op.apply(merged):
            values = merged.copy()
            _release(lock)
            return None
        var json = write_map_pretty(merged)
        var bytes = List[UInt8]()
        for b in json.as_bytes():
            bytes.append(b)
        write_atomic(path, bytes)
        values = merged.copy()
        _release(lock)
        return None
    except e:
        _release(lock)
        var merged = PrefsEntries()
        _apply_fallback(op.is_set, op.key, merged, values)
        return PrefsError(ERR_SERIALIZE, String(e))


def _clear_file(path: String, values: PrefsEntries) -> Optional[PrefsError]:
    """Writes the (empty) `values` over an existing file under the write lock."""
    if not _file_exists(path):
        return None
    var lock = _try_write_lock(path)
    if lock < 0:
        return PrefsError(ERR_IO, "can't lock the prefs file")
    try:
        if not _file_exists(path):
            _release(lock)
            return None
        # Upstream reads the file under the lock first, so a corrupt file is moved to `.bad`.
        _ = _read_file_map_locked(path)
        var json = write_map_pretty(values)
        var bytes = List[UInt8]()
        for b in json.as_bytes():
            bytes.append(b)
        write_atomic(path, bytes)
        _release(lock)
        return None
    except e:
        _release(lock)
        return PrefsError(ERR_IO, String(e))


def _file_exists(path: String) -> Bool:
    var cp = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, num_fixed_args=2](
        Int(cp.unsafe_ptr()), _O_RDONLY
    )
    _ = cp^
    if fd < 0:
        return False
    _close(fd)
    return True


struct Prefs(Copyable, Movable):
    """An app's settings, keyed by name. See the module docs."""

    var values: PrefsEntries
    var backend: Int
    var file_path: String
    var keyed: Keyed
    var storage_blocked: Bool
    var last_save_ok_: Bool

    def __init__(out self, values: PrefsEntries, backend: Int, file_path: String):
        self.values = values.copy()
        self.backend = backend
        self.file_path = file_path
        self.keyed = Keyed(StringStore(), "")
        self.storage_blocked = False
        self.last_save_ok_ = True

    @staticmethod
    def open(app_id: String) -> Prefs:
        """The settings of `app_id`, from its config folder (see module docs); memory when no
        config folder can be found."""
        var env = Dict[String, String]()
        for key in ["RUNE_PREFS_DIR", "RUNE_DIRS_ROOT", "HOME"]:
            var v = var_(String(key))
            if v:
                env[String(key)] = v.value()
        var dir = _config_dir(env)
        if not dir:
            return Prefs.memory()
        return Prefs.at(dir.value() + "/" + sanitize(app_id) + "/" + FILE)

    @staticmethod
    def at(path: String) -> Prefs:
        """Settings kept in this file, which need not exist yet."""
        var loaded = PrefsEntries()
        try:
            var got = _try_load_shared(path)
            if got:
                loaded = got.value().copy()
        except:
            pass
        return Prefs(loaded, BACKEND_FILE, path)

    @staticmethod
    def memory() -> Prefs:
        """Settings that live only as long as this value."""
        return Prefs(PrefsEntries(), BACKEND_MEMORY, "")

    @staticmethod
    def in_store(app_id: String, var store: StringStore) -> Prefs:
        """Settings stored as one JSON entry in the supplied owned StringStore value."""
        var keyed = Keyed(store^, app_id)
        var loaded = keyed.try_load()
        var prefs = Prefs(loaded, BACKEND_STORE, "")
        prefs.keyed = keyed^
        return prefs^

    def path(self) -> Optional[String]:
        """The file this store saves to, if it has one."""
        if self.backend == BACKEND_FILE:
            return Optional[String](self.file_path)
        return None

    def store_snapshot(self) -> StringStore:
        """Returns the owned StringStore value for an explicit handoff to another handle."""
        return self.keyed.snapshot()

    def reload_from_store(mut self, var store: StringStore) -> Bool:
        """Installs a refreshed owned store snapshot and reloads its app entry."""
        if self.backend != BACKEND_STORE:
            return False
        self.keyed.replace_store(store^)
        return self.reload()

    def is_persistent(self) -> Bool:
        return self.backend != BACKEND_MEMORY and not self.storage_blocked

    def last_save_ok(self) -> Bool:
        return self.last_save_ok_

    def contains(self, key: String) -> Bool:
        return self.values.contains_key(key)

    def _record(mut self, err: Optional[PrefsError]):
        if err:
            self.last_save_ok_ = False
        else:
            self.storage_blocked = False
            self.last_save_ok_ = True

    def _mutate(mut self, op: Mutation) -> Optional[PrefsError]:
        var res: Optional[PrefsError]
        if self.backend == BACKEND_MEMORY:
            _ = op.apply(self.values)
            res = None
        elif self.backend == BACKEND_STORE:
            var changed = op.apply(self.values)
            if changed:
                try:
                    self.keyed.set(write_map_compact(self.values))
                    res = None
                except e:
                    res = PrefsError(ERR_SERIALIZE, String(e))
            else:
                res = None
        else:
            res = _mutate_file(self.file_path, self.values, op)
        self._record(res)
        return res

    def _set_value(mut self, key: String, var value: Value) -> Optional[PrefsError]:
        if contains_non_finite(value):
            self.last_save_ok_ = False
            return PrefsError(ERR_SERIALIZE, "JSON number is not finite (NaN or infinity)")
        return self._mutate(Mutation(True, key, value^))

    def set_bool(mut self, key: String, value: Bool) -> Optional[PrefsError]:
        return self._set_value(key, encode_bool(value))

    def set_i64(mut self, key: String, value: Int64) -> Optional[PrefsError]:
        return self._set_value(key, encode_i64(value))

    def set_u64(mut self, key: String, value: UInt64) -> Optional[PrefsError]:
        return self._set_value(key, encode_u64(value))

    def set_f64(mut self, key: String, value: Float64) -> Optional[PrefsError]:
        try:
            return self._set_value(key, encode_f64(value))
        except e:
            self.last_save_ok_ = False
            return PrefsError(ERR_SERIALIZE, String(e))

    def set_f32(mut self, key: String, value: Float32) -> Optional[PrefsError]:
        try:
            return self._set_value(key, encode_f32(value))
        except e:
            self.last_save_ok_ = False
            return PrefsError(ERR_SERIALIZE, String(e))

    def set_string(mut self, key: String, value: String) -> Optional[PrefsError]:
        return self._set_value(key, encode_string(value))

    def set_value(mut self, key: String, var value: Value) -> Optional[PrefsError]:
        """Stores any rune_json.Value, including nested containers."""
        return self._set_value(key, value^)

    def get_value(self, key: String) -> Optional[Value]:
        return self.values.get(key)

    def set_optional_value(mut self, key: String, value: Optional[Value]) -> Optional[PrefsError]:
        return self._set_value(key, encode_optional_value(value))

    def get_optional_value(self, key: String) -> Tuple[Bool, Optional[Value]]:
        var value = self.values.get(key)
        if not value:
            return (False, None)
        return (True, decode_optional_value(value.value()))

    def set_array(mut self, key: String, values: List[Value]) -> Optional[PrefsError]:
        return self._set_value(key, encode_values(values))

    def get_array(self, key: String) -> Optional[List[Value]]:
        var value = self.values.get(key)
        if not value:
            return None
        return decode_values(value.value())

    def set_object(mut self, key: String, entries: PrefsEntries) -> Optional[PrefsError]:
        return self._set_value(key, encode_entries(entries))

    def get_object(self, key: String) -> Optional[PrefsEntries]:
        var value = self.values.get(key)
        if not value:
            return None
        return decode_entries(value.value())

    def set_pair(mut self, key: String, first: Value, second: Value) -> Optional[PrefsError]:
        return self._set_value(key, encode_pair(first, second))

    def get_pair(self, key: String) -> Optional[Tuple[Value, Value]]:
        var value = self.values.get(key)
        if not value:
            return None
        return decode_pair(value.value())

    def set_strings(mut self, key: String, values: List[String]) -> Optional[PrefsError]:
        return self._set_value(key, encode_strings(values))

    def get_strings(self, key: String) -> Optional[List[String]]:
        var value = self.values.get(key)
        if not value:
            return None
        return decode_strings(value.value())

    def set_u8_map(mut self, key: String, values: Dict[String, UInt8]) -> Optional[PrefsError]:
        return self._set_value(key, encode_string_u8_map(values))

    def get_u8_map(self, key: String) -> Optional[Dict[String, UInt8]]:
        var value = self.values.get(key)
        if not value:
            return None
        return decode_string_u8_map(value.value())

    def set_optional_u32(mut self, key: String, value: Optional[UInt32]) -> Optional[PrefsError]:
        return self._set_value(key, encode_optional_u32(value))

    def get_optional_u32(self, key: String) -> Tuple[Bool, Optional[UInt32]]:
        var value = self.values.get(key)
        if not value:
            return (False, None)
        return decode_optional_u32(value.value())

    def set_placement(
        mut self,
        key: String,
        value: Tuple[
            Tuple[Int32, Int32],
            Tuple[UInt32, UInt32],
            Float64,
            Bool,
            Bool,
            Optional[Tuple[Tuple[Int32, Int32], Tuple[UInt32, UInt32]]],
        ],
    ) -> Optional[PrefsError]:
        try:
            return self._set_value(key, encode_placement(value))
        except e:
            self.last_save_ok_ = False
            return PrefsError(ERR_SERIALIZE, String(e))

    def get_placement(
        self, key: String
    ) -> Optional[
        Tuple[
            Tuple[Int32, Int32],
            Tuple[UInt32, UInt32],
            Float64,
            Bool,
            Bool,
            Optional[Tuple[Tuple[Int32, Int32], Tuple[UInt32, UInt32]]],
        ]
    ]:
        var value = self.values.get(key)
        if not value:
            return None
        return decode_placement(value.value())

    def remove(mut self, key: String) -> Optional[PrefsError]:
        return self._mutate(Mutation(False, key, Value()))

    def clear(mut self) -> Optional[PrefsError]:
        self.values.clear()
        var res: Optional[PrefsError] = None
        if self.backend == BACKEND_FILE:
            res = _clear_file(self.file_path, self.values)
        elif self.backend == BACKEND_STORE:
            self.keyed.clear()
        self._record(res)
        return res

    def reload(mut self) -> Bool:
        """Reloads from the backing file or string store; True when a value changed."""
        if self.backend == BACKEND_MEMORY:
            return False
        try:
            if self.backend == BACKEND_STORE:
                var fresh = self.keyed.try_load()
                var changed = not _entries_equal(fresh, self.values)
                self.values = fresh.copy()
                self._record(None)
                return changed
            var got = _try_load_shared(self.file_path)
            self.storage_blocked = False
            var fresh = PrefsEntries()
            if got:
                fresh = got.value().copy()
            var changed = not _entries_equal(fresh, self.values)
            self.values = fresh.copy()
            return changed
        except:
            return False

    def get_bool(self, key: String) -> Optional[Bool]:
        var v = self.values.get(key)
        if not v:
            return None
        return decode_bool(v.value())

    def get_i64(self, key: String) -> Optional[Int64]:
        var v = self.values.get(key)
        if not v:
            return None
        return decode_i64(v.value())

    def get_i32(self, key: String) -> Optional[Int32]:
        var v = self.values.get(key)
        if not v:
            return None
        return decode_i32(v.value())

    def get_i16(self, key: String) -> Optional[Int16]:
        var v = self.values.get(key)
        if not v:
            return None
        return decode_i16(v.value())

    def get_i8(self, key: String) -> Optional[Int8]:
        var v = self.values.get(key)
        if not v:
            return None
        return decode_i8(v.value())

    def get_u64(self, key: String) -> Optional[UInt64]:
        var v = self.values.get(key)
        if not v:
            return None
        return decode_u64(v.value())

    def get_u32(self, key: String) -> Optional[UInt32]:
        var v = self.values.get(key)
        if not v:
            return None
        return decode_u32(v.value())

    def get_u16(self, key: String) -> Optional[UInt16]:
        var v = self.values.get(key)
        if not v:
            return None
        return decode_u16(v.value())

    def get_u8(self, key: String) -> Optional[UInt8]:
        var v = self.values.get(key)
        if not v:
            return None
        return decode_u8(v.value())

    def get_f64(self, key: String) -> Optional[Float64]:
        var v = self.values.get(key)
        if not v:
            return None
        return decode_f64(v.value())

    def get_f32(self, key: String) -> Optional[Float32]:
        var v = self.values.get(key)
        if not v:
            return None
        return decode_f32(v.value())

    def get_string(self, key: String) -> Optional[String]:
        var v = self.values.get(key)
        if not v:
            return None
        return decode_string(v.value())


def _entries_equal(a: PrefsEntries, b: PrefsEntries) -> Bool:
    if len(a.keys) != len(b.keys):
        return False
    for i in range(len(a.keys)):
        if a.keys[i] != b.keys[i]:
            return False
        if not (a.vals[i] == b.vals[i]):
            return False
    return True


def _config_dir(env: Dict[String, String]) -> Optional[String]:
    """`RUNE_PREFS_DIR`, else the app config base from `dirs`."""
    var over = env.get("RUNE_PREFS_DIR", String(""))
    if over != "":
        return Optional[String](over)
    return config_base(env)
