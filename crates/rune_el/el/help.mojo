# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/help.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Partial port (step 86.16): the help-text markers, `help_words`, the text-only `HelpKey` keycap,
# and `TextHelp` (a tooltip on a UTF-8 byte range).
#
# Not ported (blocked): the icon keycaps (`HelpKey::icon`, `cmd`, `shift`, `option`, `ctrl`,
# `modifier_icon`, `HelpKeyIcon`), which need `crate::Icon` and its built-in SVG bodies, and the
# `impl El` tooltip builders (`help`, `help_row`, `help_keys`, `help_side`, `help_anchor`,
# `text_help`, `text_helps`, ...), which need the `El` record's help fields and `Tx`/handler
# plumbing from the El parts.
"""Tooltip text markers, keycaps and range tooltips, part 86.16 (partial)."""

from rune_el.shared_types_86_1 import Side

# Parts a help text from each of its keycaps (`HELP_KEY`, U+001F).
comptime HELP_KEY: String = "\x1f"
# Parts a help text's rows (`HELP_ROW`, U+001E).
comptime HELP_ROW: String = "\x1e"


@fieldwise_init
struct HelpKey(Copyable, ImplicitlyCopyable, Equatable):
    """One text keycap in a tooltip row (`HelpKey` upstream, text variant only).

    Icon keycaps are not ported: see the header.
    """

    var label: String

    @staticmethod
    def text(label: String) -> HelpKey:
        """A text keycap drawn as `label` in the tooltip's keycap font."""
        return HelpKey(label)


def help_words(help: String) -> String:
    """A help text as words: each row's keycaps after it, a space apart, and its rows a line apart."""
    if HELP_KEY not in help and HELP_ROW not in help:
        return help
    var out = String()
    var ri = 0
    for row in help.split(HELP_ROW):
        if ri > 0:
            out += "\n"
        ri += 1
        var parts = row.split(HELP_KEY)
        var words = String(parts[0]) if len(parts) > 0 else String()
        out += words
        var wrote = words.byte_length() > 0
        for k in range(1, len(parts)):
            var key = String(parts[k])
            if key.byte_length() == 0:
                continue
            if wrote:
                out += " "
            out += key
            wrote = True
    return out


struct TextHelp(Copyable, ImplicitlyCopyable, Equatable):
    """A tooltip attached to a UTF-8 byte range of a text element (`TextHelp` upstream).

    `start` and `end` are the byte range (upstream `range()` is `start..end`). `side` and `delay`
    are set only when the caller sets them.
    """

    var start: UInt32
    var end: UInt32
    var help_text: String
    var side: Optional[Side]
    var delay: Optional[Float64]

    def __init__(out self, start: Int, end: Int, text: String):
        """Creates a tooltip covering bytes `start..end` with `text` (both clamped to `UInt32`)."""
        self.start = UInt32(max(min(start, Int(UInt32.max)), 0))
        self.end = UInt32(max(min(end, Int(UInt32.max)), 0))
        self.help_text = text
        self.side = None
        self.delay = None

    def text(self) -> String:
        """The tooltip text."""
        return self.help_text

    def preferred_side(self) -> Optional[Side]:
        """The side set by `with_side`, if any."""
        return self.side

    def hover_delay(self) -> Optional[Float64]:
        """The delay in seconds set by `with_delay`, if any."""
        return self.delay

    def with_side(var self, side: Side) -> TextHelp:
        """Shows this range's tooltip on `side` of its visual box."""
        self.side = Optional[Side](side)
        return self^

    def with_delay(var self, secs: Float64) -> TextHelp:
        """Seconds the pointer rests on this range before its tooltip opens. Negative or non-finite values clamp to 0."""
        var s = secs if secs > 0.0 and secs < Float64.max else 0.0
        self.delay = Optional[Float64](s)
        return self^
