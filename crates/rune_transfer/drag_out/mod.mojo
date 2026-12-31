# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Dragging data out of a window into other apps: the pure parts of the OS drag source.

Ported here: the threshold and capacity constants, `past_threshold`, the platform support
predicates (specialised to macOS, the only target Mojo 1.3 builds here), `DragItem`, drag outcomes,
start payloads, and the image selection helper.

DragItem promise builders use the shared PromisedFile state from step 123.3. Its on_image callback
(upstream Arc<dyn Fn(&DragImage) + Send + Sync>) is stored as an RcDynFn1, which shares one boxed
closure the way Arc does. The OS session itself (NSDraggingSource, OLE, Wayland, XDND) needs FFI
and threads and is not ported.
DragImage.over is implemented for the PNG formats supported by rune_codecs; ICC-managed and
interlaced PNGs remain unsupported. The DragEnds Rc<RefCell<...>> alias is deferred because this
runtime layer has no shared mutable cell equivalent.
Deviation: builder methods take and return `DragItem` by value (`var self` ... `-> DragItem`),
and the fields are `_`-prefixed because Mojo does not allow a field and a method of one name.
"""

from rune_core.color import Color
from rune_port_rt.dyn_fn import DynFn0, DynFn1, RcDynFn1
from rune_transfer.clipboard.uri_list import sanitize_url, sanitize_url_title
from rune_transfer.drag_out.drag_image import DragImage
from rune_transfer.drag_out.operation import DragOperation, DragOperations
from rune_transfer.drag_out.png_enc import encode_png
from rune_transfer.drag_out.promise.mod import BytesResult, IoResult, PromisedFile

comptime DRAG_THRESHOLD: Float32 = 4.0  # AppKit views commonly use 4 points
comptime MAX_CUSTOM_DATA_BYTES: Int = 32 * 1024 * 1024  # matches clipboard::MAX_IMAGE_BYTES
comptime MAX_CUSTOM_DATA_ENTRIES: Int = 64


enum DragOutcome(Copyable, ImplicitlyCopyable, Equatable):
    """How a drag out of the window ended."""
    case Copied
    case Moved
    case Linked
    case NotAccepted
    case Escaped
    case Cancelled


def past_threshold(
    start: Tuple[Float32, Float32], current: Tuple[Float32, Float32], threshold: Float32
) -> Bool:
    """Whether a pointer that went down at `from` and is now at `to` has travelled past
    `threshold` points (straight-line distance)."""
    var dx = current[0] - start[0]
    var dy = current[1] - start[1]
    return dx * dx + dy * dy > threshold * threshold


def supported(wayland: Bool) -> Bool:
    """Whether a host window on this platform starts OS drag sessions. macOS: always."""
    return True


def supported_overlay() -> Bool:
    """Whether a native overlay starts OS drag sessions. macOS panels: always."""
    return True


def supported_overlay_backing(wayland_layer: Bool, xwayland: Bool, wayland_toplevel: Bool) -> Bool:
    """XWayland and Wayland toplevel overlays ignore `drag_out`; macOS overlays do not."""
    if xwayland or wayland_toplevel:
        return False
    return True


def valid_mime(mime: String) -> Bool:
    """Non-empty, at most 255 bytes, printable ASCII (0x20..=0x7E), no leading or trailing space."""
    var bytes = mime.as_bytes()
    if len(bytes) == 0 or len(bytes) > 255:
        return False
    if bytes[0] == 32 or bytes[len(bytes) - 1] == 32:
        return False
    for b in bytes:
        if b < 0x20 or b > 0x7E:
            return False
    return True


struct DragItem(Copyable, Movable):
    """What a drag carries: files, PNG image data, text, a URL, custom MIME entries, the picture
    under the pointer, the offered operations, and the `on_image` callback."""

    var _files: List[String]
    var _promises: List[PromisedFile]
    var _png: Optional[List[UInt8]]
    var _text: Optional[String]
    var _url: Optional[String]
    var _url_title: Optional[String]
    var _custom_mimes: List[String]
    var _custom_bytes: List[List[UInt8]]
    var _image: Optional[DragImage]
    var _operations: UInt8
    var _backing: Optional[Color]
    var _within_app: Bool
    var _on_image: Optional[RcDynFn1[DragImage, NoneType]]

    def __init__(out self):
        self._files = List[String]()
        self._promises = List[PromisedFile]()
        self._png = None
        self._text = None
        self._url = None
        self._url_title = None
        self._custom_mimes = List[String]()
        self._custom_bytes = List[List[UInt8]]()
        self._image = None
        self._operations = DragOperations.from_operation(DragOperation.Copy).bits
        self._backing = None
        self._within_app = False
        self._on_image = None

    @staticmethod
    def new() -> DragItem:
        return DragItem()

    def file(var self, path: String) -> DragItem:
        """Add a file (or folder or app bundle) by path; repeat for several."""
        self._files.append(path)
        return self^

    def promise[F: def(String) -> IoResult](
        var self, name: String, var write: F
    ) -> DragItem:
        """Adds a promised file. The writer runs once after a drop is accepted."""
        var writer = DynFn1[String, IoResult](write^)
        self._promises.append(PromisedFile.new(name, writer^))
        return self^

    def promise_bytes[F: def() -> BytesResult](
        var self, name: String, var produce: F
    ) -> DragItem:
        """Adds a promised file produced lazily as bytes after a drop is accepted."""
        var producer = DynFn0[BytesResult](produce^)
        self._promises.append(PromisedFile.bytes(name, producer^))
        return self^

    def promised_file(var self, var file: PromisedFile) -> DragItem:
        """Adds an existing promised file with optional MIME and size hints."""
        self._promises.append(file^)
        return self^

    def png(var self, var bytes: List[UInt8]) -> DragItem:
        """PNG-encoded image data, for targets that take an image rather than a file."""
        self._png = bytes^
        return self^

    def rgba(var self, width: Int, height: Int, pixels: List[UInt8]) -> DragItem:
        """Straight-alpha sRGB RGBA8 pixels, encoded as PNG. Ignored if the sizes disagree."""
        var encoded = encode_png(width, height, pixels)
        if encoded:
            self._png = encoded.value().copy()
        return self^

    def text(var self, text: String) -> DragItem:
        """Plain text. Without it, a file's path or `url` is offered as text."""
        self._text = text
        return self^

    def url(var self, url: String) -> DragItem:
        """A non-file URL in the platform's link format. Invalid, local `file://` and script
        URLs are ignored."""
        var clean = sanitize_url(url)
        if clean:
            self._url = clean.value()
            self._url_title = None
        return self^

    def url_with_title(var self, url: String, title: String) -> DragItem:
        """Like `url`, with an optional display title."""
        var clean = sanitize_url(url)
        if clean:
            self._url = clean.value()
            self._url_title = sanitize_url_title(title)
        return self^

    def data(var self, mime: String, var bytes: List[UInt8]) -> DragItem:
        """Raw bytes under a custom MIME type, kept in insertion order. A repeated MIME type
        replaces its bytes in place. Invalid MIME strings and entries over the count or byte caps
        are ignored."""
        if not valid_mime(mime):
            return self^
        var total = 0
        for b in self._custom_bytes:
            total += len(b)
        for i in range(len(self._custom_mimes)):
            if self._custom_mimes[i] == mime:
                var base = total - len(self._custom_bytes[i])
                if len(bytes) <= MAX_CUSTOM_DATA_BYTES - base:
                    self._custom_bytes[i] = bytes^
                return self^
        if len(self._custom_mimes) >= MAX_CUSTOM_DATA_ENTRIES:
            return self^
        if len(bytes) <= MAX_CUSTOM_DATA_BYTES - total:
            self._custom_mimes.append(mime)
            self._custom_bytes.append(bytes^)
        return self^

    def image(var self, var image: DragImage) -> DragItem:
        """The picture under the pointer. Defaults to a snapshot of the element."""
        self._image = image^
        return self^

    def on_image[F: def(DragImage) -> None](var self, var f: F) -> DragItem:
        """Runs `f` once as the session starts, with the picture the drag shows (the item's own
        `image`, else the element's snapshot). Stored as a shared callback, like upstream's `Arc`."""
        self._on_image = RcDynFn1[DragImage, NoneType](DynFn1[DragImage, NoneType](f^))
        return self^

    def image_shown(self, snapshot: Optional[DragImage]):
        """Hands `on_image` the picture the session shows: the item's own, else `snapshot`."""
        if not self._on_image:
            return
        if self._image:
            self._on_image.value()(self._image.value())
        elif snapshot:
            self._on_image.value()(snapshot.value())

    def opaque(var self, color: Color) -> DragItem:
        """Composite the drag image over `color` (alpha forced to 1)."""
        self._backing = color.alpha(1.0)
        return self^

    def operation(var self, op: DragOperation) -> DragItem:
        """Offer only `op`, instead of the default Copy."""
        self._operations = DragOperations.from_operation(op).bits
        return self^

    def allow(var self, op: DragOperation) -> DragItem:
        """Offer `op` as well as those already offered."""
        self._operations = DragOperations(self._operations).with_op(op).bits
        return self^

    def allow_move(var self) -> DragItem:
        return self^.allow(DragOperation.Move)

    def within_app(var self) -> DragItem:
        """Offer the drag to this app's own windows too."""
        self._within_app = True
        return self^

    def paths(self) -> List[String]:
        return self._files.copy()

    def promises(self) -> List[PromisedFile]:
        return self._promises.copy()

    def png_data(self) -> Optional[List[UInt8]]:
        return self._png.copy()

    def plain_text(self) -> Optional[String]:
        return self._text.copy()

    def url_str(self) -> Optional[String]:
        return self._url.copy()

    def url_title(self) -> Optional[String]:
        return self._url_title.copy()

    def data_for(self, mime: String) -> Optional[List[UInt8]]:
        """The custom bytes attached for `mime`, if any."""
        for i in range(len(self._custom_mimes)):
            if self._custom_mimes[i] == mime:
                return self._custom_bytes[i].copy()
        return None

    def custom_data(self) -> List[Tuple[String, List[UInt8]]]:
        """Custom `(mime, bytes)` entries in insertion order."""
        var out = List[Tuple[String, List[UInt8]]]()
        for i in range(len(self._custom_mimes)):
            out.append((self._custom_mimes[i], self._custom_bytes[i].copy()))
        return out^

    def drag_image(self) -> Optional[DragImage]:
        return self._image.copy()

    def offers(self, op: DragOperation) -> Bool:
        return DragOperations(self._operations).contains(op)

    def allows_move(self) -> Bool:
        return self.offers(DragOperation.Move)

    def drops_within_app(self) -> Bool:
        return self._within_app

    def operations(self) -> DragOperations:
        return DragOperations(self._operations)

    def backing(self) -> Optional[Color]:
        return self._backing.copy()

    def is_empty(self) -> Bool:
        """Carries no files, promises, image, text, URL, or custom MIME forms."""
        return (
            len(self._files) == 0
            and len(self._promises) == 0
            and not self._png
            and not self._text
            and not self._url
            and len(self._custom_mimes) == 0
        )


comptime _RECT = Tuple[Float32, Float32, Float32, Float32]


struct DragOutStart(Movable):
    """A drag start request produced by shared pointer handling."""

    var path: String
    var item: DragItem
    var rect: _RECT
    var bounds: _RECT
    var press: Tuple[Float32, Float32]

    def __init__(
        out self,
        path: String,
        var item: DragItem,
        rect: _RECT,
        bounds: _RECT,
        press: Tuple[Float32, Float32],
    ):
        self.path = path
        self.item = item^
        self.rect = rect
        self.bounds = bounds
        self.press = press


def picture(item: DragItem, snapshot: Optional[DragImage]) -> Optional[DragImage]:
    """The item's own image, else `snapshot`, flattened over its backing when decoding succeeds."""
    var selected = item.drag_image()
    if not selected:
        selected = snapshot.copy()
    if not selected:
        return None
    var original = selected.value().copy()
    var backing = item.backing()
    if backing:
        var flattened = original.copy().over(backing.value())
        if flattened:
            return flattened^
    return Optional[DragImage](original^)
