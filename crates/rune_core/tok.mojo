# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/tok.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Design tokens: the one place for colour, space, radius, type and motion.

Rust's process-wide `'static` intern pool (`tok/intern.rs`) is an explicit `InternPool` value:
Mojo strings are owned, so the pool only enforces upstream's entry and byte caps and
deduplicates. Rust's `pub mod space/radius/type_` become prefixed comptime constants and
`motion.LEAD` is `LEAD()`.
"""
from rune_motion.spring import Spring
from rune_core.color import Color, oklch, oklcha, hash_bits

comptime MAX_INTERNED_STRINGS = 512
comptime MAX_INTERNED_BYTES = 32 * 1024


def LEAD() -> Spring:
    """The leading edge of something travelling (width leads)."""
    return Spring(0.2, 0.0)


comptime SPACE_S1: Float32 = 4.0
comptime SPACE_S2: Float32 = 8.0
comptime SPACE_S3: Float32 = 12.0
comptime SPACE_S6: Float32 = 24.0

comptime RADIUS_SM: Float32 = 6.0
comptime RADIUS_MD: Float32 = 8.0
comptime RADIUS_LG: Float32 = 12.0


enum InternCap(Copyable, ImplicitlyCopyable, Equatable):
    case Entries
    case Bytes


struct InternResult(Copyable):
    """`Result<&'static str, InternCap>`: `ok` holds the string, else `cap` says why not."""
    var ok: Bool
    var value: String
    var cap: InternCap

    def __init__(out self, value: String):
        self.ok = True
        self.value = value
        self.cap = InternCap.Entries

    def __init__(out self, cap: InternCap):
        self.ok = False
        self.value = String("")
        self.cap = cap


struct InternPool(Copyable):
    """Bounded deduplicating pool for dynamic typography strings."""
    var names: List[String]
    var bytes: Int
    var max_entries: Int
    var max_bytes: Int

    def __init__(out self, max_entries: Int = MAX_INTERNED_STRINGS, max_bytes: Int = MAX_INTERNED_BYTES):
        self.names = List[String]()
        self.bytes = 0
        self.max_entries = max_entries
        self.max_bytes = max_bytes

    def try_intern(mut self, s: String) -> InternResult:
        if s.byte_length() == 0:
            return InternResult(String(""))
        if s.byte_length() > self.max_bytes:
            return InternResult(InternCap.Bytes)
        for i in range(len(self.names)):
            if self.names[i] == s:
                return InternResult(self.names[i])
        if len(self.names) >= self.max_entries:
            return InternResult(InternCap.Entries)
        # Overflow-safe form of upstream checked_add: self.bytes <= max_bytes always holds.
        if s.byte_length() > self.max_bytes - self.bytes:
            return InternResult(InternCap.Bytes)
        self.names.append(s)
        self.bytes += s.byte_length()
        return InternResult(s)

    def len(self) -> Int:
        return len(self.names)

    def utf8_bytes(self) -> Int:
        return self.bytes

    def interned_bytes(self) -> Int:
        """Bytes retained: the UTF-8 plus one `(String, 1)` slot per entry (no hash buckets here)."""
        if len(self.names) == 0:
            return 0
        return self.bytes + len(self.names) * 17


def _is_blank(s: String) -> Bool:
    for b in s.as_bytes():
        if not (b == 32 or (b >= 9 and b <= 13)):
            return False
    return True


union Family(Copyable):
    """An app font slot or a family registered through `AppSpec::fonts`."""
    case Sans()
    case Mono()
    case Named(String)
    case SystemMono()

    def __eq__(self, o: Family) -> Bool:
        match self:
            case Family.Sans():
                return o.is_sans()
            case Family.Mono():
                return o.is_mono()
            case Family.Named(a):
                match o:
                    case Family.Named(b):
                        return a == b
                    case _:
                        return False
            case Family.SystemMono():
                return o.is_system_mono()

    def __ne__(self, o: Family) -> Bool:
        return not (self == o)

    def is_sans(self) -> Bool:
        match self:
            case Family.Sans():
                return True
            case _:
                return False

    def is_mono(self) -> Bool:
        match self:
            case Family.Mono():
                return True
            case _:
                return False

    def is_system_mono(self) -> Bool:
        match self:
            case Family.SystemMono():
                return True
            case _:
                return False

    @staticmethod
    def try_intern(mut pool: InternPool, name: String) -> Optional[Family]:
        """Empty or whitespace-only names are `Sans`; `None` when the pool's caps refuse `name`."""
        if _is_blank(name):
            return Optional[Family](Family.Sans())
        var r = pool.try_intern(name)
        if r.ok:
            return Optional[Family](Family.Named(r.value))
        return Optional[Family]()

    @staticmethod
    def intern(mut pool: InternPool, name: String) -> Family:
        var f = Family.try_intern(pool, name)
        if f:
            return f.value().copy()
        return Family.Sans()


