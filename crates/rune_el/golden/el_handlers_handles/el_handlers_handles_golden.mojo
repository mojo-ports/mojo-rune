# Golden for crates/rune_el/el/help.mojo and crates/rune_el/el/handlers/handles.mojo: prints the same
# trace as main.rs.
from rune_core.keys import Key, KeyEvent
from rune_el.el.help import TextHelp, help_words
from rune_el.el.handlers.handles import BoolHandler, DragHandler, KeyHandler, StepHandler, TxHandler, ValueHandler
from rune_el.el.tx import Tx
from rune_el.shared_types_86_50 import Drag, Phase, PointerTelemetry, SwipeEdge
from rune_el.states import StateAccess
from rune_core.keys import Mods


@fieldwise_init
struct Counter(Copyable, Movable):
    var n: Int
    var last_bool: Bool
    var last_step: Int32
    var last_value: Float64


def show(s: String) -> String:
    return s.replace("\n", "\\n").replace("\x1f", "<K>").replace("\x1e", "<R>")


def bump(mut c: Counter, mut tx: Tx):
    c.n += 1


def set_bool(mut c: Counter, v: Bool, mut tx: Tx):
    c.last_bool = v


def set_step(mut c: Counter, d: Int32, mut tx: Tx):
    c.last_step = d


def set_value(mut c: Counter, v: Float64, mut tx: Tx):
    c.last_value = v


def consume_key(mut c: Counter, ev: KeyEvent, mut tx: Tx) -> Bool:
    return True


def touch_drag(mut c: Counter, mut d: Drag, mut tx: Tx):
    d.data = 7.0


def noop_any(mut tx: Tx):
    pass


def make_drag() -> Drag:
    return Drag(
        Phase.Down, 1.0, 2.0, 30.0, 40.0, 1.0, 2.0, 0.0, 0.0, 0.0,
        SIMD[DType.float32, 2](0.0, 0.0), SIMD[DType.float32, 4](0.0, 0.0, 0.0, 0.0),
        UInt32(1), False, False, False, False, SIMD[DType.float32, 2](0.0, 0.0),
        Optional[SIMD[DType.int32, 2]](), Optional[SwipeEdge](), Mods(),
        SIMD[DType.float32, 2](0.0, 0.0), Float64(0.0), UInt64(0), PointerTelemetry.mouse(),
    )


def b2s(v: Bool) -> String:
    if v:
        return "true"
    return "false"


def opt_f(v: Optional[Float64]) -> String:
    if v:
        return "Some(" + String(v.value()) + ")"
    return "None"


def main() raises:
    var zero = 0.0
    var words = List[String]()
    words.append("")
    words.append("abc")
    words.append("a\x1fb")
    words.append("a\x1f\x1fb")
    words.append("\x1fk1\x1fk2")
    words.append("row1\x1eK\x1fx\x1eR3")
    words.append("\x1e")
    words.append("x\x1e")
    words.append("\x1f")
    words.append("a\x1fb\x1fc")
    for w in words:
        print("words", '"' + show(w) + '"', "->", '"' + show(help_words(w)) + '"')

    var tip = TextHelp(2, 5, "tip")
    print("tip", tip.start, tip.end, tip.text(), "none")
    var neg = TextHelp(0, 0, "").with_delay(-1.0)
    print("neg", neg.start, neg.end, opt_f(neg.hover_delay()))
    var fifteen = TextHelp(1, 4, "x").with_delay(0.15)
    print("fifteen", fifteen.start, fifteen.end, opt_f(fifteen.hover_delay()))
    var inf = TextHelp(1, 4, "x").with_delay(1.0 / zero)
    print("inf", opt_f(inf.hover_delay()))
    var nan = TextHelp(1, 4, "x").with_delay(zero / zero)
    print("nan", opt_f(nan.hover_delay()))

    var st = Counter(0, False, 0, 0.0)
    var tx = Tx()
    var h = TxHandler.new[Counter](bump)
    h.call(StateAccess(Pointer[Counter, MutAnyOrigin](to=st)), tx)
    print("tx_new n=" + String(st.n))
    var ha = TxHandler.any(noop_any)
    ha.call(StateAccess(Pointer[Counter, MutAnyOrigin](to=st)), tx)
    print("tx_any n=" + String(st.n))
    var hb = BoolHandler.new[Counter](set_bool)
    hb.call(StateAccess(Pointer[Counter, MutAnyOrigin](to=st)), True, tx)
    print("bool last=" + b2s(st.last_bool))
    var hs = StepHandler.new[Counter](set_step)
    hs.call(StateAccess(Pointer[Counter, MutAnyOrigin](to=st)), Int32(-3), tx)
    print("step last=" + String(st.last_step))
    var hv = ValueHandler.new[Counter](set_value)
    hv.call(StateAccess(Pointer[Counter, MutAnyOrigin](to=st)), 2.5, tx)
    print("value last=" + String(st.last_value))
    var hk = KeyHandler.new[Counter](consume_key)
    var ev = KeyEvent.from_key(Key.Text("x"))
    var consumed = hk.call(StateAccess(Pointer[Counter, MutAnyOrigin](to=st)), ev, tx)
    print("key consumed=" + b2s(consumed) + " text=x")
    var hd = DragHandler.new[Counter](touch_drag)
    var d = make_drag()
    d.data = 1.0
    hd.call(StateAccess(Pointer[Counter, MutAnyOrigin](to=st)), d, tx)
    print("drag data=" + String(d.data))
