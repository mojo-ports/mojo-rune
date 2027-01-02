# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/catalog/storage.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Internal runtime backing stores for packed catalog plural names and per-locale message blobs."""

from rune_i18n.catalog.spans import Messages, WebAssets, Blob, slice_in, isolated_in, text_range, sub_bytes


union StrTable(Copyable):
    """A run-time string list: a plain list, or a pool with u32 offsets."""

    case Slice(List[String])
    case Packed(String, List[Int])

    def get(self, index: Int) -> Optional[String]:
        match self:
            case StrTable.Slice(items):
                if index < 0 or index >= len(items):
                    return None
                return items[index]
            case StrTable.Packed(pool, offs):
                if index < 0 or index + 1 >= len(offs):
                    return None
                return text_range(pool, offs[index], offs[index + 1])


def msg_at(items: List[Messages], index: Int) -> Optional[Messages]:
    if index < 0 or index >= len(items):
        return None
    return items[index].copy()


union MessageStore(Copyable):
    """Per-locale message storage: a direct list, a split source/deferred table with pooled web
    asset paths, or concatenated embedded blobs with zero-initialized isolation slots."""

    case Slice(List[Messages])
    case Split(Messages, List[Messages], StrTable)
    case PackedEmbedded(String, List[Int], List[UInt8], List[Int], List[Messages])

    def slot(self, locale: Int) -> Optional[Messages]:
        match self:
            case MessageStore.Slice(messages):
                return msg_at(messages, locale)
            case MessageStore.PackedEmbedded(_, _, _, _, slots):
                return msg_at(slots, locale)
            case MessageStore.Split(source, rest, _):
                if locale == 0:
                    return source.copy()
                return msg_at(rest, locale - 1)

    def embedded_raw(self, locale: Int) -> Optional[Blob]:
        match self:
            case MessageStore.PackedEmbedded(text, text_offs, spans, spans_offs, _):
                var nxt = locale + 1
                if locale < 0 or nxt >= len(text_offs) or nxt >= len(spans_offs):
                    return None
                var t = text_range(text, text_offs[locale], text_offs[nxt])
                var s_start = spans_offs[locale]
                var s_end = spans_offs[nxt]
                if not t or s_start < 0 or s_end < s_start or s_end > len(spans):
                    return None
                return Blob(t.value(), sub_bytes(spans, s_start, s_end))
            case _:
                return None

    def present(self, locale: Int) -> Bool:
        match self:
            case MessageStore.PackedEmbedded(_, _, _, _, slots):
                return locale < len(slots)
            case _:
                var s = self.slot(locale)
                if s:
                    return s.value().present()
                return False

    def web_assets(self, locale: Int) -> Optional[WebAssets]:
        match self:
            case MessageStore.Slice(messages):
                var s = msg_at(messages, locale)
                if s:
                    return s.value().web_assets()
                return None
            case MessageStore.Split(source, rest, web):
                if locale == 0:
                    return source.web_assets()
                var idx = locale - 1
                if idx >= len(rest):
                    return None
                var text_path = web.get(idx * 2)
                var spans_path = web.get(idx * 2 + 1)
                if not text_path or not spans_path:
                    return None
                return WebAssets(text_path.value(), spans_path.value())
            case _:
                return None

    def get_message(self, locale: Int, key: Int) -> Optional[String]:
        match self:
            case MessageStore.PackedEmbedded(_, _, _, _, _):
                var raw = self.embedded_raw(locale)
                if not raw:
                    return None
                return slice_in(raw.value(), key)
            case _:
                var s = self.slot(locale)
                if not s:
                    return None
                return s.value().get(key)

    def get_message_isolated(self, locale: Int, key: Int) -> Optional[String]:
        match self:
            case MessageStore.PackedEmbedded(_, _, _, _, _):
                var raw = self.embedded_raw(locale)
                if not raw:
                    return None
                if not self.slot(locale):
                    return None
                return isolated_in(raw.value(), key)
            case _:
                var s = self.slot(locale)
                if not s:
                    return None
                return s.value().get_isolated(key)


def published(
    store: MessageStore, locale: Int, var text: String, var spans: List[UInt8]
) -> Tuple[Bool, MessageStore]:
    """Publishes a run-time `(text, spans)` into `locale`'s slot at most once. Returns whether it was
    published and the updated store (Mojo has no shared `OnceLock` slots, so the store is rebuilt)."""
    match store:
        case MessageStore.Slice(messages):
            if locale < 0 or locale >= len(messages):
                return (False, store.copy())
            var items = messages.copy()
            var ok = items[locale].publish_owned(text^, spans^)
            return (ok, MessageStore.Slice(items^))
        case MessageStore.PackedEmbedded(t, to, s, so, slots):
            if locale < 0 or locale >= len(slots):
                return (False, store.copy())
            var items = slots.copy()
            var ok = items[locale].publish_owned(text^, spans^)
            return (ok, MessageStore.PackedEmbedded(t.copy(), to.copy(), s.copy(), so.copy(), items^))
        case MessageStore.Split(source, rest, web):
            if locale == 0:
                var src = source.copy()
                var ok = src.publish_owned(text^, spans^)
                return (ok, MessageStore.Split(src^, rest.copy(), web.copy()))
            if locale < 0 or locale - 1 >= len(rest):
                return (False, store.copy())
            var items = rest.copy()
            var ok = items[locale - 1].publish_owned(text^, spans^)
            return (ok, MessageStore.Split(source.copy(), items^, web.copy()))
