# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/layout/steady.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Layouts that only grow while a diagram streams in: a build of a source still arriving holds
to the layout of the same source one line shorter (see the Rust module doc for the rules).

Deviations:
- The Rust thread-local `BUILD` scratch is an explicit `Steady` value the caller owns and passes
  to every layout call, as rune_present's `Timing` replaces its thread-locals. `Steady` keeps a
  stack of builds, so nested builds restore the outer one on `end`, as the Rust `Restore` guard
  does on `Drop`. Callers pair `begin` with `end` explicitly (Mojo 1.3 has no drop guard here).
- Mojo 1.3 has no closures, so `build(prev, f)` and `layout(ids, place)` are split. `build`
  becomes `begin` then `end`. `layout` becomes `held` (the memo this layout's counterpart left,
  renamed to `ids`, or None) then `record` (the memo the placer made, or an empty `SteadyMemo`
  when it placed nothing). `record` always appends one memo, as Rust pushes a default one.
- `Option<f32>` in `along` is `along_has` beside the value (see steady_mem.mojo).
- `layout` outside a build places without recording; `held` returns None and `record` does nothing.
- The Rust `steady_tests.rs` tests stream whole flowchart sources through the graph pipeline,
  which is not ported yet, so they are not ported here.
"""
from rune_mermaid.steady_mem import SteadyMemo, SteadyMemory


def renamed(m: SteadyMemo, ids: List[String]) -> SteadyMemo:
    """This memo for a layout of nodes named `ids`, each where the node of its name was. The
    placer only reads ranks and places, so the result leaves `ids` empty."""
    var out = SteadyMemo()
    out.depth = m.depth.copy()
    if len(ids) == 0 or len(m.ids) == 0:
        out.rank = m.rank.copy()
        out.along = m.along.copy()
        out.along_has = m.along_has.copy()
        return out^
    var was = Dict[String, Int]()
    for i in range(len(m.ids)):
        was[m.ids[i]] = i
    for id in ids:
        var o = was.get(id, -1)
        if o >= 0 and o < len(m.rank):
            out.rank.append(m.rank[o])
        else:
            out.rank.append(0)
        if o >= 0 and o < len(m.along) and m.along_has[o]:
            out.along.append(m.along[o])
            out.along_has.append(True)
        else:
            out.along.append(Float32(0.0))
            out.along_has.append(False)
    return out^


struct SteadyBuild(Copyable):
    """One build in progress: the last build's memory (if any) and the one being made."""

    var prev: SteadyMemory
    var has_prev: Bool
    var next: SteadyMemory

    def __init__(out self, var prev: SteadyMemory, has_prev: Bool):
        self.prev = prev^
        self.has_prev = has_prev
        self.next = SteadyMemory()


struct Steady(Copyable):
    """The streaming scratch the Rust thread-local held, passed explicitly."""

    var builds: List[SteadyBuild]

    def __init__(out self):
        self.builds = List[SteadyBuild]()

    def active(self) -> Bool:
        """Whether a build is in progress, so layouts are held and recorded."""
        return len(self.builds) > 0

    def begin(mut self, has_prev: Bool, var prev: SteadyMemory):
        """Starts a scene build holding its layouts to `prev`, when `has_prev`."""
        self.builds.append(SteadyBuild(prev^, has_prev))

    def end(mut self) -> SteadyMemory:
        """Ends the innermost build and returns what it laid out."""
        if len(self.builds) == 0:
            return SteadyMemory()
        var b = self.builds.pop()
        return b.next.copy()

    def held(self, ids: List[String]) -> Optional[SteadyMemo]:
        """The memo this layout's counterpart in the last build left, renamed to `ids`. None
        outside a build, or for one with nothing to hold to."""
        if len(self.builds) == 0:
            return None
        var i = len(self.builds) - 1
        if not self.builds[i].has_prev:
            return None
        var at = len(self.builds[i].next.layouts)
        if at >= len(self.builds[i].prev.layouts):
            return None
        return renamed(self.builds[i].prev.layouts[at], ids)

    def record(mut self, ids: List[String], var memo: SteadyMemo):
        """Records a layout of nodes named `ids` as the next build's memo for it. Pass an empty
        `SteadyMemo()` when the placer placed nothing."""
        if len(self.builds) == 0:
            return
        memo.ids = ids.copy()
        var i = len(self.builds) - 1
        self.builds[i].next.layouts.append(memo^)

    def turned(self) -> Bool:
        """Whether the last build turned a horizontal diagram upright, so this one stays turned."""
        if len(self.builds) == 0:
            return False
        var i = len(self.builds) - 1
        return self.builds[i].has_prev and self.builds[i].prev.turned

    def set_turned(mut self, turned: Bool):
        if len(self.builds) == 0:
            return
        var i = len(self.builds) - 1
        self.builds[i].next.turned = turned

    def origin(mut self, b: SIMD[DType.float32, 4], turned: Bool) -> SIMD[DType.float32, 2]:
        """The top left corner a drawing with bounds `b` is drawn from: never further in than the
        last build's, so a diagram growing up or left moves its nodes on, and one drawing less far
        out than before doesn't move them back. A turned diagram starts afresh."""
        if len(self.builds) == 0:
            return SIMD[DType.float32, 2](b[0], b[1])
        var i = len(self.builds) - 1
        var o = SIMD[DType.float32, 2](b[0], b[1])
        if self.builds[i].has_prev and self.builds[i].prev.turned == turned and self.builds[i].prev.origin_has:
            var was = self.builds[i].prev.origin
            o = SIMD[DType.float32, 2](min(was[0], b[0]), min(was[1], b[1]))
        self.builds[i].next.origin_has = True
        self.builds[i].next.origin = o
        return o
