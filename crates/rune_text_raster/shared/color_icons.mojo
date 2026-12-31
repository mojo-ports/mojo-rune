# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/icon/color.rs
# (feature-off form: the `svg` feature is off, so the compiled-document cache and the rasterizer
# stay out). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Colour icon bookkeeping: the `ColorIcons` cache struct, `Kind`, `Paint`, `ImageKey`, `Entry`
(part 52.4, R6).

Ported here:
- constants `BUDGET`, `MAX_IMAGES`, `MAX_DYNAMIC_KINDS`, and the Rust slot sizes used by the gauge
  (`IMAGE_SLOT_BYTES`, `KIND_SLOT_BYTES`, `DYNAMIC_SLOT_BYTES`);
- `Kind` with `to_public`; `Paint` with `current_rgba` (`Rgb8` is its colour);
- `ImageKey` (the image map key), `Entry`, `DynamicKind` (the dynamic map value);
- `ColorIcons` fields, and its methods `estimated_bytes`, `sync_gauge`, `image_count`,
  `has_dynamic_kind`, `dynamic_kind_count`, `evict_dynamic`, `trim`, `trim_with_mode`,
  `gauge_bytes`, `has_images`, `release_images`, `begin_frame`;
- the pure helpers `srgb8`, `contains_ascii_ci`, `has_markup_escape`, `bytes_of`.

Deviations:
- The Rust hash maps are Mojo `Dict`. Mojo `Dict` hashes with its own hasher, so `rune_motion.fx`
  `Fx` is not used: `Fx` does not implement the `Hasher` trait.
- Rust `shrink_to` has no Mojo equivalent, so `trim_with_mode` does not shrink any map. The gauge
  estimate therefore uses the entry count, not the Rust bucket capacity.
- `IconKind` is imported from `rune_text_types.tt_icon`. It is not re-exported here.
- The Rust `has_used()` test hook is not ported: the `has_used` field is read directly. The
  other test hooks are methods: `image_count`, `has_dynamic_kind`, `dynamic_kind_count`,
  `gauge_bytes`.
- `begin_frame` and `trim_with_mode` rebuild the maps instead of `retain` in place, and the
  `shrink_or_reset` step is dropped (see above).

Not ported here (each stays in the part that owns its dependency):
- The `RasterState` methods `kind_cached`, `kind_cached_dynamic`, `icon_kind`, `icon_kind_source`,
  `color_icon`, `color_icon_source`, `color_icon_scaled`, `color_icon_scaled_source` and
  `color_icon_inner`. They read `RasterState` (R10) and `animated_icons` (R9).
- `classify`. Its monochrome-animated branch needs `anim::compile` and `insert_plan` (R8, R9).
- `rasterize`, `render_doc`, `compile_doc`, `is_tint_sensitive`, `get_or_compile_doc`,
  `prune_unused_docs`, `ReloadSource`, `ReloadBody`, `docs`, `doc_bytes`, `docs_has_used`,
  `docs_bytes`, `docs_estimated_bytes`, `MAX_DOCS`, `MAX_DOC_BYTES`, `SVG_ICON_COMPILE_OPTIONS`:
  they belong to the `svg` feature, which is off.
