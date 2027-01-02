# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/selection_rects.rs
# (leaf half: read keys, FieldSelection, FieldSelectionBounds, field_path_matches).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The focused non-secure text field's path and selection geometry, plus the layout-read key helpers.

Leaf module that breaks the import cycle of part 86.5: it imports only `element_path_keys`, so
`shared_types_86_5` (LayoutRects) and `selection_rects` (which takes a `LayoutRects`) can both import
it. Upstream stores `Option<(Rc<str>, Rc<[[f32; 4]]>)>`. Here an `Option` is a `present` flag, and
the `Rc`s are plain values (copied on share)."""
from rune_el.runtime.element_path_keys import segment_matches_key, keyed_suffix_matches

comptime SELECTION = "\x01selection"
comptime FIELD_SELECTION = "\x01field_selection:"
comptime FIELD_SELECTION_BOUNDS = "\x01field_selection_bounds:"


def field_selection_key(key: String) -> String:
    return FIELD_SELECTION + key


def field_selection_bounds_key(key: String) -> String:
    return FIELD_SELECTION_BOUNDS + key


def field_selection_read_key(key: String) -> Optional[String]:
    if key.startswith(FIELD_SELECTION):
        return String(key[byte=FIELD_SELECTION.byte_length():])
    return None


def field_selection_bounds_read_key(key: String) -> Optional[String]:
    if key.startswith(FIELD_SELECTION_BOUNDS):
        return String(key[byte=FIELD_SELECTION_BOUNDS.byte_length():])
    return None


def is_field_selection_read_key(key: String) -> Bool:
    return Bool(field_selection_read_key(key)) or Bool(field_selection_bounds_read_key(key))


comptime F4 = SIMD[DType.float32, 4]


def field_path_matches(path: String, key: String) -> Bool:
    """Whether focused field path `path` matches `key`, mirroring `Cx::caret` (the field's own key
    or an ancestor's key) plus key paths such as `composer/input`."""
    if key.byte_length() == 0:
        return False
    if path == key:
        return True
    var segs = path.split("/")
    for i in range(len(segs)):
        if segment_matches_key(String(segs[i]), key):
            return True
    if "/" in key and keyed_suffix_matches(path, key):
        return True
    return False


@fieldwise_init
struct FieldSelection(Copyable, Movable):
    """The focused field's path and its selection line boxes (`[x, y, w, h]` each), when any view
    read `field_selection_rects`. `present` is false for `None`."""

    var present: Bool
    var path: String
    var boxes: List[F4]

    def __init__(out self):
        self.present = False
        self.path = ""
        self.boxes = List[F4]()

    @staticmethod
    def some(path: String, var boxes: List[F4]) -> FieldSelection:
        return FieldSelection(True, path, boxes^)

    def boxes_for(self, key: String) -> List[F4]:
        """The line boxes when the focused field matches `key`, else none (`field_selection_of`)."""
        var out = List[F4]()
        if self.present and field_path_matches(self.path, key):
            for i in range(len(self.boxes)):
                out.append(self.boxes[i])
        return out^

    def __eq__(self, o: FieldSelection) -> Bool:
        if self.present != o.present:
            return False
        if not self.present:
            return True
        if self.path != o.path or len(self.boxes) != len(o.boxes):
            return False
        for i in range(len(self.boxes)):
            if self.boxes[i] != o.boxes[i]:
                return False
        return True


@fieldwise_init
struct FieldSelectionBounds(Copyable, Movable):
    """The focused field's path and unclipped selection union `[x, y, w, h]`, when any view read
    `field_selection_bounds`. `present` is false for `None`."""

    var present: Bool
    var path: String
    var bounds: F4

    def __init__(out self):
        self.present = False
        self.path = ""
        self.bounds = F4(0.0, 0.0, 0.0, 0.0)

    @staticmethod
    def some(path: String, bounds: F4) -> FieldSelectionBounds:
        return FieldSelectionBounds(True, path, bounds)

    def bounds_for(self, key: String) -> Optional[F4]:
        """The union when the focused field matches `key`, else None (`field_selection_bounds_of`)."""
        if self.present and field_path_matches(self.path, key):
            return self.bounds
        return None
