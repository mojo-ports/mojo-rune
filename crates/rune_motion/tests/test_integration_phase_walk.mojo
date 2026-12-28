# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/tests/integration/phase_walk.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Every sequence of presence events, walked against a reference model, ported from
tests/integration/phase_walk.rs (6 upstream tests).

The reference is a transcription of the presence code the Rust branch replaces: the fields and the
branches of `insert`, `remove`, `revive`, `present_now`, `enter_now`, `land_waiting` and `reenter`.
It keeps its own presence track in a second `AnimationStore`, so it never calls the scene's
presence code. The side under test drives the real `Scene`; the two are compared after every event
and after every frame: the phase, whether the node is in the scene, the exit the frame reports, and
the whole presented look (opacity, scale, rect, blur, draw, mask, anchor and `in_flow`).
Ported as value-only checks: every walk, the matched-geometry case and the child-lands-after-parent
case keep their assertions. Sequences are walked with a recursive enumerator (no closures).
Not ported by name: none. Every upstream test has a counterpart below.
Adaptation notes: the reference's `[f32; 9]` look is a `SIMD[float32, 16]` whose lanes 0..8 are the
same nine lanes (opacity, scale, offset x and y, offset fraction x and y, blur, hidden, draw); the
Rust `format!` step labels are a one-letter-per-step string (`describe`).
"""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.curve import Anim
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring, SpringPair
from rune_motion.store import AnimationStore, MotionEvent
from rune_motion.transition import Transition, Edge, Effect, Reveal
from rune_motion.value import F32, Rect, Vec2


comptime Look = SIMD[DType.float32, 16]
comptime ID = NodeId(1)
comptime DT: Float64 = 1.0 / 120.0


def identity_look() -> Look:
    var l = Look(0.0)
    l[0] = 1.0
    l[1] = 1.0
    l[8] = 1.0
    return l


def lanes_of(e: Effect) -> Look:
    var l = Look(0.0)
    var hidden: Float32 = 0.0
    if e.reveal:
        hidden = 1.0
    l[0] = e.opacity
    l[1] = e.scale
    l[2] = e.offset.x
    l[3] = e.offset.y
    l[4] = e.offset_fraction.x
    l[5] = e.offset_fraction.y
    l[6] = e.blur
    l[7] = hidden
    l[8] = e.draw
    return l


def lerp_look(a: Look, b: Look, p: Float32) -> Look:
    return a * (1.0 - p) + b * p


def phase_is_exiting(p: Phase) -> Bool:
    return not (p == Phase.Entering() or p == Phase.Present())


def exiting_gen(p: Phase) -> Optional[UInt32]:
    match p:
        case Phase.Exiting(g):
            return Optional[UInt32](g)
        case _:
            return None


def presence_of(s: Scene, node: NodeId) -> Float32:
    var v = s.store.sample(node, prop_PRESENCE())
    if v:
        return v.value().v
    return 1.0


def spec(transition: Transition) -> NodeSpec:
    return NodeSpec(Rect(10.0, 20.0, 100.0, 40.0)).with_transition(transition)


def scene_frame() -> Rect:
    return Rect(10.0, 20.0, 100.0, 40.0)


def slow() -> SpringPair:
    return SpringPair(Spring(0.12, 0.0), Spring(0.12, 0.0))


def blur_reveal(springs: SpringPair) -> Transition:
    """Covers opacity, scale, blur and the reveal mask."""
    return Transition.blur_replace().combined(Transition.reveal(Edge.Leading)).with_springs(springs)


def push_draw(springs: SpringPair) -> Transition:
    """Covers opacity, the size-fraction offset and the drawn-shape lane."""
    return Transition.push(Edge.Bottom).combined(Transition.draw()).with_springs(springs)


def slide(springs: SpringPair) -> Transition:
    """An entrance that slides in without fading: its insertion look is still opaque at presence 0."""
    return Transition.move_edge(Edge.Leading).with_springs(springs)


def corner_scale(springs: SpringPair) -> Transition:
    """A removal that scales about its top-left corner and wipes."""
    var removal = Transition.scale_anchor(0.9, Vec2(0.0, 0.0)).combined(Transition.reveal(Edge.Top))
    return Transition.asymmetric(Transition.move_edge(Edge.Leading), removal).with_springs(springs)


struct Cfg(Copyable, ImplicitlyCopyable):
    """The two transitions a walk inserts and retransitions with, and the springs they asked for."""
    var mount: Transition
    var retarget: Transition
    var springs: SpringPair

    def __init__(out self, mount: Transition, retarget: Transition, springs: SpringPair):
        self.mount = mount
        self.retarget = retarget
        self.springs = springs


struct Step(Copyable, ImplicitlyCopyable):
    """One event of a walk. kind: 0 insert, 1 retransition, 2 remove, 3 reenter, 4 enter now,
    5 land waiting, 6 unmount, 7 tick (24 frames)."""
    var kind: Int
    var animated: Bool
    var delay: Float32

    def __init__(out self, kind: Int, animated: Bool = False, delay: Float32 = 0.0):
        self.kind = kind
        self.animated = animated
        self.delay = delay


def step_letter(s: Step) -> String:
    if s.kind == 0:
        if s.delay > 0.0:
            return "d"
        return "a" if s.animated else "i"
    if s.kind == 1:
        return "r"
    if s.kind == 2:
        return "x"
    if s.kind == 3:
        return "e"
    if s.kind == 4:
        return "n"
    if s.kind == 5:
        return "w"
    if s.kind == 6:
        return "u"
    return "t"


def describe(steps: List[Step]) -> String:
    var out = String("")
    for s in steps:
        out += step_letter(s)
    return out


struct Dev(Movable):
    """The reference: dev's fields and branches, with presence on its own track."""
    var phase: Phase
    var generation: UInt32
    var fx_a: Look
    var fx_b: Look
    var anchor: Vec2
    var reveal: Optional[Reveal]
    var transition: Transition
    var alive: Bool
    var pending_exit: Bool
    var ref_store: AnimationStore
    var springs: SpringPair

    def __init__(out self, transition: Transition, springs: SpringPair):
        self.phase = Phase.Present()
        self.generation = 0
        self.fx_a = identity_look()
        self.fx_b = identity_look()
        self.anchor = Vec2(0.5, 0.5)
        self.reveal = None
        self.transition = transition
        self.alive = False
        self.pending_exit = False
        self.ref_store = AnimationStore()
        _ = self.ref_store.set(ID, prop_PRESENCE(), F32(1.0))
        self.springs = springs

    def ref_presence(self) -> Float32:
        var v = self.ref_store.sample(ID, prop_PRESENCE())
        if v:
            return v.value().v
        return 1.0

    def insert(mut self, transition: Transition, mount: Mount, delay: Float32, p: Float32):
        """`insert_delayed`, with the node's frame unchanged: a new node, a revive, or a landing."""
        self.transition = transition
        if self.alive:
            var exiting = phase_is_exiting(self.phase)
            if exiting and mount == Mount.Initial:
                self.present_now()
                return
            if exiting:
                self.revive(p)
            return
        var ins = transition.insertion.kit_rules(False)
        # A root node has no parent to ride, so `rides_parent` is false.
        var animate = mount == Mount.Animated and not ins.shows_nothing()
        self.phase = Phase.Entering() if animate else Phase.Present()
        self.generation = 0
        self.fx_a = lanes_of(ins)
        self.fx_b = identity_look()
        self.anchor = ins.anchor
        self.reveal = ins.reveal
        self.alive = True
        if animate:
            self.land(0.0)
            self.run(1.0, Anim.from_spring(self.springs.enter).with_delay(delay))
        else:
            self.land(1.0)

    def set_transition(mut self, transition: Transition):
        if not phase_is_exiting(self.phase):
            self.transition = transition

    def remove(mut self, p: Float32):
        if not self.alive or phase_is_exiting(self.phase):
            return
        var unplayed = p < 1e-3
        if unplayed and lerp_look(self.fx_a, self.fx_b, p)[0] < 1.0 / 512.0:
            # An entrance that hasn't shown anything yet has no exit to play.
            self.retire()
            return
        var rem = self.transition.removal.kit_rules(True)
        var target = lanes_of(rem)
        self.generation += 1
        self.phase = Phase.Exiting(self.generation)
        if p >= 0.999:
            self.fx_a = target
            self.fx_b = identity_look()
        elif unplayed:
            self.fx_b = lerp_look(self.fx_a, self.fx_b, p)
            self.fx_a = target
        else:
            var cur = lerp_look(self.fx_a, self.fx_b, p)
            self.fx_a = target
            # Dev solved only lanes 0..8, so the drawn-shape lane is solved the same way here.
            for k in range(9):
                self.fx_b[k] = target[k] + (cur[k] - target[k]) / max(p, Float32(1e-3))
        if rem.scale != 1.0:
            self.anchor = rem.anchor
        if rem.reveal:
            self.reveal = rem.reveal
        if unplayed:
            self.land(1.0)
        self.run(0.0, Anim.from_spring(self.springs.exit))

    def unmount(mut self):
        if self.alive:
            self.retire()

    def enter_now(mut self):
        if self.phase == Phase.Entering():
            self.present_now()

    def land_waiting(mut self, p: Float32):
        if self.phase == Phase.Entering() and p < 1e-3:
            self.present_now()

    def reenter(mut self):
        if self.alive and self.phase == Phase.Present():
            # `reenter` lands presence at 0, then revives from there.
            self.land(0.0)
            self.revive(0.0)

    def revive(mut self, p: Float32):
        self.generation += 1
        self.phase = Phase.Entering()
        if p <= 0.001:
            var ins = self.transition.insertion.kit_rules(False)
            self.fx_a = lanes_of(ins)
        else:
            # Keep the current look at p, land exactly on identity at 1.
            var cur = lerp_look(self.fx_a, self.fx_b, p)
            var q = max(1.0 - p, Float32(1e-3))
            var idn = identity_look()
            for k in range(9):
                self.fx_a[k] = (cur[k] - idn[k] * p) / q
        self.fx_b = identity_look()
        # A revive runs the entrance with no delay, whatever the mount was held for.
        self.run(1.0, Anim.from_spring(self.springs.enter))

    def present_now(mut self):
        self.generation += 1
        self.phase = Phase.Present()
        var ins = self.transition.insertion.kit_rules(False)
        self.fx_a = lanes_of(ins)
        self.fx_b = identity_look()
        self.anchor = ins.anchor
        self.reveal = ins.reveal
        self.land(1.0)

    def land(mut self, v: Float32):
        """The reference's `Land`: presence jumps, whatever it was doing."""
        _ = self.ref_store.set(ID, prop_PRESENCE(), F32(v))

    def run(mut self, target: Float32, var anim: Anim):
        """The reference's `Run`: presence animates from where the reference's own track is."""
        _ = self.ref_store.animate(ID, prop_PRESENCE(), F32(target), anim^)

    def reference_frame(mut self, t: Float64) -> Tuple[Float32, Bool]:
        """Moves the reference's store to `t`: the presence and the settle the walk expects."""
        self.ref_store.set_time(t)
        var p = self.ref_presence()
        self.ref_store.tick()
        var settled = False
        for i in range(self.ref_store.event_count()):
            var ev = self.ref_store.event(i)
            match ev:
                case MotionEvent.Settled(_, n, q):
                    if n == ID and q == prop_PRESENCE().id:
                        settled = True
                case _:
                    pass
        return (p, settled)

    def retire(mut self):
        self.alive = False
        self.pending_exit = True

    def matched(mut self):
        """`match_geometry`'s `to`: present at once, with only the absent look replaced."""
        self.phase = Phase.Present()
        self.fx_a = identity_look()
        self.land(1.0)

    def frame(mut self, settled: Bool, p: Float32) -> Bool:
        """One frame of dev's `Scene::frame`. Returns whether it reports the node in `exited`."""
        var retired = False
        if settled:
            if self.phase == Phase.Entering():
                self.phase = Phase.Present()
            else:
                var g = exiting_gen(self.phase)
                if g and g.value() == self.generation:
                    self.retire()
                    retired = True
        if self.alive and phase_is_exiting(self.phase):
            var shown = self.fx_a[0] + (self.fx_b[0] - self.fx_a[0]) * p
            if shown < 1.0 / 255.0:
                self.retire()
                retired = True
        var reported = retired or self.pending_exit
        self.pending_exit = False
        return reported


