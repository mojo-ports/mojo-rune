# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/choreo.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Choreography: stagger, cue-based sequences and phase cycling, run by the render thread.

Beats start on *events*, not on summed durations: "when that one arrives", "when it settles",
"not before 0.3 s". Cue times known in advance are scheduled exactly through the store's delays.

Deviations: Rust closures (`build: FnOnce(&mut Ops)`) are replaced by passing a built `Ops`
(`step(cue, ops)`, `PhaseAnimator.phase(ops)`); `Choreography.stagger` returns the new steps
empty and the caller fills them through `ops_mut(step)`. `Cue` fields are `has_dep/dep_step/
dep_when/delay/not_before_t` (methods keep the upstream names). `Stagger.from_`/`start_`/`ease_`
fields back the `with_*`-free builders `from_(..)`, `start(..)`, `ease(..)` as `with_from`,
`with_start`, `with_ease`.
"""
from std.math import isfinite, inf
from rune_motion.curve import Anim
from rune_motion.easing import Easing
from rune_motion.props import NodeId, Prop, PropClass, PropId
from rune_motion.store import AnimationStore, TrackId
from rune_motion.value import Animatable, Lanes, lanes


@fieldwise_init
struct StaggerFrom(Copyable, ImplicitlyCopyable, Equatable):
    """Where a stagger ripples from. `kind`: 0 First, 1 Last, 2 Center, 3 Index(index)."""
    var kind: Int
    var index: Int

    @staticmethod
    def First() -> StaggerFrom:
        return StaggerFrom(0, 0)

    @staticmethod
    def Last() -> StaggerFrom:
        return StaggerFrom(1, 0)

    @staticmethod
    def Center() -> StaggerFrom:
        return StaggerFrom(2, 0)

    @staticmethod
    def Index(i: Int) -> StaggerFrom:
        return StaggerFrom(3, i)


struct Stagger(Copyable):
    """Delays for a ripple across `count` items."""
    var gap: Float32
    var from_: StaggerFrom
    var start_: Float32
    var ease_: Optional[Easing]

    def __init__(out self, gap: Float32):
        self.gap = gap
        self.from_ = StaggerFrom.First()
        self.start_ = 0.0
        self.ease_ = Optional[Easing]()

    def with_from(self, f: StaggerFrom) -> Stagger:
        var s = self.copy()
        s.from_ = f
        return s^

    def with_start(self, seconds: Float32) -> Stagger:
        var s = self.copy()
        s.start_ = seconds
        return s^

    def with_ease(self, easing: Easing) -> Stagger:
        var s = self.copy()
        s.ease_ = Optional[Easing](easing.copy())
        return s^

    def delay(self, index: Int, count_in: Int) -> Float32:
        """The delay of item `index` out of `count`."""
        var count = max(count_in, 1)
        var origin: Float32
        if self.from_.kind == 0:
            origin = 0.0
        elif self.from_.kind == 1:
            origin = Float32(count - 1)
        elif self.from_.kind == 2:
            origin = Float32(count - 1) / 2.0
        else:
            origin = Float32(min(self.from_.index, count - 1))
        var distance = abs(Float32(index) - origin)
        var mx = max(origin, Float32(count - 1) - origin)
        var d = distance
        if self.ease_ and mx > 0.0:
            d = self.ease_.value().eval(distance / mx) * mx
        return self.start_ + d * self.gap


def stagger(index: Int, count: Int, gap: Float32, from_: StaggerFrom) -> Float32:
    """Shorthand for `Stagger.delay`."""
    return Stagger(gap).with_from(from_).delay(index, count)


@fieldwise_init
struct StepId(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    """A handle to a step of a `Choreography`."""
    var v: UInt32


enum When(Copyable, ImplicitlyCopyable, Equatable):
    """What a cue waits for on another step."""
    case Started
    case Arrived
    case Settled


struct Cue(Copyable, ImplicitlyCopyable):
    """When a step may start."""
    var has_dep: Bool
    var dep_step: StepId
    var dep_when: When
    var delay: Float32
    var not_before_t: Float32

    def __init__(out self):
        self.has_dep = False
        self.dep_step = StepId(0)
        self.dep_when = When.Started
        self.delay = 0.0
        self.not_before_t = 0.0

    @staticmethod
    def now() -> Cue:
        return Cue()

    @staticmethod
    def at(t: Float32) -> Cue:
        var c = Cue()
        c.delay = t
        return c

    @staticmethod
    def started(step: StepId) -> Cue:
        var c = Cue()
        c.has_dep = True
        c.dep_step = step
        c.dep_when = When.Started
        return c

    @staticmethod
    def arrived(step: StepId) -> Cue:
        var c = Cue()
        c.has_dep = True
        c.dep_step = step
        c.dep_when = When.Arrived
        return c

    @staticmethod
    def settled(step: StepId) -> Cue:
        var c = Cue()
        c.has_dep = True
        c.dep_step = step
        c.dep_when = When.Settled
        return c

    def after(self, seconds: Float32) -> Cue:
        """Wait a further `seconds` after the cue."""
        var c = self
        c.delay += seconds
        return c

    def not_before(self, t: Float32) -> Cue:
        """Never earlier than `t` seconds after the choreography starts."""
        var c = self
        c.not_before_t = max(c.not_before_t, t)
        return c


@fieldwise_init
struct Op(Copyable):
    var node: NodeId
    var prop: PropId
    var cls: PropClass
    var first: Int
    var lanes: Int
    var anim: Anim


struct DeferredOp(Copyable, ImplicitlyCopyable):
    """A first-use op with an explicit delay whose track must not be created until its delay elapses."""
    var step: UInt32
    var op: UInt32
    var remaining: Float64
    var last_time: Float64

    def __init__(out self, step: UInt32, op: UInt32, remaining: Float64, last_time: Float64):
        self.step = step
        self.op = op
        self.remaining = remaining
        self.last_time = last_time


@fieldwise_init
struct TrackEpoch(Copyable, ImplicitlyCopyable):
    var id: TrackId
    var epoch: UInt32


struct Ops(Copyable, Defaultable):
    """A list of property animations, recorded typed and applied untyped."""
    var ops: List[Op]
    var targets: List[Float32]

    def __init__(out self):
        self.ops = List[Op]()
        self.targets = List[Float32]()

    def animate[T: Animatable](mut self, node: NodeId, prop: Prop[T], target: T, var anim: Anim):
        """Animate `prop` of `node` to `target`."""
        var l = lanes(target)
        var first = len(self.targets)
        for i in range(T.LANES):
            self.targets.append(l[i])
        self.ops.append(Op(node, prop.id, prop.cls, first, T.LANES, anim^))

    def has_missing_track(self, store: AnimationStore) -> Bool:
        for i in range(len(self.ops)):
            if not store.has_raw(self.ops[i].node, self.ops[i].prop):
                return True
        return False

    def apply(self, mut store: AnimationStore, delay: Float32, set: Bool, mut out: List[TrackEpoch]):
        for i in range(len(self.ops)):
            out.append(self.apply_one(store, i, delay, set, False))

    def apply_scheduled(
        self,
        mut store: AnimationStore,
        delay: Float32,
        step: UInt32,
        now: Float64,
        mut out: List[TrackEpoch],
        mut pending: List[DeferredOp],
    ):
        for i in range(len(self.ops)):
            ref op = self.ops[i]
            if op.anim.delay > 0.0 and not store.has_raw(op.node, op.prop):
                pending.append(DeferredOp(step, UInt32(i), Float64(op.anim.delay), now))
                continue
            out.append(self.apply_one(store, i, delay, False, False))

    def apply_one(
        self, mut store: AnimationStore, op_idx: Int, delay: Float32, set: Bool, ignore_op_delay: Bool
    ) -> TrackEpoch:
        ref op = self.ops[op_idx]
        var tg = Lanes(0)
        for i in range(op.lanes):
            tg[i] = self.targets[op.first + i]
        var ens = store.ensure(op.node, op.prop, op.cls, tg, op.lanes)
        var t = Int(ens[0])
        var created = ens[1]
        if set:
            store.set_raw(UInt32(t), tg, op.lanes)
        else:
            var k = store.node_time_scale(op.node)
            var d = delay * k if k > 0.0 else delay
            var base_delay = Float32(0.0) if ignore_op_delay else op.anim.delay
            var anim = op.anim.copy()
            anim.delay = base_delay + d
            var changed = store.animate_raw(t, tg, op.lanes, anim^, Optional[Lanes]())
            if created and not changed:
                store.mark_set_touched(t)
        var id = store.id_of(t)
        store.set_scene_owned(id, False)
        var ep = store.epoch(id)
        return TrackEpoch(id, ep.value() if ep else UInt32(0))


@fieldwise_init
struct Step(Copyable):
    var cue: Cue
    var ops: Ops
    var running: Bool
    var start: Float64
    var first: Int
    var count: Int


def all_settled(store: AnimationStore, tracks: List[TrackEpoch], first: Int, count: Int) -> Bool:
    """Every track is at rest, or was taken over (its epoch moved on)."""
    for i in range(first, first + count):
        var te = tracks[i]
        if not store.is_settled(te.id):
            var ep = store.epoch(te.id)
            if ep and ep.value() == te.epoch:
                return False
    return True


def arrival(store: AnimationStore, tracks: List[TrackEpoch], first: Int, count: Int, from_: Float64) -> Float64:
    """The latest logical end among the tracks, and never before `from_`."""
    var end = from_
    for i in range(first, first + count):
        var e = store.logical_end(tracks[i].id)
        if e:
            end = max(end, e.value())
    return end


@fieldwise_init
struct DeferredTrack(Copyable, ImplicitlyCopyable):
    var step: UInt32
    var id: TrackId
    var epoch: UInt32


struct Choreography(Copyable, Defaultable):
    """A set of steps that start on cues. Call `tick` each frame after setting the store's time and
    before `store.tick()`."""
    var steps: List[Step]
    var tracks: List[TrackEpoch]
    var pending: List[DeferredOp]
    var deferred_tracks: List[DeferredTrack]
    var has_t0: Bool
    var t0: Float64

    def __init__(out self):
        self.steps = List[Step]()
        self.tracks = List[TrackEpoch]()
        self.pending = List[DeferredOp]()
        self.deferred_tracks = List[DeferredTrack]()
        self.has_t0 = False
        self.t0 = 0.0

    def step(mut self, cue: Cue, var ops: Ops) -> StepId:
        self.steps.append(Step(cue, ops^, False, 0.0, 0, 0))
        return StepId(UInt32(len(self.steps) - 1))

    def ops_mut(mut self, step: StepId) -> ref[self.steps[Int(step.v)].ops] Ops:
        return self.steps[Int(step.v)].ops

    def stagger(mut self, cue: Cue, stagger: Stagger, n: Int) -> List[StepId]:
        """A ripple: `n` empty steps, each `stagger.delay(i, n)` after `cue`. Fill them with `ops_mut`."""
        var out = List[StepId]()
        for i in range(n):
            out.append(self.step(cue.after(stagger.delay(i, n)), Ops()))
        return out^

    def start_time(self, step: StepId) -> Optional[Float64]:
        """When a step started (or will start, if scheduled with a delay)."""
        if Int(step.v) >= len(self.steps) or not self.steps[Int(step.v)].running:
            return Optional[Float64]()
        return Optional[Float64](self.steps[Int(step.v)].start)

    def is_done(self, store: AnimationStore) -> Bool:
        if len(self.pending) > 0:
            return False
        for i in range(len(self.steps)):
            if not self.steps[i].running:
                return False
        if not all_settled(store, self.tracks, 0, len(self.tracks)):
            return False
        for i in range(len(self.deferred_tracks)):
            var d = self.deferred_tracks[i]
            if not self._deferred_ok(store, d):
                return False
        return True

    def _deferred_ok(self, store: AnimationStore, d: DeferredTrack) -> Bool:
        if store.is_settled(d.id):
            return True
        var ep = store.epoch(d.id)
        return not (ep and ep.value() == d.epoch)

    def tick(mut self, mut store: AnimationStore):
        """Starts every step whose cue is due or now known. Cheap when nothing is waiting."""
        var now = store.now()
        if not self.has_t0:
            self.has_t0 = True
            self.t0 = now
        var t0 = self.t0
        self.tick_pending(store, now)
        while True:
            var progressed = False
            for k in range(len(self.steps)):
                if self.steps[k].running:
                    continue
                var cue = self.steps[k].cue
                var base: Optional[Float64]
                if not cue.has_dep:
                    base = Optional[Float64](t0)
                else:
                    base = self.cue_time(store, cue.dep_step, cue.dep_when, now)
                if not base:
                    continue
                var cue_delay = Float64(cue.delay) if isfinite(cue.delay) else 0.0
                var not_before = Float64(cue.not_before_t) if isfinite(cue.not_before_t) else 0.0
                var at = max(base.value() + cue_delay, t0 + not_before)
                if at > now and self.steps[k].ops.has_missing_track(store):
                    continue
                var raw_delay = Float32(max(at - now, 0.0))
                var delay = raw_delay if isfinite(raw_delay) else Float32(0.0)
                var first = len(self.tracks)
                self.steps[k].ops.apply_scheduled(store, delay, UInt32(k), now, self.tracks, self.pending)
                var count = len(self.tracks) - first
                self.steps[k].running = True
                self.steps[k].start = now + Float64(delay)
                self.steps[k].first = first
                self.steps[k].count = count
                progressed = True
            if not progressed:
                break

    def tick_pending(mut self, mut store: AnimationStore, now: Float64):
        if len(self.pending) == 0:
            return
        var i = 0
        while i < len(self.pending):
            var d = self.pending[i]
            var node = self.steps[Int(d.step)].ops.ops[Int(d.op)].node
            var dt = max(now - d.last_time, 0.0)
            d.last_time = now
            var k = Float64(store.node_time_scale(node))
            d.remaining -= dt * k
            if d.remaining <= 1e-12:
                var last = self.pending.pop()
                if i < len(self.pending):
                    self.pending[i] = last
                var te = self.steps[Int(d.step)].ops.apply_one(store, Int(d.op), 0.0, False, True)
                self.deferred_tracks.append(DeferredTrack(d.step, te.id, te.epoch))
            else:
                self.pending[i] = d
                i += 1

    def cue_time(self, store: AnimationStore, s: StepId, when: When, now: Float64) -> Optional[Float64]:
        if Int(s.v) >= len(self.steps) or not self.steps[Int(s.v)].running:
            return Optional[Float64]()
        ref st = self.steps[Int(s.v)]
        var start = st.start
        if when == When.Started:
            return Optional[Float64](start)
        if when == When.Arrived:
            var end = arrival(store, self.tracks, st.first, st.count, start)
            for i in range(len(self.deferred_tracks)):
                if self.deferred_tracks[i].step == s.v:
                    var le = store.logical_end(self.deferred_tracks[i].id)
                    if le:
                        end = max(end, le.value())
            for i in range(len(self.pending)):
                var d = self.pending[i]
                if d.step == s.v:
                    var node = self.steps[Int(d.step)].ops.ops[Int(d.op)].node
                    var k = Float64(store.node_time_scale(node))
                    if k == 0.0:
                        return Optional[Float64]()
                    end = max(end, now + d.remaining / k)
            if isfinite(end):
                return Optional[Float64](end)
            return Optional[Float64]()
        # Settled
        var settled = all_settled(store, self.tracks, st.first, st.count)
        if settled:
            for i in range(len(self.pending)):
                if self.pending[i].step == s.v:
                    settled = False
        if settled:
            for i in range(len(self.deferred_tracks)):
                if self.deferred_tracks[i].step == s.v and not self._deferred_ok(store, self.deferred_tracks[i]):
                    settled = False
        if settled:
            return Optional[Float64](now)
        return Optional[Float64]()


enum Next(Copyable, ImplicitlyCopyable, Equatable):
    """When a `PhaseAnimator` moves on from its current phase."""
    case Unstarted
    case At
    case Frozen
    case Settled
    case Done


def next_at(t: Float64) -> Next:
    return Next.Frozen if t == inf[DType.float64]() else Next.At


struct PhaseAnimator(Copyable, Defaultable):
    """SwiftUI `PhaseAnimator`: cycles through phases, animating each from wherever the last one is,
    advancing when the current phase arrives (or settles). The first phase is the resting pose and is
    shown without animation. Under Reduce Motion it holds that pose."""
    var phases: List[Ops]
    var current_: Int
    var advance: When
    var repeat: Bool
    var hold_: Float32
    var tracks: List[TrackEpoch]
    var next: Next
    var next_time: Float64

    def __init__(out self):
        self.phases = List[Ops]()
        self.current_ = 0
        self.advance = When.Arrived
        self.repeat = True
        self.hold_ = 0.0
        self.tracks = List[TrackEpoch]()
        self.next = Next.Unstarted
        self.next_time = 0.0

    def phase(var self, var ops: Ops) -> PhaseAnimator:
        self.phases.append(ops^)
        return self^

    def advance_on(var self, when: When) -> PhaseAnimator:
        self.advance = when
        return self^

    def hold(var self, seconds: Float32) -> PhaseAnimator:
        self.hold_ = seconds
        return self^

    def once(var self) -> PhaseAnimator:
        self.repeat = False
        return self^

    def current(self) -> Int:
        return self.current_

    def tick(mut self, mut store: AnimationStore):
        if len(self.phases) == 0:
            return
        var now = store.now()
        var hold = max(Float64(self.hold_), 0.0) if isfinite(self.hold_) else 0.0
        if self.next == Next.Unstarted:
            self.tracks.clear()
            self.phases[0].apply(store, 0.0, True, self.tracks)
            self.next = Next.At
            self.next_time = now
        if store.reduced_motion():
            return
        var at: Float64
        if self.next == Next.At:
            at = self.next_time
        elif self.next == Next.Frozen:
            var t = arrival(store, self.tracks, 0, len(self.tracks), now) + hold
            if next_at(t) == Next.At:
                self.next = Next.At
                self.next_time = t
                at = t
            else:
                return
        elif self.next == Next.Settled:
            if all_settled(store, self.tracks, 0, len(self.tracks)):
                self.next = Next.At
                self.next_time = now + hold
            return
        else:
            return
        if now < at:
            return
        var nxt = self.current_ + 1
        if nxt >= len(self.phases) and not self.repeat:
            self.next = Next.Done
            return
        self.current_ = nxt % len(self.phases)
        self.tracks.clear()
        self.phases[self.current_].apply(store, 0.0, False, self.tracks)
        if self.advance == When.Settled:
            self.next = Next.Settled
        else:
            var t2 = arrival(store, self.tracks, 0, len(self.tracks), now) + hold
            self.next = next_at(t2)
            self.next_time = t2
