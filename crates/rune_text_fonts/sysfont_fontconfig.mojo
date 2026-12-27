# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig_ffi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.ffi import external_call
from std.math import abs
from std.memory import Pointer
from rune_font.be import OS2, POST
from rune_text_fonts.collection import round_away, to_lowercase_owned
from rune_font.sfnt import FontRef
from rune_text_fonts.sysfont_installed import FamilyFace, RawFamily, push_weight_range


@fieldwise_init
struct _FcFace(Copyable):
    var face: FamilyFace
    var weight: Float32
    var weight_max: Float32
    var slant: Int32
    var spacing: Optional[Int32]


@fieldwise_init
struct _FcFamily(Copyable):
    var name: String
    var faces: List[_FcFace]


def fc_weight_to_css(weight: Float32) -> Float32:
    var points: List[Float32] = [0, 40, 50, 55, 75, 80, 100, 180, 200, 205, 210]
    var css: List[Float32] = [100, 200, 300, 350, 380, 400, 500, 600, 700, 800, 900]
    if weight <= points[0]:
        return css[0]
    for i in range(1, len(points)):
        if weight <= points[i]:
            var t = (weight - points[i - 1]) / (points[i] - points[i - 1])
            return css[i - 1] + t * (css[i] - css[i - 1])
    return min(Float32(1000), Float32(900) + (weight - 210) * 10)


def fc_face_index(raw: Int32) -> UInt32:
    return UInt32(raw) & 0xFFFF if raw > 0 else UInt32(0)


def _string[key: StaticString](catalog: UInt, pattern: UInt, index: Int32 = 0) -> Optional[String]:
    var address = external_call["rune_fc_string", UInt](catalog, pattern, String(key + "\0").as_bytes().unsafe_ptr(), index)
    if not address:
        return None
    var ptr = Pointer[UInt8, ImmAnyOrigin](unsafe_from_address=Int(address))
    var length = external_call["strlen", Int](ptr)
    var bytes = Span(unsafe_ptr=ptr, length=length)
    comptime if key == "family":
        return String(from_utf8_lossy=bytes)
    try:
        return String(from_utf8=bytes)
    except:
        return None


def _integer[key: StaticString](catalog: UInt, pattern: UInt) -> Optional[Int32]:
    var out: List[Int32] = [0]
    if external_call["rune_fc_integer", Int32](
        catalog, pattern, String(key + "\0").as_bytes().unsafe_ptr(), out.unsafe_ptr()
    ) == 0:
        return out[0]
    return None


def _weight_range(catalog: UInt, pattern: UInt) -> Tuple[Float32, Float32]:
    var out: List[Float64] = [0, 0]
    if external_call["rune_fc_weight_range", Int32](catalog, pattern, out.unsafe_ptr()):
        return (fc_weight_to_css(Float32(out[0])), fc_weight_to_css(Float32(out[1])))
    return (400, 400)


def _is_monospace(face: _FcFace) -> Bool:
    if face.spacing:
        return face.spacing.value() >= 100
    try:
        var font = FontRef(open(face.face.path, "r").read_bytes(), face.face.index)
        var post = font.table_data(POST)
        if post and len(post.value()) >= 16:
            for i in range(12, 16):
                if post.value()[i] != 0:
                    return True
        var os2 = font.table_data(OS2)
        return os2 and len(os2.value()) >= 42 and os2.value()[32] == 2 and os2.value()[35] == 9
    except:
        return False


def _regular_rank(face: _FcFace) -> UInt64:
    return (UInt64(face.slant != 0) << 32) | UInt64(abs(face.weight - 400) * 10)


struct FontconfigSystem(Copyable):
    var families: List[_FcFamily]
    var aliases: Dict[String, Int]

    def __init__(out self):
        self.families = []
        self.aliases = {}

    @staticmethod
    def load(library_override: String = "") -> Self:
        var system = Self()
        var library = library_override + "\0"
        var catalog = external_call["rune_fc_open", UInt](library.as_bytes().unsafe_ptr())
        if not catalog:
            return system^
        var count = external_call["rune_fc_count", Int32](catalog)
        for i in range(Int(count)):
            var pattern = external_call["rune_fc_pattern", UInt](catalog, Int32(i))
            if not pattern:
                continue
            var format = _string["fontformat"](catalog, pattern)
            if format and format.value() != "TrueType" and format.value() != "CFF":
                continue
            var path = _string["file"](catalog, pattern)
            var family = _string["family"](catalog, pattern)
            if not path or not family:
                continue
            var key = to_lowercase_owned(family.value())
            var family_index = system.aliases.get(key, -1)
            if family_index < 0:
                family_index = len(system.families)
                system.families.append(_FcFamily(family.value().copy(), []))
                system.aliases[key] = family_index
            var alias_index = Int32(1)
            while True:
                var alias = _string["family"](catalog, pattern, alias_index)
                if not alias:
                    break
                var alias_key = to_lowercase_owned(alias.value())
                if alias_key not in system.aliases:
                    system.aliases[alias_key] = family_index
                alias_index += 1
            var index = fc_face_index(_integer["index"](catalog, pattern).or_else(0))
            var slant = _integer["slant"](catalog, pattern).or_else(0)
            var spacing = _integer["spacing"](catalog, pattern)
            var weight = _integer["weight"](catalog, pattern)
            var minimum: Float32
            var maximum: Float32
            if weight:
                minimum = fc_weight_to_css(Float32(weight.value()))
                maximum = minimum
            else:
                minimum, maximum = _weight_range(catalog, pattern)
            var face = FamilyFace(path.value().copy(), index)
            system.families[family_index].faces.append(_FcFace(face^, minimum, maximum, slant, spacing))
        external_call["rune_fc_close", NoneType](catalog)
        return system^

    def family_files(self, name: String) -> List[String]:
        var paths = List[String]()
        var index = self.aliases.get(to_lowercase_owned(name), -1)
        if index >= 0:
            for face in self.families[index].faces:
                if face.face.path not in paths:
                    paths.append(face.face.path.copy())
        return paths^

    def default_face(self, name: String) -> Optional[FamilyFace]:
        var index = self.aliases.get(to_lowercase_owned(name), -1)
        if index < 0:
            return None
        var best_rank = UInt64.max
        var best = Optional[FamilyFace]()
        for candidate in self.families[index].faces:
            var rank = (_regular_rank(candidate) << 16) | UInt64(candidate.face.index)
            if rank < best_rank:
                best_rank = rank
                best = candidate.face.copy()
        return best^

    def raw_installed_families(self) -> List[RawFamily]:
        var out = List[RawFamily](capacity=len(self.families))
        for family in self.families:
            if not family.name or family.name.startswith("."):
                continue
            var weights = List[UInt16]()
            var best = 0
            var best_rank = UInt64.max
            for i in range(len(family.faces)):
                ref face = family.faces[i]
                weights.append(UInt16(min(Float32(900), max(Float32(100), round_away(face.weight)))))
                push_weight_range(weights, face.weight, face.weight_max)
                var rank = _regular_rank(face)
                if rank < best_rank:
                    best = i
                    best_rank = rank
            out.append(RawFamily(family.name.copy(), _is_monospace(family.faces[best]), weights^))
        return out^