def check_state(s: Scene, dev: Dev, steps: List[Step]) raises:
    var desc = describe(steps)
    assert_true(s.contains(ID) == dev.alive, "in the scene after " + desc)
    if not dev.alive:
        assert_true(not s.phase(ID), "no phase after " + desc)
        assert_true(len(s.exiting()) == 0, "no exiting after " + desc)
        return
    var want = dev.phase
    var got = s.phase(ID)
    assert_true(Bool(got) and got.value() == want, "phase after " + desc)
    var exiting = s.exiting()
    if phase_is_exiting(dev.phase):
        assert_true(len(exiting) == 1 and exiting[0] == ID, "exiting after " + desc)
    else:
        assert_true(len(exiting) == 0, "exiting after " + desc)


def close(got: Float32, want: Float32, tol: Float32, what: String, desc: String) raises:
    assert_true(abs(got - want) <= tol, what + " " + String(got) + " vs " + String(want) + " after " + desc)


def edge_side(e: Edge) -> Int:
    if e == Edge.Leading:
        return 0
    if e == Edge.Top:
        return 1
    if e == Edge.Trailing:
        return 2
    return 3


def edge_length(e: Edge, frame: Rect) -> Float32:
    if e == Edge.Top or e == Edge.Bottom:
        return frame.h
    return frame.w