- The web `rasterize` for `wasm32` (`web-color-icons`), which needs `color_canvas`.
"""

from std.hash import Hasher
from rune_core.color import Color
from rune_motion.math import round_away
from rune_motion.oklab import srgb_encode
from rune_image.pixels.mod import Pixels
from rune_text_types.tt_icon import IconKind
from rune_text_types.tt_icon_data import IconCacheKey
from rune_text_raster.atlas.cache_gauge import CacheLease, hashbrown_map_bytes

comptime BUDGET: Int = 2 * 1024 * 1024
"""CPU bytes of colour icon images kept before images unused last frame are dropped."""

comptime MAX_IMAGES: Int = 512
"""Images kept, those that failed to rasterize included, before those unused last frame are dropped."""

comptime MAX_DYNAMIC_KINDS: Int = 1024
"""Maximum dynamic icon classifications retained before unused entries are pruned."""

comptime IMAGE_SLOT_BYTES: Int = 48
"""Rust `size_of::<((IconCacheKey, u32, Paint, u16), Entry)>()`, used by the gauge estimate."""

comptime KIND_SLOT_BYTES: Int = 16
"""Rust `size_of::<(usize, Kind)>()`, used by the gauge estimate."""

comptime DYNAMIC_SLOT_BYTES: Int = 16
"""Rust `size_of::<(u64, (Kind, bool))>()`, used by the gauge estimate."""


enum Kind(Copyable, ImplicitlyCopyable, Equatable):
    """What an icon paints with."""

    case Mono
    case AnimatedMono
    case Color
    case ColorAndCurrent  # Its own colours, and `currentColor` parts that take the element's colour.


def kind_to_public(kind: Kind) -> IconKind:
    """`Kind::to_public`: colour kinds report `IconKind::Color`."""
    if kind == Kind.Mono:
        return IconKind.Mono
    if kind == Kind.AnimatedMono:
        return IconKind.AnimatedMono
    return IconKind.Color


@fieldwise_init
struct Rgb8(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    """An 8-bit sRGB colour."""

    var r: UInt8
    var g: UInt8
    var b: UInt8

    def __eq__(self, other: Rgb8) -> Bool:
        return self.r == other.r and self.g == other.g and self.b == other.b

    def __ne__(self, other: Rgb8) -> Bool:
        return not (self == other)

    def __hash__[H: Hasher](self, mut hasher: H):
        self.r.__hash__(hasher)
        self.g.__hash__(hasher)
        self.b.__hash__(hasher)


struct Paint(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    """What an image's colours depend on beside the icon, as 8-bit sRGB.

    `tag` is 0 for `Own`, 1 for `Current` and 2 for `One`. `rgb` is zero for `Own`.
    """

    var tag: UInt8
    var rgb: Rgb8

    def __init__(out self, tag: UInt8, rgb: Rgb8):
        self.tag = tag
        self.rgb = rgb

    @staticmethod
    def own() -> Paint:
        """Its own colours only."""
        return Paint(UInt8(0), Rgb8(UInt8(0), UInt8(0), UInt8(0)))

    @staticmethod
    def current(rgb: Rgb8) -> Paint:
        """Its own colours, `currentColor` in this one."""
        return Paint(UInt8(1), rgb)

    @staticmethod
    def one(rgb: Rgb8) -> Paint:
        """Its silhouette in this colour (`El::icon_one_color`)."""
        return Paint(UInt8(2), rgb)

    def current_rgba(self) -> SIMD[DType.uint8, 4]:
        """The `currentColor` RGBA8 value passed to the renderer. `Own` gives opaque black."""
        if self.tag == UInt8(0):
            return SIMD[DType.uint8, 4](0, 0, 0, 255)
        return SIMD[DType.uint8, 4](self.rgb.r, self.rgb.g, self.rgb.b, 255)

    def __eq__(self, other: Paint) -> Bool:
        return self.tag == other.tag and self.rgb == other.rgb

    def __ne__(self, other: Paint) -> Bool:
        return not (self == other)

    def __hash__[H: Hasher](self, mut hasher: H):
        self.tag.__hash__(hasher)
        self.rgb.__hash__(hasher)


@fieldwise_init
struct ImageKey(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    """`(IconCacheKey, device-pixel side, Paint, quantized stroke-width scale)`."""

    var icon: IconCacheKey
    var px: UInt32
    var paint: Paint
    var scale_q: UInt16

    def __eq__(self, other: ImageKey) -> Bool:
        return (
            self.icon == other.icon
            and self.px == other.px
            and self.paint == other.paint
            and self.scale_q == other.scale_q
        )

    def __ne__(self, other: ImageKey) -> Bool:
        return not (self == other)

    def __hash__[H: Hasher](self, mut hasher: H):
        self.icon.__hash__(hasher)
        self.px.__hash__(hasher)
        self.paint.__hash__(hasher)
        self.scale_q.__hash__(hasher)


struct Entry(Copyable, Movable):
    """A cached colour image. `pixels` is None when the icon could not rasterize."""

    var pixels: Optional[Pixels]
    var used: Bool

    def __init__(out self, var pixels: Optional[Pixels], used: Bool):
        self.pixels = pixels^
        self.used = used


struct DynamicKind(Copyable, ImplicitlyCopyable):
    """A dynamic icon's classification, with its last-frame use."""

    var kind: Kind
    var used: Bool

    def __init__(out self, kind: Kind, used: Bool):
        self.kind = kind
        self.used = used


