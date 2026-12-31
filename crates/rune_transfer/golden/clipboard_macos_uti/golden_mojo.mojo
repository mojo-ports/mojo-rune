# Mojo side of the macOS UTI and drag-value golden. golden_rust.rs prints the same labels;
# outputs are byte-hex encoded so native UTI strings and PNG bytes compare exactly.
from rune_core.color import Color
from rune_core.keys import Mods
from rune_transfer.clipboard.macos.uti import custom_format_to_uti, uti_to_mime
from rune_transfer.drag_out.macos.uti import ext_to_uti, mime_to_uti
from rune_transfer.drag_out.drag_image import DragImage, Rect
from rune_transfer.drag_out.mod import (
    DRAG_THRESHOLD,
    MAX_CUSTOM_DATA_BYTES,
    MAX_CUSTOM_DATA_ENTRIES,
    DragItem,
    DragOutcome,
    DragOutStart,
    past_threshold,
    picture,
    supported,
    supported_overlay,
    supported_overlay_backing,
)
from rune_transfer.drag_out.operation import DragOperation, DragOperations
from rune_transfer.drag_out.png_enc import encode_png, encode_png_stored


def _hex8(v: UInt32) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    var i = 7
    while i >= 0:
        var nib = Int((v >> UInt32(i * 4)) & 0xF)
        out += digits[byte=nib]
        i -= 1
    return out


def _hex_bytes(bytes: List[UInt8]) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    for b in bytes:
        out += digits[byte=Int(b >> 4)]
        out += digits[byte=Int(b & 0x0F)]
    return out


def _line(label: String, value: String):
    var bytes = List[UInt8]()
    bytes.extend(value.as_bytes())
    print(label + "=" + _hex_bytes(bytes))


def _bytes_line(label: String, value: List[UInt8]):
    print(label + "=" + _hex_bytes(value))


def _optional_line(label: String, value: Optional[String]):
    if value:
        _line(label, value.value())
    else:
        print(label + "=NONE")


def _bool(value: Bool) -> String:
    return "true" if value else "false"


def _bits(label: String, value: Float32):
    print(label + "=" + _hex8(value.to_bits[ DType.uint32 ]()))


def _op_name(op: DragOperation) -> String:
    match op:
        case DragOperation.Copy:
            return "copy"
        case DragOperation.Move:
            return "move"
        case DragOperation.Link:
            return "link"
        case DragOperation.Ask:
            return "ask"


def _mods(shift: Bool = False, ctrl: Bool = False, alt: Bool = False) -> Mods:
    var m = Mods()
    m.shift = shift
    m.ctrl = ctrl
    m.alt = alt
    return m


