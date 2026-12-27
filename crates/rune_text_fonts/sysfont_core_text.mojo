# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs and apple_names.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

"""CoreText descriptor discovery. Link CoreText and CoreFoundation on macOS."""

from std.ffi import external_call
from std.pathlib import Path
from std.memory import Pointer
from rune_text_fonts.sysfont_installed import RawFamily, apple_weight_trait_to_css, push_weight_range


comptime CFRef = UInt
comptime UTF8 = UInt32(0x08000100)


struct _OwnedCF(Movable):
    """A CoreFoundation Create or Copy result. Close it after its final borrowed use."""

    var ref_: CFRef

    def __init__(out self, value: CFRef):
        self.ref_ = value

    def __moveinit__(out self, deinit existing: Self):
        self.ref_ = existing.ref_

    def close(deinit self):
        if self.ref_:
            external_call["CFRelease", NoneType](self.ref_)


struct _Pool(Movable):
    var token: UInt

    def __init__(out self):
        self.token = external_call["objc_autoreleasePoolPush", UInt]()

    def __moveinit__(out self, deinit existing: Self):
        self.token = existing.token

    def close(deinit self):
        external_call["objc_autoreleasePoolPop", NoneType](self.token)


def _key(name: String) -> CFRef:
    # RTLD_DEFAULT is -2 on Darwin. Each symbol holds a CFStringRef.
    var c_name = List[UInt8](name.as_bytes())
    c_name.append(0)
    var symbol = external_call["dlsym", UInt](Int(-2), c_name.unsafe_ptr())
    if not symbol:
        return 0
    return Pointer[CFRef, MutAnyOrigin](unsafe_from_address=Int(symbol))[]


def _is_type[type_id: StaticString](value: CFRef) -> Bool:
    return value != 0 and external_call["CFGetTypeID", UInt](value) == external_call[type_id, UInt]()


def _string(value: CFRef) -> String:
    if not _is_type["CFStringGetTypeID"](value):
        return ""
    var length = external_call["CFStringGetLength", Int](value)
    var cap = external_call["CFStringGetMaximumSizeForEncoding", Int](length, UTF8)
    if cap < 0:
        return ""
    var buffer = List[UInt8](length=cap + 1, fill=0)
    if not external_call["CFStringGetCString", Bool](value, buffer.unsafe_ptr(), cap + 1, UTF8):
        return ""
    return String(unsafe_from_utf8=Span(buffer)[:external_call["strlen", Int](buffer.unsafe_ptr())])


def _number[dtype: DType, kind: Int32](dict: CFRef, key: CFRef) -> Optional[Scalar[dtype]]:
    if not key:
        return None
    var number = external_call["CFDictionaryGetValue", CFRef](dict, key)
    if not _is_type["CFNumberGetTypeID"](number):
        return None
    var result: List[Scalar[dtype]] = [0]
    if not external_call["CFNumberGetValue", Bool](number, kind, result.unsafe_ptr()):
        return None
    return result[0]


def _array_len(array: CFRef) -> Int:
    if not _is_type["CFArrayGetTypeID"](array):
        return 0
    return external_call["CFArrayGetCount", Int](array)


def _item(array: CFRef, index: Int) -> CFRef:
    return external_call["CFArrayGetValueAtIndex", CFRef](array, index)


def _attribute[copy_attribute: StaticString](object: CFRef, key: CFRef) -> _OwnedCF:
    if not object or not key:
        return _OwnedCF(0)
    return _OwnedCF(external_call[copy_attribute, CFRef](object, key))


def _path[copy_attribute: StaticString](object: CFRef, key: CFRef) -> String:
    var url = _attribute[copy_attribute](object, key)
    var result = String("")
    if _is_type["CFURLGetTypeID"](url.ref_):
        var path = _OwnedCF(external_call["CFURLCopyFileSystemPath", CFRef](url.ref_, Int(0)))
        result = _string(path.ref_)
        path^.close()
    url^.close()
    return result^


