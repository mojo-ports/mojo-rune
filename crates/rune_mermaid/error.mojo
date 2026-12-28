# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Error reporting for Mermaid diagrams that produce no drawable scene.

Deviations: Rust's `MermaidError` enum is one struct with a `kind` tag (Mojo 1.3 has no data-
carrying enums): `Option` fields are `has_*` flags plus a value. `Display` is `message()`.
`SourceLine.text` is an owned `String` (Rust `&str`). The `std::error::Error` impl is not used.
"""
comptime ERR_EMPTY: Int = 0
comptime ERR_UNSUPPORTED_DIAGRAM: Int = 1
comptime ERR_ITEM_LIMIT_EXCEEDED: Int = 2
comptime ERR_DEPTH_LIMIT_EXCEEDED: Int = 3
comptime ERR_LAYOUT_LIMIT_EXCEEDED: Int = 4
comptime ERR_NO_ITEMS: Int = 5
comptime ERR_INTERNAL_ERROR: Int = 6
comptime ERR_MODULE_UNAVAILABLE: Int = 7


struct MermaidError(Copyable):
    """The Rust `MermaidError` variants, by `kind`. Fields a variant does not use are empty."""

    var kind: Int
    var header: String
    var diagram: String
    var limit: Int
    var item_kind: String
    var has_line: Bool
    var line: Int
    var has_statement: Bool
    var statement: String

    def __init__(out self, kind: Int):
        self.kind = kind
        self.header = String("")
        self.diagram = String("")
        self.limit = 0
        self.item_kind = String("")
        self.has_line = False
        self.line = 0
        self.has_statement = False
        self.statement = String("")

    @staticmethod
    def empty() -> MermaidError:
        return MermaidError(ERR_EMPTY)

    @staticmethod
    def unsupported_diagram(header: String) -> MermaidError:
        var e = MermaidError(ERR_UNSUPPORTED_DIAGRAM)
        e.header = header
        return e^

    @staticmethod
    def item_limit_exceeded(diagram: String, limit: Int, kind: String) -> MermaidError:
        var e = MermaidError(ERR_ITEM_LIMIT_EXCEEDED)
        e.diagram = diagram
        e.limit = limit
        e.item_kind = kind
        return e^

    @staticmethod
    def depth_limit_exceeded(diagram: String, limit: Int) -> MermaidError:
        var e = MermaidError(ERR_DEPTH_LIMIT_EXCEEDED)
        e.diagram = diagram
        e.limit = limit
        return e^

    @staticmethod
    def layout_limit_exceeded(diagram: String) -> MermaidError:
        var e = MermaidError(ERR_LAYOUT_LIMIT_EXCEEDED)
        e.diagram = diagram
        return e^

    @staticmethod
    def no_items(diagram: String, has_line: Bool, line: Int, has_statement: Bool, statement: String) -> MermaidError:
        var e = MermaidError(ERR_NO_ITEMS)
        e.diagram = diagram
        e.has_line = has_line
        e.line = line
        e.has_statement = has_statement
        e.statement = statement
        return e^

    def recoverable(self) -> Bool:
        return (
            self.kind == ERR_NO_ITEMS
            or self.kind == ERR_ITEM_LIMIT_EXCEEDED
            or self.kind == ERR_DEPTH_LIMIT_EXCEEDED
            or self.kind == ERR_LAYOUT_LIMIT_EXCEEDED
        )

    def message(self) -> String:
        """The Rust `Display` text."""
        if self.kind == ERR_EMPTY:
            return String("diagram source is empty")
        if self.kind == ERR_UNSUPPORTED_DIAGRAM:
            return String("unsupported diagram type `", self.header, "`")
        if self.kind == ERR_ITEM_LIMIT_EXCEEDED:
            return String(self.diagram, " diagram exceeds maximum of ", self.limit, " ", self.item_kind)
        if self.kind == ERR_DEPTH_LIMIT_EXCEEDED:
            return String(self.diagram, " diagram exceeds maximum nesting depth of ", self.limit)
        if self.kind == ERR_LAYOUT_LIMIT_EXCEEDED:
            return String(self.diagram, " diagram exceeds layout complexity limit")
        if self.kind == ERR_NO_ITEMS:
            if self.has_line and self.has_statement:
                return String(
                    self.diagram,
                    " diagram has no valid items (first unrecognized statement at line ",
                    self.line,
                    ": `",
                    self.statement,
                    "`)",
                )
            if self.has_statement:
                return String(
                    self.diagram,
                    " diagram has no valid items (first unrecognized statement: `",
                    self.statement,
                    "`)",
                )
            return String(self.diagram, " diagram has no valid items")
        if self.kind == ERR_INTERNAL_ERROR:
            return String("internal layout error")
        return String("mermaid wasm module is not ready")


struct SourceLine(Copyable):
    """One non-empty source line: its 1-based number, leading indentation and trimmed text."""

    var line: Int
    var indent: Int
    var text: String

    def __init__(out self, line: Int, indent: Int, var text: String):
        self.line = line
        self.indent = indent
        self.text = text^


struct ParseFail(Copyable):
    """Why a parse stopped: an item limit, a depth limit, or no items (`kind` 0, 1 or 2)."""

    var kind: Int
    var limit: Int
    var item_kind: String
    var has_first: Bool
    var first_line: Int
    var first_statement: String

    def __init__(out self, kind: Int, limit: Int, item_kind: String):
        self.kind = kind
        self.limit = limit
        self.item_kind = item_kind
        self.has_first = False
        self.first_line = 0
        self.first_statement = String("")

    def into_error(self, diagram: String) -> MermaidError:
        if self.kind == 0:
            return MermaidError.item_limit_exceeded(diagram, self.limit, self.item_kind)
        if self.kind == 1:
            return MermaidError.depth_limit_exceeded(diagram, self.limit)
        return MermaidError.no_items(diagram, self.has_first, self.first_line, self.has_first, self.first_statement)


def truncate_stmt(s: String, max_chars: Int) -> String:
    """`s`, or its first `max_chars` chars followed by `…` when it is longer."""
    var out = String("")
    var k = 0
    for cp in s.codepoints():
        if k == max_chars:
            out += "…"
            return out^
        out += String(cp)
        k += 1
    return s.copy()


struct Skipped(Copyable):
    """The first unrecognized statement of a diagram, for `ParseFail::NoItems`."""

    var has_first: Bool
    var line: Int
    var statement: String

    def __init__(out self):
        self.has_first = False
        self.line = 0
        self.statement = String("")

    def record(mut self, line: Int, stmt: String):
        if not self.has_first:
            var trimmed = String(stmt.strip())
            if trimmed.byte_length() > 0:
                self.has_first = True
                self.line = line
                self.statement = truncate_stmt(trimmed, 80)

    def into_no_items(self) -> ParseFail:
        var f = ParseFail(2, 0, String(""))
        f.has_first = self.has_first
        f.first_line = self.line
        f.first_statement = self.statement
        return f^