def main() raises:
    _optional_line("uti_custom_mime_normalized", custom_format_to_uti(" Application/X-Rune; charset=UTF-8 "))
    _optional_line("uti_custom_reverse_dns_trimmed", custom_format_to_uti(" com.example.rune "))
    _optional_line("uti_custom_invalid", custom_format_to_uti("bad type/x"))
    _optional_line("uti_custom_png", custom_format_to_uti("image/png"))
    _optional_line("uti_custom_unknown", custom_format_to_uti("application/x-rune"))
    _line("uti_reverse_png", uti_to_mime("public.png"))
    _optional_line("drag_mime_png", mime_to_uti("image/png"))
    _optional_line("drag_ext_png", ext_to_uti("png"))
    _optional_line("drag_mime_unknown", mime_to_uti("application/x-rune"))

    print(
        "constants=" + _hex8(DRAG_THRESHOLD.to_bits[DType.uint32]()) + ","
        + String(MAX_CUSTOM_DATA_BYTES) + "," + String(MAX_CUSTOM_DATA_ENTRIES)
    )
    print(
        "support=" + _bool(supported(False)) + "," + _bool(supported_overlay()) + ","
        + _bool(supported_overlay_backing(False, False, False))
    )
    print(
        "support_reject=" + _bool(supported_overlay_backing(False, True, False)) + ","
        + _bool(supported_overlay_backing(False, False, True))
    )
    var threshold_start: Tuple[Float32, Float32] = (0.0, 0.0)
    var threshold_current: Tuple[Float32, Float32] = (3.0, 3.0)
    print("threshold=" + _bool(past_threshold(threshold_start, threshold_current, DRAG_THRESHOLD)))

    var allowed = DragOperations.from_operation(DragOperation.Copy).with_op(DragOperation.Move).with_op(DragOperation.Link)
    var no_mods = allowed.resolve(_mods()).value()
    var shift = allowed.resolve(_mods(shift=True)).value()
    var ctrl = allowed.resolve(_mods(ctrl=True)).value()
    var alt = allowed.resolve(_mods(alt=True)).value()
    var ctrl_shift = allowed.resolve(_mods(ctrl=True, shift=True)).value()
    _line("resolve_none", _op_name(no_mods))
    _line("resolve_shift", _op_name(shift))
    _line("resolve_ctrl", _op_name(ctrl))
    _line("resolve_alt", _op_name(alt))
    _line("resolve_ctrl_shift", _op_name(ctrl_shift))
    var ops = allowed.union(DragOperations.ask()).intersection(DragOperations.all())
    print("ops_bits=" + _bool(ops.contains(DragOperation.Link)))

    var rgba: List[UInt8] = [255, 0, 0, 255, 0, 0, 0, 0, 255, 255, 255, 128]
    _bytes_line("png_codec", encode_png(3, 1, rgba).value())
    var stored_rgba: List[UInt8] = [1, 2, 3, 4]
    _bytes_line("png_stored", encode_png_stored(1, 1, stored_rgba).value())
    var image = DragImage.from_rgba(3, 1, rgba).value().copy().size(3.0, 1.0).over_element()
    var bounds: Rect = (0.0, 0.0, 20.0, 10.0)
    var press: Tuple[Float32, Float32] = (4.0, 7.0)
    var natural: Tuple[Float32, Float32] = (3.0, 1.0)
    var frame = image.frame(bounds, press, natural)
    _bits("frame_element_0", frame[0])
    _bits("frame_element_1", frame[1])
    _bits("frame_element_2", frame[2])
    _bits("frame_element_3", frame[3])
    var hot = DragImage.from_rgba(3, 1, rgba).value().copy().hotspot(1.0, 0.5)
    frame = hot.frame(bounds, press, natural)
    _bits("frame_hotspot_0", frame[0])
    _bits("frame_hotspot_1", frame[1])
    _bits("frame_hotspot_2", frame[2])
    _bits("frame_hotspot_3", frame[3])
    var at = DragImage.from_rgba(1, 1, [0, 0, 0, 0]).value().copy().at_origin(8.0, 9.0)
    var empty_rect: Rect = (0.0, 0.0, 0.0, 0.0)
    var alignment_bounds: Rect = (1.0, 2.0, 4.0, 5.0)
    var alignment_press: Tuple[Float32, Float32] = (20.0, 20.0)
    at.align_snapshot_to_bounds(empty_rect, alignment_bounds, alignment_press)
    var zero_natural: Tuple[Float32, Float32] = (1.0, 1.0)
    frame = at.frame(empty_rect, alignment_press, zero_natural)
    _bits("frame_aligned_0", frame[0])
    _bits("frame_aligned_1", frame[1])
    _bits("frame_aligned_2", frame[2])
    _bits("frame_aligned_3", frame[3])

    # Generated geometry inputs cover all placement modes, size paths, and snapshot alignment.
    # Integer-derived values keep the Rust and Mojo f32 inputs identical.
    for i in range(1024):
        var x = Float32((i * 37 % 401) - 200) / Float32(4)
        var y = Float32((i * 61 % 503) - 251) / Float32(4)
        var w = Float32((i * 53 % 301) - 150) / Float32(4)
        var h = Float32((i * 79 % 281) - 140) / Float32(4)
        var generated_bounds: Rect = (x, y, w, h)
        var generated_press: Tuple[Float32, Float32] = (
            Float32((i * 43 % 271) - 135) / Float32(4),
            Float32((i * 31 % 241) - 120) / Float32(4),
        )
        var generated_natural: Tuple[Float32, Float32] = (
            Float32(i * 17 % 47 + 1) / Float32(4),
            Float32(i * 29 % 43 + 1) / Float32(4),
        )
        var explicit: Tuple[Float32, Float32] = (
            Float32(i * 23 % 71) / Float32(4),
            Float32(i * 41 % 67) / Float32(4),
        )
        var generated = DragImage(List[UInt8]())
        var mode = i % 6
        if mode == 1:
            generated = generated^.size(explicit[0], explicit[1])
        elif mode == 2:
            generated = generated^.over_element()
        elif mode == 3:
            generated = generated^.size(explicit[0], explicit[1]).over_element()
        elif mode == 4:
            generated = generated^.hotspot(explicit[0], explicit[1])
        elif mode == 5:
            var align_rect: Rect = (0.0, 0.0, 10.0, 10.0)
            var align_bounds: Rect = align_rect
            if i % 2 == 0:
                align_bounds = (1.0, 0.0, 10.0, 10.0)
            var align_press: Tuple[Float32, Float32] = (5.0, 5.0)
            if i % 3 == 0:
                align_press = (20.0, 20.0)
            generated = generated^.at_origin(explicit[0], explicit[1])
            generated.align_snapshot_to_bounds(align_rect, align_bounds, align_press)
        var generated_frame = generated.frame(generated_bounds, generated_press, generated_natural)
        print(
            "frame_gen_" + String(i) + "=" + _hex8(generated_frame[0].to_bits[DType.uint32]()) + ","
            + _hex8(generated_frame[1].to_bits[DType.uint32]()) + ","
            + _hex8(generated_frame[2].to_bits[DType.uint32]()) + ","
            + _hex8(generated_frame[3].to_bits[DType.uint32]())
        )

    var flat_opt = image.over(Color(0.0, 0.0, 1.0, 1.0))
    var flat = flat_opt.take()
    _bytes_line("image_over", flat.png)

    var custom: List[UInt8] = [1, 2, 3]
    var replacement: List[UInt8] = [4, 5]
    var item = (
        DragItem.new()
        .file("/tmp/example.txt")
        .text("hello")
        .url_with_title("https://example.com/a", "Example")
        .data("application/x-rune", custom^)
        .data("application/x-rune", replacement^)
        .allow(DragOperation.Move)
        .within_app()
    )
    print("item_empty=" + _bool(item.is_empty()))
    _line("item_path", item.paths()[0])
    _line("item_text", item.plain_text().value())
    _line("item_url", item.url_str().value())
    _line("item_title", item.url_title().value())
    _bytes_line("item_custom", item.data_for("application/x-rune").value())
    print(
        "item_ops=" + _bool(item.offers(DragOperation.Copy)) + ","
        + _bool(item.offers(DragOperation.Move))
    )
    print("item_within=" + _bool(item.drops_within_app()))
    var start_rect: Rect = (1.0, 2.0, 3.0, 4.0)
    var start_bounds: Rect = (0.0, 0.0, 5.0, 6.0)
    var start_press: Tuple[Float32, Float32] = (2.0, 3.0)
    var start = DragOutStart(
        "row",
        item.copy(),
        start_rect,
        start_bounds,
        start_press,
    )
    _line("start_path", start.path)
    print("outcome_cancelled=" + _bool(DragOutcome.Cancelled == DragOutcome.Cancelled))

    var fallback = DragImage([1, 2, 3])
    var fallback_opt = picture(DragItem.new().opaque(Color.WHITE()), Optional[DragImage](fallback.copy()))
    var fallback_picture = fallback_opt.take()
    _bytes_line("picture_decode_fallback", fallback_picture.png)
