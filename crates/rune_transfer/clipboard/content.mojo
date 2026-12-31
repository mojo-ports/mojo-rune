# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/clipboard/content.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""What a copy writes and a paste reads: `ClipboardContent`, `ClipboardImage`, `ReadForms`.

Deviations:
- Paths (`PathBuf`) are `String`s; callers pass absolute paths (upstream makes them absolute with
  `std::path::absolute`, which this port does not reimplement).
- Text and forms are plain `String` / `List[UInt8]`, not `Wiped`: zeroing on drop is not applied here.
- `web_files` (wasm32 only), `ClipboardImage.to_rgba`, `CopyError` and `CopyImageError` are not
  ported. The image decoder wrapper is not available in rune_image yet, and the copy errors belong
  to the `Tx` copy API.
- `is_valid_mime` and `MAX_FORMAT_BYTES` live here, not in `offer.rs`, because `content.rs` and
  `offer.rs` import each other upstream and Mojo modules must not form an import cycle. `offer.mojo`
  re-exports them.
"""

from rune_transfer.clipboard.html import MAX_RICH_BYTES, sanitize_html
from rune_transfer.clipboard.uri_list import sanitize_url, sanitize_url_title
from rune_transfer.drag_out.png_enc import encode_png

comptime MAX_IMAGE_BYTES = 32 * 1024 * 1024
comptime MAX_IMAGE_PIXELS: UInt64 = 64 * 1024 * 1024
comptime MAX_FORMAT_BYTES = 32 * 1024 * 1024
comptime _PNG_SIGNATURE = "\x89PNG\r\n\x1a\n"


def is_valid_mime(mime: String) -> Bool:
    """Rust `is_valid_mime`: non-empty, at most 255 bytes, printable ASCII without spaces."""
    var bytes = mime.as_bytes()
    if len(bytes) == 0 or len(bytes) > 255:
        return False
    for i in range(len(bytes)):
        if bytes[i] < 33 or bytes[i] > 126:
            return False
    return True


def valid_image_size(width: UInt32, height: UInt32) -> Bool:
    return width > 0 and height > 0 and UInt64(width) * UInt64(height) <= MAX_IMAGE_PIXELS


def _bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    out.extend(s.as_bytes())
    return out^


def _be32(png: List[UInt8], at: Int) -> UInt32:
    return (
        (UInt32(png[at]) << 24)
        | (UInt32(png[at + 1]) << 16)
        | (UInt32(png[at + 2]) << 8)
        | UInt32(png[at + 3])
    )


struct ClipboardImage(Copyable, Movable):
    """An image as PNG bytes. Debug output would show only its size."""

    var _png: List[UInt8]
    var _width: UInt32
    var _height: UInt32

    @staticmethod
    def from_png(var png: List[UInt8]) -> Optional[ClipboardImage]:
        """PNG bytes, or `None` when they lack a PNG header or exceed `MAX_IMAGE_BYTES`."""
        if len(png) > MAX_IMAGE_BYTES or len(png) < 24:
            return None
        var sig = _bytes_of(_PNG_SIGNATURE)
        for i in range(8):
            if png[i] != sig[i]:
                return None
        if not (png[12] == 73 and png[13] == 72 and png[14] == 68 and png[15] == 82):  # "IHDR"
            return None
        var width = _be32(png, 16)
        var height = _be32(png, 20)
        if not valid_image_size(width, height):
            return None
        return ClipboardImage(png^, width, height)

    @staticmethod
    def from_rgba(width: UInt32, height: UInt32, rgba: List[UInt8]) -> Optional[ClipboardImage]:
        """Encodes straight-alpha RGBA8 pixels as PNG. `None` on a bad size or length."""
        if not valid_image_size(width, height):
            return None
        var encoded = encode_png(Int(width), Int(height), rgba)
        if not encoded:
            return None
        return ClipboardImage.from_png(encoded.value().copy())

    def __init__(out self, var png: List[UInt8], width: UInt32, height: UInt32):
        self._png = png^
        self._width = width
        self._height = height

    def png(self) -> List[UInt8]:
        return self._png.copy()

    def size(self) -> Tuple[UInt32, UInt32]:
        return (self._width, self._height)


struct ClipboardCustomType(Copyable, Movable):
    var mime: String
    var data: List[UInt8]

    def __init__(out self, var mime: String, var data: List[UInt8]):
        self.mime = mime^
        self.data = data^


struct ReadForms(Movable):
    """Raw clipboard forms as a backend read them, before size caps and image validation."""

    var text: Optional[String]
    var html: Optional[String]
    var rtf: Optional[String]
    var png: Optional[List[UInt8]]
    var image: Optional[ClipboardImage]
    var files: List[String]
    var url: Optional[String]
    var url_title: Optional[String]
    var offered_types: List[String]

    def __init__(out self):
        self.text = None
        self.html = None
        self.rtf = None
        self.png = None
        self.image = None
        self.files = List[String]()
        self.url = None
        self.url_title = None
        self.offered_types = List[String]()


struct ClipboardContent(Copyable, Movable):
    """What a copy puts on the clipboard, or what a paste found there.

    Plain text, and optionally HTML, RTF, an image, files, a URL and custom MIME forms.
    """

    var _text: String
    var _html: Optional[String]
    var _rtf: Optional[String]
    var _image: Optional[ClipboardImage]
    var _files: List[String]
    var _url: Optional[String]
    var _url_title: Optional[String]
    var _custom: List[ClipboardCustomType]
    var _offered_types: List[String]
    var _own_pills: Bool
    var _offered_only: Bool

    def __init__(out self):
        self._text = String("")
        self._html = None
        self._rtf = None
        self._image = None
        self._files = List[String]()
        self._url = None
        self._url_title = None
        self._custom = List[ClipboardCustomType]()
        self._offered_types = List[String]()
        self._own_pills = False
        self._offered_only = False

    def __init__(out self, var text: String):
        self._text = text^
        self._html = None
        self._rtf = None
        self._image = None
        self._files = List[String]()
        self._url = None
        self._url_title = None
        self._custom = List[ClipboardCustomType]()
        self._offered_types = List[String]()
        self._own_pills = False
        self._offered_only = False

    @staticmethod
    def from_read_forms(var forms: ReadForms) -> Optional[ClipboardContent]:
        """Assembles content from raw forms, enforcing `MAX_RICH_BYTES` and `MAX_IMAGE_BYTES`.

        `None` when the backend read no form and no `offered_types`. When only `offered_types`
        is non-empty, returns an offered-only content: `has_plain()` is false.
        """
        var html = Optional[String]()
        if forms.html:
            var h = forms.html.value().copy()
            if h.byte_length() > 0 and h.byte_length() <= MAX_RICH_BYTES:
                html = Optional[String](h^)
        var rtf = Optional[String]()
        if forms.rtf:
            var r = forms.rtf.value().copy()
            if r.byte_length() > 0 and r.byte_length() <= MAX_RICH_BYTES:
                rtf = Optional[String](r^)
        var image = forms.image.copy()
        if not image and forms.png:
            image = ClipboardImage.from_png(forms.png.value().copy())
        var url = Optional[String]()
        if forms.url:
            url = sanitize_url(forms.url.value())
        var url_title = Optional[String]()
        if url and forms.url_title:
            url_title = sanitize_url_title(forms.url_title.value())
        if not forms.text and not html and not rtf and not image and len(forms.files) == 0 and not url:
            if len(forms.offered_types) > 0:
                var only = ClipboardContent()
                only._offered_types = forms.offered_types.copy()
                only._offered_only = True
                return only^
            return None
        var text = String("")
        if forms.text:
            text = forms.text.value().copy()
        var content = ClipboardContent(text^).with_files(forms.files.copy())
        if html:
            content = content^.with_html(html.value().copy())
        if rtf:
            content = content^.with_rtf(rtf.value().copy())
        if image:
            content = content^.with_image(image.value().copy())
        if url:
            content = content^._with_url_only(url.value().copy(), url_title)
        content = content^.with_offered_types(forms.offered_types.copy())
        return content^

    def with_html(var self, var html: String) -> Self:
        self._html = Optional[String](html^)
        return self^

    def with_rtf(var self, var rtf: String) -> Self:
        self._rtf = Optional[String](rtf^)
        return self^

    def with_image(var self, var image: ClipboardImage) -> Self:
        self._image = Optional[ClipboardImage](image^)
        return self^

    def with_files(var self, var files: List[String]) -> Self:
        """Adds files (absolute paths). An empty list changes nothing."""
        for i in range(len(files)):
            self._files.append(files[i].copy())
        return self^

    def with_url(var self, url: String) -> Self:
        """Adds a non-file URL. An empty text takes the sanitized URL. Invalid URLs are ignored."""
        var clean = sanitize_url(url)
        if clean:
            var owned = clean.value().copy()
            if self._text.byte_length() == 0:
                self._text = owned.copy()
            self._url = Optional[String](owned^)
            self._url_title = None
        return self^

    def with_url_and_title(var self, url: String, title: String) -> Self:
        var clean = sanitize_url(url)
        if clean:
            var owned = clean.value().copy()
            if self._text.byte_length() == 0:
                self._text = owned.copy()
            self._url = Optional[String](owned^)
            self._url_title = sanitize_url_title(title)
        return self^

    def _with_url_only(var self, var url: String, var title: Optional[String]) -> Self:
        self._url = Optional[String](url^)
        self._url_title = title^
        return self^

    def with_type(var self, var mime: String, var bytes: List[UInt8]) -> Self:
        """Adds or replaces a custom MIME type. Invalid names and oversize payloads are ignored."""
        if is_valid_mime(mime) and len(bytes) <= MAX_FORMAT_BYTES:
            for i in range(len(self._custom)):
                if self._custom[i].mime == mime:
                    self._custom[i].data = bytes^
                    return self^
            self._custom.append(ClipboardCustomType(mime^, bytes^))
        return self^

    def custom_type(self, mime: String) -> Optional[List[UInt8]]:
        for i in range(len(self._custom)):
            if self._custom[i].mime == mime:
                return self._custom[i].data.copy()
        return None

    def custom_types(self) -> List[ClipboardCustomType]:
        return self._custom.copy()

    def offered_types(self) -> List[String]:
        return self._offered_types.copy()

    def with_offered_types(var self, var types: List[String]) -> Self:
        self._offered_types = types^
        return self^

    def into_offered_only(var self) -> Self:
        self._offered_only = True
        return self^

    def text(self) -> String:
        return self._text.copy()

    def html(self) -> Optional[String]:
        return self._html.copy()

    def rtf(self) -> Optional[String]:
        return self._rtf.copy()

    def image(self) -> Optional[ClipboardImage]:
        return self._image.copy()

    def files(self) -> List[String]:
        return self._files.copy()

    def url(self) -> Optional[String]:
        return self._url.copy()

    def url_title(self) -> Optional[String]:
        return self._url_title.copy()

    def is_rich(self) -> Bool:
        return (
            Bool(self._html)
            or Bool(self._rtf)
            or Bool(self._image)
            or len(self._files) > 0
            or Bool(self._url)
            or len(self._custom) > 0
        )

    def is_empty(self) -> Bool:
        return self._text.byte_length() == 0 and not self.is_rich()

    def has_own_pills(self) -> Bool:
        return self._own_pills

    def mark_own_pills(mut self):
        self._own_pills = True

    def untrusted(var self) -> Self:
        """Content from another app: its HTML sanitized."""
        if self._html:
            self._html = Optional[String](sanitize_html(self._html.value()))
        return self^

    def _offered_only_flag(self) -> Bool:
        return self._offered_only

    def text_forms(var self) -> Optional[ClipboardContent]:
        """Text, HTML and RTF only. `None` when the image or files were all it had."""
        if self._offered_only and not self.is_rich():
            return None
        var had = not self.is_empty()
        self._image = None
        self._files = List[String]()
        self._url = None
        self._url_title = None
        self._custom = List[ClipboardCustomType]()
        if had and self.is_empty():
            return None
        return self^

    def has_plain(self) -> Bool:
        """Plain consumers take it: it has text, or nothing else beyond offered types."""
        return not self._offered_only and (self._text.byte_length() > 0 or not self.is_rich())
