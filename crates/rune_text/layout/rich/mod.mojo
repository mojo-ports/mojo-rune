# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/rich.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Rich text layout options and pure option resolution.

TextSystem entry points are added with TextSystem in step 50.1; this module owns the
copyable option value and its direction, wrapping, tab-stop, and language builders.
"""
from rune_text.shared_types_47_1 import Keep
from rune_text_types.engine_types import Alignment, BaseDirection
from rune_text_types.tt_direction import Direction, Flow, TextDir
from rune_text_types.tt_locale import Language
from rune_text_types.tt_spec import DEFAULT_MONO_TAB_COLUMNS, text_dir_of
from rune_text_types.tt_span import LineHeightMode
from rune_text_types.tt_text_input import MonoTabColumns
from rune_unicode.utf8 import cp_at, cp_len


comptime DEFAULT_MONO_TABS = DEFAULT_MONO_TAB_COLUMNS


def keep_cache(cache: Bool) -> Keep:
    return Keep.Cached if cache else Keep.Secret


def _is_trim_whitespace(cp: UInt32) -> Bool:
    return (
        (cp >= 0x09 and cp <= 0x0D)
        or cp == 0x20
        or cp == 0x85
        or cp == 0xA0
        or cp == 0x1680
        or (cp >= 0x2000 and cp <= 0x200A)
        or cp == 0x2028
        or cp == 0x2029
        or cp == 0x202F
        or cp == 0x205F
        or cp == 0x3000
    )


def _trim_tag(tag: String) -> String:
    var bytes = tag.as_bytes()
    var lo = 0
    while lo < len(bytes) and _is_trim_whitespace(cp_at(bytes, lo)):
        lo += cp_len(cp_at(bytes, lo))
    var pos = lo
    var end = lo
    while pos < len(bytes):
        var cp = cp_at(bytes, pos)
        var next = pos + cp_len(cp)
        if not _is_trim_whitespace(cp):
            end = next
        pos = next
    return String(unsafe_from_utf8=bytes[lo:end])


@fieldwise_init
struct RichLayoutOptions(Copyable, ImplicitlyCopyable):
    var _align: Alignment
    var _wrap_anywhere: Bool
    var _direction: BaseDirection
    var _byte_order: Bool
    var _mono_tab_columns: MonoTabColumns
    var _line_height_mode: LineHeightMode
    var _language: Optional[Language]

    @staticmethod
    def default() -> RichLayoutOptions:
        return RichLayoutOptions(
            Alignment.Start,
            False,
            BaseDirection.Auto,
            False,
            MonoTabColumns.new(DEFAULT_MONO_TABS).value(),
            LineHeightMode.Relative,
            None,
        )

    @staticmethod
    def new() -> RichLayoutOptions:
        return RichLayoutOptions.default()

    def align(mut self, align: Alignment) -> RichLayoutOptions:
        self._align = align
        return self

    def wrap_anywhere(mut self) -> RichLayoutOptions:
        self._wrap_anywhere = True
        return self

    def direction(mut self, direction: Direction) -> RichLayoutOptions:
        match direction:
            case Direction.Ltr:
                self._direction = BaseDirection.Ltr
            case Direction.Rtl:
                self._direction = BaseDirection.Rtl
            case Direction.Auto:
                self._direction = BaseDirection.Auto
        return self

    def flow(mut self, flow: Optional[Flow]) -> RichLayoutOptions:
        if flow:
            self._direction = flow.value().base()
        else:
            self._direction = BaseDirection.Auto
        return self

    def byte_order(mut self, enabled: Bool) -> RichLayoutOptions:
        self._byte_order = enabled
        return self

    def mono_tab_columns(mut self, columns: MonoTabColumns) -> RichLayoutOptions:
        self._mono_tab_columns = columns
        return self

    def line_height_mode(mut self, mode: LineHeightMode) -> RichLayoutOptions:
        self._line_height_mode = mode
        return self

    def language(mut self, tag: String) -> RichLayoutOptions:
        var value = _trim_tag(tag)
        if value.byte_length() == 0:
            self._language = None
        else:
            var parsed = Language.parse(value)
            if parsed.ok:
                self._language = Optional[Language](parsed.value)
        return self

    def with_language(mut self, language: Optional[Language]) -> RichLayoutOptions:
        self._language = language
        return self

    def line_height_mode_value(self) -> LineHeightMode:
        return self._line_height_mode

    def language_value(self) -> Optional[Language]:
        return self._language

    def alignment(self) -> Alignment:
        return self._align

    def is_wrap_anywhere(self) -> Bool:
        return self._wrap_anywhere

    def mono_tab_columns_value(self) -> MonoTabColumns:
        return self._mono_tab_columns

    def text_dir(self) -> TextDir:
        if self._byte_order:
            return TextDir.ByteOrder()
        return text_dir_of(self._direction)

    def text_dir_value(self) -> TextDir:
        return self.text_dir()

    def byte_order_enabled(self) -> Bool:
        return self._byte_order
