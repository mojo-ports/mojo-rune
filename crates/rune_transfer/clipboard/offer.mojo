# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/clipboard/offer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Multi-format clipboard offers (`ClipboardOffer`) with lazy MIME providers, and the cross-platform
MIME / URI-list helpers that resolve them.

Deviations:
- Mojo callbacks cannot catch panics at the `LostNotice.fire` boundary, so Rust's
  `catch_unwind` callback isolation is unavailable.
- The lazy provider's panic boundary is `caught` from `rune_port_rt.unwind` (mapping: a panic that
  something catches becomes a Mojo `raise`, and `caught` returns the fallback value `None`).
- `from_content` and `files` take paths that the caller has already made absolute.
- Eager payloads are copied per offer; upstream shares them through `Arc`.
- `is_valid_mime` and `MAX_FORMAT_BYTES` are defined in `content.mojo` and re-exported here.
"""

from std.atomic import Atomic
from std.memory import ArcPointer
from rune_port_rt.dyn_fn import DynFn0, DynFn0Raises, RcDynFn0, RcDynFn0Raises
from rune_port_rt.unwind import caught
from rune_transfer.clipboard.content import (
    ClipboardContent,
    ClipboardCustomType,
    ClipboardImage,
    MAX_FORMAT_BYTES,
    ReadForms,
    is_valid_mime,
)
from rune_transfer.clipboard.mime import (
    MIME_HTML,
    MIME_PNG,
    MIME_RTF,
    MIME_TEXT_PLAIN,
    MIME_TEXT_UTF8,
    MIME_URI_LIST,
    is_plain_text,
    match_offered,
)
from rune_transfer.clipboard.uri_list import (
    encode as uri_encode,
    encode_url,
    parse as uri_parse,
    parse_first_url,
    sanitize_url,
    sanitize_url_title,
)
from rune_transfer.clipboard.uri_list import _valid_utf8

comptime MIME_PASSWORD_HINT = "x-kde-passwordManagerHint"
comptime _LazyProvider = RcDynFn0Raises[Optional[List[UInt8]]]


enum SelectionKind(Copyable, ImplicitlyCopyable, Equatable):
    """Which X11 or Wayland selection a clipboard read targets."""

    case Clipboard
    case Primary


struct _LostState(Movable):
    var fired: Atomic[Int]
    var callback: RcDynFn0[NoneType]

    def __init__(out self, var callback: DynFn0[NoneType]):
        self.fired = Atomic[Int](0)
        self.callback = RcDynFn0[NoneType](callback^)


struct LostNotice(Copyable, Movable):
    """Shared one-shot ownership-loss callback."""

    var _inner: ArcPointer[_LostState]

    def __init__(out self, var callback: DynFn0[NoneType]):
        self._inner = ArcPointer[_LostState](_LostState(callback^))

    def __init__(out self, *, copy: Self):
        self._inner = copy._inner

    def fire(self):
        if self._inner[].fired.fetch_add(1) == 0:
            self._inner[].callback()

    def is_armed(self) -> Bool:
        return self._inner[].fired.load() == 0


def decode_primary_text(bytes: List[UInt8]) -> Optional[String]:
    """Decodes raw primary-selection bytes as UTF-8, replacing invalid bytes; empty is None."""
    if len(bytes) == 0:
        return None
    var out = List[UInt8]()
    var i = 0
    while i < len(bytes):
        var lead = bytes[i]
        if lead < 0x80:
            out.append(lead)
            i += 1
            continue
        var n = 1
        if lead >= 0xC2 and lead <= 0xDF:
            n = 2
        elif lead >= 0xE0 and lead <= 0xEF:
            n = 3
        elif lead >= 0xF0 and lead <= 0xF4:
            n = 4
        if n == 1:
            out.extend([0xEF, 0xBF, 0xBD])
            i += 1
            continue
        var valid_prefix = 1
        var k = 1
        while n > 1 and k < n and i + k < len(bytes):
            var next_byte = bytes[i + k]
            if next_byte < 0x80 or next_byte > 0xBF:
                break
            if k == 1 and (
                (lead == 0xE0 and next_byte < 0xA0)
                or (lead == 0xED and next_byte > 0x9F)
                or (lead == 0xF0 and next_byte < 0x90)
                or (lead == 0xF4 and next_byte > 0x8F)
            ):
                break
            valid_prefix += 1
            k += 1
        if valid_prefix == n:
            for k in range(n):
                out.append(bytes[i + k])
            i += n
        else:
            out.extend([0xEF, 0xBF, 0xBD])
            i += valid_prefix
    return Optional[String](String(unsafe_from_utf8=out))


def normalize_offered_types(raw: List[String]) -> List[String]:
    """Deduplicates advertised MIME names and drops empty strings, preserving first-seen order."""
    var out = List[String]()
    for name in raw:
        if name.byte_length() == 0:
            continue
        var found = False
        for old in out:
            if old == name:
                found = True
                break
        if not found:
            out.append(name.copy())
    return out^


def _bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    out.extend(s.as_bytes())
    return out^


def _utf8_string(bytes: List[UInt8]) -> Optional[String]:
    """The bytes as a String when they are valid UTF-8."""
    if not _valid_utf8(bytes):
        return None
    return String(unsafe_from_utf8=Span(bytes))


def _path_string(bytes: List[UInt8]) -> String:
    """A parsed local path as a String (paths that are not UTF-8 are lossy)."""
    return String(unsafe_from_utf8=Span(bytes)) if _valid_utf8(bytes) else String("")


def is_plain_text_mime(value: String) -> Bool:
    return is_plain_text(value)


def uri_list_from_paths(paths: List[String]) -> List[UInt8]:
    """RFC 2483 `text/uri-list` for absolute file paths."""
    var encoded = List[List[UInt8]]()
    for i in range(len(paths)):
        encoded.append(_bytes_of(paths[i]))
    return uri_encode(encoded)


def parse_uri_list_paths(bytes: List[UInt8]) -> List[String]:
    """Local file paths from an RFC 2483 `text/uri-list`."""
    var out = List[String]()
    for raw in uri_parse(bytes):
        out.append(_path_string(raw))
    return out^


def match_mime(offered: List[String], requested: String) -> Optional[String]:
    """Best advertised MIME for `requested`: exact match first, then the plain-text aliases."""
    return match_offered(offered, requested)


struct OfferEntry(Copyable, Movable):
    var mime: String
    var eager: List[UInt8]
    var lazy: Optional[_LazyProvider]

    def __init__(out self, var mime: String, var eager: List[UInt8]):
        self.mime = mime^
        self.eager = eager^
        self.lazy = None

    def __init__(out self, var mime: String, var lazy: _LazyProvider):
        self.mime = mime^
        self.eager = List[UInt8]()
        self.lazy = Optional[_LazyProvider](lazy^)

    def resolve(self) -> Optional[List[UInt8]]:
        if not self.lazy:
            return self.eager.copy()

        def run() raises {imm self} -> Optional[List[UInt8]]:
            return self.lazy.value()()

        var produced = caught("lazy clipboard provider", Optional[List[UInt8]](), run)
        if produced and len(produced.value()) <= MAX_FORMAT_BYTES:
            return produced^
        return None


struct ClipboardOffer(Copyable, Defaultable, Movable):
    """A multi-format clipboard offer: several MIME forms in one atomic copy.

    Lazy providers run only when a form is resolved. Debug output never includes payload bytes.
    """

    var _entries: List[OfferEntry]
    var _url_title: Optional[String]
    var _on_lost: Optional[LostNotice]

    def __init__(out self):
        self._entries = List[OfferEntry]()
        self._url_title = None
        self._on_lost = None

    def _insert(mut self, var entry: OfferEntry):
        if not is_valid_mime(entry.mime):
            return
        for i in range(len(self._entries)):
            if self._entries[i].mime == entry.mime:
                self._entries[i] = entry^
                return
        self._entries.append(entry^)

    def mime(var self, var mime: String, var bytes: List[UInt8]) -> Self:
        """Adds or replaces an eager MIME form, in insertion order. Invalid or oversize forms are
        ignored."""
        if len(bytes) <= MAX_FORMAT_BYTES:
            self._insert(OfferEntry(mime^, bytes^))
        return self^

    def mime_lazy[
        F: def() raises -> Optional[List[UInt8]]
    ](var self, var mime: String, var provider: F) -> Self:
        """Adds or replaces a lazy MIME form, generated when a consumer asks for `mime`."""
        var boxed = _LazyProvider(DynFn0Raises[Optional[List[UInt8]]](provider^))
        self._insert(OfferEntry(mime^, boxed^))
        return self^

    def text(var self, var text: String) -> Self:
        """Adds plain UTF-8 text as `text/plain;charset=utf-8` and `text/plain`."""
        if text.byte_length() <= MAX_FORMAT_BYTES:
            var shared = _bytes_of(text)
            self._insert(OfferEntry(String(MIME_TEXT_UTF8), shared.copy()))
            self._insert(OfferEntry(String(MIME_TEXT_PLAIN), shared^))
        return self^

    def html(var self, var html: String) -> Self:
        return self^.mime(String(MIME_HTML), _bytes_of(html))

    def rtf(var self, var rtf: String) -> Self:
        return self^.mime(String(MIME_RTF), _bytes_of(rtf))

    def image(var self, image: ClipboardImage) -> Self:
        return self^.mime(String(MIME_PNG), image.png())

    def files(var self, var paths: List[String]) -> Self:
        var bytes = uri_list_from_paths(paths)
        if len(bytes) == 0:
            return self^
        return self^.mime(String(MIME_URI_LIST), bytes^)

    def url(var self, url: String) -> Self:
        return self^._put_url(url, None)

    def url_with_title(var self, url: String, title: String) -> Self:
        return self^._put_url(url, sanitize_url_title(title))

    def _put_url(var self, url: String, var title: Optional[String]) -> Self:
        var clean = sanitize_url(url)
        if not clean:
            return self^
        var uri_bytes = encode_url(clean.value())
        if not uri_bytes:
            return self^
        self._insert(OfferEntry(String(MIME_URI_LIST), uri_bytes.value().copy()))
        self._url_title = title^
        var has_plain = False
        for i in range(len(self._entries)):
            if is_plain_text_mime(self._entries[i].mime):
                has_plain = True
        if not has_plain:
            var shared = _bytes_of(clean.value())
            self._insert(OfferEntry(String(MIME_TEXT_UTF8), shared.copy()))
            self._insert(OfferEntry(String(MIME_TEXT_PLAIN), shared^))
        return self^

    def url_title(self) -> Optional[String]:
        return self._url_title.copy()

    @staticmethod
    def from_content(content: ClipboardContent) -> ClipboardOffer:
        """Packs every form of `content` into one offer. Explicit custom MIME types keep precedence
        over the derived forms."""
        var offer = ClipboardOffer()
        for custom in content.custom_types():
            offer._insert(OfferEntry(custom.mime.copy(), custom.data.copy()))
        var files = content.files()
        if len(files) > 0 and not offer.has_mime(String(MIME_URI_LIST)):
            var bytes = uri_list_from_paths(files)
            if len(bytes) > 0:
                offer._insert(OfferEntry(String(MIME_URI_LIST), bytes^))
        var url = content.url()
        if len(files) == 0 and url:
            if not offer.has_mime(String(MIME_URI_LIST)):
                var uri_bytes = encode_url(url.value())
                if uri_bytes:
                    offer._insert(OfferEntry(String(MIME_URI_LIST), uri_bytes.value().copy()))
            offer._url_title = content.url_title()
        var image = content.image()
        if image and not offer.has_mime(String(MIME_PNG)):
            offer._insert(OfferEntry(String(MIME_PNG), image.value().png()))
        var html = content.html()
        if html and not offer.has_mime(String(MIME_HTML)):
            offer._insert(OfferEntry(String(MIME_HTML), _bytes_of(html.value())))
        var rtf = content.rtf()
        if rtf and not offer.has_mime(String(MIME_RTF)):
            offer._insert(OfferEntry(String(MIME_RTF), _bytes_of(rtf.value())))
        var text = String("")
        var has_text = content.text().byte_length() > 0
        if has_text:
            text = content.text()
        elif url:
            text = url.value().copy()
            has_text = True
        if has_text:
            if not offer.has_mime(String(MIME_TEXT_UTF8)):
                offer._insert(OfferEntry(String(MIME_TEXT_UTF8), _bytes_of(text)))
            if not offer.has_mime(String(MIME_TEXT_PLAIN)):
                offer._insert(OfferEntry(String(MIME_TEXT_PLAIN), _bytes_of(text)))
        elif offer.is_empty():
            offer._insert(OfferEntry(String(MIME_TEXT_UTF8), List[UInt8]()))
            offer._insert(OfferEntry(String(MIME_TEXT_PLAIN), List[UInt8]()))
        return offer^

    def formats(self) -> List[String]:
        """MIME types offered, in insertion order."""
        var out = List[String]()
        for i in range(len(self._entries)):
            out.append(self._entries[i].mime.copy())
        return out^

    def format_names(self) -> List[String]:
        """Owned MIME names in insertion order."""
        return self.formats()

    def on_lost[F: def() -> None](var self, var callback: F) -> Self:
        """Registers a one-shot callback for clipboard ownership loss or failed writes."""

        def run() {var callback^}:
            callback()

        self._on_lost = Optional[LostNotice](
            LostNotice(DynFn0[NoneType](run^))
        )
        return self^

    def take_lost_notice(mut self) -> Optional[LostNotice]:
        """Moves the ownership-loss callback out of this offer."""
        if self._on_lost:
            return Optional[LostNotice](self._on_lost.take())
        return None

    def fire_lost(self):
        """Fires the ownership-loss callback if it is armed."""
        if self._on_lost:
            self._on_lost.value().fire()

    def has_lost_notice(self) -> Bool:
        return Bool(self._on_lost) and self._on_lost.value().is_armed()

    def is_empty(self) -> Bool:
        return len(self._entries) == 0

    def has_mime(self, mime: String) -> Bool:
        for i in range(len(self._entries)):
            if self._entries[i].mime == mime:
                return True
        return False

    def resolve(self, mime: String) -> Optional[List[UInt8]]:
        """Bytes for `mime`, evaluating a lazy provider if needed. Plain-text requests fall back
        between the UTF-8 and plain spellings and the X11 text targets."""
        var matched = match_offered(self.formats(), mime)
        if not matched:
            return None
        for i in range(len(self._entries)):
            if self._entries[i].mime == matched.value():
                return self._entries[i].resolve()
        return None

    def resolve_text(self) -> Optional[String]:
        var bytes = self.resolve(String(MIME_TEXT_UTF8))
        if not bytes:
            return None
        return _utf8_string(bytes.value())

    def to_content(self) -> ClipboardContent:
        """A `ClipboardContent` projection for memory clipboards and platforms that inspect the
        standard forms beside custom MIME types."""
        var resolved_text = self.resolve_text()
        var content = ClipboardContent(resolved_text.value() if resolved_text else String(""))
        var html = self.resolve(String(MIME_HTML))
        if html:
            var s = _utf8_string(html.value())
            if s:
                content = content^.with_html(s.value())
        var rtf = self.resolve(String(MIME_RTF))
        if rtf:
            var s = _utf8_string(rtf.value())
            if s:
                content = content^.with_rtf(s.value())
        var png = self.resolve(String(MIME_PNG))
        if png:
            var image = ClipboardImage.from_png(png.value().copy())
            if image:
                content = content^.with_image(image.value().copy())
        var uris = self.resolve(String(MIME_URI_LIST))
        if uris:
            var paths = parse_uri_list_paths(uris.value())
            if len(paths) > 0:
                content = content^.with_files(paths^)
            else:
                var url = parse_first_url(uris.value())
                if url:
                    content = content^._with_url_only(url.value().copy(), self._url_title.copy())
        for i in range(len(self._entries)):
            var entry = self._entries[i].copy()
            var standard = (
                is_plain_text_mime(entry.mime)
                or entry.mime == MIME_HTML
                or entry.mime == MIME_RTF
                or entry.mime == MIME_PNG
                or entry.mime == MIME_URI_LIST
            )
            if not standard:
                var bytes = entry.resolve()
                if bytes:
                    content = content^.with_type(entry.mime.copy(), bytes.value().copy())
        content = content^.with_offered_types(self.formats())
        if not resolved_text and not content.is_rich() and len(content.offered_types()) > 0:
            content = content^.into_offered_only()
        return content^
