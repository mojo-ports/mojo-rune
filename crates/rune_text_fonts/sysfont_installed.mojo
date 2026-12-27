# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.math import abs, isfinite
from rune_font.cmap import NO_OFFSET
from rune_text_fonts.collection import read_attributes, round_away, to_lowercase_owned
from rune_font.sfnt import FontRef, face_count
from rune_text_types.tt_locale import FontStyle


@fieldwise_init
struct InstalledFamily(Copyable):
    var name: String
    var monospace: Bool
    var weights: List[UInt16]


comptime RawFamily = InstalledFamily


def push_weight_range(mut weights: List[UInt16], minimum: Float32, maximum: Float32):
    if not isfinite(minimum) or not isfinite(maximum) or maximum <= minimum:
        return
    for weight in range(100, 901, 100):
        if minimum <= Float32(weight) <= maximum:
            weights.append(UInt16(weight))


def apple_weight_trait_to_css(weight: Float64) -> UInt16:
    if not isfinite(weight):
        return 400
    var stops: List[Float64] = [-0.80, -0.60, -0.40, 0.0, 0.23, 0.30, 0.40, 0.56, 0.62]
    var best = 0
    for i in range(1, len(stops)):
        if abs(weight - stops[i]) < abs(weight - stops[best]):
            best = i
    return UInt16(100 * (best + 1))


def finalize(raw: List[RawFamily]) raises -> List[InstalledFamily]:
    var by_name = Dict[String, InstalledFamily]()
    var keys = List[String]()
    for item in raw:
        var name = String(item.name.strip())
        if not name or name.startswith("."):
            continue
        var key = to_lowercase_owned(name)
        if key not in by_name:
            by_name[key] = InstalledFamily(name^, False, [])
            keys.append(key.copy())
        ref family = by_name[key]
        family.monospace |= item.monospace
        for weight in item.weights:
            var clamped = min(UInt16(900), max(UInt16(100), weight))
            if clamped not in family.weights:
                family.weights.append(clamped)
    sort(keys)
    var out = List[InstalledFamily](capacity=len(keys))
    for key in keys:
        ref family = by_name[key]
        if not family.weights:
            family.weights.append(400)
        sort(family.weights)
        out.append(family.copy())
    return out^


@fieldwise_init
struct FamilyFace(Copyable):
    var path: String
    var index: UInt32

    def count_mapped(self, chars: List[UInt32]) -> Optional[Int]:
        try:
            return count_mapped_chars(open(self.path, "r").read_bytes(), self.index, chars)
        except:
            return None


def count_mapped_chars(var data: List[UInt8], index: UInt32, chars: List[UInt32]) -> Optional[Int]:
    try:
        var cmap = FontRef(data^, index).cmap()
        if cmap.primary_offset == NO_OFFSET:
            return None
        var count = 0
        for ch in chars:
            var glyph = cmap.map_codepoint(ch)
            if glyph and glyph.value() != 0:
                count += 1
        return count
    except:
        return None


def _matches_family(font: FontRef, wanted: String) -> Bool:
    try:
        var names = font.name()
        for record in names.records():
            if record.name_id != 16 and record.name_id != 1:
                continue
            var name = names.decode_record(record)
            if name and to_lowercase_owned(String(name.value().strip())) == wanted:
                return True
    except:
        pass
    return False


def select_family_face_from_paths(name: String, paths: List[String]) -> Optional[FamilyFace]:
    var wanted = to_lowercase_owned(name)
    var best_rank = UInt64.max
    var best = Optional[FamilyFace]()
    for path in paths:
        try:
            var data = open(path, "r").read_bytes()
            var count = face_count(data)
            for i in range(Int(count)):
                var font: FontRef
                try:
                    font = FontRef(data.copy(), UInt32(i))
                except:
                    continue
                var name_rank = UInt64(not _matches_family(font, wanted))
                var attrs = read_attributes(font)
                var style_rank: UInt64
                match attrs.style:
                    case FontStyle.Normal():
                        style_rank = 0
                    case FontStyle.Oblique(_):
                        style_rank = 1
                    case FontStyle.Italic():
                        style_rank = 2
                var stretch_dist = UInt64(round_away(abs(attrs.width.ratio() - 1) * 1000))
                var weight_dist = UInt64(round_away(abs(attrs.weight.value() - 400) * 10))
                # A UInt16 OS/2 weight class times ten fits into 20 bits.
                var rank = (name_rank << 34) | (style_rank << 32) | (stretch_dist << 20) | weight_dist
                if rank == 0:
                    return FamilyFace(path.copy(), UInt32(i))
                if rank < best_rank:
                    best_rank = rank
                    best = FamilyFace(path.copy(), UInt32(i))
        except:
            pass
    return best^
