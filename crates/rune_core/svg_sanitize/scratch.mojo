# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/scratch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Scratch buffers for the SVG sanitizer driver.

Replacement notes (value-level, single-threaded):
- Upstream parks one `SanitizeScratch` per thread in TLS with rest/trim hooks and a rest epoch.
  Mojo 1.3 port is single-threaded and has no TLS, so the caller owns one `SanitizeScratch`
  value and passes it to the driver. `checkout` / `park` become `SanitizeScratch.clear()`;
  the trim and rest hooks become `trim_sanitize_scratch` and `release_sanitize_scratch`,
  which take the scratch by `mut` reference instead of registering global hooks.
- `RawAttrVal::{Src, Decoded}` ranges are replaced by owned `String` values (`SvgAttribute`),
  because the source slice is not shareable across a value-level scanner.
- `AttrBuf::push_with` / `set_with` / `try_*_with` take `impl FnOnce`; Mojo 1.3 has no closures,
  so callers write the value into `buf` with `push_value` / `set_value` (a string) instead.
- `TagKind`, `ShapeKind` and `AnimKind` live here (upstream: `mod.rs`) because `StackEntry`
  needs them and `mod.mojo` imports this file; keeping them in `mod.mojo` would form a cycle.
- Thread-safety notes from upstream (`std::thread::panicking`, `Cell` epochs) do not apply.
"""

from std.collections import List


comptime MAX_RETAINED_BYTES: Int = 16 * 1024
comptime MAX_RETAINED_ENTRIES: Int = 128
comptime ACTIVE_TRIM_BYTES: Int = 4 * 1024
comptime ACTIVE_TRIM_ENTRIES: Int = 16


enum TagKind(Copyable, ImplicitlyCopyable, Equatable):
    case Svg
    case Group
    case Shape
    case Anim
    case Skip


enum ShapeKind(Copyable, ImplicitlyCopyable, Equatable):
    case Path
    case Circle
    case Ellipse
    case Rect
    case Line
    case Polyline
    case Polygon


def shape_tag(kind: ShapeKind) -> String:
    """Rust `ShapeKind::tag`."""
    if kind == ShapeKind.Path:
        return "path"
    elif kind == ShapeKind.Circle:
        return "circle"
    elif kind == ShapeKind.Ellipse:
        return "ellipse"
    elif kind == ShapeKind.Rect:
        return "rect"
    elif kind == ShapeKind.Line:
        return "line"
    elif kind == ShapeKind.Polyline:
        return "polyline"
    return "polygon"


enum AnimKind(Copyable, ImplicitlyCopyable, Equatable):
    case Animate
    case AnimateTransform
    case Set


def anim_tag(kind: AnimKind) -> String:
    """Rust `AnimKind::tag`."""
    if kind == AnimKind.Animate:
        return "animate"
    elif kind == AnimKind.AnimateTransform:
        return "animateTransform"
    return "set"


@fieldwise_init
struct StackEntry(Copyable, Movable):
    """Rust `StackEntry`: an open element frame. `ctm` is `[a, b, c, d, e, f]`."""

    var name: String
    var kind: TagKind
    var ctm: List[Float64]


@fieldwise_init
struct RawAttrBuf(Movable):
    """Rust `RawAttrBuf`: one opening tag's `(name, value)` pairs, reused across tags."""

    var names: List[String]
    var values: List[String]

    def __init__(out self):
        self.names = List[String]()
        self.values = List[String]()

    def clear(mut self):
        self.names.clear()
        self.values.clear()

    def push(mut self, name: String, value: String):
        self.names.append(name)
        self.values.append(value)

    def contains_key(self, key: String) -> Bool:
        for i in range(len(self.names)):
            if self.names[i] == key:
                return True
        return False

    def count(self) -> Int:
        return len(self.names)


