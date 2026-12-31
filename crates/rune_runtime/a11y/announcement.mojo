# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-runtime/src/a11y/announcement.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Window-scoped live-region announcement queue (`Tx::announce`).

Local stand-ins: `LiveRegion` is defined here, as rune_el's `LiveRegion` is in another crate.
Time is passed in as milliseconds (`now_ms`) instead of a `Instant`, so the queue needs no clock.
Settled-region keys are `UInt64` node ids instead of `rune_motion::NodeId`.
"""


comptime MAX_QUEUED_PER_LANE: Int = 8
comptime MAX_SETTLED_REGIONS: Int = 256
comptime RECENT_WINDOW_MS: Float64 = 1500.0


enum LiveRegion(Copyable, ImplicitlyCopyable, Equatable):
    """Politeness of a live region: `Off` says nothing, `Polite` waits, `Assertive` preempts."""

    case Off
    case Polite
    case Assertive


struct Announcement(Copyable, Movable, Defaultable):
    """`Tx::announce`'s window-scoped live-region state. It draws nothing.

    Within an undelivered frame/delivery cycle, `Assertive` preempts an undelivered `Polite`
    slot (pushing the displaced message to the front of its polite lane), and more
    announcements queue in bounded per-politeness FIFO lanes (`Assertive` strictly ahead of
    `Polite`). `said` flips parity on each delivered transition, so repeating the same words
    still changes the name.
    """

    var text: String
    var how: LiveRegion
    var said: UInt32
    var at_ms: Float64
    var has_at: Bool
    var delivered: Bool
    var frame_sealed: Bool
    var pending_assertive: List[String]
    var pending_polite: List[String]
    var settled_regions: Dict[UInt64, Tuple[UInt64, UInt64]]
    var settled_commit_gen: UInt64

    def __init__(out self):
        self.text = String()
        self.how = LiveRegion.Off
        self.said = 0
        self.at_ms = 0.0
        self.has_at = False
        self.delivered = True
        self.frame_sealed = False
        self.pending_assertive = List[String]()
        self.pending_polite = List[String]()
        self.settled_regions = Dict[UInt64, Tuple[UInt64, UInt64]]()
        self.settled_commit_gen = 0

    def say(mut self, var text: String, how: LiveRegion, consumer_active: Bool, now_ms: Float64):
        """Announces `text` at politeness `how`. Blank text and `Off` are ignored."""
        if how == LiveRegion.Off or text.strip().byte_length() == 0:
            return
        # With no accessibility consumer and a completed frame since the prior batch, start a
        # fresh batch, so headless snapshots show later frames, not an undrained earlier one.
        if not consumer_active and self.frame_sealed:
            self.pending_assertive.clear()
            self.pending_polite.clear()
            self._install(text^, how, now_ms)
            return
        self.frame_sealed = False
        if self.delivered:
            if self.has_queued():
                self._enqueue(text^, how)
                self._touch_at(now_ms)
            else:
                self._install(text^, how, now_ms)
            return
        if how == LiveRegion.Assertive and self.how == LiveRegion.Polite:
            var displaced = self.text
            self.text = text^
            if len(self.pending_polite) < MAX_QUEUED_PER_LANE:
                self.pending_polite.insert(0, displaced^)
            self.how = LiveRegion.Assertive
            self._touch_at(now_ms)
            return
        self._enqueue(text^, how)
        self._touch_at(now_ms)

    def _touch_at(mut self, now_ms: Float64):
        self.at_ms = now_ms
        self.has_at = True

    def _install(mut self, var text: String, how: LiveRegion, now_ms: Float64):
        self.text = text^
        self.how = how
        self.said = self.said + 1
        self._touch_at(now_ms)
        self.delivered = False
        self.frame_sealed = False

    def _enqueue(mut self, var text: String, how: LiveRegion):
        if how == LiveRegion.Off:
            return
        if how == LiveRegion.Assertive:
            while len(self.pending_assertive) >= MAX_QUEUED_PER_LANE:
                _ = self.pending_assertive.pop(0)
            self.pending_assertive.append(text^)
        else:
            while len(self.pending_polite) >= MAX_QUEUED_PER_LANE:
                _ = self.pending_polite.pop(0)
            self.pending_polite.append(text^)

    def has_queued(self) -> Bool:
        return len(self.pending_assertive) > 0 or len(self.pending_polite) > 0

    def mark_delivered(mut self):
        self.delivered = True

    def seal_frame(mut self):
        self.frame_sealed = True

    def begin_region_settle_pass(mut self):
        """Advances the commit generation before walking mounted settled regions in a commit pass."""
        self.settled_commit_gen = self.settled_commit_gen + 1

    def touch_settled_region(mut self, id: UInt64):
        """Refreshes `last_seen` on a settled region that is still mounted (e.g. behind a modal).

        Inserts nothing and announces nothing, so eviction cannot drop it and re-announce it.
        """
        var found = self.settled_regions.get(id)
        if found:
            var entry = found.value()
            self.settled_regions[id] = (entry[0], self.settled_commit_gen)

    def note_region_settle(
        mut self,
        id: UInt64,
        attempt: UInt64,
        text: String,
        how: LiveRegion,
        initial_commit: Bool,
        consumer_active: Bool,
        now_ms: Float64,
    ) raises:
        """Records a settled async region keyed by `(id, attempt)`.

        Announces once, when `not initial_commit`. Repeats for the same `(id, attempt)` only
        refresh `last_seen`.
        """
        if how == LiveRegion.Off or text.strip().byte_length() == 0:
            return
        var commit_gen = self.settled_commit_gen
        var found = self.settled_regions.get(id)
        if found:
            var entry = found.value()
            self.settled_regions[id] = (entry[0], commit_gen)
            if entry[0] == attempt:
                return
            self.settled_regions[id] = (attempt, commit_gen)
        else:
            self.settled_regions[id] = (attempt, commit_gen)
        if not initial_commit:
            self.say(text, how, consumer_active, now_ms)

    def prune_settled_regions(mut self) raises:
        """Evicts only unmounted settled regions, oldest `last_seen` first, above `MAX_SETTLED_REGIONS`.

        Mounted regions are never evicted, so mounting more than `MAX_SETTLED_REGIONS` never
        causes a repeat announcement.
        """
        if len(self.settled_regions) <= MAX_SETTLED_REGIONS:
            return
        var commit_gen = self.settled_commit_gen
        var excess = len(self.settled_regions) - MAX_SETTLED_REGIONS
        var unmounted = List[Tuple[UInt64, UInt64]]()
        for entry in self.settled_regions.items():
            if entry.value[1] != commit_gen:
                unmounted.append((entry.key, entry.value[1]))
        var to_drop = min(excess, len(unmounted))
        for _ in range(to_drop):
            var best = 0
            for i in range(1, len(unmounted)):
                if unmounted[i][1] < unmounted[best][1]:
                    best = i
            var id = unmounted[best][0]
            _ = unmounted.pop(best)
            _ = self.settled_regions.pop(id)

    def advance_if_delivered(mut self, now_ms: Float64) -> Bool:
        """Promotes the next queued announcement (`Assertive` first, FIFO per lane) once delivered."""
        if not self.delivered:
            return False
        if len(self.pending_assertive) > 0:
            var text = self.pending_assertive.pop(0)
            self._install(text^, LiveRegion.Assertive, now_ms)
            return True
        if len(self.pending_polite) > 0:
            var text = self.pending_polite.pop(0)
            self._install(text^, LiveRegion.Polite, now_ms)
            return True
        return False

    def take_all(mut self) -> List[Tuple[String, LiveRegion]]:
        """Drains any undelivered active announcement and all queued ones, in priority-FIFO order.

        `Assertive` goes strictly ahead of `Polite`, FIFO within each lane. The text is clean,
        without the `words()` diffing suffix.
        """
        var active_text = String()
        var has_active = (
            not self.delivered
            and self.how != LiveRegion.Off
            and self.text.strip().byte_length() > 0
        )
        if has_active:
            active_text = self.text
        var active_how = self.how
        self.text = String()
        self.how = LiveRegion.Off
        self.has_at = False
        self.delivered = True
        self.frame_sealed = False

        var out = List[Tuple[String, LiveRegion]]()
        var active_polite = False
        if has_active:
            if active_how == LiveRegion.Assertive:
                out.append((active_text, active_how))
            elif active_how == LiveRegion.Polite:
                active_polite = True
        for t in self.pending_assertive:
            out.append((t, LiveRegion.Assertive))
        self.pending_assertive.clear()
        if active_polite:
            out.append((active_text, LiveRegion.Polite))
        for t in self.pending_polite:
            out.append((t, LiveRegion.Polite))
        self.pending_polite.clear()
        return out^

    def recent(self, now_ms: Float64) -> Bool:
        """Said in the last moments: a reader that attached as it was said should still hear it."""
        return self.has_at and (now_ms - self.at_ms) < RECENT_WINDOW_MS

    def words(self) -> Optional[Tuple[String, LiveRegion]]:
        """The live region's name and politeness, if anything was said.

        Every other call ends in a zero-width space, which readers don't speak, so a repeat still
        changes the name.
        """
        if self.text.strip().byte_length() == 0:
            return None
        var mark = String("\u200b") if self.said % 2 == 0 else String()
        return (self.text + mark, self.how)
