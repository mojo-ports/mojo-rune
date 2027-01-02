# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/flat_core/mod.rs (AppSpec only)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`AppSpec[S]` of the flat-core runtime: the literal an app fills in to start one window.

Deviations: `Cow<'static, str>` is `String`; the optional callbacks are `Optional` thin function pointers; `scenes`
is a list of `(name, def(mut S) thin)`. `fonts` is a list of byte lists. The `run` entry point (window loop) is not
ported: it needs `rune_window` applications and `FlatGpu`. The full runtime's `AppSpec` (rune-host, with `Cx` of
rune_el) is not ported: it needs `Cx`, `Tx` of steps 86.4 and 123."""
from rune_core.keys import KeyEvent
from rune_core.lazy.mod import Waker

from rune.flat_core.el import Cx, El, Tx

comptime ViewFn[S: AnyType] = def(S, mut Cx[S]) thin -> El[S]
comptime InitFn[S: AnyType] = def() thin -> S
comptime SetupFn[S: AnyType] = def(mut S, Waker) thin -> None
comptime PollFn[S: AnyType] = def(mut S, Float64, mut Tx) thin -> Bool
comptime KeyFn[S: AnyType] = def(mut S, KeyEvent, mut Tx) thin -> Bool
comptime SceneFn[S: AnyType] = def(mut S) thin -> None


struct Scene[S: AnyType](Copyable):
    var name: String
    var apply: SceneFn[Self.S]

    def __init__(out self, name: String, apply: SceneFn[Self.S]):
        self.name = name
        self.apply = apply


struct AppSpec[S: AnyType](Movable):
    var title: String
    var size: Tuple[Float32, Float32]
    var min_size: Optional[Tuple[Float32, Float32]]
    var init: InitFn[Self.S]
    var view: ViewFn[Self.S]
    var scenes: List[Scene[Self.S]]
    var fonts: List[List[UInt8]]
    var families: Tuple[String, String]
    var setup: Optional[SetupFn[Self.S]]
    var poll: Optional[PollFn[Self.S]]
    var on_key: Optional[KeyFn[Self.S]]

    def __init__(
        out self,
        title: String,
        size: Tuple[Float32, Float32],
        init: InitFn[Self.S],
        view: ViewFn[Self.S],
    ):
        """`AppSpec::new`: the required parts; everything else at its default."""
        self.title = title
        self.size = size
        self.min_size = None
        self.init = init
        self.view = view
        self.scenes = List[Scene[Self.S]]()
        self.fonts = List[List[UInt8]]()
        self.families = (String("Inter"), String("ui-monospace"))
        self.setup = None
        self.poll = None
        self.on_key = None
