# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/unix/xcursor.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""XCursor theme name, INI and index.theme parsing, XCursor file parsing and a bounded LRU cache.

Ported in this slice: the pure parts. The filesystem and environment parts are not ported yet:
`read_bounded_file`, `config_themes` (gtk/kde settings files), `resolve_theme_order` and
`resolve_cursor_dirs` (which read index.theme and check directories), `resolve_config_with`,
and the process-global cache (`OnceLock` plus the rest and trim hooks) and `load_xcursor_icon`.
The Rust `BoundedXCursorCache` is kept as a value type; the caller owns it.

Deviations from Rust:
- `Path` is a `String`. `search_roots` normalizes a trailing or doubled slash before comparing
  or joining, which is what `PathBuf` does for these inputs. Other `Path` normalization is not
  modelled.
- Option parameters are `Optional[String]`. An empty HOME or XDG value is treated as absent, as in
  the Rust code.
- The cache is keyed by `(CursorIcon, UInt32)` through parallel lists with a linear scan. The
  capacity is at most 64 entries, so the scan is cheap. Map capacity reclamation (`capacity()`,
  `hash_usable_cap`) is not modelled.
- `get` returns `(found, value)` instead of `Option<&Option<Arc<_>>>`.
- Arc is `ArcPointer`. `Arc::ptr_eq` is not used; tests check values and byte totals.
"""

from std.collections import Optional
from std.memory import ArcPointer
from rune_window.cursor import CursorIcon

comptime MAX_XCURSOR_FILE_BYTES: Int = 8 * 1024 * 1024
comptime MAX_CONFIG_FILE_BYTES: Int = 64 * 1024
comptime MAX_INHERITED_THEMES: Int = 16
comptime DEFAULT_XDG_DATA_DIRS: String = "/usr/local/share:/usr/share"
comptime MAX_CACHE_ENTRIES: Int = 64
comptime MAX_CACHE_BYTES: Int = 16 * 1024 * 1024
comptime TRIM_CACHE_ENTRIES: Int = 8
comptime TRIM_CACHE_BYTES: Int = 1024 * 1024
comptime XCURSOR_IMAGE_TYPE: UInt32 = 0xFFFD_0002


struct XCursorImage(Copyable, Movable):
    """Parsed XCursor image frame (premultiplied little-endian ARGB8888 as stored on disk)."""

    var width: Int32
    var height: Int32
    var xhot: Int32
    var yhot: Int32
    var argb: List[UInt8]

    def __init__(
        out self,
        width: Int32,
        height: Int32,
        xhot: Int32,
        yhot: Int32,
        var argb: List[UInt8],
    ):
        self.width = width
        self.height = height
        self.xhot = xhot
        self.yhot = yhot
        self.argb = argb^


def is_valid_theme_name(name: String) -> Bool:
    """Rejects empty names, `.` and `..`, and any name containing `/`, `\\` or NUL."""
    if name.byte_length() == 0 or name == "." or name == "..":
        return False
    for b in name.as_bytes():
        if b == 47 or b == 92 or b == 0:
            return False
    return True


def _nonempty(s: Optional[String]) -> Optional[String]:
    if s and s.value().byte_length() > 0:
        return s
    return Optional[String]()


def _find_byte(s: String, c: UInt8) -> Int:
    """Byte index of the first `c` in `s`, or -1."""
    var bytes = s.as_bytes()
    for i in range(s.byte_length()):
        if bytes[i] == c:
            return i
    return -1


def _is_absolute(path: String) -> Bool:
    return path.startswith("/")


def normalize_path(path: String) -> String:
    """Drops empty components (doubled or trailing slashes). Keeps `.` and `~` components."""
    var parts = List[String]()
    for part in path.split("/"):
        var p = String(part)
        if p.byte_length() > 0:
            parts.append(p)
    var out = String("/") if path.startswith("/") else String("")
    for i in range(len(parts)):
        if i > 0:
            out += "/"
        out += parts[i]
    return out


def _join(base: String, child: String) -> String:
    return normalize_path(base) + "/" + child


def _xdg_dir(
    override_var: Optional[String], home: Optional[String], fallback_rel: String
) -> Optional[String]:
    var raw = _nonempty(override_var)
    if raw and _is_absolute(raw.value()):
        return Optional[String](normalize_path(raw.value()))
    var h = _nonempty(home)
    if h:
        return Optional[String](_join(h.value(), fallback_rel))
    return Optional[String]()


def _push_unique(mut roots: List[String], path: String):
    var norm = normalize_path(path)
    for r in roots:
        if r == norm:
            return
    roots.append(norm)


def search_roots(
    xcursor_path: Optional[String],
    home: Optional[String],
    xdg_data_home: Optional[String],
    xdg_data_dirs: Optional[String],
) -> List[String]:
    """Theme search roots in XCURSOR_PATH order, or the XDG defaults when that is unset or empty."""
    var roots = List[String]()
    var xp = _nonempty(xcursor_path)
    if xp:
        for entry in xp.value().split(":"):
            if entry.byte_length() > 0:
                _push_unique(roots, String(entry))
        if len(roots) > 0:
            return roots^

    var h = _nonempty(home)
    if h:
        _push_unique(roots, _join(h.value(), ".icons"))
    var data_home = _xdg_dir(xdg_data_home, home, ".local/share")
    if data_home:
        _push_unique(roots, _join(data_home.value(), "icons"))
        _push_unique(roots, _join(data_home.value(), "pixmaps"))
    var dirs_raw = _nonempty(xdg_data_dirs)
    var dirs = dirs_raw.value() if dirs_raw else String(DEFAULT_XDG_DATA_DIRS)
    for entry in dirs.split(":"):
        if entry.byte_length() > 0 and _is_absolute(String(entry)):
            _push_unique(roots, _join(String(entry), "icons"))
            _push_unique(roots, _join(String(entry), "pixmaps"))
    return roots^


def unquote_ini_value(raw: String) -> Optional[String]:
    """Strips one pair of matching quotes, or a trailing `#`/`;` comment from an unquoted value.
    Returns None for malformed quoting."""
    var trimmed = String(raw.strip())
    var quote = String("")
    if trimmed.startswith('"'):
        quote = String('"')
    elif trimmed.startswith("'"):
        quote = String("'")
    if quote.byte_length() > 0:
        var rest = String(trimmed[byte=1:])
        var idx = _find_byte(rest, quote.as_bytes()[0])
        if idx < 0:
            return Optional[String]()
        var inner = String(rest[byte=0:idx])
        var after = String(rest[byte=idx + 1 :]).lstrip()
        if after.byte_length() > 0 and not (after.startswith("#") or after.startswith(";")):
            return Optional[String]()
        return Optional[String](String(inner.strip()))

    var cut = trimmed.byte_length()
    for i in range(trimmed.byte_length()):
        var b = trimmed.as_bytes()[i]
        if b == 35 or b == 59:
            cut = i
            break
    var without_comment = String(trimmed[byte=0:cut].strip())
    if without_comment.endswith('"') or without_comment.endswith("'"):
        return Optional[String]()
    return Optional[String](without_comment)


def parse_ini_value(contents: String, target_section: String, target_key: String) -> Optional[String]:
    """Returns the raw (trimmed) value of `key` in `[section]`. Section and key names compare
    case-insensitively. A leading UTF-8 BOM is skipped."""
    var text = contents
    if text.startswith("\ufeff"):
        var tail = String(text[byte=3:])
        text = tail^
    var in_section = False
    var want_section = target_section.lower()
    var want_key = target_key.lower()
    for raw_line in text.split("\n"):
        var line = String(String(raw_line).strip())
        if line.byte_length() == 0 or line.startswith("#") or line.startswith(";"):
            continue
        if line.byte_length() >= 2 and line.startswith("[") and line.endswith("]"):
            var name = String(line[byte=1 : line.byte_length() - 1]).strip()
            in_section = name.lower() == want_section
            continue
        if not in_section:
            continue
        var eq = _find_byte(line, 61)
        if eq < 0:
            continue
        var k = String(line[byte=0:eq]).strip()
        var v = String(line[byte=eq + 1 :]).strip()
        if k.lower() == want_key:
            return Optional[String](String(v))
    return Optional[String]()


def parse_ini_theme(contents: String, section: String, key: String) -> Optional[String]:
    var raw = parse_ini_value(contents, section, key)
    if not raw:
        return Optional[String]()
    var val = unquote_ini_value(raw.value())
    if not val:
        return Optional[String]()
    if not is_valid_theme_name(val.value()):
        return Optional[String]()
    return val


def parse_index_theme_inherits(contents: String) -> List[String]:
    """`Inherits=` names from the `[Icon Theme]` section of an index.theme file."""
    var out = List[String]()
    var raw = parse_ini_value(contents, "Icon Theme", "Inherits")
    if not raw:
        return out^
    var val = unquote_ini_value(raw.value())
    if not val:
        return out^
    for part in val.value().split(","):
        var name = String(String(part).strip())
        if is_valid_theme_name(name):
            out.append(name)
    return out^


def _name_list(a: String, b: String, c: String) -> List[String]:
    var out = List[String]()
    out.append(a)
    out.append(b)
    out.append(c)
    return out^


def xcursor_names(icon: CursorIcon) -> List[String]:
    """Candidate XCursor filenames for a CursorIcon (CSS name plus common legacy aliases)."""
    match icon:
        case CursorIcon.Default:
            return _name_list("default", "left_ptr", "arrow")
        case CursorIcon.Pointer:
            return _name_list("pointer", "hand2", "hand1")
        case CursorIcon.Text:
            return _name_list("text", "xterm", "ibeam")
        case CursorIcon.Wait:
            return _name_list("wait", "watch", "left_ptr")
        case CursorIcon.Progress:
            return _name_list("progress", "left_ptr_watch", "watch")
        case CursorIcon.Crosshair:
            return _name_list("crosshair", "cross", "tcross")
        case CursorIcon.Move:
            return _name_list("move", "fleur", "left_ptr")
        case CursorIcon.Grab:
            return _name_list("grab", "openhand", "hand2")
        case CursorIcon.Grabbing:
            return _name_list("grabbing", "closedhand", "fleur")
        case CursorIcon.NotAllowed:
            return _name_list("not-allowed", "no-drop", "crossed_circle")
        case CursorIcon.NoDrop:
            return _name_list("not-allowed", "no-drop", "crossed_circle")
        case CursorIcon.EwResize:
            return _name_list("ew-resize", "col-resize", "sb_h_double_arrow")
        case CursorIcon.ColResize:
            return _name_list("ew-resize", "col-resize", "sb_h_double_arrow")
        case CursorIcon.NsResize:
            return _name_list("ns-resize", "row-resize", "sb_v_double_arrow")
        case CursorIcon.RowResize:
            return _name_list("ns-resize", "row-resize", "sb_v_double_arrow")
        case CursorIcon.NwseResize:
            return _name_list("nwse-resize", "nw-resize", "top_left_corner")
        case CursorIcon.NwResize:
            return _name_list("nwse-resize", "nw-resize", "top_left_corner")
        case CursorIcon.SeResize:
            return _name_list("nwse-resize", "nw-resize", "top_left_corner")
        case CursorIcon.NeswResize:
            return _name_list("nesw-resize", "ne-resize", "top_right_corner")
        case CursorIcon.NeResize:
            return _name_list("nesw-resize", "ne-resize", "top_right_corner")
        case CursorIcon.SwResize:
            return _name_list("nesw-resize", "ne-resize", "top_right_corner")
        case CursorIcon.NResize:
            return _name_list("n-resize", "top_side", "sb_v_double_arrow")
        case CursorIcon.SResize:
            return _name_list("s-resize", "bottom_side", "sb_v_double_arrow")
        case CursorIcon.EResize:
            return _name_list("e-resize", "right_side", "sb_h_double_arrow")
        case CursorIcon.WResize:
            return _name_list("w-resize", "left_side", "sb_h_double_arrow")
        case _:
            return _name_list(String(icon.name()), "default", "left_ptr")


def _le32(bytes: List[UInt8], off: Int) -> UInt32:
    return (
        UInt32(bytes[off])
        | (UInt32(bytes[off + 1]) << 8)
        | (UInt32(bytes[off + 2]) << 16)
        | (UInt32(bytes[off + 3]) << 24)
    )


def parse_xcursor(bytes: List[UInt8], target_size: UInt32) -> Optional[XCursorImage]:
    """Parses an XCursor file and picks the image chunk closest to `target_size`."""
    var n = len(bytes)
    if n < 16:
        return Optional[XCursorImage]()
    if not (bytes[0] == 88 and bytes[1] == 99 and bytes[2] == 117 and bytes[3] == 114):
        return Optional[XCursorImage]()  # "Xcur"
    var header_len = Int(_le32(bytes, 4))
    var ntoc = Int(_le32(bytes, 12))
    if header_len < 16 or header_len + ntoc * 12 > n:
        return Optional[XCursorImage]()

    var found = False
    var best_pos = 0
    var best_diff = UInt32.max
    for i in range(ntoc):
        var off = header_len + i * 12
        if _le32(bytes, off) != XCURSOR_IMAGE_TYPE:
            continue
        var subtype = _le32(bytes, off + 4)
        var pos = Int(_le32(bytes, off + 8))
        var diff = subtype - target_size if subtype >= target_size else target_size - subtype
        if diff < best_diff:
            best_diff = diff
            best_pos = pos
            found = True
    if not found:
        return Optional[XCursorImage]()

    var pos = best_pos
    if pos + 36 > n:
        return Optional[XCursorImage]()
    var w = _le32(bytes, pos + 16)
    var h = _le32(bytes, pos + 20)
    var xhot = _le32(bytes, pos + 24)
    var yhot = _le32(bytes, pos + 28)
    if w == 0 or h == 0 or w > 1024 or h > 1024 or xhot >= w or yhot >= h:
        return Optional[XCursorImage]()
    var pixel_start = pos + 36
    var pixel_end = pixel_start + Int(w) * Int(h) * 4
    if pixel_end > n:
        return Optional[XCursorImage]()
    var argb = List[UInt8]()
    for i in range(pixel_start, pixel_end):
        argb.append(bytes[i])
    return Optional[XCursorImage](
        XCursorImage(Int32(w), Int32(h), Int32(xhot), Int32(yhot), argb^)
    )


def _entry_bytes(value: Optional[ArcPointer[XCursorImage]]) -> Int:
    if value:
        return len(value.value()[].argb)
    return 0


struct BoundedXCursorCache(Movable):
    """LRU cache of `(icon, target_size)` bitmaps with an entry cap and a byte cap.
    A `None` value is a cached negative lookup (0 bytes)."""

    var icons: List[CursorIcon]
    var sizes: List[UInt32]
    var values: List[Optional[ArcPointer[XCursorImage]]]
    var last_used: List[UInt64]
    var tick: UInt64
    var total_bytes_used: Int
    var max_entries: Int
    var max_bytes: Int

    def __init__(out self, max_entries: Int, max_bytes: Int):
        self.icons = List[CursorIcon]()
        self.sizes = List[UInt32]()
        self.values = List[Optional[ArcPointer[XCursorImage]]]()
        self.last_used = List[UInt64]()
        self.tick = 0
        self.total_bytes_used = 0
        self.max_entries = max(max_entries, 1)
        self.max_bytes = max_bytes

    def _find(self, icon: CursorIcon, size: UInt32) -> Int:
        for i in range(len(self.icons)):
            if self.icons[i] == icon and self.sizes[i] == size:
                return i
        return -1

    def _remove_at(mut self, idx: Int) -> Optional[ArcPointer[XCursorImage]]:
        var removed = self.values[idx]
        self.total_bytes_used -= _entry_bytes(removed)
        _ = self.icons.pop(idx)
        _ = self.sizes.pop(idx)
        _ = self.values.pop(idx)
        _ = self.last_used.pop(idx)
        return removed

    def get(mut self, icon: CursorIcon, size: UInt32) -> Tuple[Bool, Optional[ArcPointer[XCursorImage]]]:
        """(found, value). `found` with a `None` value is a cached negative lookup."""
        var idx = self._find(icon, size)
        if idx < 0:
            return (False, Optional[ArcPointer[XCursorImage]]())
        self.tick += 1
        self.last_used[idx] = self.tick
        return (True, self.values[idx])

    def _evict_lru(mut self) -> Optional[ArcPointer[XCursorImage]]:
        if len(self.icons) == 0:
            return Optional[ArcPointer[XCursorImage]]()
        var oldest = 0
        for i in range(1, len(self.last_used)):
            if self.last_used[i] < self.last_used[oldest]:
                oldest = i
        return self._remove_at(oldest)

    def insert(
        mut self,
        icon: CursorIcon,
        size: UInt32,
        value: Optional[ArcPointer[XCursorImage]],
    ) -> List[ArcPointer[XCursorImage]]:
        """Inserts or replaces `(icon, size)`, evicting LRU entries to stay within both caps.
        Returns the displaced bitmaps so the caller can drop them outside any lock."""
        var evicted = List[ArcPointer[XCursorImage]]()
        var new_bytes = _entry_bytes(value)
        if new_bytes > self.max_bytes:
            return evicted^
        var idx = self._find(icon, size)
        if idx >= 0:
            var prev = self._remove_at(idx)
            if prev:
                evicted.append(prev.value())
        while len(self.icons) > 0 and (
            len(self.icons) >= self.max_entries
            or self.total_bytes_used + new_bytes > self.max_bytes
        ):
            var gone = self._evict_lru()
            if gone:
                evicted.append(gone.value())
        self.tick += 1
        self.total_bytes_used += new_bytes
        self.icons.append(icon)
        self.sizes.append(size)
        self.values.append(value)
        self.last_used.append(self.tick)
        return evicted^

    def trim_to(mut self, max_bytes: Int, max_entries: Int) -> List[ArcPointer[XCursorImage]]:
        """Evicts LRU entries until both caps hold. `max_entries == 0` clears the cache."""
        if max_entries == 0:
            return self.clear()
        var evicted = List[ArcPointer[XCursorImage]]()
        while len(self.icons) > 0 and (
            len(self.icons) > max_entries or self.total_bytes_used > max_bytes
        ):
            var gone = self._evict_lru()
            if gone:
                evicted.append(gone.value())
        return evicted^

    def clear(mut self) -> List[ArcPointer[XCursorImage]]:
        """Drops every entry and returns the bitmaps that were cached."""
        var dropped = List[ArcPointer[XCursorImage]]()
        for v in self.values:
            if v:
                dropped.append(v.value())
        self.icons = List[CursorIcon]()
        self.sizes = List[UInt32]()
        self.values = List[Optional[ArcPointer[XCursorImage]]]()
        self.last_used = List[UInt64]()
        self.total_bytes_used = 0
        return dropped^

    def len(self) -> Int:
        return len(self.icons)

    def total_bytes(self) -> Int:
        return self.total_bytes_used
