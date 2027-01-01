# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/fill.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""GPU fill records and the atlas residency state machine."""

from rune_core.machine import Effects
from rune_paint.atlas import Fill, QueuedFill, COVERAGE_LCD_BGR, COVERAGE_LCD_RGB
from rune_text_raster.shared.atlas_glyph import AtlasGlyph
from rune_text_types.tt_raster import ApplePipeline


union CgHintPipeline(Copyable, ImplicitlyCopyable):
    case None_()
    case Same(ApplePipeline)
    case Mixed()

    def exact(self) -> Optional[ApplePipeline]:
        match self:
            case CgHintPipeline.Same(pipeline):
                return Optional[ApplePipeline](pipeline)
            case _:
                return None


union Residency(Copyable, ImplicitlyCopyable):
    case Blank()
    case Uploaded(AtlasGlyph)
    case Pending(AtlasGlyph, Fill)
    case Filled(AtlasGlyph, Fill)
    case GpuMask(AtlasGlyph)

    def mask(self) -> Optional[AtlasGlyph]:
        match self:
            case Residency.Blank():
                return None
            case Residency.Uploaded(g):
                return Optional[AtlasGlyph](g)
            case Residency.Pending(g, _):
                return Optional[AtlasGlyph](g)
            case Residency.Filled(g, _):
                return Optional[AtlasGlyph](g)
            case Residency.GpuMask(g):
                return Optional[AtlasGlyph](g)

    def outline_filled(self) -> Bool:
        match self:
            case Residency.Pending(_, _):
                return True
            case Residency.Filled(_, _):
                return True
            case Residency.GpuMask(_):
                return True
            case _:
                return False

    def uses_outline_record(self) -> Bool:
        match self:
            case Residency.Pending(_, _):
                return True
            case Residency.Filled(_, _):
                return True
            case _:
                return False

    def step(mut self, event: ResidencyEvent) -> Effects[ResidencyEffect]:
        match self:
            case Residency.Pending(g, _):
                match event:
                    case ResidencyEvent.FilledOnCpu():
                        self = Residency.Uploaded(g)
                    case ResidencyEvent.FillRan():
                        match self:
                            case Residency.Pending(_, f):
                                self = Residency.Filled(g, f)
                            case _:
                                pass
                    case _:
                        pass
            case Residency.Filled(g, f):
                match event:
                    case ResidencyEvent.RowsUploaded(page, y0, y1):
                        if UInt16(g.page) == page and UInt32(g.y) < y1 + 1 and UInt32(g.y) + UInt32(g.h) + 1 > y0:
                            self = Residency.Pending(g, f)
                            return Effects[ResidencyEffect].one(ResidencyEffect.Queue())
                    case _:
                        pass
            case Residency.GpuMask(g):
                match event:
                    case ResidencyEvent.RowsUploaded(page, y0, y1):
                        if UInt16(g.page) == page and UInt32(g.y) < y1 + 1 and UInt32(g.y) + UInt32(g.h) + 1 > y0:
                            return Effects[ResidencyEffect].one(ResidencyEffect.Evict())
                    case _:
                        pass
            case _:
                pass
        return Effects[ResidencyEffect]()


union ResidencyEvent(Copyable, ImplicitlyCopyable):
    case FillRan()
    case RowsUploaded(UInt16, UInt32, UInt32)
    case FilledOnCpu()


union ResidencyEffect(Copyable, ImplicitlyCopyable):
    case Queue()
    case Evict()


union OutlineEpochState(Copyable, ImplicitlyCopyable):
    case Empty()
    case Filling()
    case Pinned()
    case Settled(UInt8)


union OutlineEpochEvent(Copyable, ImplicitlyCopyable):
    case FillQueued()
    case FillsDrained(Bool)
    case BeginFrame(Bool, Bool, Bool)
    case TrimUnused(Bool)
    case Rest(Bool)
    case Cleared()


enum OutlineEpochEffect(Copyable, ImplicitlyCopyable, Equatable):
    case PromoteAndRelease


comptime QUIET_TRIMS_BEFORE_RELEASE: UInt8 = 2


def queued_fill(glyph: AtlasGlyph, fill: Fill) -> QueuedFill:
    return QueuedFill(
        SIMD[DType.uint32, 4](UInt32(glyph.x), UInt32(glyph.y), UInt32(glyph.w), UInt32(glyph.h)),
        fill,
    )


struct CpuFlushScratchState(Movable):
    """Reusable CPU-flush work lists, represented by logical lengths in Mojo.

    Rust's thread-local scratch pool observes Vec capacities. Mojo List capacity is not a stable
    observable, so this port keeps the same reuse, epoch, trim, and reentrancy rules over logical
    work-list lengths. The caller owns the pool explicitly instead of relying on thread-local
    state.
    """

    var pages: List[UInt8]
    var queued: List[UInt8]
    var evicted: List[UInt8]

    def __init__(out self):
        self.pages = List[UInt8]()
        self.queued = List[UInt8]()
        self.evicted = List[UInt8]()

    def reserve_pages(mut self, count: Int):
        self.pages.resize(count, 0)

    def reserve_queued(mut self, count: Int):
        self.queued.resize(count, 0)

    def reserve_evicted(mut self, count: Int):
        self.evicted.resize(count, 0)

    def retained_units(self) -> Int:
        return len(self.pages) + len(self.queued) + len(self.evicted)


struct CpuFlushScratchLease(Movable):
    var scratch: CpuFlushScratchState
    var epoch: UInt64

    def __init__(out self, epoch: UInt64):
        self.scratch = CpuFlushScratchState()
        self.epoch = epoch


struct CpuFlushScratchPool(Movable):
    """Single-threaded explicit form of the CPU flush scratch slot and its rest/trim epoch."""

    var parked: CpuFlushScratchState
    var has_parked: Bool
    var epoch: UInt64

    def __init__(out self):
        self.parked = CpuFlushScratchState()
        self.has_parked = False
        self.epoch = 1

    def take(mut self) -> CpuFlushScratchLease:
        var lease = CpuFlushScratchLease(self.epoch)
        if self.has_parked:
            lease.scratch = self.parked^
            self.parked = CpuFlushScratchState()
            self.has_parked = False
        return lease^

    def release(mut self, mut lease: CpuFlushScratchLease):
        if lease.epoch == self.epoch and not self.has_parked:
            self.parked = lease.scratch^
            lease.scratch = CpuFlushScratchState()
            self.has_parked = True

    def discard(mut self, lease: CpuFlushScratchLease):
        # A failed fill operation drops its leased scratch instead of parking it for reuse.
        _ = lease

    def rest(mut self):
        self.parked = CpuFlushScratchState()
        self.has_parked = False
        self.epoch += 1

    def trim(mut self):
        self.rest()

    def retained_units(self) -> Int:
        if self.has_parked:
            return self.parked.retained_units()
        return 0