def check_presented(p: Presented, dev: Dev, presence: Float32, frame: Rect, desc: String) raises:
    var look = lerp_look(dev.fx_a, dev.fx_b, presence)
    var shown_x = frame.x + look[2] + look[4] * frame.w
    var shown_y = frame.y + look[3] + look[5] * frame.h
    close(p.opacity, min(max(look[0], 0.0), 1.0), 1e-6, "opacity", desc)
    close(p.transform.scale.x, look[1], 1e-6, "scale", desc)
    # Presented rects snap to 1/64 device px.
    close(p.rect.x, shown_x, 2.0 / 64.0, "rect.x", desc)
    close(p.rect.y, shown_y, 2.0 / 64.0, "rect.y", desc)
    var blur = Float32(0.0)
    if max(look[6], 0.0) >= 1.0 / 64.0:
        blur = max(look[6], 0.0)
    close(p.blur, blur, 1e-6, "blur", desc)
    close(p.draw, min(max(look[8], 0.0), 1.0), 1e-6, "draw", desc)
    close(p.anchor.x, shown_x + dev.anchor.x * frame.w, 2.0 / 64.0, "anchor.x", desc)
    close(p.anchor.y, shown_y + dev.anchor.y * frame.h, 2.0 / 64.0, "anchor.y", desc)
    var inset = SIMD[DType.float32, 4](0.0)
    var feather = SIMD[DType.float32, 4](0.0)
    if dev.reveal:
        var rv = dev.reveal.value()
        var hidden = min(max(look[7], 0.0), 1.0)
        if hidden > 0.0:
            var side = edge_side(rv.edge)
            var length = edge_length(rv.edge, frame)
            var opposite = (side + 2) % 4
            inset[opposite] += hidden * length
            feather[opposite] = rv.feather * min(hidden * length / max(rv.feather, Float32(1e-3)), 1.0)
    for k in range(4):
        close(p.mask.inset.v[k], inset[k], 1e-4, "mask inset", desc)
        close(p.mask.feather.v[k], feather[k], 1e-4, "mask feather", desc)
    var want_flow = (not phase_is_exiting(dev.phase)) or (not dev.transition.pop_layout)
    assert_true(p.in_flow == want_flow, "in_flow after " + desc)


