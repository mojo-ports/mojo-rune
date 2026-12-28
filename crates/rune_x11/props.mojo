# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/props.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""ICCCM `WM_NORMAL_HINTS` / `WM_HINTS`, `.Xresources` `RESOURCE_MANAGER` database, `local_hostname`,
and the pipelined atom interning that replaces the `atom_manager!` macro.

Deviations from Rust:
- Rust `pub mod properties` and `pub mod resource_manager` are flat names here
  (`WmSizeHints`, `WmHints`, `ResourceDatabase`, `resource_database_*`).
- Rust `Option<(...)>` fields are `Optional[...]`; `WmSizeHints.to_words()` returns `List[UInt32]`.
- `WmHintsCookie` is `ReplyCookie`; read it with `wm_hints_from_reply(parse_get_property(...))`.
- `atom_manager!` (a struct of atoms, pipelined) is `intern_atoms(conn, names)`, which sends every
  `InternAtom` first, flushes once, then reads the replies in order.
- `new_from_default` takes the RESOURCE_MANAGER bytes read by the caller (`query_resource_manager`),
  and the file reader is a function value (`read_file`), so tests can pass a fake file system.
- `local_hostname()` uses libc `gethostname` through `external_call`."""

from std.collections import Optional
from std.ffi import external_call
from std.memory import bitcast
from std.os import getenv

from rune_x11.conn import ReplyCookie, VoidCookie, XcbConn
from rune_x11.xproto.mod import change_property32, get_property, intern_atom
from rune_x11.xproto.replies import GetPropertyReply, parse_get_property, parse_intern_atom
from rune_x11.xproto.types import (
    ATOM_NONE, ATOM_RESOURCE_MANAGER, ATOM_STRING, ATOM_WM_HINTS, ATOM_WM_NORMAL_HINTS,
    ATOM_WM_SIZE_HINTS, PROP_MODE_REPLACE, Window,
)
from rune_x11.wire import rd_u32


def local_hostname() -> Optional[String]:
    """Returns the local machine hostname (POSIX `gethostname`)."""
    var buf = List[UInt8](length=256, fill=0)
    var rc = external_call["gethostname", Int32](Int(buf.unsafe_ptr()), 256)
    if rc != 0:
        return None
    var n = 0
    while n < 256 and buf[n] != 0:
        n += 1
    var out = List[UInt8](capacity=n + 1)
    for i in range(n):
        out.append(buf[i])
    out.append(0)
    return Optional[String](String(unsafe_from_utf8=out[:n]))


# --- WM_NORMAL_HINTS / WM_SIZE_HINTS ---

comptime WM_SIZE_USER_SPECIFIED = 0
comptime WM_SIZE_PROGRAM_SPECIFIED = 1


@fieldwise_init
struct AspectRatio(Copyable, ImplicitlyCopyable):
    var numerator: Int32
    var denominator: Int32


@fieldwise_init
struct Position(Copyable, ImplicitlyCopyable):
    """`(WmSizeHintsSpecification, x, y)` in Rust. `user_specified` is True for UserSpecified."""

    var user_specified: Bool
    var x: Int32
    var y: Int32


struct WmSizeHints(Copyable, ImplicitlyCopyable):
    """ICCCM 4.1.2.3 `WM_SIZE_HINTS` / `WM_NORMAL_HINTS` (18 u32 words)."""

    var position: Optional[Position]
    var size: Optional[Position]
    var min_size: Optional[Tuple[Int32, Int32]]
    var max_size: Optional[Tuple[Int32, Int32]]
    var size_increment: Optional[Tuple[Int32, Int32]]
    var aspect: Optional[Tuple[AspectRatio, AspectRatio]]
    var base_size: Optional[Tuple[Int32, Int32]]

    def __init__(out self):
        self.position = None
        self.size = None
        self.min_size = None
        self.max_size = None
        self.size_increment = None
        self.aspect = None
        self.base_size = None

    def to_words(self) -> List[UInt32]:
        """Encodes into the ICCCM 18-word `WM_SIZE_HINTS` payload."""
        var w = List[UInt32](length=18, fill=0)
        var flags: UInt32 = 0
        if self.position:
            var p = self.position.value()
            flags |= UInt32(1) if p.user_specified else UInt32(4)
            w[1] = bitcast[DType.uint32](p.x)
            w[2] = bitcast[DType.uint32](p.y)
        if self.size:
            var s = self.size.value()
            flags |= UInt32(2) if s.user_specified else UInt32(8)
            w[3] = bitcast[DType.uint32](s.x)
            w[4] = bitcast[DType.uint32](s.y)
        if self.min_size:
            var m = self.min_size.value()
            flags |= 1 << 4
            w[5] = bitcast[DType.uint32](m[0])
            w[6] = bitcast[DType.uint32](m[1])
        if self.max_size:
            var m = self.max_size.value()
            flags |= 1 << 5
            w[7] = bitcast[DType.uint32](m[0])
            w[8] = bitcast[DType.uint32](m[1])
        if self.size_increment:
            var m = self.size_increment.value()
            flags |= 1 << 6
            w[9] = bitcast[DType.uint32](m[0])
            w[10] = bitcast[DType.uint32](m[1])
        if self.aspect:
            var a = self.aspect.value()
            flags |= 1 << 7
            w[11] = bitcast[DType.uint32](a[0].numerator)
            w[12] = bitcast[DType.uint32](a[0].denominator)
            w[13] = bitcast[DType.uint32](a[1].numerator)
            w[14] = bitcast[DType.uint32](a[1].denominator)
        if self.base_size:
            var m = self.base_size.value()
            flags |= 1 << 8
            w[15] = bitcast[DType.uint32](m[0])
            w[16] = bitcast[DType.uint32](m[1])
        w[0] = flags
        return w^


def wm_size_hints_set_normal_hints(
    mut conn: XcbConn, hints: WmSizeHints, window: Window
) raises -> VoidCookie:
    """Writes `WM_NORMAL_HINTS` on `window`."""
    var words = hints.to_words()
    return change_property32(
        conn, PROP_MODE_REPLACE, window, ATOM_WM_NORMAL_HINTS, ATOM_WM_SIZE_HINTS, words
    )


# --- WM_HINTS ---

comptime WINDOW_GROUP_HINT: UInt32 = 1 << 6
comptime X_URGENCY_HINT: UInt32 = 1 << 8


struct WmHints(Copyable, Movable):
    """ICCCM 4.1.2.4 `WM_HINTS` (9 u32 words; also accepts legacy 8-word properties with
    `window_group = None`), preserving untouched fields across read-modify-write."""

    var raw: List[UInt32]
    var window_group: Optional[Window]
    var urgent: Bool

    def __init__(out self, var raw: List[UInt32], window_group: Optional[Window], urgent: Bool):
        self.raw = raw^
        self.window_group = window_group
        self.urgent = urgent

    def to_words(self) -> List[UInt32]:
        """Encodes into the 9-word `WM_HINTS` payload."""
        var out = self.raw.copy()
        if self.window_group:
            out[0] |= WINDOW_GROUP_HINT
            out[8] = self.window_group.value()
        else:
            out[0] &= ~WINDOW_GROUP_HINT
            out[8] = 0
        if self.urgent:
            out[0] |= X_URGENCY_HINT
        else:
            out[0] &= ~X_URGENCY_HINT
        return out^


def wm_hints_get(mut conn: XcbConn, window: Window) raises -> ReplyCookie:
    """Requests the current `WM_HINTS` property from `window`."""
    return get_property(conn, False, window, ATOM_WM_HINTS, ATOM_WM_HINTS, 0, 9)


def wm_hints_from_reply(reply: GetPropertyReply) raises -> Optional[WmHints]:
    """Parses a `GetPropertyReply` for `WM_HINTS` (8-word legacy or 9-word standard)."""
    if reply.type_ == ATOM_NONE or reply.format == 0:
        return None
    if reply.format != 32:
        return None
    var words = List[UInt32]()
    var n = len(reply.value) // 4
    if n > 9:
        n = 9
    for i in range(n):
        words.append(rd_u32(reply.value, 4 * i))
    if len(words) < 8:
        return None
    var raw = List[UInt32](length=9, fill=0)
    for i in range(len(words)):
        raw[i] = words[i]
    var window_group: Optional[Window] = None
    if len(words) >= 9 and (raw[0] & WINDOW_GROUP_HINT) != 0:
        window_group = Optional[Window](raw[8])
    else:
        raw[0] &= ~WINDOW_GROUP_HINT
        raw[8] = 0
    var urgent = (raw[0] & X_URGENCY_HINT) != 0
    return WmHints(raw^, window_group, urgent)


def wm_hints_set(mut conn: XcbConn, hints: WmHints, window: Window) raises -> VoidCookie:
    """Writes `WM_HINTS` on `window`."""
    var words = hints.to_words()
    return change_property32(conn, PROP_MODE_REPLACE, window, ATOM_WM_HINTS, ATOM_WM_HINTS, words)


# --- .Xresources / RESOURCE_MANAGER database ---

def _byte_prefix(s: String, n: Int) -> String:
    var b = s.as_bytes()
    var out = List[UInt8](capacity=n)
    for k in range(n):
        out.append(b[k])
    return String(unsafe_from_utf8=out)


def _byte_suffix(s: String, start: Int) -> String:
    var b = s.as_bytes()
    var out = List[UInt8]()
    for k in range(start, len(b)):
        out.append(b[k])
    return String(unsafe_from_utf8=out)


def _trim_end_cr(s: String) -> String:
    var n = s.byte_length()
    var b = s.as_bytes()
    while n > 0 and b[n - 1] == 13:
        n -= 1
    return _byte_prefix(s, n)


struct ResourceDatabase(Copyable, Movable):
    """Parsed `.Xresources` / `RESOURCE_MANAGER` key-value database (last matching entry wins)."""

    var names: List[String]
    var values: List[String]

    def __init__(out self):
        self.names = List[String]()
        self.values = List[String]()

    @staticmethod
    def new_from_data(data: List[UInt8]) -> ResourceDatabase:
        var db = ResourceDatabase()
        db.append_bytes(data)
        return db^

    def append_bytes(mut self, data: List[UInt8]):
        """Rust `append_bytes`: `str::lines`, `\\`-continuation, `key: value` split at the first colon."""
        var text = String(unsafe_from_utf8=data)
        var parts = text.split("\n")
        var logical = String("")
        var nparts = len(parts)
        for li in range(nparts):
            var raw_line = String(parts[li])
            if li == nparts - 1 and raw_line.byte_length() == 0:
                break
            var line = _trim_end_cr(raw_line)
            var lb = line.as_bytes()
            if len(lb) > 0 and lb[len(lb) - 1] == 92:  # '\\' continuation
                logical += _byte_prefix(line, len(lb) - 1)
                continue
            logical += line
            var trimmed = String(logical.lstrip())
            var tb = trimmed.as_bytes()
            if len(tb) > 0 and tb[0] != 33 and tb[0] != 35:  # not '!' or '#'
                var colon = -1
                for k in range(len(tb)):
                    if tb[k] == 58:  # ':'
                        colon = k
                        break
                if colon >= 0:
                    var key = _byte_prefix(trimmed, colon).strip()
                    var val = _byte_suffix(trimmed, colon + 1).strip()
                    if key.byte_length() > 0:
                        self.names.append(String(key))
                        self.values.append(String(val))
            logical = String("")

    def get_string(self, resource_name: String, resource_class: String) -> Optional[String]:
        """Highest-precedence matching value for (name, class), Xrm section 15.5 specificity."""
        var name_parts = _split_nonempty(resource_name)
        var class_parts = _split_nonempty(resource_class)
        var found = False
        var best_rank = List[UInt8]()
        var best_val = String("")
        for i in range(len(self.names)):
            var rank = _match_xrm_rank(self.names[i], name_parts, class_parts)
            if len(rank) == 0:
                continue
            if not found or _rank_ge(rank, best_rank):
                found = True
                best_rank = rank^
                best_val = self.values[i]
        if not found:
            return None
        return Optional[String](best_val)


def _split_nonempty(s: String) -> List[String]:
    var out = List[String]()
    for part in s.split("."):
        if part.byte_length() > 0:
            out.append(String(part))
    return out^


def _rank_ge(a: List[UInt8], b: List[UInt8]) -> Bool:
    """Lexicographic a >= b (same lengths: one name)."""
    for i in range(min(len(a), len(b))):
        if a[i] != b[i]:
            return a[i] > b[i]
    return len(a) >= len(b)


def _rank_gt(a: List[UInt8], b: List[UInt8]) -> Bool:
    for i in range(min(len(a), len(b))):
        if a[i] != b[i]:
            return a[i] > b[i]
    return len(a) > len(b)


def _component_rank(loose: Bool, comp: String, name: List[String], cls: List[String], idx: Int) -> Int:
    """Rank of one component, or -1 when it does not match at `idx`."""
    var base: Int
    if idx < len(name) and name[idx] == comp:
        base = 3
    elif idx < len(cls) and cls[idx] == comp:
        base = 2
    elif comp == "?":
        base = 1
    else:
        return -1
    return base if loose else base + 3


def _match_xrm_rank(pattern: String, name: List[String], cls: List[String]) -> List[UInt8]:
    """Best rank vector (one entry per name component) for `pattern`, or empty when no match."""
    if len(name) == 0:
        return List[UInt8]()
    # Tokenize pattern into (loose_before, component) pairs.
    var tok_loose = List[Bool]()
    var tok_comp = List[String]()
    var bytes = pattern.as_bytes()
    var i = 0
    var loose = False
    while i < len(bytes):
        if bytes[i] == 46:  # '.'
            i += 1
            continue
        if bytes[i] == 42:  # '*'
            loose = True
            i += 1
            continue
        var start = i
        while i < len(bytes) and bytes[i] != 46 and bytes[i] != 42:
            i += 1
        tok_loose.append(loose)
        tok_comp.append(String(unsafe_from_utf8=bytes[start:i]))
        loose = False
    if len(tok_comp) == 0 or loose:
        return List[UInt8]()
    var cur = List[UInt8](length=len(name), fill=0)
    var best = List[UInt8]()
    var has_best = False
    _match_rec(tok_loose, tok_comp, name, cls, 0, 0, cur, best, has_best)
    if has_best:
        return best^
    return List[UInt8]()


def _match_rec(
    tok_loose: List[Bool],
    tok_comp: List[String],
    name: List[String],
    cls: List[String],
    ti: Int,
    ni: Int,
    cur: List[UInt8],
    mut best: List[UInt8],
    mut has_best: Bool,
):
    if ti == len(tok_comp):
        if ni == len(name) and (not has_best or _rank_gt(cur, best)):
            best = cur.copy()
            has_best = True
        return
    if tok_loose[ti]:
        for k in range(ni, len(name)):
            var score = _component_rank(True, tok_comp[ti], name, cls, k)
            if score >= 0:
                var nxt = cur.copy()
                for z in range(ni, k):
                    nxt[z] = 0
                nxt[k] = UInt8(score)
                _match_rec(tok_loose, tok_comp, name, cls, ti + 1, k + 1, nxt, best, has_best)
    elif ni < len(name):
        var score = _component_rank(False, tok_comp[ti], name, cls, ni)
        if score >= 0:
            var nxt = cur.copy()
            nxt[ni] = UInt8(score)
            _match_rec(tok_loose, tok_comp, name, cls, ti + 1, ni + 1, nxt, best, has_best)


def resource_database_load_default_sources(
    resource_manager: List[UInt8],
    home: Optional[String],
    xenvironment: Optional[String],
    hostname: Optional[String],
    read_file: def(String) thin -> Optional[List[UInt8]],
) -> ResourceDatabase:
    """Rust `load_default_sources`: RESOURCE_MANAGER, else `$HOME/.Xresources` or `.Xdefaults`; then
    `$XENVIRONMENT`, else `$HOME/.Xdefaults-<hostname>`."""
    var db = ResourceDatabase()
    if len(resource_manager) > 0:
        db.append_bytes(resource_manager)
    elif home:
        var h = home.value()
        var got = read_file(h + "/.Xresources")
        if got:
            db.append_bytes(got.value())
        else:
            var got2 = read_file(h + "/.Xdefaults")
            if got2:
                db.append_bytes(got2.value())
    if xenvironment:
        var got = read_file(xenvironment.value())
        if got:
            db.append_bytes(got.value())
    elif home and hostname:
        var host = hostname.value()
        if host.byte_length() > 0:
            var got = read_file(home.value() + "/.Xdefaults-" + host)
            if got:
                db.append_bytes(got.value())
    return db^


def _real_read_file(path: String) -> Optional[List[UInt8]]:
    try:
        with open(path, "r") as f:
            return Optional[List[UInt8]](f.read_bytes())
    except:
        return None


def resource_database_from_reply(reply: Optional[GetPropertyReply]) -> ResourceDatabase:
    """Builds the default database from a completed `query_resource_manager` reply (Rust
    `XcbConn::resource_database_from_reply`)."""
    var rm = List[UInt8]()
    if reply:
        var r = reply.value()
        if r.format == 8 and r.type_ == ATOM_STRING:
            rm = r.value.copy()
    var home = getenv("HOME")
    var xenv = getenv("XENVIRONMENT")
    var has_home = home.byte_length() > 0
    var has_xenv = xenv.byte_length() > 0
    var host: Optional[String] = None
    if not has_xenv:
        host = local_hostname()
    return resource_database_load_default_sources(
        rm,
        Optional[String](home) if has_home else None,
        Optional[String](xenv) if has_xenv else None,
        host,
        _real_read_file,
    )


def query_resource_manager(mut conn: XcbConn) raises -> Optional[ReplyCookie]:
    """Enqueues the root `RESOURCE_MANAGER` property fetch (Rust `query_resource_manager`)."""
    if len(conn.setup.roots) == 0:
        return None
    var root = conn.setup.roots[0].root
    return get_property(conn, False, root, ATOM_RESOURCE_MANAGER, ATOM_STRING, 0, 1 << 20)


def resource_database_new_from_default(mut conn: XcbConn) raises -> ResourceDatabase:
    """Loads `RESOURCE_MANAGER` from the default screen's root window (Rust `new_from_default`)."""
    var rm = List[UInt8]()
    if len(conn.setup.roots) > 0:
        var root = conn.setup.roots[0].root
        var cookie = get_property(conn, False, root, ATOM_RESOURCE_MANAGER, ATOM_STRING, 0, 1 << 20)
        var prop = parse_get_property(cookie.reply(conn))
        if prop.format == 8 and prop.type_ == ATOM_STRING:
            rm = prop.value.copy()
    var home = getenv("HOME")
    var xenv = getenv("XENVIRONMENT")
    var has_home = home.byte_length() > 0
    var has_xenv = xenv.byte_length() > 0
    var host: Optional[String] = None
    if not has_xenv:
        host = local_hostname()
    return resource_database_load_default_sources(
        rm,
        Optional[String](home) if has_home else None,
        Optional[String](xenv) if has_xenv else None,
        host,
        _real_read_file,
    )


def intern_atoms(mut conn: XcbConn, names: List[String], only_if_exists: Bool = False) raises -> List[UInt32]:
    """Pipelined 1-RTT atom interning (Rust `atom_manager!`): sends every `InternAtom`, flushes once,
    then reads the replies in order."""
    var cookies = List[ReplyCookie]()
    for i in range(len(names)):
        var b = List[UInt8](capacity=names[i].byte_length())
        for c in names[i].as_bytes():
            b.append(c)
        cookies.append(intern_atom(conn, only_if_exists, b))
    conn.flush()
    var out = List[UInt32]()
    for i in range(len(cookies)):
        var reply = parse_intern_atom(cookies[i].reply(conn))
        out.append(reply.atom)
    return out^