@fieldwise_init
struct AttrBuf(Movable):
    """Rust `AttrBuf`: validated canonical `(key, value)` attributes, first-seen order kept.

    Upstream stores values as byte ranges into one backing `String`. Here each value is its
    own string; `set` replaces an existing key in place and keeps its position.
    """

    var keys: List[String]
    var vals: List[String]

    def __init__(out self):
        self.keys = List[String]()
        self.vals = List[String]()

    def clear(mut self):
        self.keys.clear()
        self.vals.clear()

    def is_empty(self) -> Bool:
        return len(self.keys) == 0

    def remove(mut self, key: String):
        var nk = List[String]()
        var nv = List[String]()
        for i in range(len(self.keys)):
            if self.keys[i] != key:
                nk.append(self.keys[i])
                nv.append(self.vals[i])
        self.keys = nk^
        self.vals = nv^

    def push(mut self, key: String, value: String):
        self.keys.append(key)
        self.vals.append(value)

    def set(mut self, key: String, value: String):
        for i in range(len(self.keys)):
            if self.keys[i] == key:
                self.vals[i] = value
                return
        self.keys.append(key)
        self.vals.append(value)

    def get(self, key: String) -> Optional[String]:
        for i in range(len(self.keys)):
            if self.keys[i] == key:
                return Optional[String](self.vals[i])
        return None

    def byte_len(self) -> Int:
        var n = 0
        for i in range(len(self.vals)):
            n += self.vals[i].byte_length()
        return n


@fieldwise_init
struct WorkScratch(Movable):
    """Rust `WorkScratch`: reusable validator workspace, disjoint from the attribute buffers."""

    var nums: List[Float32]
    var compact: String
    var lower: String

    def __init__(out self):
        self.nums = List[Float32]()
        self.compact = String()
        self.lower = String()


@fieldwise_init
struct SanitizeScratch(Movable):
    """Rust `SanitizeScratch`: one checkout's buffers for `sanitize_svg`."""

    var raw_attrs: RawAttrBuf
    var out_attrs: AttrBuf
    var stack: List[StackEntry]
    var work: WorkScratch

    def __init__(out self):
        self.raw_attrs = RawAttrBuf()
        self.out_attrs = AttrBuf()
        self.stack = List[StackEntry]()
        self.work = WorkScratch()

    def clear(mut self):
        self.raw_attrs.clear()
        self.out_attrs.clear()
        self.stack.clear()
        self.work.nums.clear()
        self.work.compact = String()
        self.work.lower = String()

    def clear_and_cap(mut self, max_bytes: Int, max_entries: Int) -> Bool:
        """Clears every buffer and reports whether the scratch is small enough to keep.

        Upstream shrinks each `Vec`/`String` capacity to the cap and keeps it when any buffer
        survives. Mojo 1.3 `List` capacity is not shrunk here; a buffer over either cap is
        dropped (replaced by an empty value), so the next checkout starts fresh.
        Caps are checked against capacity before clearing, since clearing leaves lengths at zero.
        """
        var bytes = self.out_attrs.byte_len() + self.work.compact.byte_length() + self.work.lower.byte_length()
        var keep = bytes <= max_bytes
        if self.raw_attrs.names.capacity() > max_entries or self.raw_attrs.values.capacity() > max_entries:
            keep = False
        if self.out_attrs.keys.capacity() > max_entries or self.out_attrs.vals.capacity() > max_entries:
            keep = False
        if self.stack.capacity() > max_entries or self.work.nums.capacity() > max_entries:
            keep = False
        self.clear()
        return keep


def checkout_sanitize_scratch() -> SanitizeScratch:
    """Rust `SanitizeScratchGuard::checkout`: a cleared scratch for one `sanitize_svg` call."""
    return SanitizeScratch()


def park_sanitize_scratch(mut parked: SanitizeScratch, mut scratch: SanitizeScratch):
    """Rust `SanitizeScratchGuard::drop`: keeps `scratch` for reuse when it fits the retained caps.

    Replaces TLS parking. `parked` receives the scratch only when it is within the steady-state caps.
    """
    if scratch.clear_and_cap(MAX_RETAINED_BYTES, MAX_RETAINED_ENTRIES):
        parked = scratch^


def trim_sanitize_scratch(mut scratch: SanitizeScratch):
    """Rust `trim_sanitize_scratch` (active trim): clears and drops buffers over the trim caps."""
    if not scratch.clear_and_cap(ACTIVE_TRIM_BYTES, ACTIVE_TRIM_ENTRIES):
        scratch = SanitizeScratch()


def release_sanitize_scratch(mut scratch: SanitizeScratch):
    """Rust `release_sanitize_scratch` (rest hook): drops all retained scratch capacity."""
    scratch = SanitizeScratch()