def srgb8(color: Color) -> Rgb8:
    """`color`'s red, green and blue as its `#rrggbb` form writes them."""
    return Rgb8(
        UInt8(round_away(srgb_encode(color.r) * 255.0)),
        UInt8(round_away(srgb_encode(color.g) * 255.0)),
        UInt8(round_away(srgb_encode(color.b) * 255.0)),
    )


def contains_ascii_ci(haystack: String, needle: String) -> Bool:
    """`contains_ascii_ci`: ASCII case-insensitive substring test over bytes."""
    var h = haystack.as_bytes()
    var n = needle.as_bytes()
    if len(n) == 0:
        return True
    if len(n) > len(h):
        return False
    for start in range(len(h) - len(n) + 1):
        var same = True
        for j in range(len(n)):
            var a = h[start + j]
            var b = n[j]
            if a >= UInt8(65) and a <= UInt8(90):
                a = a + UInt8(32)
            if b >= UInt8(65) and b <= UInt8(90):
                b = b + UInt8(32)
            if a != b:
                same = False
                break
        if same:
            return True
    return False


def has_markup_escape(s: String) -> Bool:
    """True when the text holds an XML or CSS escape: `&` or `\\`."""
    for b in s.as_bytes():
        if b == UInt8(38) or b == UInt8(92):
            return True
    return False


def bytes_of(p: Pixels) -> Int:
    """The RGBA8 byte count of an image."""
    var size = p.size()
    return size[0] * size[1] * 4


struct ColorIcons(Movable, Defaultable):
    """Colour icon classifications and cached colour images.

    `kinds` keys are the swapped static icon addresses. `dynamic_kinds` keys are the strictly
    monotonic dynamic icon ids. `images` is keyed by `ImageKey`.
    """

    var kinds: Dict[UInt, Kind]
    var dynamic_kinds: Dict[UInt64, DynamicKind]
    var images: Dict[ImageKey, Entry]
    var bytes: Int
    var has_used: Bool
    var gauge: CacheLease

    def __init__(out self):
        self.kinds = Dict[UInt, Kind]()
        self.dynamic_kinds = Dict[UInt64, DynamicKind]()
        self.images = Dict[ImageKey, Entry]()
        self.bytes = 0
        self.has_used = False
        self.gauge = CacheLease()

    def estimated_bytes(self) -> Int:
        """The gauge estimate: image bytes plus the three maps' estimated overhead."""
        var total = self.bytes
        total += hashbrown_map_bytes(len(self.images), IMAGE_SLOT_BYTES)
        total += hashbrown_map_bytes(len(self.kinds), KIND_SLOT_BYTES)
        total += hashbrown_map_bytes(len(self.dynamic_kinds), DYNAMIC_SLOT_BYTES)
        return total

    def sync_gauge(mut self):
        self.gauge.set(self.estimated_bytes())

    def image_count(self) -> Int:
        """`images.len()`."""
        return len(self.images)

    def has_dynamic_kind(self, id: UInt64) -> Bool:
        """Whether a dynamic classification is retained for `id`."""
        return id in self.dynamic_kinds

    def dynamic_kind_count(self) -> Int:
        """`dynamic_kinds.len()`."""
        return len(self.dynamic_kinds)

    def gauge_bytes(self) -> Int:
        """The bytes last published to the gauge."""
        return self.gauge.bytes()

    def has_images(self) -> Bool:
        """Whether any colour image is cached."""
        return len(self.images) > 0

    def _retain_used_images(mut self):
        """`images.retain(|_, e| e.used)`, by rebuilding the map."""
        var kept = Dict[ImageKey, Entry]()
        for entry in self.images.items():
            if entry.value.used:
                kept[entry.key] = entry.value.copy()
        self.images = kept^

    def _retain_used_dynamic(mut self):
        """`dynamic_kinds.retain(|_, (_, used)| *used)`, by rebuilding the map."""
        var kept = Dict[UInt64, DynamicKind]()
        for entry in self.dynamic_kinds.items():
            if entry.value.used:
                kept[entry.key] = entry.value.copy()
        self.dynamic_kinds = kept^

    def _recount_bytes(mut self):
        """`bytes = images' pixel bytes, summed`."""
        var total = 0
        for entry in self.images.values():
            if entry.pixels:
                total += bytes_of(entry.pixels.value())
        self.bytes = total

    def evict_dynamic(mut self, id: UInt64):
        """Drops the classification and every cached image of dynamic icon `id`."""
        var removed_kind = id in self.dynamic_kinds
        var kept_dyn = Dict[UInt64, DynamicKind]()
        for entry in self.dynamic_kinds.items():
            if entry.key != id:
                kept_dyn[entry.key] = entry.value
        self.dynamic_kinds = kept_dyn^
        var removed_img = False
        var kept = Dict[ImageKey, Entry]()
        for entry in self.images.items():
            if entry.key.icon == IconCacheKey.Dynamic(id):
                removed_img = True
                if entry.value.pixels:
                    self.bytes = max(0, self.bytes - bytes_of(entry.value.pixels.value()))
            else:
                kept[entry.key] = entry.value.copy()
        self.images = kept^
        self.has_used = self.has_used and (len(self.images) > 0 or len(self.dynamic_kinds) > 0)
        if removed_kind or removed_img:
            self.sync_gauge()

    def trim(mut self):
        self.trim_with_mode(False)

    def trim_with_mode(mut self, keep_held: Bool):
        """Drops unused images and dynamic classifications unless `keep_held`."""
        if not keep_held:
            self._retain_used_images()
            self._recount_bytes()
            self._retain_used_dynamic()
            self.has_used = len(self.images) > 0 or len(self.dynamic_kinds) > 0
        self.sync_gauge()

    def release_images(mut self):
        """Frees colour images while keeping the icon classifications (`kinds`)."""
        self.images = Dict[ImageKey, Entry]()
        self.bytes = 0
        self.has_used = self.has_used and len(self.dynamic_kinds) > 0
        self.sync_gauge()

    def begin_frame(mut self):
        """Per-frame housekeeping: budget pruning, then clears the last-frame use marks."""
        var dirty = False
        if self.bytes > BUDGET or len(self.images) > MAX_IMAGES:
            self._retain_used_images()
            self._recount_bytes()
            dirty = True
        if len(self.dynamic_kinds) > MAX_DYNAMIC_KINDS:
            self._retain_used_dynamic()
            dirty = True
        if self.has_used:
            self.has_used = False
            var image_kept = Dict[ImageKey, Entry]()
            for entry in self.images.items():
                image_kept[entry.key] = Entry(entry.value.pixels.copy(), False)
            self.images = image_kept^
            var dyn_kept = Dict[UInt64, DynamicKind]()
            for entry in self.dynamic_kinds.items():
                dyn_kept[entry.key] = DynamicKind(entry.value.kind, False)
            self.dynamic_kinds = dyn_kept^
        if dirty:
            self.sync_gauge()