def tick_frame(mut scene: Scene, mut dev: Dev, node: NodeId, frame: Rect, mut t: Float64, compare: Bool, desc: String) raises:
    """One frame of `node`: time moves, the scene frames at it, and the reference alone says whether
    dev would report the node as exited this frame."""
    t += DT
    scene.set_time(t)
    var p = presence_of(scene, node)
    var out = scene.frame()
    var settled = False
    for ev in out.events:
        match ev:
            case MotionEvent.Settled(_, n, q):
                if n == node and q == prop_PRESENCE().id:
                    settled = True
            case _:
                pass
    var exited = False
    for e in out.exited:
        if e == node:
            exited = True
    var shown_opt = Optional[Presented]()
    for c in out.changed:
        if c.node == node:
            shown_opt = Optional[Presented](c)
    var rr = dev.reference_frame(t)
    var ref_p = rr[0]
    var ref_settled = rr[1]
    if dev.alive:
        assert_true(abs(p - ref_p) <= 1e-6, "presence " + String(p) + " vs " + String(ref_p) + " after " + desc)
        assert_true(settled == ref_settled, "presence settles after " + desc)
    var reported = dev.frame(dev.alive and ref_settled, ref_p)
    assert_true(exited == reported, "exited on this frame after " + desc)
    if compare and shown_opt:
        var shown = shown_opt.value()
        # A delayed start only gets its layer on the tick that starts it, so a node still in the
        # scene is asked again after the frame; one that was unmounted keeps the value above.
        var shown_at = p
        if scene.contains(node):
            shown_at = presence_of(scene, node)
        check_presented(shown, dev, shown_at, frame, desc)