union OpticalSize(Copyable, ImplicitlyCopyable):
    """Auto (the run's point size), FontDefault, or Fixed(points)."""
    case Auto()
    case FontDefault()
    case Fixed(Float32)

    def __eq__(self, o: OpticalSize) -> Bool:
        match self:
            case OpticalSize.Auto():
                match o:
                    case OpticalSize.Auto():
                        return True
                    case _:
                        return False
            case OpticalSize.FontDefault():
                match o:
                    case OpticalSize.FontDefault():
                        return True
                    case _:
                        return False
            case OpticalSize.Fixed(a):
                match o:
                    case OpticalSize.Fixed(b):
                        return a == b
                    case _:
                        return False

    def __ne__(self, o: OpticalSize) -> Bool:
        return not (self == o)


struct TextStyle(Copyable):
    var size: Float32
    var weight: Float32
    var family: Family
    var line_height: Float32  # points; 0 means 1.25 x size
    var tracking: Float32
    var variations: String
    var features: String
    var optical_size: OpticalSize
    var italic: Bool

    def __init__(out self, size: Float32, weight: Float32):
        self.size = size
        self.weight = weight
        self.family = Family.Sans()
        self.line_height = 0.0
        self.tracking = 0.0
        self.variations = String("")
        self.features = String("")
        self.optical_size = OpticalSize.Auto()
        self.italic = False

    def __eq__(self, o: TextStyle) -> Bool:
        return (
            self.size == o.size
            and self.weight == o.weight
            and self.family == o.family
            and self.line_height == o.line_height
            and self.tracking == o.tracking
            and self.variations == o.variations
            and self.features == o.features
            and self.optical_size == o.optical_size
            and self.italic == o.italic
        )

    def with_italic(self) -> TextStyle:
        var s = self.copy()
        s.italic = True
        return s^

    def mono(self) -> TextStyle:
        var s = self.copy()
        s.family = Family.Mono()
        return s^

    def with_family(self, family: Family) -> TextStyle:
        var s = self.copy()
        s.family = family.copy()
        return s^

    def lh(self, line_height: Float32) -> TextStyle:
        var s = self.copy()
        s.line_height = line_height
        return s^

    def with_tracking(self, tracking: Float32) -> TextStyle:
        var s = self.copy()
        s.tracking = tracking
        return s^

    def with_variations(self, variations: String) -> TextStyle:
        var s = self.copy()
        s.variations = variations
        return s^

    def try_intern_variations(self, mut pool: InternPool, variations: String) -> Optional[TextStyle]:
        var r = pool.try_intern(variations)
        if r.ok:
            return Optional[TextStyle](self.with_variations(r.value))
        return Optional[TextStyle]()

    def intern_variations(self, mut pool: InternPool, variations: String) -> TextStyle:
        var r = self.try_intern_variations(pool, variations)
        if r:
            return r.take()
        return self.with_variations("")

    def with_features(self, features: String) -> TextStyle:
        var s = self.copy()
        s.features = features
        return s^

    def try_intern_features(self, mut pool: InternPool, features: String) -> Optional[TextStyle]:
        var r = pool.try_intern(features)
        if r.ok:
            return Optional[TextStyle](self.with_features(r.value))
        return Optional[TextStyle]()

    def intern_features(self, mut pool: InternPool, features: String) -> TextStyle:
        var r = self.try_intern_features(pool, features)
        if r:
            return r.take()
        return self.with_features("")

    def with_optical_size(self, size: Float32) -> TextStyle:
        """Fixes `opsz` at `size` points and picks the `trak` tracking with it."""
        var s = self.copy()
        s.optical_size = OpticalSize.Fixed(size)
        return s^

    def optical_sizing(self, optical_size: OpticalSize) -> TextStyle:
        var s = self.copy()
        s.optical_size = optical_size
        return s^

    def line_px(self) -> Float32:
        if self.line_height > 0.0:
            return self.line_height
        return self.size * 1.25

    def hash_parts(self) -> List[UInt32]:
        """`hash_bits` of the float fields (hashes as `==` compares)."""
        return [hash_bits(self.size), hash_bits(self.weight), hash_bits(self.line_height), hash_bits(self.tracking)]


