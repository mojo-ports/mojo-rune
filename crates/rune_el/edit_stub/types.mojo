# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/edit_stub/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Value, model, mark, HTML, display-map and substitution types of the inert edit stub.

Not ported here (reason): `EditCmd`, `KeyCommands` and `CaretMove`/`Arrow`/`Landing` belong to the
key and caret-motion paths, which need `Key` and the layout trait; `ParagraphInfo`, `MarkRange`,
`CodeBlockStyle`, `Ime`/`ImeText`/`Clause`, `LastEdit`, `PreeditDisplay`, `DisplaySpan` and
`SavedCaret` are not used by the golden. `HtmlOptions` is not ported: its `import_images` and
`export_images` builders take `FnMut` callbacks, which Mojo 1.3 closures cannot hold.
"""
from rune_core.color import Color, oklch, oklcha
from rune_core.keys import KeySide
from rune_text_types.tt_direction import Flow

comptime IMAGE_FALLBACK_LABEL: String = "\uFFFC"
comptime IME_WINDOW_BYTES: Int = 4096
comptime MULTILINE_SECURE_MASK: String = "••••••••••••"


@fieldwise_init
struct EditOutcome(Copyable, Movable):
    """What a key, paste or IME call asks the host to do (`copied` is `None` when absent)."""

    var submit: Bool
    var copied: Optional[String]
    var blur: Bool

    def __init__(out self):
        self.submit = False
        self.copied = Optional[String]()
        self.blur = False


@fieldwise_init
struct LengthUnit(Copyable, Movable):
    """Counts a length in Unicode scalar values (`Chars`) or in UTF-16 code units (`Utf16`)."""

    var utf16: Bool

    @staticmethod
    def chars() -> LengthUnit:
        return LengthUnit(False)

    @staticmethod
    def utf16_units() -> LengthUnit:
        return LengthUnit(True)

    def measure(self, s: String) -> Int:
        var n = 0
        for c in s.codepoints():
            var cp = Int(c.to_u32())
            if self.utf16 and cp >= 0x10000:
                n += 2
            else:
                n += 1
        return n


@fieldwise_init
struct BudgetScope(Copyable, Movable):
    """Whether an input budget applies to every edit or only to user input."""

    var user_input_only: Bool


@fieldwise_init
struct InputBudget(Copyable, Movable):
    var max: Int
    var unit: LengthUnit
    var scope: BudgetScope

    @staticmethod
    def new(max: Int, unit: LengthUnit, scope: BudgetScope) -> InputBudget:
        return InputBudget(max, unit, scope)

    @staticmethod
    def chars(max: Int) -> InputBudget:
        return InputBudget(max, LengthUnit.chars(), BudgetScope(False))

    @staticmethod
    def utf16(max: Int) -> InputBudget:
        return InputBudget(max, LengthUnit.utf16_units(), BudgetScope(False))

    @staticmethod
    def utf16_user(max: Int) -> InputBudget:
        return InputBudget(max, LengthUnit.utf16_units(), BudgetScope(True))

    def measure(self, s: String) -> Int:
        return self.unit.measure(s)


@fieldwise_init
struct Masking(Copyable, Movable):
    """How the display of a `TextEdit` is masked. Upstream `Hidden { multiline }` is two kinds."""

    var kind: UInt8  # 0 Plain, 1 Shown, 2 Hidden single line, 3 Hidden multiline

    @staticmethod
    def plain() -> Masking:
        return Masking(0)

    @staticmethod
    def shown() -> Masking:
        return Masking(1)

    @staticmethod
    def hidden(multiline: Bool) -> Masking:
        if multiline:
            return Masking(3)
        return Masking(2)


@fieldwise_init
struct Caret(Copyable, Movable):
    """An anchor and a focus byte offset. A collapsed caret has equal offsets."""

    var anchor: Int
    var focus: Int

    @staticmethod
    def caret(at: Int) -> Caret:
        return Caret(at, at)

    @staticmethod
    def selection(anchor: Int, focus: Int) -> Caret:
        return Caret(anchor, focus)

    def range(self) -> Tuple[Int, Int]:
        if self.anchor <= self.focus:
            return (self.anchor, self.focus)
        return (self.focus, self.anchor)

    def is_empty(self) -> Bool:
        return self.anchor == self.focus


@fieldwise_init
struct DisplayMap(Copyable, Movable):
    """The model-to-display map. The stub is always the identity map."""

    var model_len: Int
    var display_len: Int

    @staticmethod
    def identity(length: Int) -> DisplayMap:
        return DisplayMap(length, length)

    def is_identity(self) -> Bool:
        return True

    def span_count(self) -> Int:
        return 0

    def model_to_display(self, model_byte: Int) -> Int:
        return model_byte

    def display_to_model(self, display_byte: Int) -> Int:
        return display_byte

    def map_range(self, start: Int, end: Int) -> List[Tuple[Int, Int]]:
        var out = List[Tuple[Int, Int]]()
        if start < end:
            out.append((start, end))
        return out^


@fieldwise_init
struct DirChord(Copyable, Movable):
    """The Windows direction-chord state: idle, Ctrl held, or armed on a side."""

    var kind: UInt8  # 0 Idle, 1 Ctrl, 2 Armed
    var side: KeySide

    @staticmethod
    def idle() -> DirChord:
        return DirChord(0, KeySide.Left)

    @staticmethod
    def ctrl() -> DirChord:
        return DirChord(1, KeySide.Left)

    @staticmethod
    def armed(side: KeySide) -> DirChord:
        return DirChord(2, side)


def step_dir_chord(
    state: DirChord, modifier: UInt8, pressed: Bool, ctrl: Bool, shift: Bool
) -> Tuple[DirChord, Optional[Flow]]:
    """`cfg!(target_os = "windows")` is false on this port's targets (macOS), so the chord never
    arms: the result is always `(Idle, None)`, as upstream. The Windows state machine is not
    ported (reason: Mojo 1.3 `CompilationTarget` has no `is_windows` predicate, and the port
    has no Windows target). `modifier` is kept for the call shape."""
    return (DirChord.idle(), Optional[Flow]())


@fieldwise_init
struct Mark(Copyable, Movable):
    """A rich-text mark. `kind` is 0 Bold, 1 Italic, 2 Underline, 3 Strike, 4 Code, 5 Link,
    6 Pill, 7 Color; `payload` is the URL, pill id or colour for kinds 5 to 7."""

    var kind: UInt8
    var payload: String

    def same_kind(self, other: Mark) -> Bool:
        return self.kind == other.kind

    def link_url(self) -> Optional[String]:
        if self.kind == 5:
            return Optional[String](self.payload)
        return Optional[String]()

    def pill_id(self) -> Optional[String]:
        if self.kind == 6:
            return Optional[String](self.payload)
        return Optional[String]()

    def color_hex(self) -> Optional[String]:
        if self.kind == 7:
            return Optional[String](self.payload)
        return Optional[String]()


@fieldwise_init
struct HtmlPill(Copyable, Movable):
    var id: String
    var label: String

    @staticmethod
    def from_alt(id: String, alt: Optional[String]) -> HtmlPill:
        if Bool(alt):
            return HtmlPill(id, alt.value())
        return HtmlPill(id, IMAGE_FALLBACK_LABEL)


@fieldwise_init
struct HtmlImage(Copyable, Movable):
    var src: String
    var alt: Optional[String]

    @staticmethod
    def new(src: String) -> HtmlImage:
        return HtmlImage(src, Optional[String]())

    def with_alt(self, alt: String) -> HtmlImage:
        return HtmlImage(self.src, Optional[String](alt))

    def pill_alt(self, label: String) -> HtmlImage:
        if label != IMAGE_FALLBACK_LABEL:
            return HtmlImage(self.src, Optional[String](label))
        return self.copy()

    def alt_text(self) -> Optional[String]:
        return self.alt


@fieldwise_init
struct TextSubstitutions(Copyable, Movable):
    var smart_quotes: Bool
    var smart_dashes: Bool
    var text_replacement: Bool
    var smart_period: Bool

    @staticmethod
    def none() -> TextSubstitutions:
        return TextSubstitutions(False, False, False, False)

    @staticmethod
    def prose() -> TextSubstitutions:
        return TextSubstitutions(True, True, True, True)

    def any(self) -> Bool:
        return self.smart_quotes or self.smart_dashes or self.text_replacement or self.smart_period

    def with_smart_quotes(self, on: Bool) -> TextSubstitutions:
        return TextSubstitutions(on, self.smart_dashes, self.text_replacement, self.smart_period)

    def with_smart_dashes(self, on: Bool) -> TextSubstitutions:
        return TextSubstitutions(self.smart_quotes, on, self.text_replacement, self.smart_period)

    def with_text_replacement(self, on: Bool) -> TextSubstitutions:
        return TextSubstitutions(self.smart_quotes, self.smart_dashes, on, self.smart_period)

    def with_smart_period(self, on: Bool) -> TextSubstitutions:
        return TextSubstitutions(self.smart_quotes, self.smart_dashes, self.text_replacement, on)


@fieldwise_init
struct TextReplacement(Copyable, Movable):
    var replace: String
    var with_text: String


@fieldwise_init
struct QuoteStyle(Copyable, Movable):
    var double_open: String
    var double_close: String
    var single_open: String
    var single_close: String

    @staticmethod
    def english() -> QuoteStyle:
        return QuoteStyle("\u201C", "\u201D", "\u2018", "\u2019")

    @staticmethod
    def from_quad(
        double_open: String, double_close: String, single_open: String, single_close: String
    ) -> QuoteStyle:
        var fb = QuoteStyle.english()
        return QuoteStyle(
            double_open if double_open.byte_length() > 0 else fb.double_open,
            double_close if double_close.byte_length() > 0 else fb.double_close,
            single_open if single_open.byte_length() > 0 else fb.single_open,
            single_close if single_close.byte_length() > 0 else fb.single_close,
        )

    def double_quote(self, opening: Bool) -> String:
        if opening:
            return self.double_open
        return self.double_close

    def single_quote(self, opening: Bool) -> String:
        if opening:
            return self.single_open
        return self.single_close


@fieldwise_init
struct RichStyle(Copyable, Movable):
    var code_fg: Optional[Color]
    var code_bg: Color
    var code_block_bg: Color
    var link: Color
    var quote_bar: Color
    var marker: Optional[Color]

    @staticmethod
    def default() -> RichStyle:
        return RichStyle(
            Optional[Color](),
            oklcha(0.55, 0.02, 260.0, 0.16),
            oklcha(0.5, 0.02, 260.0, 0.12),
            oklch(0.68, 0.16, 250.0),
            oklcha(0.6, 0.04, 255.0, 0.45),
            Optional[Color](),
        )