def advance(mut scene: Scene, mut dev: Dev, node: NodeId, frame: Rect, mut t: Float64, frames: Int, compare: Bool) raises:
    """Runs `frames` frames of `node`, comparing what it presents against `dev` unless a screen path
    places it."""
    for _ in range(frames):
        tick_frame(scene, dev, node, frame, t, compare, "")


def run_walk(cfg: Cfg, steps: List[Step]) raises:
    var scene = Scene()
    var dev = Dev(cfg.mount, cfg.springs)
    var t: Float64 = 0.0
    for k in range(len(steps)):
        var step = steps[k]
        # The presence the store has shown so far, read before changing anything.
        var p = presence_of(scene, ID)
        var mount = Mount.Animated if step.animated else Mount.Initial
        if step.kind == 0:
            if step.delay > 0.0:
                scene.insert_delayed(ID, spec(cfg.mount), mount, step.delay)
            else:
                scene.insert(ID, spec(cfg.mount), mount)
            dev.insert(cfg.mount, mount, step.delay, p)
        elif step.kind == 1:
            scene.set_transition(ID, cfg.retarget)
            dev.set_transition(cfg.retarget)
        elif step.kind == 2:
            scene.remove(ID)
            dev.remove(p)
        elif step.kind == 3:
            scene.reenter(ID)
            dev.reenter()
        elif step.kind == 4:
            scene.enter_now(ID)
            dev.enter_now()
        elif step.kind == 5:
            scene.land_waiting(ID)
            dev.land_waiting(p)
        elif step.kind == 6:
            scene.unmount(ID)
            dev.unmount()
        else:
            for _ in range(24):
                tick_frame(scene, dev, ID, scene_frame(), t, True, describe(steps))
        check_state(scene, dev, steps)


def enumerate_walk(cfg: Cfg, alphabet: List[Step], depth: Int, mut path: List[Step]) raises:
    if len(path) > 0:
        run_walk(cfg, path)
    if len(path) == depth:
        return
    for k in range(len(alphabet)):
        path.append(alphabet[k])
        enumerate_walk(cfg, alphabet, depth, path)
        _ = path.pop()


def test_walk_entrances_and_exits() raises:
    """Mounts, landings, retransitions, exits and revivals, every sequence up to five long."""
    var cfg = Cfg(blur_reveal(slow()), push_draw(slow()), slow())
    var alphabet = List[Step]()
    alphabet.append(Step(0, True))
    alphabet.append(Step(0, False))
    alphabet.append(Step(1))
    alphabet.append(Step(2))
    alphabet.append(Step(3))
    alphabet.append(Step(7))
    var path = List[Step]()
    enumerate_walk(cfg, alphabet, 5, path)


def test_walk_held_entrances() raises:
    """A held entrance, landed either way, and the paths that unmount without an exit."""
    var cfg = Cfg(blur_reveal(slow()), push_draw(slow()), slow())
    var alphabet = List[Step]()
    alphabet.append(Step(0, True, 0.05))
    alphabet.append(Step(4))
    alphabet.append(Step(5))
    alphabet.append(Step(2))
    alphabet.append(Step(6))
    alphabet.append(Step(7))
    var path = List[Step]()
    enumerate_walk(cfg, alphabet, 5, path)


def test_walk_visible_entrances_that_never_played() raises:
    """A slide that doesn't fade: removed before it shows, it leaves from its insertion look instead
    of unmounting unseen. Its retarget pivots the exit somewhere else."""
    var cfg = Cfg(slide(slow()), corner_scale(slow()), slow())
    var alphabet = List[Step]()
    alphabet.append(Step(0, True))
    alphabet.append(Step(0, False))
    alphabet.append(Step(1))
    alphabet.append(Step(2))
    alphabet.append(Step(3))
    alphabet.append(Step(7))
    var path = List[Step]()
    enumerate_walk(cfg, alphabet, 5, path)