def type_BODY() -> TextStyle:
    return TextStyle(13.0, 400.0)


def type_LABEL() -> TextStyle:
    return TextStyle(12.0, 500.0)


def type_SECTION() -> TextStyle:
    return TextStyle(11.5, 600.0)


def type_TITLE() -> TextStyle:
    return TextStyle(13.0, 600.0)


def type_MONO_CAPTION() -> TextStyle:
    return TextStyle(12.0, 500.0)


@fieldwise_init
struct Theme(Copyable, ImplicitlyCopyable):
    """Semantic colours for one appearance. Alphas are for linear-light blending."""
    var bg: Color
    var card: Color
    var card_border: Color
    var text: Color
    var text_secondary: Color
    var separator: Color
    var control_track: Color
    var control_off: Color
    var indicator: Color
    var knob: Color
    var hover: Color
    var press: Color
    var shadow: Color
    var shadow_soft: Color
    var edge: Color
    var knob_shadow: Color


def theme(dark: Bool) -> Theme:
    if dark:
        return Theme(
            oklch(0.185, 0.004, 265.0),
            oklch(0.232, 0.005, 265.0),
            oklcha(1.0, 0.0, 0.0, 0.05),
            oklch(0.955, 0.003, 265.0),
            oklch(0.72, 0.008, 265.0),
            oklcha(1.0, 0.0, 0.0, 0.055),
            oklcha(1.0, 0.0, 0.0, 0.05),
            oklcha(1.0, 0.0, 0.0, 0.085),
            oklch(0.43, 0.006, 265.0),
            oklch(0.985, 0.0, 0.0),
            oklcha(1.0, 0.0, 0.0, 0.016),
            oklcha(1.0, 0.0, 0.0, 0.03),
            oklcha(0.0, 0.0, 0.0, 0.42),
            oklcha(0.0, 0.0, 0.0, 0.28),
            oklcha(0.0, 0.0, 0.0, 0.3),
            oklcha(0.0, 0.0, 0.0, 0.3),
        )
    return Theme(
        oklch(0.958, 0.004, 265.0),
        oklch(1.0, 0.0, 0.0),
        oklcha(0.0, 0.0, 0.0, 0.1),
        oklch(0.225, 0.006, 265.0),
        oklch(0.5, 0.01, 265.0),
        oklcha(0.0, 0.0, 0.0, 0.13),
        oklcha(0.2, 0.01, 265.0, 0.13),
        oklcha(0.2, 0.01, 265.0, 0.24),
        oklch(1.0, 0.0, 0.0),
        oklch(1.0, 0.0, 0.0),
        oklcha(0.2, 0.01, 265.0, 0.07),
        oklcha(0.2, 0.01, 265.0, 0.12),
        oklcha(0.2, 0.02, 265.0, 0.16),
        oklcha(0.2, 0.02, 265.0, 0.07),
        oklcha(0.2, 0.02, 265.0, 0.2),
        oklcha(0.2, 0.02, 265.0, 0.3),
    )


def ACCENT_NAMES() -> List[String]:
    return ["blue", "purple", "pink", "orange", "green", "graphite"]


def accent(i: Int, dark: Bool) -> Color:
    var l: Float32 = 0.66 if dark else 0.6
    var k = i % 6
    if k == 0:
        return oklch(l, 0.17, 256.0)
    if k == 1:
        return oklch(l, 0.18, 300.0)
    if k == 2:
        return oklch(l + 0.02, 0.19, 357.0)
    if k == 3:
        return oklch(l + 0.08, 0.16, 58.0)
    if k == 4:
        return oklch(l + 0.04, 0.16, 152.0)
    return oklch(l - 0.02, 0.012, 265.0)
