# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-runtime/src/runtime/commit/ and crates/rune-runtime-paint/src/runtime/paint/build/
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Single-frame layout and paint for a static tree of boxes and plain text leaves."""
from std.math import ceil, floor, isfinite
from rune_el.el_el import El
from rune_layout.geom import ASz, AvailableSpace
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId
from rune_layout.solver import compute_layout
from rune_paint.instance import Instance, Kind
from rune_cpu_boot.painter import paint
from raster.png import write_png_bgra
from rune_text.ltr_layout import LtrTextLayouter
from rune_core.tok import TextStyle
from app.text_atlas import TextAtlas
from rune_text_fonts.windfoil.default_fonts import load_inter

comptime RGBA = SIMD[DType.float32, 4]


@fieldwise_init
struct TextLeaf(Copyable):
    var content: String
    var style: TextStyle
    var color: RGBA


@fieldwise_init
struct BoxNode(Copyable):
    var style: LayoutStyle
    var children: List[Int]
    var fill: RGBA
    var border: RGBA
    var border_width: Float32
    var radii: RGBA


struct BoxFrame(Movable):
    var nodes: List[BoxNode]
    var text: List[Optional[TextLeaf]]
    var slots: List[SlotId]
    var store: LayoutStore
    var instances: List[Instance]
    var atlas: TextAtlas
    var pixel_width: Int
    var pixel_height: Int

    def __init__(out self):
        self.text = List[Optional[TextLeaf]]()
        self.atlas = TextAtlas()
        self.nodes = List[BoxNode]()
        self.slots = List[SlotId]()
        self.store = LayoutStore()
        self.instances = List[Instance]()
        self.pixel_width = 0
        self.pixel_height = 0

    def add_box(mut self, var box: BoxNode) raises -> Int:
        var id = len(self.nodes)
        for child in box.children:
            if child < 0 or child >= id:
                raise Error("Each child must be added before its parent")
        self.nodes.append(box^)
        self.text.append(None)
        self.slots.append(SlotId(0))
        return id

    def add_element[S: AnyType](mut self, element: El[S], node: Int = 0) raises -> Int:
        ref el = element.nodes[node]
        var children = List[Int]()
        for child in el.children:
            children.append(self.add_element(element, Int(child)))
        var id = self.add_box(BoxNode(
            el.style.copy(), children^, el.fill.premul_srgb(el.opacity),
            el.border.premul_srgb(el.opacity), el.border_width, el.radii(),
        ))
        if el.has_text:
            self.text[id] = Optional(TextLeaf(
                el.t_content.copy(), el.t_style.copy(), el.t_color.premul_srgb(el.opacity),
            ))
        return id

    def _sync(mut self, node: Int, mut seen: List[Bool], scale: Float32) raises -> SlotId:
        if seen[node]:
            raise Error("A box can appear only once in a frame")
        seen[node] = True
        var children = self.nodes[node].children.copy()
        var child_slots = List[SlotId]()
        for child in children:
            child_slots.append(self._sync(child, seen, scale))
        var mark = self.store.begin_children()
        for slot in child_slots:
            self.store.push_child(slot)
        var measure_key = UInt64(node + 1)
        if self.text[node]:
            ref leaf = self.text[node].value()
            var layouter = LtrTextLayouter(load_inter(leaf.style.weight))
            var text_layout = layouter.layout(leaf.content, leaf.style, scale)
            self.store.set_measure_size(
                measure_key, text_layout.measured_width() / scale, text_layout.height / scale,
            )
        var slot = self.store.sync_node(
            UInt64(node + 1), UInt32(node), self.nodes[node].style.copy(),
            Bool(self.text[node]), measure_key, False, mark, False,
        ).slot
        self.slots[node] = slot
        return slot

    def _emit(mut self, node: Int, parent_x: Float32, parent_y: Float32, scale: Float32) raises:
        var rect = self.store.layout(self.slots[node])
        var x = rect.x + parent_x
        var y = rect.y + parent_y
        ref box = self.nodes[node]
        if box.fill[3] > 0.0 or (box.border_width > 0.0 and box.border[3] > 0.0):
            var left = floor(x * scale + 0.5)
            var top = floor(y * scale + 0.5)
            var right = floor((x + rect.w) * scale + 0.5)
            var bottom = floor((y + rect.h) * scale + 0.5)
            if right > left and bottom > top:
                var item = Instance.zeroed()
                item.rect = RGBA(left, top, right - left, bottom - top)
                item.clip = RGBA(0, 0, Float32(self.pixel_width), Float32(self.pixel_height))
                item.radii = box.radii * scale
                item.fill = box.fill
                item.border = box.border
                item.params = RGBA(box.border_width * scale, Kind.Rect.as_f32(), 0, 0)
                self.instances.append(item)
        if self.text[node]:
            ref leaf = self.text[node].value()
            var layouter = LtrTextLayouter(load_inter(leaf.style.weight))
            var text_layout = layouter.layout(leaf.content, leaf.style, scale)
            self.atlas.emit(
                self.instances, layouter, text_layout, (x + rect.inset_l) * scale,
                (y + rect.inset_t) * scale, leaf.style.size * scale, leaf.color,
                RGBA(0, 0, Float32(self.pixel_width), Float32(self.pixel_height)),
            )
        var children = box.children.copy()
        for child in children:
            self._emit(child, x, y, scale)

    def render(
        mut self, root: Int, width: Float32, height: Float32,
        scale: Float32, clear: RGBA,
    ) raises -> List[UInt8]:
        if root < 0 or root >= len(self.nodes):
            raise Error("Invalid frame root")
        if not (width > 0 and height > 0 and scale > 0 and isfinite(width * scale) and isfinite(height * scale)):
            raise Error("Frame size and scale must be positive")
        self.pixel_width = Int(ceil(width * scale))
        self.pixel_height = Int(ceil(height * scale))
        self.store = LayoutStore()
        self.instances.clear()
        self.atlas = TextAtlas()
        var seen = List[Bool](length=len(self.nodes), fill=False)
        self.store.begin_commit()
        var slot = self._sync(root, seen, scale)
        self.store.finish_flatten()
        compute_layout(self.store, slot, ASz(AvailableSpace.definite(width), AvailableSpace.definite(height)))
        self.store.end_commit(slot)
        self._emit(root, 0, 0, scale)
        return paint(self.instances, self.pixel_width, self.pixel_height, clear, glyph_pages=self.atlas.pages)

    def write_frame(
        mut self, path: String, root: Int, width: Float32, height: Float32,
        scale: Float32, clear: RGBA,
    ) raises:
        var pixels = self.render(root, width, height, scale, clear)
        write_png_bgra(path, pixels, self.pixel_width, self.pixel_height)
