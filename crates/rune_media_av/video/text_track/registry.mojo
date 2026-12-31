# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/video/text_track/registry.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Platform-independent WebVTT text-track registry and active-cue snapshot (step 154.45 scope).

Deviations:
- Rust `TextTrackKind` enum becomes `Int` tags `TRACK_KIND_WEBVTT` and `TRACK_KIND_ASS`.
- Rust `Option<String>` label becomes `Optional[String]`. Rust `Option<u64>` becomes `Optional[UInt64]`.
- Rust `tracks()` slice accessor becomes `track_count()` plus `track_at(index)`, which returns a copy.
- Rust `active_cues()` slice accessor returns a copy of the `List[String]`.
- Rust `checked_add` and `wrapping_add` on `u64` become explicit overflow checks.
- Rust `str::trim` becomes `String.strip()`.
- Rust derives (`Clone`, `Debug`, `PartialEq`, `Eq`, `Default`) are not ported; the registry is
  `Copyable` and `Movable` with an `__init__` that gives the empty default.
- `#[cfg_attr(..., allow(dead_code))]` attributes are not ported.
- Rust `pub(in crate::video)` visibility is not ported; Mojo has no equivalent.
"""

comptime TRACK_KIND_WEBVTT: Int = 0
comptime TRACK_KIND_ASS: Int = 1
comptime U64_MAX: UInt64 = 0xFFFFFFFFFFFFFFFF


struct TextTrackSpec(Copyable, Movable):
    """Rust `TextTrackSpec`: normalized description of a registered subtitle track."""

    var id: UInt64
    var revision: UInt64
    var kind: Int
    var url: String
    var language: String
    var label: Optional[String]

    def __init__(
        out self,
        id: UInt64,
        revision: UInt64,
        kind: Int,
        var url: String,
        var language: String,
        var label: Optional[String],
    ):
        self.id = id
        self.revision = revision
        self.kind = kind
        self.url = url^
        self.language = language^
        self.label = label^


struct TrackReplaceOutcome(Copyable, Movable):
    """Rust `TrackReplaceOutcome`: whether the DOM track or the parsed cues and views must update."""

    var dom_dirty: Bool
    var view_dirty: Bool

    def __init__(out self, dom_dirty: Bool, view_dirty: Bool):
        self.dom_dirty = dom_dirty
        self.view_dirty = view_dirty


def _wrapping_inc(v: UInt64) -> UInt64:
    if v == U64_MAX:
        return 0
    return v + 1


def _normalize_label(label: Optional[String]) -> Optional[String]:
    if not label:
        return None
    var trimmed = String(label.value().strip())
    if trimmed.byte_length() == 0:
        return None
    return Optional[String](trimmed^)


def _labels_equal(a: Optional[String], b: Optional[String]) -> Bool:
    if not a and not b:
        return True
    if a and b:
        return a.value() == b.value()
    return False


def _ids_equal(a: Optional[UInt64], b: Optional[UInt64]) -> Bool:
    if not a and not b:
        return True
    if a and b:
        return a.value() == b.value()
    return False


def normalize_cue_texts(cues: List[String]) -> List[String]:
    """Filters empty cue strings while preserving internal newlines and ordering."""
    var out = List[String]()
    for cue in cues:
        if cue.byte_length() > 0:
            out.append(cue)
    return out^


def join_active_cues(cues: List[String]) -> Optional[String]:
    """Joins active cue texts with newlines, returning `None` when no cues are active."""
    if len(cues) == 0:
        return None
    return Optional[String](String("\n").join(cues))


struct TextTrackRegistry(Copyable, Movable):
    """Rust `TextTrackRegistry`: WebVTT and ASS track list plus the active-cue cache.

    The first track added to an empty registry is selected automatically. Adding more tracks keeps
    the current selection, including an explicit `None` disable. Track IDs are strictly monotonic
    and are never reused after removal or `clear`.
    """

    var next_id: UInt64
    var next_revision: UInt64
    var tracks: List[TextTrackSpec]
    var active: Optional[UInt64]
    var active_cues: List[String]

    def __init__(out self):
        self.next_id = 0
        self.next_revision = 0
        self.tracks = List[TextTrackSpec]()
        self.active = None
        self.active_cues = List[String]()

    def _index_of(self, id: UInt64) -> Int:
        for i in range(len(self.tracks)):
            if self.tracks[i].id == id:
                return i
        return -1

    def _is_active(self, id: UInt64) -> Bool:
        if not self.active:
            return False
        return self.active.value() == id

    def is_empty(self) -> Bool:
        return len(self.tracks) == 0

    def track_count(self) -> Int:
        return len(self.tracks)

    def track_at(self, index: Int) -> TextTrackSpec:
        return self.tracks[index].copy()

    def active_id(self) -> Optional[UInt64]:
        return self.active

    def active_kind(self) -> Optional[Int]:
        if not self.active:
            return None
        var i = self._index_of(self.active.value())
        if i < 0:
            return None
        return Optional[Int](self.tracks[i].kind)

    def get_active_cues(self) -> List[String]:
        return self.active_cues.copy()

    def contains(self, id: UInt64) -> Bool:
        return self._index_of(id) >= 0

    def revision_of(self, id: UInt64) -> Optional[UInt64]:
        var i = self._index_of(id)
        if i < 0:
            return None
        return Optional[UInt64](self.tracks[i].revision)

    def has_revision(self, id: UInt64, revision: UInt64) -> Bool:
        var r = self.revision_of(id)
        if not r:
            return False
        return r.value() == revision

    def add_validated(
        mut self,
        var url: String,
        language: String,
        label: Optional[String],
    ) -> Optional[Tuple[UInt64, Bool]]:
        """Registers a WebVTT track whose normalized `url` key is already validated. Returns
        `(id, view_dirty)`, or `None` if IDs overflow."""
        return self.add_validated_kind(TRACK_KIND_WEBVTT, url^, language, label)

    def add_validated_kind(
        mut self,
        kind: Int,
        var url: String,
        language: String,
        label: Optional[String],
    ) -> Optional[Tuple[UInt64, Bool]]:
        """Registers a track of `kind` whose normalized `url` key is already validated. Returns
        `(id, view_dirty)`, or `None` if IDs overflow."""
        if self.next_id == U64_MAX:
            return None
        self.next_id += 1
        var id = self.next_id
        self.next_revision = _wrapping_inc(self.next_revision)
        var was_empty = len(self.tracks) == 0
        self.tracks.append(
            TextTrackSpec(
                id,
                self.next_revision,
                kind,
                url^,
                String(language.strip()),
                _normalize_label(label),
            )
        )
        if was_empty:
            self.active = Optional[UInt64](id)
            self.active_cues = List[String]()
            return Optional[Tuple[UInt64, Bool]]((id, True))
        return Optional[Tuple[UInt64, Bool]]((id, False))

    def replace_validated(
        mut self,
        id: UInt64,
        var url: String,
        language: String,
        label: Optional[String],
        force_dirty: Bool,
    ) -> Optional[TrackReplaceOutcome]:
        """Replaces track `id` in place as a WebVTT track using an already-validated `url`."""
        return self.replace_validated_kind(
            id, TRACK_KIND_WEBVTT, url^, language, label, force_dirty
        )

    def replace_validated_kind(
        mut self,
        id: UInt64,
        kind: Int,
        var url: String,
        language: String,
        label: Optional[String],
        force_dirty: Bool,
    ) -> Optional[TrackReplaceOutcome]:
        """Replaces track `id` in place with an already-validated `kind` and `url`, keeping its ID
        and whether it is active. Set `force_dirty` when the parsed cues changed although the
        metadata matches. Returns `None` if `id` does not exist."""
        var pos = self._index_of(id)
        if pos < 0:
            return None
        var lang = String(language.strip())
        var norm_label = _normalize_label(label)
        if not force_dirty:
            var same = (
                self.tracks[pos].kind == kind
                and self.tracks[pos].url == url
                and self.tracks[pos].language == lang
                and _labels_equal(self.tracks[pos].label, norm_label)
            )
            if same:
                return Optional[TrackReplaceOutcome](TrackReplaceOutcome(False, False))
        self.next_revision = _wrapping_inc(self.next_revision)
        self.tracks[pos].revision = self.next_revision
        self.tracks[pos].kind = kind
        self.tracks[pos].url = url^
        self.tracks[pos].language = lang^
        self.tracks[pos].label = norm_label^
        var view_dirty = False
        if self._is_active(id):
            view_dirty = len(self.active_cues) > 0
            self.active_cues = List[String]()
        return Optional[TrackReplaceOutcome](TrackReplaceOutcome(True, view_dirty))

    def remove(mut self, id: UInt64) -> Optional[Bool]:
        """Removes track `id`. Returns `view_dirty` if removed, or `None` if unknown."""
        var pos = self._index_of(id)
        if pos < 0:
            return None
        _ = self.tracks.pop(pos)
        if self._is_active(id):
            self.active = None
            self.active_cues = List[String]()
            return Optional[Bool](True)
        return Optional[Bool](False)

    def clear(mut self) -> Tuple[Bool, Bool]:
        """Removes all tracks and clears active state. Returns `(dom_dirty, view_dirty)`."""
        var dom_dirty = len(self.tracks) > 0
        var view_dirty = len(self.active_cues) > 0
        if self.active:
            view_dirty = True
        self.tracks = List[TextTrackSpec]()
        self.active = None
        self.active_cues = List[String]()
        return (dom_dirty, view_dirty)

    def select(mut self, id: Optional[UInt64]) -> Optional[Bool]:
        """Selects track `id`, or disables all tracks when `None`. Returns `changed` if valid, or
        `None` when `Some(id)` does not match a track."""
        if id:
            if not self.contains(id.value()):
                return None
        if _ids_equal(self.active, id):
            return Optional[Bool](False)
        self.active = id
        self.active_cues = List[String]()
        return Optional[Bool](True)

    def set_active_cues(mut self, var cues: List[String]) -> Bool:
        """Replaces the cached active cues after normalization. Returns `True` if they changed."""
        var normalized = normalize_cue_texts(cues)
        if self.active_cues == normalized:
            return False
        self.active_cues = normalized^
        return True

    def clear_active_cues(mut self) -> Bool:
        """Clears cached active cues. Returns `True` if any were present."""
        if len(self.active_cues) == 0:
            return False
        self.active_cues = List[String]()
        return True
