# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/face_weights.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The weights each of an app's own faces answers, as a stylesheet's `@font-face` declares them with
a `font-weight` range, and registration of font blobs into a collection with those overrides.

The process-wide declaration (`DECLARED`) is passed explicitly as `declared: List[FaceWeights]`
(Mojo 1.3 has no module-level mutable state). `warm_default_fonts` and the boot async waker are
thread machinery and are not ported."""
from rune_text_fonts.fonts_aliases import FamilyAliases, ProbedTarget, probe_faces_meta, probe_single_face_meta
from rune_text_fonts.fonts_blob import BlobIds, FontBlob, normalize_static_font
from rune_text_fonts.collection import FamilyId, FontCollection, FontInfoOverride, RegisteredGroup
from rune_text_types.tt_locale import FontWeight
from rune_text_fonts.woff2_decode import MAX_WOFF2_DECOMPRESSED_BYTES, decode_woff2_for_registration, is_woff2


@fieldwise_init
struct FaceWeights(Copyable):
    """The face of `family` whose own weight is `weight` answers every weight in `range`."""

    var family: String
    var weight: Float32
    var range_lo: Float32
    var range_hi: Float32


def _eq_ignore_ascii_case(a: String, b: String) -> Bool:
    var x = a.as_bytes()
    var y = b.as_bytes()
    if len(x) != len(y):
        return False
    for i in range(len(x)):
        var p = x[i]
        var q = y[i]
        if p >= 65 and p <= 90:
            p += 32
        if q >= 65 and q <= 90:
            q += 32
        if p != q:
            return False
    return True


def range_in(faces: List[FaceWeights], family: String, weight: Float32) -> Optional[Tuple[Float32, Float32]]:
    for f in faces:
        if _eq_ignore_ascii_case(f.family, family) and f.weight == weight:
            return Optional[Tuple[Float32, Float32]]((f.range_lo, f.range_hi))
    return None


def same_declared(a: List[FaceWeights], b: List[FaceWeights]) -> Bool:
    """Value equality (bit patterns for the numbers)."""
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if not (
            a[i].family == b[i].family
            and a[i].weight.to_bits() == b[i].weight.to_bits()
            and a[i].range_lo.to_bits() == b[i].range_lo.to_bits()
            and a[i].range_hi.to_bits() == b[i].range_hi.to_bits()
        ):
            return False
    return True


@fieldwise_init
struct ProbedFaces(Copyable):
    var targets: List[ProbedTarget]
    var override_weight: Optional[FontWeight]


def probe_faces(blob: FontBlob, faces: List[FaceWeights]) -> Optional[ProbedFaces]:
    var t = probe_faces_meta(blob.data)
    if not t:
        return None
    var targets = t.take()
    var override_weight = Optional[FontWeight]()
    if len(targets) == 1:
        var r = range_in(faces, targets[0].family, targets[0].weight.value())
        if r:
            override_weight = Optional[FontWeight](FontWeight.new(r.value()[1]))
    if override_weight:
        targets[0].weight = override_weight.value()
    return Optional[ProbedFaces](ProbedFaces(targets^, override_weight))


def unique_family_ids(added: List[RegisteredGroup]) -> List[FamilyId]:
    var ids = List[FamilyId]()
    for g in added:
        var has = False
        for i in ids:
            if i == g.family:
                has = True
                break
        if not has:
            ids.append(g.family)
    return ids^


def _weight_info(w: Optional[FontWeight]) -> Optional[FontInfoOverride]:
    if not w:
        return None
    return Optional[FontInfoOverride](FontInfoOverride(None, None, None, w))


def register_blob_with(
    mut collection: FontCollection, mut aliases: FamilyAliases, blob: FontBlob, faces: List[FaceWeights]
) -> List[FamilyId]:
    var override_weight = Optional[FontWeight]()
    if len(faces) != 0:
        var p = probe_single_face_meta(blob.data)
        if not p:
            return List[FamilyId]()
        if not p.value().multi:
            var r = range_in(faces, p.value().family, p.value().weight.value())
            if r:
                override_weight = Optional[FontWeight](FontWeight.new(r.value()[1]))
    var added = collection.register_blob(blob.id(), blob.data.copy(), _weight_info(override_weight))
    aliases.record_faces(collection, blob.data, added)
    return unique_family_ids(added)


def register_with(
    mut collection: FontCollection,
    mut aliases: FamilyAliases,
    mut ids: BlobIds,
    data: List[UInt8],
    faces: List[FaceWeights],
) -> List[FamilyId]:
    var blob = normalize_static_font(data, ids)
    if not blob:
        return List[FamilyId]()
    return register_blob_with(collection, aliases, blob.take(), faces)


def register_blob(
    mut collection: FontCollection,
    mut aliases: FamilyAliases,
    mut ids: BlobIds,
    blob: FontBlob,
    declared: List[FaceWeights],
) -> List[FamilyId]:
    if is_woff2(blob.data):
        var decoded = decode_woff2_for_registration(blob.data, MAX_WOFF2_DECOMPRESSED_BYTES)
        if not decoded:
            return List[FamilyId]()
        return register_blob_with(collection, aliases, FontBlob(decoded.take(), ids), declared)
    return register_blob_with(collection, aliases, blob, declared)


def replace_blob_with(
    mut collection: FontCollection, mut aliases: FamilyAliases, blob: FontBlob, faces: List[FaceWeights]
) -> List[FamilyId]:
    var probed = probe_faces(blob, faces)
    if not probed:
        return List[FamilyId]()
    var p = probed.take()
    for t in p.targets:
        var id = collection.family_id(t.family)
        if id:
            _ = collection.unregister_font(id.value(), t.width, t.style, t.weight)
    var added = collection.register_blob(blob.id(), blob.data.copy(), _weight_info(p.override_weight))
    aliases.record_faces(collection, blob.data, added)
    return unique_family_ids(added)


def register_canonical_blob_with(
    mut collection: FontCollection,
    blob: FontBlob,
    canonical_family: String,
    native_weight: Float32,
    faces: List[FaceWeights],
) -> List[FamilyId]:
    var w = Optional[FontWeight]()
    var r = range_in(faces, canonical_family, native_weight)
    if r:
        w = Optional[FontWeight](FontWeight.new(r.value()[1]))
    var added = collection.register_blob(blob.id(), blob.data.copy(), _weight_info(w))
    return unique_family_ids(added)
