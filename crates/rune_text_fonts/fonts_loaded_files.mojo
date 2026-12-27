# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/loaded_files.rs, crates/rune-text-fonts/src/fonts/shaped_runs.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`LoadedFiles` (which system font files are registered and the families each added) and the
concrete `ShapedRuns` that stands in for upstream's `ShapedLayoutRuns` trait.

`LoadedFiles` here is the bookkeeping half only: reading the files (`load_files`, mmap, async
workers) belongs to step 40 (`text_sysfonts/`), which records into it through `record`.
`ShapedRuns` is a plain value holding a shaped paragraph's runs; Mojo 1.3 has no trait objects, so
`for_each_visible_run`, `for_each_nonempty_run` and `for_each_uncovered_range` become index loops
over its lists (a `ControlFlow::Break` is the caller's own early exit)."""
from rune_text_fonts.collection import FamilyId
from rune_text_fonts.fonts_lazy_pua import Range


struct LoadedFiles(Copyable):
    var paths: List[String]
    var ids: List[List[FamilyId]]
    var cached_ids: List[FamilyId]
    var registered_count: Int

    def __init__(out self):
        self.paths = List[String]()
        self.ids = List[List[FamilyId]]()
        self.cached_ids = List[FamilyId]()
        self.registered_count = 0

    def len(self) -> Int:
        return len(self.paths)

    def registered_len(self) -> Int:
        return self.registered_count

    def is_empty(self) -> Bool:
        return len(self.paths) == 0

    def contains_key(self, path: String) -> Bool:
        for p in self.paths:
            if p == path:
                return True
        return False

    def family_ids(self) -> List[FamilyId]:
        """Sorted, deduplicated union of every file's families."""
        return self.cached_ids.copy()

    def record(mut self, path: String, added: List[FamilyId]):
        if self.contains_key(path):
            return
        self.paths.append(path)
        self.ids.append(added.copy())
        if len(added) != 0:
            self.registered_count += 1
        for id in added:
            var has = False
            for c in self.cached_ids:
                if c == id:
                    has = True
                    break
            if not has:
                self.cached_ids.append(id)
        for i in range(1, len(self.cached_ids)):
            var j = i
            while j > 0 and self.cached_ids[j].raw < self.cached_ids[j - 1].raw:
                var t = self.cached_ids[j]
                self.cached_ids[j] = self.cached_ids[j - 1]
                self.cached_ids[j - 1] = t
                j -= 1


@fieldwise_init
struct VisibleRun(Copyable):
    """`(byte_range, font_size_px, blob, face_index)`."""

    var start: Int
    var end: Int
    var font_size: Float32
    var blob_id: UInt64
    var face_index: UInt32


@fieldwise_init
struct NonemptyRun(Copyable):
    """`(byte_range, blob, face_index)`."""

    var start: Int
    var end: Int
    var blob_id: UInt64
    var face_index: UInt32


struct ShapedRuns(Copyable):
    """A shaped paragraph's runs in visual line order. `uncovered` are the byte ranges in visible
    runs that resolved to a platform fallback blob or contain a `.notdef` glyph."""

    var visible: List[VisibleRun]
    var nonempty: List[NonemptyRun]
    var uncovered: List[Range]

    def __init__(out self):
        self.visible = List[VisibleRun]()
        self.nonempty = List[NonemptyRun]()
        self.uncovered = List[Range]()
