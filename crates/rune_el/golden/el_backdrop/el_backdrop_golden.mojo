# Golden for crates/rune_el/el/backdrop.mojo, enter_delay.mojo, growth.mojo, direction.mojo: prints the same lines as main.rs.
from std.math import inf, nan

from rune_core.color import Color
from rune_el.el.backdrop import BackdropBlur, backdrop_blur
from rune_el.el.direction import Pin, dir, effect_of, mirror_side, mirror_visual, pin_of, step, unmirrored
from rune_el.el.enter_delay import enter_delay, exit_delay
from rune_el.el.growth import adaptive_stream, fold_feather, fold_glide
from rune_el.el_el import El, ElShadow, col, el, text
from rune_motion.spring import Spring
from rune_text_types.tt_direction import Direction, Flow
from rune_el.shared_types_86_1 import Side


struct State:
    var n: Int

    def __init__(out self):
        self.n = 0


def fl(f: Flow) -> String:
    if f == Flow.Rtl:
        return "rtl"
    return "ltr"


def ef(f: Flow) -> String:
    if effect_of(f) == effect_of(Flow.Rtl):
        return "mirror"
    return "keep"


def tenths(v: Float32) -> Int:
    return Int(v * 10.0)


def millis(v: Float32) -> Int:
    return Int(v * 1000.0)


def sigma_line(name: String, v: Float32) raises:
    var e = backdrop_blur(col[State](), BackdropBlur(v).saturate(1.8))
    var kept = 1 if e.nodes[0].cold.rare.backdrop_color_matrix else 0
    print("blur", name, "->", tenths(e.nodes[0].cold.rare.backdrop_blur), "matrix", kept)


def delay_line(name: String, v: Float32) raises:
    var e = enter_delay(col[State](), v)
    var x = exit_delay(col[State](), v)
    print("delay", name, "->", millis(e.nodes[0].cold.rare.enter_delay), millis(x.nodes[0].cold.rare.exit_delay))


def adaptive_line(name: String, v: Float32) raises:
    var e = adaptive_stream(col[State](), v)
    print("adaptive", name, "->", tenths(e.nodes[0].cold.rare.adaptive_stream.value()))


def feather_line(name: String, v: Float32) raises:
    var e = fold_feather(fold_glide(col[State](), Spring.NONE()), v)
    print("feather", name, "->", tenths(e.nodes[0].cold.rare.fold_feather.value()))


def main() raises:
    sigma_line("-1", -1.0)
    sigma_line("0", 0.0)
    sigma_line("2.5", 2.5)
    sigma_line("nan", nan[DType.float32]())
    sigma_line("inf", inf[DType.float32]())
    sigma_line("8", 8.0)
    delay_line("-0.5", -0.5)
    delay_line("0.25", 0.25)
    delay_line("nan", nan[DType.float32]())
    delay_line("inf", inf[DType.float32]())
    adaptive_line("-3", -3.0)
    adaptive_line("4.5", 4.5)
    adaptive_line("nan", nan[DType.float32]())
    feather_line("-2", -2.0)
    feather_line("3.5", 3.5)
    feather_line("nan", nan[DType.float32]())

    # Direction tree, preorder: 0 col (no dir); 1 A rtl; 2 B (no dir, child of A); 3 C auto latin; 4 D auto digits;
    # 5 E auto hebrew; 6 F auto (digits, then child 7 "1" and child 8 hebrew); 9 G ltr with child 10 hebrew.
    var f_node = dir(el[State](), Direction.Auto).child(text[State]("1")).child(text[State]("\u05e9\u05dc\u05d5\u05dd"))
    var a_node = dir(el[State](), Direction.Rtl).child(el[State]())
    a_node = a_node^.child(dir(text[State]("abc"), Direction.Auto))
    a_node = a_node^.child(dir(text[State]("123"), Direction.Auto))
    a_node = a_node^.child(dir(text[State]("\u05e9\u05dc\u05d5\u05dd"), Direction.Auto))
    a_node = a_node^.child(f_node^)
    a_node = a_node^.child(dir(el[State]().child(text[State]("\u05e9\u05dc\u05d5\u05dd")), Direction.Ltr))
    var root = col[State]().child(a_node^)
    var n = len(root.nodes)
    var flows = List[Flow]()
    for _ in range(n):
        flows.append(Flow.Ltr)
    flows[0] = step(root, 0, Flow.Ltr)
    for i in range(n):
        for k in range(len(root.nodes[i].children)):
            var c = Int(root.nodes[i].children[k])
            flows[c] = step(root, c, flows[i])
    for i in range(n):
        print("dir", i, fl(flows[i]), ef(flows[i]))

    var u = unmirrored(el[State]())
    var pin = pin_of(u, 0)
    print("pin", "physical" if pin == Pin.Physical else "flowing", "flowing", "root" if pin_of(root, 0) == Pin.Flowing else "bad")
    var s = mirror_side(Side.Left)
    print("side", "right" if s == Side.Right else "other", "top" if mirror_side(Side.Top) == Side.Top else "other")

    # Visual mirror: corners [tl, tr, br, bl] swap left and right; border sides [t, r, b, l] swap r and l;
    # a shadow's x negates unless the node is unmirrored.
    var v = el[State]().corners(SIMD[DType.float32, 4](1.0, 2.0, 3.0, 4.0)).border_sides(
        SIMD[DType.float32, 4](1.0, 2.0, 3.0, 4.0), Color.WHITE()
    ).box_shadow(ElShadow(3.5, 0.0, 0.0, 0.0, Color.BLACK(), False))
    mirror_visual(v.nodes[0], Pin.Flowing)
    print("visual", v.nodes[0].corners[0], v.nodes[0].corners[1], v.nodes[0].corners[2], v.nodes[0].corners[3])
    print("sides", v.nodes[0].border_sides[0], v.nodes[0].border_sides[1], v.nodes[0].border_sides[2], v.nodes[0].border_sides[3])
    print("shadow", v.nodes[0].shadows[0].x)
    var w = el[State]().box_shadow(ElShadow(3.5, 0.0, 0.0, 0.0, Color.BLACK(), False))
    mirror_visual(w.nodes[0], Pin.Physical)
    print("shadow physical", w.nodes[0].shadows[0].x)
