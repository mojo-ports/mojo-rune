# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/clock/barrier.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Deterministic stepped seek barrier tracking video decoder, image, and font readiness for a
target integer frame.

Deviations: Rust `EntryState::Failed(String)` becomes `EntryTag` plus a `_reason` field on
`BarrierEntry`. Rust `BarrierStatus` named payload fields are positional (`Pending(remaining)`,
`Failed(failed, remaining)`). Rust `Option` is `Optional`. Rust `usize` counts are `Int`.
"""

from rune_media_surface.clock.rational import FrameIndex, RationalTime


enum ReadinessKind(Copyable, Equatable, ImplicitlyCopyable):
    """Category of asynchronous resource gated by a stepped `FrameBarrier`."""

    case VideoDecoder
    case Image
    case Font

    def to_string(self) -> String:
        """Rust `Display for ReadinessKind`."""
        match self:
            case ReadinessKind.VideoDecoder:
                return "video decoder"
            case ReadinessKind.Image:
                return "image"
            case ReadinessKind.Font:
                return "font"


@fieldwise_init
struct SeekReceipt(Copyable, ImplicitlyCopyable):
    """Immutable receipt returned when entering or seeking a stepped frame.

    Each seek assigns a unique monotonic `generation` so late completions from superseded frames
    cannot satisfy a newer barrier.
    """

    var _frame: FrameIndex
    var _presentation_time: RationalTime
    var _generation: UInt64

    @staticmethod
    def new(frame: FrameIndex, presentation_time: RationalTime, generation: UInt64) -> SeekReceipt:
        """Creates a receipt for `(frame, presentation_time, generation)`."""
        return SeekReceipt(frame, presentation_time, generation)

    def frame(self) -> FrameIndex:
        """Target integer frame index for this seek."""
        return self._frame

    def presentation_time(self) -> RationalTime:
        """Exact rational presentation timestamp (`frame * den / num` seconds)."""
        return self._presentation_time

    def generation(self) -> UInt64:
        """Monotonic seek generation identifying this barrier instance."""
        return self._generation


@fieldwise_init
struct ReadinessToken(Copyable, ImplicitlyCopyable):
    """Token issued by `FrameBarrier.register` representing one resource that must settle
    before the target frame can be presented or exported."""

    var _id: UInt64
    var _generation: UInt64
    var _frame: FrameIndex
    var _kind: ReadinessKind

    def id(self) -> UInt64:
        """Barrier-local token identifier (`>= 1`)."""
        return self._id

    def generation(self) -> UInt64:
        """Seek generation this token belongs to."""
        return self._generation

    def frame(self) -> FrameIndex:
        """Target frame index this token belongs to."""
        return self._frame

    def kind(self) -> ReadinessKind:
        """Resource category gated by this token."""
        return self._kind

    def __eq__(self, other: Self) -> Bool:
        return (
            self._id == other._id
            and self._generation == other._generation
            and self._frame == other._frame
            and self._kind == other._kind
        )


union BarrierStatus(Copyable):
    """Current settlement status of a `FrameBarrier`.

    `Pending(remaining)`: one or more registered resources are still pending.
    `Ready()`: every registered resource for the target frame settled cleanly.
    `Failed(failed, remaining)`: at least one registered resource failed.
    """

    case Pending(Int)
    case Ready()
    case Failed(Int, Int)

    def is_ready(self) -> Bool:
        """True only when all registered resources settled cleanly with zero failures."""
        match self:
            case BarrierStatus.Ready():
                return True
            case BarrierStatus.Pending(_):
                return False
            case BarrierStatus.Failed(_, _):
                return False

    def is_pending(self) -> Bool:
        """True while resources are still pending and none have failed."""
        match self:
            case BarrierStatus.Pending(_):
                return True
            case BarrierStatus.Ready():
                return False
            case BarrierStatus.Failed(_, _):
                return False

    def is_failed(self) -> Bool:
        """True when at least one resource failed."""
        match self:
            case BarrierStatus.Failed(_, _):
                return True
            case BarrierStatus.Pending(_):
                return False
            case BarrierStatus.Ready():
                return False

    def is_finished(self) -> Bool:
        """True when no pending tokens remain (Ready, or Failed with remaining == 0)."""
        match self:
            case BarrierStatus.Ready():
                return True
            case BarrierStatus.Pending(_):
                return False
            case BarrierStatus.Failed(_, remaining):
                return remaining == 0

    def to_string(self) -> String:
        """Stable text form used by tests and golden output."""
        match self:
            case BarrierStatus.Pending(remaining):
                return "Pending(remaining=" + String(remaining) + ")"
            case BarrierStatus.Ready():
                return "Ready"
            case BarrierStatus.Failed(failed, remaining):
                return (
                    "Failed(failed=" + String(failed) + ", remaining=" + String(remaining) + ")"
                )


union TokenResolution(Copyable):
    """Result of resolving a `ReadinessToken` against a `FrameBarrier`.

    `Applied(status)`: token matched the active barrier and went from pending to ready or failed.
    `Duplicate(status)`: token matched the active barrier but was already resolved earlier.
    `Stale()`: token belonged to a superseded seek generation or unknown barrier and was ignored.
    """

    case Applied(BarrierStatus)
    case Duplicate(BarrierStatus)
    case Stale()

    def is_stale(self) -> Bool:
        """True when the token was ignored as stale."""
        match self:
            case TokenResolution.Stale():
                return True
            case TokenResolution.Applied(_):
                return False
            case TokenResolution.Duplicate(_):
                return False

    def status(self) -> Optional[BarrierStatus]:
        """The resulting `BarrierStatus` when the token matched the active barrier."""
        match self:
            case TokenResolution.Applied(s):
                return Optional(s)
            case TokenResolution.Duplicate(s):
                return Optional(s)
            case TokenResolution.Stale():
                return None

    def to_string(self) -> String:
        """Stable text form used by tests and golden output."""
        match self:
            case TokenResolution.Applied(s):
                return "Applied(" + s.to_string() + ")"
            case TokenResolution.Duplicate(s):
                return "Duplicate(" + s.to_string() + ")"
            case TokenResolution.Stale():
                return "Stale"


@fieldwise_init
struct BarrierFailure(Copyable, Movable):
    """Failure details recorded for a `ReadinessToken` on a `FrameBarrier`."""

    var _token: ReadinessToken
    var _reason: String

    def token(self) -> ReadinessToken:
        """Token whose resource failed."""
        return self._token

    def reason(self) -> String:
        """Diagnostic failure message reported by the resource subsystem."""
        return self._reason


enum EntryTag(Copyable, Equatable, ImplicitlyCopyable):
    case Pending
    case Ready
    case Failed


@fieldwise_init
struct BarrierEntry(Copyable, Movable):
    var _token: ReadinessToken
    var _tag: EntryTag
    var _reason: String


@fieldwise_init
struct FrameBarrier(Copyable, Movable):
    """Readiness barrier for a single stepped frame seek.

    Tracks every registered video decoder, image, and font token for `(frame, generation)` and
    reports `BarrierStatus.Ready` only once every registered token has settled cleanly.
    """

    var _receipt: SeekReceipt
    var _next_token_id: UInt64
    var _entries: List[BarrierEntry]
    var _pending_count: Int
    var _ready_count: Int
    var _failed_count: Int

    @staticmethod
    def new(frame: FrameIndex, presentation_time: RationalTime, generation: UInt64) -> FrameBarrier:
        """Creates an empty barrier for `(frame, presentation_time, generation)`."""
        return FrameBarrier(
            SeekReceipt.new(frame, presentation_time, generation),
            UInt64(1),
            List[BarrierEntry](),
            0,
            0,
            0,
        )

    def receipt(self) -> SeekReceipt:
        """Immutable seek receipt for this barrier."""
        return self._receipt

    def frame(self) -> FrameIndex:
        """Target integer frame index."""
        return self._receipt.frame()

    def presentation_time(self) -> RationalTime:
        """Exact rational presentation timestamp of `frame()`."""
        return self._receipt.presentation_time()

    def generation(self) -> UInt64:
        """Monotonic seek generation of this barrier."""
        return self._receipt.generation()

    def register(mut self, kind: ReadinessKind) -> ReadinessToken:
        """Registers a required resource of `kind` and returns its `ReadinessToken`."""
        var id = self._next_token_id
        if id != 0xFFFFFFFFFFFFFFFF:
            self._next_token_id = id + 1
        var token = ReadinessToken(id, self._receipt.generation(), self._receipt.frame(), kind)
        self._entries.append(BarrierEntry(token, EntryTag.Pending, String("")))
        self._pending_count += 1
        return token

    def register_many(mut self, kinds: List[ReadinessKind]) -> List[ReadinessToken]:
        """Registers a batch of required resources and returns their tokens in matching order."""
        var tokens = List[ReadinessToken]()
        for kind in kinds:
            tokens.append(self.register(kind))
        return tokens^

    def _entry_index(self, token: ReadinessToken) -> Int:
        """Index into `_entries` for `token`, or -1 when stale or unknown."""
        if token.generation() != self._receipt.generation():
            return -1
        if token.frame().get() != self._receipt.frame().get():
            return -1
        if token.id() == 0 or token.id() > UInt64(len(self._entries)):
            return -1
        var index = Int(token.id() - 1)
        if self._entries[index]._token == token:
            return index
        return -1

    def mark_ready(mut self, token: ReadinessToken) -> TokenResolution:
        """Marks `token` as settled and ready.

        Stale tokens from earlier seeks are ignored (`Stale`); duplicate resolutions are
        idempotent (`Duplicate`).
        """
        var index = self._entry_index(token)
        if index < 0:
            return TokenResolution.Stale()
        if self._entries[index]._tag == EntryTag.Pending:
            self._entries[index]._tag = EntryTag.Ready
            if self._pending_count > 0:
                self._pending_count -= 1
            self._ready_count += 1
            return TokenResolution.Applied(self.status())
        return TokenResolution.Duplicate(self.status())

    def mark_failed(mut self, token: ReadinessToken, reason: String) -> TokenResolution:
        """Marks `token` as failed with `reason`.

        Prevents the barrier from stalling indefinitely when a decoder, image, or font fails while
        keeping `is_ready()` False.
        """
        var index = self._entry_index(token)
        if index < 0:
            return TokenResolution.Stale()
        if self._entries[index]._tag == EntryTag.Pending:
            self._entries[index]._tag = EntryTag.Failed
            self._entries[index]._reason = reason
            if self._pending_count > 0:
                self._pending_count -= 1
            self._failed_count += 1
            return TokenResolution.Applied(self.status())
        return TokenResolution.Duplicate(self.status())

    def status(self) -> BarrierStatus:
        """Current settlement status across all registered resources."""
        if self._failed_count > 0:
            return BarrierStatus.Failed(self._failed_count, self._pending_count)
        if self._pending_count > 0:
            return BarrierStatus.Pending(self._pending_count)
        return BarrierStatus.Ready()

    def is_ready(self) -> Bool:
        """True only when every registered resource has settled cleanly."""
        return self.status().is_ready()

    def is_finished(self) -> Bool:
        """True when zero resources remain pending (either ready or all failed/settled)."""
        return self.status().is_finished()

    def pending_count(self) -> Int:
        """Number of registered tokens still pending."""
        return self._pending_count

    def ready_count(self) -> Int:
        """Number of registered tokens that settled cleanly."""
        return self._ready_count

    def failed_count(self) -> Int:
        """Number of registered tokens that failed."""
        return self._failed_count

    def total_count(self) -> Int:
        """Total number of tokens registered on this barrier."""
        return len(self._entries)

    def pending_by_kind(self, kind: ReadinessKind) -> Int:
        """Number of still-pending tokens of a specific `ReadinessKind`."""
        var n = 0
        for entry in self._entries:
            if entry._token.kind() == kind and entry._tag == EntryTag.Pending:
                n += 1
        return n

    def failures(self) -> List[BarrierFailure]:
        """Collects all failures recorded on this barrier."""
        var out = List[BarrierFailure]()
        for entry in self._entries:
            if entry._tag == EntryTag.Failed:
                out.append(BarrierFailure(entry._token, entry._reason))
        return out^
