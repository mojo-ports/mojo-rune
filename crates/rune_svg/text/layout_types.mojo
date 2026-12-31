"""Layout scratch types for SVG `<text>` compilation.

Ported from upstream rune-svg src/text/layout.rs lines 36-83 (SpanRun, TextLayoutScratch)
and lines 290-320 (PendingPos, TextChunk, ChunkItem, Frame).

Deviations:
- CssScratch is not ported: Mojo ResolvedProps owns its strings, and resolve_props_into reuses it.
  `css_scratch` is therefore `Optional[ResolvedProps]`.
- TextChunk.anchor is an Int holding an ANCHOR_* value from compile_style.mojo.
- Rc<InheritedStyle> is an InheritedStyle value (same deviation as compile_style.mojo).
- Range<usize> is two Ints: `text_start`/`text_end` in SpanRun, `start`/`end` in TextChunk.
- Frame is a Mojo union payload. Its Child and PopElement cases carry the upstream fields.
- TextSpanRun (cfg test) is not ported.
"""

from rune_svg.compile_style import ANCHOR_MIDDLE, InheritedStyle
from rune_svg.css_mod import ResolvedProps
from rune_svg.path_data import PathBuf
from rune_svg.xml_types import NodeId


struct SpanRun(Copyable, Movable):
    """One text span run: a byte range in the text arena plus positioning."""

    var text_start: Int
    var text_end: Int
    var style: InheritedStyle
    var has_new_x: Bool
    var new_x: Float32
    var has_new_y: Bool
    var new_y: Float32
    var dx: Float32
    var dy: Float32

    def __init__(
        out self,
        text_start: Int,
        text_end: Int,
        var style: InheritedStyle,
        has_new_x: Bool,
        new_x: Float32,
        has_new_y: Bool,
        new_y: Float32,
        dx: Float32,
        dy: Float32,
    ):
        self.text_start = text_start
        self.text_end = text_end
        self.style = style^
        self.has_new_x = has_new_x
        self.new_x = new_x
        self.has_new_y = has_new_y
        self.new_y = new_y
        self.dx = dx
        self.dy = dy


struct PendingPos(Copyable, Movable):
    """Pending absolute and relative position carried between text children."""

    var has_x: Bool
    var x: Float32
    var has_y: Bool
    var y: Float32
    var dx: Float32
    var dy: Float32

    def __init__(out self):
        self.has_x = False
        self.x = 0.0
        self.has_y = False
        self.y = 0.0
        self.dx = 0.0
        self.dy = 0.0


struct TextChunk(Copyable, Movable):
    """A text chunk: anchor, total advance and an item range."""

    var anchor: Int
    var total_adv: Float32
    var start: Int
    var end: Int

    def __init__(out self, anchor: Int, total_adv: Float32, start: Int, end: Int):
        self.anchor = anchor
        self.total_adv = total_adv
        self.start = start
        self.end = end


struct ChunkItem(Copyable, Movable):
    """One glyph path in a chunk, with its style and baseline shift."""

    var path: PathBuf
    var style: InheritedStyle
    var baseline_dy: Float32

    def __init__(out self, var path: PathBuf, var style: InheritedStyle, baseline_dy: Float32):
        self.path = path^
        self.style = style^
        self.baseline_dy = baseline_dy


union Frame(Copyable, Movable):
    """Traversal frame: a child node with its inherited style, or a pop marker."""

    case Child(NodeId, InheritedStyle)
    case PopElement(PendingPos, Int)


struct TextLayoutScratch(Copyable, Movable):
    """Reusable per-compile buffers for text layout.

    `new()` leaves every container empty so SVGs without text allocate zero bytes.
    """

    var runs: List[SpanRun]
    var text_arena: String
    var chunk_items: List[ChunkItem]
    var chunks: List[TextChunk]
    var ancestors: List[NodeId]
    var stack: List[Frame]
    var css_scratch: Optional[ResolvedProps]

    def __init__(out self):
        self.runs = List[SpanRun]()
        self.text_arena = String("")
        self.chunk_items = List[ChunkItem]()
        self.chunks = List[TextChunk]()
        self.ancestors = List[NodeId]()
        self.stack = List[Frame]()
        self.css_scratch = None

    @staticmethod
    def new() -> TextLayoutScratch:
        """Creates an empty layout scratch container."""
        return TextLayoutScratch()

    def clear(mut self):
        """Clears transient per-element entries, keeping backing capacity.

        css_scratch is kept, as upstream keeps the pooled CssScratch.
        """
        self.runs.clear()
        self.text_arena = String("")
        self.chunk_items.clear()
        self.chunks.clear()
        self.ancestors.clear()
        self.stack.clear()


def main() raises:
    """Smoke test: new, push one of each item, clear, then check the container is empty."""
    var scratch = TextLayoutScratch.new()
    if len(scratch.runs) != 0 or len(scratch.stack) != 0 or scratch.css_scratch:
        raise Error("new scratch is not empty")

    var style = InheritedStyle.root(SIMD[DType.uint8, 4](0, 0, 0, 255))
    scratch.runs.append(SpanRun(0, 3, style.copy(), False, 0.0, False, 0.0, 0.0, 0.0))
    scratch.text_arena += "abc"
    scratch.chunk_items.append(ChunkItem(PathBuf(), style.copy(), 0.0))
    scratch.chunks.append(TextChunk(ANCHOR_MIDDLE, 1.0, 0, 1))
    scratch.ancestors.append(1)
    scratch.stack.append(Frame.Child(2, style.copy()))
    scratch.stack.append(Frame.PopElement(PendingPos(), 0))
    scratch.css_scratch = Optional(ResolvedProps())

    if len(scratch.runs) != 1 or len(scratch.chunks) != 1 or len(scratch.stack) != 2:
        raise Error("push did not add one of each item")

    scratch.clear()
    if len(scratch.runs) != 0 or scratch.text_arena.byte_length() != 0 or len(scratch.chunk_items) != 0:
        raise Error("clear left runs, text or chunk items behind")
    if len(scratch.chunks) != 0 or len(scratch.ancestors) != 0 or len(scratch.stack) != 0:
        raise Error("clear left chunks, ancestors or stack behind")
    print("layout_types smoke OK")