def test_walk_instant_presence() raises:
    """Presence that lands at once, so an exit settles on the frame it starts."""
    var none = SpringPair.NONE()
    var cfg = Cfg(blur_reveal(none), push_draw(none), none)
    var alphabet = List[Step]()
    alphabet.append(Step(0, True))
    alphabet.append(Step(1))
    alphabet.append(Step(2))
    alphabet.append(Step(3))
    alphabet.append(Step(4))
    alphabet.append(Step(7))
    var path = List[Step]()
    enumerate_walk(cfg, alphabet, 5, path)


def matched_case(exit_first: Bool) raises -> Tuple[Presented, Dev]:
    """`match_geometry` onto a node that is exiting keeps the look that exit was leaving from."""
    var from_id = NodeId(30)
    var to = ID
    var transition = push_draw(slow())
    var to_frame = Rect(40.0, 20.0, 100.0, 40.0)
    var to_spec = NodeSpec(to_frame).with_transition(transition)
    var scene = Scene()
    var dev = Dev(transition, slow())
    scene.insert(from_id, NodeSpec(Rect(0.0, 0.0, 20.0, 20.0)), Mount.Initial)
    scene.insert(to, to_spec, Mount.Animated)
    dev.insert(transition, Mount.Animated, 0.0, 1.0)
    var t: Float64 = 0.0
    advance(scene, dev, to, to_frame, t, 4, True)
    if exit_first:
        scene.remove(to)
        dev.remove(presence_of(scene, to))
        advance(scene, dev, to, to_frame, t, 3, True)
    scene.match_geometry(from_id, to, LayoutAnim.from_spring_pair(slow()))
    dev.matched()
    # A screen path now places the node, so only the presence's own look is compared.
    advance(scene, dev, to, to_frame, t, 1, False)
    return (scene.presented(to).value(), dev^)


def test_matched_geometry_onto_an_exit_keeps_the_look_it_was_leaving_from() raises:
    """Dev replaced only the absent look, so the exit's presence-1 look still shows at presence 1."""
    var kept_pair = matched_case(True)
    var plain_pair = matched_case(False)
    var kept = kept_pair[0]
    var plain = plain_pair[0]
    assert_true(kept.phase == Phase.Present() and plain.phase == Phase.Present(), "both present")
    var at1 = kept_pair[1].fx_b
    assert_true(abs(at1[5]) > 1.0, "the exit's solved look keeps an offset of its own")
    # The offset is a fraction of the height it is drawn at, which the screen path is still carrying.
    var gap = (kept.rect.y - plain.rect.y) - at1[5] * kept.rect.h
    assert_true(abs(gap) <= 2.0 / 64.0, "matched offset follows the exit's look")


def test_a_child_that_started_travelling_first_lands_the_frame_after_its_parent() raises:
    """A child whose path started before its parent's is checked first, as dev's travelling list
    checked it: its arrival waits on the parent's own frame animation, so it lands the frame after."""
    var p = NodeId(10)
    var c = NodeId(11)
    var child_frame = Rect(10.0, 10.0, 50.0, 50.0)
    var parent_frame = Rect(0.0, 0.0, 400.0, 400.0)
    var s = Scene()
    s.insert(p, NodeSpec(parent_frame), Mount.Initial)
    s.insert(c, NodeSpec(child_frame).with_parent(p), Mount.Initial)
    _ = s.frame_at(0.0)
    var travel = LayoutAnim.from_spring(Spring(0.3, 0.0))
    s.launch(c, Rect(300.0, 300.0, 50.0, 50.0), travel)
    s.launch(p, Rect(100.0, 100.0, 400.0, 400.0), travel)
    # The parent keeps animating its own frame while it travels.
    s.animate(p, prop_FRAME(), Rect(20.0, 20.0, 400.0, 400.0), Anim.from_spring(Spring(2.0, 0.0)))
    var parent = -1
    var child = -1
    for k in range(1, 600):
        _ = s.frame_at(Float64(k) / 120.0)
        if parent < 0 and s.is_resting_at(p, parent_frame):
            parent = k
        if child < 0 and s.is_resting_at(c, child_frame):
            child = k
        if parent >= 0 and child >= 0:
            break
    assert_true(parent >= 0, "the parent lands")
    assert_true(child >= 0, "the child lands")
    assert_equal(child, parent + 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
