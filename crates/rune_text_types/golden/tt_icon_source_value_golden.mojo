from rune_text_types.tt_icon import Icon
from rune_text_types.tt_icon_data import IconCacheKey
from rune_text_types.tt_icon_source_value import IconSourceValue
from rune_text_types.tt_owned_icon_value import OwnedIconValue


def _cache(key: IconCacheKey) -> Tuple[UInt8, UInt64]:
    match key:
        case IconCacheKey.Static(address):
            return (0, UInt64(address))
        case IconCacheKey.Dynamic(generation):
            return (1, generation)


def main():
    var static = IconSourceValue.Static(77, Icon("catalog", 16.0, "<path/>"))
    var static_same = IconSourceValue.Static(77, Icon("copy", 24.0, "<circle/>"))
    var dynamic = IconSourceValue.Dynamic(OwnedIconValue.from_parts(9, "runtime", 24.0, "<path/>"))
    var dynamic_same = IconSourceValue.Dynamic(OwnedIconValue.from_parts(9, "copy", 20.0, "<circle/>"))
    var static_key = _cache(static.cache_key())
    var dynamic_key = _cache(dynamic.cache_key())
    print("static", UInt8(static.is_static()), UInt8(static.is_dynamic()), UInt8(static.same_identity(static_same)), static_key[0], static_key[1], static.name(), static.view(), static.body(), UInt8(Bool(static.view_box())))
    print("dynamic", UInt8(dynamic.is_static()), UInt8(dynamic.is_dynamic()), UInt8(dynamic.same_identity(dynamic_same)), dynamic_key[0], dynamic_key[1], dynamic.name(), dynamic.view(), dynamic.body(), UInt8(Bool(dynamic.view_box())))
