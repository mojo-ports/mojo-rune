# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/graph/lenient.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The lenient statement rule the block diagrams (class, ER, state) share: a statement that
doesn't read is undone and skipped, along with any `{ … }` body it opened, and one past the
size bounds leaves the whole diagram as source.

Deviations: Rust's `Lenient::Mark` associated type is `Int` here (the Mojo 1.3 trait has no
associated types); every parser that drives `Reader` must mark with an `Int`. `read` returns the
`Err` case as an `Optional[ParseFail]` (`Some` means the diagram stays source) instead of
`Result<(), ParseFail>`, because `ParseFail` is not an `Error`. The `#[cfg(test)]` module is in
tests/test_graph_lenient.mojo.
"""
from rune_mermaid.error import ParseFail, Skipped


trait Lenient:
    """A diagram parser `Reader` drives. `mark` says how much is built, so `undo` can roll a
    statement that doesn't read back to that point."""

    def mark(self) -> Int:
        ...

    def undo(mut self, mark: Int):
        ...

    def read_statement(mut self, s: String) -> Bool:
        """Reads one statement; False when it doesn't read."""
        ...

    def limit(self) -> Optional[ParseFail]:
        """Past the size or nesting bounds."""
        ...


struct Reader(Copyable):
    """Feeds statements to a `Lenient` parser."""

    var skipping: Int
    """How many `{ … }` bodies deep the skip is: one opened by a statement that didn't read,
    and any opened inside it. 0 while reading."""
    var skipped: Skipped

    def __init__(out self):
        self.skipping = 0
        self.skipped = Skipped()

    def read[P: Lenient](mut self, mut p: P, line: Int, s: String) -> Optional[ParseFail]:
        """Reads `s` (from 1-based `line`) into `p`. Some(fail) once `p` is past its bounds, so
        the diagram stays source."""
        if self.skipping > 0:
            if s == "}":
                self.skipping -= 1
            elif s.endswith("{"):
                self.skipping += 1
            return None
        var mark = p.mark()
        if not p.read_statement(s):
            var fail = p.limit()
            if fail:
                return fail^
            p.undo(mark)
            self.skipped.record(line, s)
            if s.endswith("{"):
                self.skipping = 1
        return None

    def into_no_items(self) -> ParseFail:
        return self.skipped.into_no_items()