def main() raises:
    """Smoke check: the defaults, the gauge of an empty cache, and the pure helpers."""
    var icons = ColorIcons()
    print("estimated_bytes(empty) =", icons.estimated_bytes())
    print("image_count =", icons.image_count(), "has_images =", icons.has_images())
    icons.begin_frame()
    icons.trim()
    icons.release_images()
    icons.evict_dynamic(UInt64(7))
    print("gauge_bytes =", icons.gauge_bytes())
    icons.dynamic_kinds[UInt64(7)] = DynamicKind(Kind.Color, True)
    icons.has_used = True
    icons.begin_frame()
    print("dynamic after begin_frame =", icons.dynamic_kind_count(), icons.dynamic_kinds[UInt64(7)].used, icons.has_used)
    icons.sync_gauge()
    print("gauge with one dynamic kind =", icons.gauge_bytes())
    icons.evict_dynamic(UInt64(7))
    print("after evict =", icons.dynamic_kind_count(), icons.has_dynamic_kind(UInt64(7)))
    print("kind(Color) =", kind_to_public(Kind.Color) == IconKind.Color)
    print("kind(AnimatedMono) =", kind_to_public(Kind.AnimatedMono) == IconKind.AnimatedMono)
    var red = srgb8(Color.srgb_u8(255, 0, 0))
    print("srgb8(red) =", red.r, red.g, red.b)
    print("contains_ascii_ci =", contains_ascii_ci("abcCurrentColorX", "currentcolor"))
    print("has_markup_escape =", has_markup_escape("a&b"))
    print("own paint rgba =", Paint.own().current_rgba()[0], Paint.own().current_rgba()[3])
