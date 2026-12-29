# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/dotlottie/manifest.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""dotLottie `manifest.json` parsing (v1/v2 animation entries, initial selection, theme and
state-machine ids, and spec version detection), from dotlottie/manifest.rs.

Ported here (78.9): `parse_manifest`, plus `validate_animation_id` (Rust `dotlottie.rs`, a 78.7
function, ported here because manifest.rs needs it and the 78.7 file is not ported yet; 78.7 may
import it from this module instead of copying it).

Deviations: Rust `Result<_, LottieError>` is `Optional[_]` with an out-param `mut err`. Rust
`serde_json`-style `Value` access uses the `shared_types_78_6` helpers. `direction` is `Optional[Int]`
(Rust `Option<i8>`, values 1 or -1 only). `loop` is `Optional[Bool]` (a non-bool JSON value is
true when it is a non-zero integer, else false).
"""

from rune_json.value import Value

from rune_vector.lottie.deflate import archive_entries, archive_path
from rune_vector.lottie.dotlottie.data_uri import strip_utf8_bom
from rune_vector.lottie.dotlottie.mod import (
    DOTLOTTIE_V1,
    DOTLOTTIE_V2,
    DotLottieAnimationInfo,
    DotLottieLimits,
    DotLottieManifest,
    DotLottieVersion,
)
from rune_vector.lottie.limits import LottieError, LottieLimits
from rune_vector.lottie.parse import parse_bounded_json
from rune_vector.lottie.shared_types_78_6 import (
    field_array,
    field_f64,
    field_i64,
    field_obj,
    field_str,
    obj_get,
)
from rune_vector.lottie.zip import ZipEntries


def validate_animation_id(id: String, mut err: LottieError) -> Optional[String]:
    """Trims and validates an animation id from the manifest or `initial.animation`.

    Rejects empty ids, ids over 256 bytes, `.`, `..`, path separators, drive colons, and control
    characters. Returns the trimmed id."""
    var trimmed = String(id.strip())
    var tb = List[UInt8]()
    for c in trimmed.as_bytes():
        tb.append(c)
    var bad = len(tb) == 0 or len(tb) > 256 or trimmed == "." or trimmed == ".."
    for b in tb:
        if b == 0x2F or b == 0x5C or b == 0x3A or b == 0 or b < 0x20 or b == 0x7F:
            bad = True
    if bad:
        err = archive_path("unsafe animation id in .lottie archive: \"" + id + "\"")
        return None
    return trimmed


def _trimmed_nonempty(s: Optional[String]) -> Optional[String]:
    """Rust `.map(str::trim).filter(|s| !s.is_empty()).map(str::to_owned)`."""
    if not s:
        return None
    var t = String(s.value().strip())
    if len(t.as_bytes()) == 0:
        return None
    return t


def _parse_id_list(val: Optional[Value]) -> List[String]:
    """Ids from a `themes` or `stateMachines` array: strings, or objects with a string `id`."""
    var out = List[String]()
    if not val or not val.value().is_array():
        return out^
    var arr = val.value().copy()
    for i in range(arr.len()):
        var item = arr.index(i).value().copy()
        var s = _trimmed_nonempty(item.as_str())
        if s:
            out.append(s.value())
        elif item.is_object():
            var idv = _trimmed_nonempty(field_str(item, "id"))
            if idv:
                out.append(idv.value())
    return out^


def parse_manifest(
    bytes: List[UInt8], entries: ZipEntries, limits: DotLottieLimits, mut err: LottieError
) -> Optional[DotLottieManifest]:
    """Parses `manifest.json` bytes (BOM allowed) from an unpacked `.lottie` archive."""
    var manifest_limits = LottieLimits(
        limits.lottie.max_bytes,
        limits.lottie.max_json_depth,
        limits.lottie.max_json_values,
        limits.lottie.max_dimension,
        limits.lottie.max_layers,
        limits.lottie.max_shapes,
        limits.lottie.max_keyframes,
        limits.lottie.max_total_keyframes,
        limits.lottie.max_vertices,
        limits.lottie.max_total_vertices,
        limits.lottie.max_precomp_depth,
        limits.lottie.max_repeater_copies,
        limits.lottie.max_markers,
    )
    manifest_limits.max_bytes = limits.max_manifest_bytes
    manifest_limits.max_json_depth = 32
    manifest_limits.max_json_values = 32_768

    var clean_bytes = strip_utf8_bom(bytes)
    var parse_err = LottieError(0, "")
    var val_opt = parse_bounded_json(clean_bytes, manifest_limits, parse_err)
    if not val_opt:
        err = LottieError.invalid_manifest(parse_err.message)
        return None
    var root = val_opt.value().copy()
    if not root.is_object():
        err = LottieError.invalid_manifest("manifest.json root must be an object")
        return None

    var raw_animations_opt = field_array(root, "animations")
    if not raw_animations_opt:
        err = LottieError.invalid_manifest("manifest.json missing `animations` array")
        return None
    var raw_animations = raw_animations_opt.value().copy()
    if len(raw_animations) == 0:
        err = LottieError.invalid_manifest("manifest.json `animations` array is empty")
        return None
    if len(raw_animations) > limits.max_entries:
        err = archive_entries(len(raw_animations), limits.max_entries)
        return None

    var animations = List[DotLottieAnimationInfo]()
    for k in range(len(raw_animations)):
        var entry = raw_animations[k].copy()
        if not entry.is_object():
            err = LottieError.invalid_manifest("animation entry must be an object")
            return None
        var raw_id = field_str(entry, "id")
        if not raw_id:
            err = LottieError.invalid_manifest("animation entry missing string `id`")
            return None
        var id_opt = validate_animation_id(raw_id.value(), err)
        if not id_opt:
            return None
        var id = id_opt.value()
        for a in animations:
            if a.id == id:
                err = LottieError.invalid_manifest("duplicate animation id in manifest.json: " + id)
                return None

        var name = _trimmed_nonempty(field_str(entry, "name"))

        var speed: Optional[Float64] = None
        var speed_raw = field_f64(entry, "speed")
        if speed_raw:
            var sv = speed_raw.value()
            # Finite and positive: NaN fails `sv == sv`, infinity fails the upper check below.
            if sv == sv and sv > 0.0 and sv < 1.7976931348623157e308:
                speed = Optional[Float64](sv)

        var loop_animation: Optional[Bool] = None
        var loop_raw = obj_get(entry, "loop")
        if loop_raw:
            var lv = loop_raw.value().copy()
            var lb = lv.as_bool()
            if lb:
                loop_animation = Optional[Bool](lb.value())
            else:
                var nonzero = False
                var li = lv.as_i64()
                if li:
                    nonzero = li.value() != 0
                loop_animation = Optional[Bool](nonzero)

        var direction: Optional[Int] = None
        var dir_raw = field_i64(entry, "direction")
        if dir_raw:
            var d = Int(dir_raw.value())
            if d == 1 or d == -1:
                direction = Optional[Int](d)

        var initial_theme = _trimmed_nonempty(field_str(entry, "initialTheme"))

        var themes = List[String]()
        var theme_arr = field_array(entry, "themes")
        if theme_arr:
            for t in theme_arr.value():
                var ts = _trimmed_nonempty(t.as_str())
                if ts:
                    themes.append(ts.value())

        animations.append(
            DotLottieAnimationInfo(id, name, speed, loop_animation, direction, initial_theme, themes^)
        )

    var initial_obj = field_obj(root, "initial")
    var initial_animation: Optional[String] = None
    if initial_obj:
        var ia = field_str(initial_obj.value(), "animation")
        if ia:
            var checked = validate_animation_id(ia.value(), err)
            if not checked:
                return None
            initial_animation = checked
    var initial_state_machine: Optional[String] = None
    if initial_obj:
        initial_state_machine = _trimmed_nonempty(field_str(initial_obj.value(), "stateMachine"))

    var themes_out = _parse_id_list(obj_get(root, "themes"))
    var state_machines = _parse_id_list(obj_get(root, "stateMachines"))

    var version_is_v2 = False
    var version_raw = obj_get(root, "version")
    if version_raw:
        var vv = version_raw.value().copy()
        var vs = vv.as_str()
        if vs:
            version_is_v2 = String(vs.value().strip()).startswith("2")
        elif vv.is_number():
            var vu = vv.as_u64()
            var vf = vv.as_f64()
            if vu:
                version_is_v2 = vu.value() == 2
            if vf:
                if vf.value() >= 2.0:
                    version_is_v2 = True
    var layout_is_v2 = False
    for p in entries.order:
        if p.startswith("a/"):
            layout_is_v2 = True
            break
    var is_v2 = version_is_v2 or Bool(initial_obj) or layout_is_v2
    var version = DotLottieVersion(DOTLOTTIE_V2 if is_v2 else DOTLOTTIE_V1)

    var generator = _trimmed_nonempty(field_str(root, "generator"))
    var author = _trimmed_nonempty(field_str(root, "author"))

    return DotLottieManifest(
        version,
        generator,
        author,
        initial_animation,
        initial_state_machine,
        animations^,
        themes_out^,
        state_machines^,
    )
