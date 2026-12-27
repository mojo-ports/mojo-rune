# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Public entry points: block parse, inline-only parse, root table rows.

Rust's `Parser` iterator is replaced by functions returning the complete event list (each
`Event` already carries its byte range, i.e. `into_offset_iter`).
"""

from rune_markdown.md_blocks import root_table_rows as _root_table_rows, scan_blocks
from rune_markdown.md_emit import emit
from rune_markdown.md_inlines import parse_inline
from rune_markdown.md_links import is_valid_raw_label_str
from rune_markdown.md_types import Event, LinkDef, MAX_NESTING_DEPTH, Options, ReferenceDefinitions
from rune_markdown.md_util import normalize_label_str, to_bytes


struct ParseResult(Movable):
    var events: List[Event]
    var refdefs: ReferenceDefinitions

    def __init__(out self):
        self.events = List[Event]()
        self.refdefs = ReferenceDefinitions()


def parse_ext(text: String, options: Options, max_block_depth: Int = MAX_NESTING_DEPTH) -> ParseResult:
    """`Parser::new_ext_with_max_block_depth`: events with ranges, plus reference definitions."""
    var bp = scan_blocks(to_bytes(text), options, max_block_depth, True)
    bp.finish_all()
    var res = ParseResult()
    res.events = emit(bp)
    res.refdefs = bp.refdefs.copy()
    return res^


def parse_inline_only(text: String, options: Options) -> List[Event]:
    """`Parser::new_inline`: inline syntax only, no reference definitions."""
    return parse_inline(to_bytes(text), options, ReferenceDefinitions())


def root_table_rows(text: String, options: Options, max_block_depth: Int = MAX_NESTING_DEPTH) -> List[Tuple[Int, Int]]:
    return _root_table_rows(to_bytes(text), options, max_block_depth)


def parse_inline_with_refs(text: String, options: Options, refs: ReferenceDefinitions) -> List[Event]:
    """`Parser::new_inline_with_refs`: inline syntax resolved against caller-supplied definitions."""
    return parse_inline(to_bytes(text), options, refs)


def insert_reference(mut refs: ReferenceDefinitions, label: String, var d: LinkDef) -> Bool:
    """`ReferenceDefinitions::insert`: validate and normalize `label`; first definition wins."""
    if not is_valid_raw_label_str(label):
        return False
    var key = normalize_label_str(label)
    if not key:
        return False
    return refs.insert_normalized(key.take(), d^)