def raw_installed_families() -> List[RawFamily]:
    var pool = _Pool()
    var out = List[RawFamily]()
    var collection = _OwnedCF(external_call["CTFontCollectionCreateFromAvailableFonts", CFRef](UInt(0)))
    var descriptions = _OwnedCF(0)
    if collection.ref_:
        descriptions = _OwnedCF(external_call["CTFontCollectionCreateMatchingFontDescriptors", CFRef](collection.ref_))
    collection^.close()
    var name_key = _key("kCTFontFamilyNameAttribute")
    var traits_key = _key("kCTFontTraitsAttribute")
    var symbolic_key = _key("kCTFontSymbolicTrait")
    var weight_key = _key("kCTFontWeightTrait")
    var axes_key = _key("kCTFontVariationAxesAttribute")
    var axis_id = _key("kCTFontVariationAxisIdentifierKey")
    var axis_min = _key("kCTFontVariationAxisMinimumValueKey")
    var axis_max = _key("kCTFontVariationAxisMaximumValueKey")
    for i in range(_array_len(descriptions.ref_)):
        var descriptor = _item(descriptions.ref_, i)
        if not _is_type["CTFontDescriptorGetTypeID"](descriptor):
            continue
        var name_ref = _attribute["CTFontDescriptorCopyAttribute"](descriptor, name_key)
        var name = _string(name_ref.ref_)
        name_ref^.close()
        if not name or name.startswith("."):
            continue
        var monospace = False
        var weights = List[UInt16]()
        var traits = _attribute["CTFontDescriptorCopyAttribute"](descriptor, traits_key)
        if _is_type["CFDictionaryGetTypeID"](traits.ref_):
            var symbolic = _number[DType.int64, 4](traits.ref_, symbolic_key)
            monospace = symbolic and (UInt32(symbolic.value()) & (1 << 10)) != 0
            var weight = _number[DType.float64, 6](traits.ref_, weight_key)
            if weight:
                weights.append(apple_weight_trait_to_css(weight.value()))
        traits^.close()
        var axes = _attribute["CTFontDescriptorCopyAttribute"](descriptor, axes_key)
        for j in range(_array_len(axes.ref_)):
            var axis = _item(axes.ref_, j)
            if not _is_type["CFDictionaryGetTypeID"](axis):
                continue
            var tag = _number[DType.int64, 4](axis, axis_id)
            if not tag or tag.value() != 0x77676874:
                continue
            var minimum = _number[DType.float64, 6](axis, axis_min)
            var maximum = _number[DType.float64, 6](axis, axis_max)
            if minimum and maximum:
                push_weight_range(weights, Float32(minimum.value()), Float32(maximum.value()))
        axes^.close()
        out.append(RawFamily(name^, monospace, weights^))
    descriptions^.close()
    pool^.close()
    return out^


def _system_suffix(name: String) -> Optional[String]:
    if name == "System Font" or name == ".SF NS" or name == ".SF UI":
        return String("")
    if name.startswith(".SF NS ") or name.startswith(".SF UI "):
        var rest = String(name[byte=7:])
        if rest.strip():
            return rest.replace(" ", "")
    return None


def _append_unique(mut paths: List[String], var path: String):
    if path and path not in paths:
        paths.append(path^)


def _system_face_paths(suffix: String, key: CFRef) -> List[String]:
    var paths = List[String]()
    var font = _OwnedCF(external_call["CTFontCreateUIFontForLanguage", CFRef](UInt32(2), Float64(0), UInt(0)))
    var path = _path["CTFontCopyAttribute"](font.ref_, key)
    if not path:
        font^.close()
        return paths^
    if not suffix:
        var italic = _OwnedCF(external_call["CTFontCreateCopyWithSymbolicTraits", CFRef](
            font.ref_, Float64(0), UInt(0), UInt32(1), UInt32(1)
        ))
        paths.append(path^)
        _append_unique(paths, _path["CTFontCopyAttribute"](italic.ref_, key))
        italic^.close()
    else:
        var slash = path.rfind("/").or_else(-1)
        var dot = path.rfind(".").or_else(-1)
        var stem = String(path[byte=:dot]) if dot > slash else path.copy()
        var siblings: List[String] = [stem + suffix + ".ttf", stem + suffix + "Italic.ttf"]
        for sibling in siblings:
            var candidate = Path(sibling)
            if candidate.exists():
                paths.append(String(candidate))
    font^.close()
    return paths^


def _matching(name: String, family_key: CFRef) -> _OwnedCF:
    var bytes = name.as_bytes()
    var value = _OwnedCF(external_call["CFStringCreateWithBytes", CFRef](
        UInt(0), bytes.unsafe_ptr(), len(bytes), UTF8, False
    ))
    var matches = _OwnedCF(0)
    if value.ref_ and family_key:
        var keys: List[CFRef] = [family_key]
        var values: List[CFRef] = [value.ref_]
        var attrs = _OwnedCF(external_call["CFDictionaryCreate", CFRef](
            UInt(0), keys.unsafe_ptr(), values.unsafe_ptr(), Int(1), UInt(0), UInt(0)
        ))
        if attrs.ref_:
            var descriptor = _OwnedCF(external_call["CTFontDescriptorCreateWithAttributes", CFRef](attrs.ref_))
            if descriptor.ref_:
                matches = _OwnedCF(external_call["CTFontDescriptorCreateMatchingFontDescriptors", CFRef](descriptor.ref_, UInt(0)))
            descriptor^.close()
        attrs^.close()
    value^.close()
    return matches^


def family_files(names: List[String]) -> List[String]:
    var pool = _Pool()
    var paths = List[String]()
    var family_key = _key("kCTFontFamilyNameAttribute")
    var url_key = _key("kCTFontURLAttribute")
    for name in names:
        var suffix = _system_suffix(name)
        if suffix:
            for path in _system_face_paths(suffix.value(), url_key):
                _append_unique(paths, path.copy())
        elif not name.startswith("."):
            var matches = _matching(name, family_key)
            for i in range(_array_len(matches.ref_)):
                var descriptor = _item(matches.ref_, i)
                if _is_type["CTFontDescriptorGetTypeID"](descriptor):
                    _append_unique(paths, _path["CTFontDescriptorCopyAttribute"](descriptor, url_key))
            matches^.close()
    pool^.close()
    return paths^
