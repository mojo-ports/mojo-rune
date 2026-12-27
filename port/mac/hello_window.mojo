"""Present the Hello CPU frame in a fixed-size AppKit window."""

from std.ffi import external_call
from std.sys import argv

from rune_el.el_el import El, PressHandler
from app.hello import view
from app.mini_runtime import BoxFrame, RGBA

comptime WIDTH = 320
comptime HEIGHT = 200


def toggle(mut on: Bool):
    on = not on


@fieldwise_init
struct HitTarget(Copyable):
    var x: Float32
    var y: Float32
    var width: Float32
    var height: Float32
    var press: PressHandler[Bool]

    def contains(self, x: Float64, y: Float64) -> Bool:
        return (
            x >= Float64(self.x) and x < Float64(self.x + self.width)
            and y >= Float64(self.y) and y < Float64(self.y + self.height)
        )


def find_press(
    frame: BoxFrame, frame_id: Int, tree: El[Bool], element_id: Int,
    parent_x: Float32 = 0, parent_y: Float32 = 0,
) -> Optional[HitTarget]:
    ref node = tree.nodes[element_id]
    var rect = frame.store.layout(frame.slots[frame_id])
    var x = parent_x + rect.x
    var y = parent_y + rect.y
    if node.press:
        return Optional(HitTarget(x, y, rect.w, rect.h, node.press.value().copy()))
    ref frame_children = frame.nodes[frame_id].children
    for index in range(len(node.children)):
        var hit = find_press(frame, frame_children[index], tree, Int(node.children[index]), x, y)
        if hit:
            return hit^
    return None


def render(on: Bool) raises -> Tuple[HitTarget, List[UInt8]]:
    var tree = view(on)
    # The PNG example supplies the view, and the window binds its interaction.
    for i in range(len(tree.nodes)):
        ref node = tree.nodes[i]
        if node.key and node.key.value() == "switch":
            node.press = Optional(PressHandler[Bool](toggle))
            break

    var frame = BoxFrame()
    var root = frame.add_element(tree)
    var pixels = frame.render(root, WIDTH, HEIGHT, 1, RGBA(0))
    var hit = find_press(frame, root, tree, 0)
    if not hit:
        raise Error("Hello view has no switch press handler")
    return (hit.value().copy(), pixels^)


def redraw(on: Bool) raises -> HitTarget:
    var frame = render(on)
    ref pixels = frame[1]
    if external_call["rune_window_present", Int32](pixels.unsafe_ptr(), Int32(WIDTH), Int32(HEIGHT)) == 0:
        raise Error("Could not create the window's CPU image")
    return frame[0].copy()


def press_at(
    target: HitTarget, mut on: Bool,
    down_x: Float64, down_y: Float64, up_x: Float64, up_y: Float64,
) -> Bool:
    if not target.contains(down_x, down_y) or not target.contains(up_x, up_y):
        return False
    target.press.dispatch(on)
    return True


def dispatch_click(target: HitTarget, mut on: Bool) -> Bool:
    var down_x = external_call["rune_window_click_coordinate", Float64](Int32(0))
    var down_y = external_call["rune_window_click_coordinate", Float64](Int32(1))
    var up_x = external_call["rune_window_click_coordinate", Float64](Int32(2))
    var up_y = external_call["rune_window_click_coordinate", Float64](Int32(3))
    return press_at(target, on, down_x, down_y, up_x, up_y)


def check_ignored_click(target: HitTarget, mut on: Bool, start_on_switch: Bool) raises:
    var x = Float64(target.x) + Float64(target.width) / 2
    var y = Float64(target.y) + Float64(target.height) / 2
    external_call["rune_window_send_test_click", NoneType](
        x if start_on_switch else 4.0, y if start_on_switch else 4.0,
        4.0, 4.0,
    )
    if external_call["rune_window_next_click", Int32](Float64(2)) != 1:
        raise Error("AppKit did not deliver the click outside the switch")
    if dispatch_click(target, on) or on:
        raise Error("A click ending outside the switch changed its state")


def smoke_test(mut on: Bool, var target: HitTarget) raises:
    if external_call["rune_window_visible", Int32]() != 1:
        raise Error("The Hello window is not visible")
    var off_image = external_call["rune_window_image_hash", UInt64]()
    if off_image == 0:
        raise Error("The Hello window has no image")

    check_ignored_click(target, on, False)
    check_ignored_click(target, on, True)
    if external_call["rune_window_image_hash", UInt64]() != off_image:
        raise Error("A click outside the switch changed the image")

    var worst_ms = Float64(0)
    for index in range(20):
        var x = Float64(target.x) + Float64(target.width) / 2
        var y = Float64(target.y) + Float64(target.height) / 2
        external_call["rune_window_send_test_click", NoneType](x, y, x, y)
        if external_call["rune_window_next_click", Int32](Float64(2)) != 1:
            raise Error("AppKit did not deliver the switch click")
        var start = external_call["rune_window_now", Float64]()
        if not dispatch_click(target, on) or on != (index % 2 == 0):
            raise Error("Click did not toggle the switch")
        target = redraw(on)
        var ms = (external_call["rune_window_now", Float64]() - start) * 1000
        worst_ms = max(worst_ms, ms)
        var image = external_call["rune_window_image_hash", UInt64]()
        if image == 0 or ((image == off_image) == on):
            raise Error("Layer image did not follow switch state")

    print("320x200 CPU click-to-layer redraw, 20 toggles, worst ms =", worst_ms)
    if worst_ms >= 16:
        raise Error("A redraw took at least 16 ms")


def cpu_test() raises:
    var on = False
    var initial = render(on)
    var target = initial[0].copy()
    var x = Float64(target.x) + Float64(target.width) / 2
    var y = Float64(target.y) + Float64(target.height) / 2
    if press_at(target, on, 4, 4, 4, 4) or press_at(target, on, x, y, 4, 4) or on:
        raise Error("A click ending outside the switch changed its state")

    var worst_ms = Float64(0)
    for index in range(20):
        var start = external_call["rune_window_now", Float64]()
        if not press_at(target, on, x, y, x, y) or on != (index % 2 == 0):
            raise Error("Click did not toggle the switch")
        var updated = render(on)
        var ms = (external_call["rune_window_now", Float64]() - start) * 1000
        worst_ms = max(worst_ms, ms)
        target = updated[0].copy()
        ref pixels = updated[1]
        ref original = initial[1]
        if len(pixels) != WIDTH * HEIGHT * 4 or ((pixels == original) == on):
            raise Error("CPU image did not follow switch state")

    print("320x200 hit test and CPU redraw, 20 toggles, worst ms =", worst_ms)
    if worst_ms >= 16:
        raise Error("A redraw took at least 16 ms")


def main() raises:
    var args = argv()
    if len(args) == 2 and args[1] == "--test-cpu":
        cpu_test()
        return
    if len(args) != 1 and (len(args) != 2 or args[1] != "--self-test"):
        raise Error("Usage: hello-window [--self-test|--test-cpu]")
    if external_call["rune_window_open", Int32](Int32(WIDTH), Int32(HEIGHT)) != 1:
        raise Error("Could not start AppKit")
    try:
        var on = False
        var target = redraw(on)
        external_call["rune_window_show", NoneType]()
        if len(args) == 2:
            smoke_test(on, target^)
        else:
            while external_call["rune_window_next_click", Int32](Float64(0)) == 1:
                if dispatch_click(target, on):
                    target = redraw(on)
    finally:
        external_call["rune_window_close", NoneType]()
