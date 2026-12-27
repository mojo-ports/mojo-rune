# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_weight.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Which face of a system font family draws text of a given weight, as Chromium picks it on Windows
(DirectWrite's nearest-weight match, the one further from 400 on a tie), and the runs Chromium draws
in synthetic bold. `corrections` names the runs whose face DirectWrite would not pick, with the
weight of the face it would.

Single-threaded port: `Faces` caches by `(blob_id, face_index)`; the `Rc<[Sibling]>` slice shared by
a family's faces is copied per face (only its contents are observable). `heap_bytes` is not ported."""
from rune_text_fonts.collection import FaceInfo, FamilyId, FontCollection
from rune_text_fonts.fonts_loaded_files import LoadedFiles, NonemptyRun, ShapedRuns
from rune_text_fonts.fonts_lazy_pua import Range
from rune_text_types.tt_locale import FontStyle, FontWidth


@fieldwise_init
struct Sibling(Copyable):
    var weight: Float32
    var style_key: Tuple[UInt16, Int16]
    var width: Float32


@fieldwise_init
struct CachedSiblings(Copyable):
    """`None` for faces of no system family (the app's own fonts)."""

    var found: Bool
    var siblings: List[Sibling]
    var face: Sibling


struct Faces(Copyable):
    var keys_blob: List[UInt64]
    var keys_index: List[UInt32]
    var vals: List[CachedSiblings]
    var files: Int

    def __init__(out self):
        self.keys_blob = List[UInt64]()
        self.keys_index = List[UInt32]()
        self.vals = List[CachedSiblings]()
        self.files = 0

    def _find(self, blob_id: UInt64, index: UInt32) -> Int:
        for i in range(len(self.keys_blob)):
            if self.keys_blob[i] == blob_id and self.keys_index[i] == index:
                return i
        return -1

    def is_non_variable_system_face(self, blob_id: UInt64, index: UInt32) -> Bool:
        var i = self._find(blob_id, index)
        return i >= 0 and self.vals[i].found

    def clear(mut self):
        self.keys_blob.clear()
        self.keys_index.clear()
        self.vals.clear()


@fieldwise_init
struct Correction(Copyable):
    var start: Int
    var end: Int
    var weight: Float32


def _nearest(wanted: Float32, weights: List[Float32]) -> Optional[Float32]:
    """DirectWrite's pick: the nearest, and of two as near, the one whose distance from 400 points
    the same way as `wanted`'s (`f32::min_by` keeps the first of equals)."""
    if len(weights) == 0:
        return None
    var best = weights[0]
    for i in range(1, len(weights)):
        var w = weights[i]
        var da = abs(w - wanted)
        var db = abs(best - wanted)
        # `min_by(|a, b| |a-w|.total_cmp(|b-w|).then(lean(b).total_cmp(lean(a))))` with a = best, b = w
        var take = False
        if db < da:
            take = False
        elif db > da:
            take = True
        else:
            var lean_best = (best - 400.0) * (wanted - 400.0)
            var lean_w = (w - 400.0) * (wanted - 400.0)
            # ordering(best, w) = lean(w).total_cmp(lean(best)); min_by keeps `best` unless Greater.
            take = lean_best < lean_w
        if take:
            best = w
    return Optional[Float32](best)


def _family_of(
    mut faces: Faces, fonts: FontCollection, files: LoadedFiles, blob_id: UInt64, index: UInt32
) -> CachedSiblings:
    var at = faces._find(blob_id, index)
    if at >= 0:
        return faces.vals[at].copy()
    for id in files.family_ids():
        if Int(id.raw) >= len(fonts.families):
            continue
        ref fam = fonts.families[Int(id.raw)].faces
        var has_wght = False
        for f in fam:
            if f.has_weight_axis():
                has_wght = True
                break
        if has_wght:
            continue
        var found = -1
        for k in range(len(fam)):
            if fam[k].blob_id == blob_id and fam[k].index == index:
                found = k
                break
        if found < 0:
            continue
        var siblings = List[Sibling]()
        for f in fam:
            siblings.append(Sibling(f.weight, f.style_key(), f.width))
        for k in range(len(fam)):
            faces.keys_blob.append(fam[k].blob_id)
            faces.keys_index.append(fam[k].index)
            faces.vals.append(CachedSiblings(True, siblings.copy(), siblings[k]))
        var r = faces._find(blob_id, index)
        return faces.vals[r].copy()
    faces.keys_blob.append(blob_id)
    faces.keys_index.append(index)
    var none = CachedSiblings(False, List[Sibling](), Sibling(0.0, (0, 0), 0.0))
    faces.vals.append(none.copy())
    return none^


def corrections(
    mut faces: Faces,
    fonts: FontCollection,
    files: LoadedFiles,
    layout: ShapedRuns,
    wanted_at: List[Float32],
) -> List[Correction]:
    """`wanted_at[i]` is `wanted(range.start)` for `layout.nonempty[i]` (upstream passes a closure)."""
    if faces.files != files.len():
        faces.clear()
        faces.files = files.len()
    var out = List[Correction]()
    for i in range(len(layout.nonempty)):
        var run = layout.nonempty[i].copy()
        var fam = _family_of(faces, fonts, files, run.blob_id, run.face_index)
        if not fam.found:
            continue
        var wanted = wanted_at[i]
        var ws = List[Float32]()
        for s in fam.siblings:
            if s.style_key[0] == fam.face.style_key[0] and s.style_key[1] == fam.face.style_key[1] and s.width == fam.face.width:
                ws.append(s.weight)
        var near = _nearest(wanted, ws)
        if not near or near.value() == fam.face.weight:
            continue
        var weight = near.value()
        var n = len(out)
        if n > 0 and out[n - 1].end == run.start and out[n - 1].weight == weight:
            out[n - 1].end = run.end
        else:
            out.append(Correction(run.start, run.end, weight))
    return out^


def synthetic_bold(
    mut faces: Faces,
    fonts: FontCollection,
    files: LoadedFiles,
    layout: ShapedRuns,
    wanted_at: List[Float32],
) -> List[Range]:
    var out = List[Range]()
    for i in range(len(layout.nonempty)):
        var run = layout.nonempty[i].copy()
        if wanted_at[i] < 600.0:
            continue
        var fam = _family_of(faces, fonts, files, run.blob_id, run.face_index)
        if not fam.found:
            continue
        if fam.face.weight >= 600.0:
            continue
        var n = len(out)
        if n > 0 and out[n - 1].end == run.start:
            out[n - 1].end = run.end
        else:
            out.append(Range(run.start, run.end))
    return out^
