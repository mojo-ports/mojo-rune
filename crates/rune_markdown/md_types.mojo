# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/{event,options}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Markdown options, event/tag types and link reference definitions.

Rust's `Event<'a>` / `Tag<'a>` enums with payloads are flattened into one `Event` struct: `kind`
(and `tag` for `Start`/`End`) select which payload fields are meaningful. Cow strings are owned
Strings; ranges are `[start, end)` byte offsets into the source.
"""

from rune_markdown.md_util import normalize_label_str

comptime MAX_NESTING_DEPTH = 128

# ---- Options bit flags (pulldown-cmark 0.13 positions) ----
comptime ENABLE_TABLES = 1 << 1
comptime ENABLE_FOOTNOTES = 1 << 2
comptime ENABLE_STRIKETHROUGH = 1 << 3
comptime ENABLE_TASKLISTS = 1 << 4
comptime ENABLE_SMART_PUNCTUATION = 1 << 5
comptime ENABLE_HEADING_ATTRIBUTES = 1 << 6
comptime ENABLE_MATH = 1 << 10
comptime ENABLE_GFM = 1 << 11
comptime ENABLE_AUTOLINKS = 1 << 12
comptime NO_TABLE_CELL_PADDING = 1 << 13
comptime TABLES_INTERRUPT_PARAGRAPH = 1 << 14
comptime ALL_BITS = (
    ENABLE_TABLES
    | ENABLE_FOOTNOTES
    | ENABLE_STRIKETHROUGH
    | ENABLE_TASKLISTS
    | ENABLE_SMART_PUNCTUATION
    | ENABLE_HEADING_ATTRIBUTES
    | ENABLE_MATH
    | ENABLE_GFM
    | ENABLE_AUTOLINKS
)
comptime KNOWN_BITS = ALL_BITS | NO_TABLE_CELL_PADDING | TABLES_INTERRUPT_PARAGRAPH


@fieldwise_init
struct Options(Copyable, ImplicitlyCopyable, Equatable):
    var bits: Int

    @staticmethod
    def empty() -> Options:
        return Options(0)

    @staticmethod
    def all() -> Options:
        return Options(ALL_BITS)

    @staticmethod
    def from_bits_truncate(bits: Int) -> Options:
        return Options(bits & KNOWN_BITS)

    def contains(self, flag: Int) -> Bool:
        return (self.bits & flag) == flag

    def intersects(self, flag: Int) -> Bool:
        return (self.bits & flag) != 0

    def bare_autolinks(self) -> Bool:
        return self.contains(ENABLE_AUTOLINKS) or self.contains(ENABLE_GFM)


enum Alignment(Copyable, ImplicitlyCopyable, Equatable):
    case Unset
    case Left
    case Center
    case Right


enum LinkType(Copyable, ImplicitlyCopyable, Equatable):
    case Inline
    case Reference
    case ReferenceUnknown
    case Collapsed
    case CollapsedUnknown
    case Shortcut
    case ShortcutUnknown
    case Autolink
    case Email


enum EventKind(Copyable, ImplicitlyCopyable, Equatable):
    case Start
    case End
    case Text
    case Code
    case InlineMath
    case DisplayMath
    case Html
    case InlineHtml
    case FootnoteReference
    case SoftBreak
    case HardBreak
    case Rule
    case TaskListMarker


enum TagKind(Copyable, ImplicitlyCopyable, Equatable):
    case Paragraph
    case Heading
    case BlockQuote
    case CodeBlock
    case HtmlBlock
    case List
    case Item
    case FootnoteDefinition
    case Table
    case TableHead
    case TableRow
    case TableCell
    case Emphasis
    case Strong
    case Strikethrough
    case Link
    case Image


# BlockQuoteKind encoded as Int: 0 = none, 1 Note, 2 Tip, 3 Important, 4 Warning, 5 Caution.
struct Event(Copyable, Movable):
    var kind: EventKind
    var tag: TagKind
    # Heading level (1..6) or ordered-list start.
    var level: Int
    # List: ordered/has_start; TaskListMarker: checked; CodeBlock: fenced; Heading: has id.
    var flag: Bool
    var bq: Int
    var link_type: LinkType
    # Text/Code/Math/Html payload, link dest_url, fenced info string, footnote label, heading id.
    var text: String
    var title: String
    var id: String
    var aligns: List[Alignment]
    var classes: List[String]
    var attr_keys: List[String]
    var attr_vals: List[String]
    var attr_has: List[Bool]
    var start: Int
    var end: Int

    def __init__(out self, kind: EventKind, start: Int, end: Int):
        self.kind = kind
        self.tag = TagKind.Paragraph
        self.level = 0
        self.flag = False
        self.bq = 0
        self.link_type = LinkType.Inline
        self.text = String()
        self.title = String()
        self.id = String()
        self.aligns = List[Alignment]()
        self.classes = List[String]()
        self.attr_keys = List[String]()
        self.attr_vals = List[String]()
        self.attr_has = List[Bool]()
        self.start = start
        self.end = end


def ev_text(kind: EventKind, var text: String, start: Int, end: Int) -> Event:
    var e = Event(kind, start, end)
    e.text = text^
    return e^


def ev_start(tag: TagKind, start: Int, end: Int) -> Event:
    var e = Event(EventKind.Start, start, end)
    e.tag = tag
    return e^


def ev_end(tag: TagKind, start: Int, end: Int) -> Event:
    var e = Event(EventKind.End, start, end)
    e.tag = tag
    return e^


struct LinkDef(Copyable, Movable):
    var dest: String
    var title: String
    var has_title: Bool
    var span_start: Int
    var span_end: Int
    # Byte lengths a Rust `Cow::Owned` would hold (zero when the value borrows the source);
    # used for the owned-clone budget while resolving references.
    var dest_owned: Int
    var title_owned: Int

    def __init__(out self):
        self.dest = String()
        self.title = String()
        self.has_title = False
        self.span_start = 0
        self.span_end = 0
        self.dest_owned = 0
        self.title_owned = 0


struct ReferenceDefinitions(Copyable, Movable):
    var index: Dict[String, Int]
    var defs: List[LinkDef]

    def __init__(out self):
        self.index = Dict[String, Int]()
        self.defs = List[LinkDef]()

    def insert_normalized(mut self, var key: String, var d: LinkDef) -> Bool:
        if key in self.index:
            return False
        self.index[key^] = len(self.defs)
        self.defs.append(d^)
        return True

    def get_normalized(self, key: String) -> Optional[Int]:
        var r = self.index.get(key)
        if r:
            return r.value()
        return None

    def get(self, label: String) -> Optional[Int]:
        var k = normalize_label_str(label)
        if not k:
            return None
        return self.get_normalized(k.value())

    def is_empty(self) -> Bool:
        return len(self.defs) == 0

    def len(self) -> Int:
        return len(self.defs)

    def sorted_keys(self) -> List[String]:
        var keys = List[String]()
        for k in self.index.keys():
            keys.append(k)
        # insertion sort by bytes (BTreeMap order)
        for i in range(1, len(keys)):
            var j = i
            while j > 0 and keys[j] < keys[j - 1]:
                var tmp = keys[j]
                keys[j] = keys[j - 1]
                keys[j - 1] = tmp
                j -= 1
        return keys^


@fieldwise_init
struct SpanLine(Copyable, ImplicitlyCopyable):
    """Stripped line slice within the source (`nl_end` is just after the line ending)."""

    var start: Int
    var end: Int
    var nl_end: Int


@fieldwise_init
struct TableCellSlice(Copyable, ImplicitlyCopyable):
    var raw_start: Int
    var raw_end: Int
    var start: Int
    var end: Int
    var has_escaped_pipe: Bool
