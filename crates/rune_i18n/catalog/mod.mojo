# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/catalog.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The generated catalog: sorted key names, plural bases with their per-category keys, the locales,
and one text blob plus span table per locale.

Port notes: the Rust `runtime`/`codegen` features are always on, and `'static` data is owned. There is
no `OnceLock`: the key list and the BCP 47 fallback parents are computed when the catalog is built.
`Catalog.load_json`, `load_blob` and `load_blob_owned` take `mut self` (the message slot is rebuilt;
`MessageStore` is a value) and raise `Error` for upstream's `Err(String)`; those that publish also take
the explicit reactive state `mut st: TrackedState` (upstream keeps it in thread-locals). `load_blob`
and `load_blob_owned` are the same (no `'static` borrow). `resolve_rtl_fallback` replaces closures with
plain data: `own` and the per-locale `messages` are `Dict`s, `ancestors` a list, `rtl[anc]` the flags.
`PluralKey`/`Key` are structs over the index. A locale left out of the message list reads as absent.
`FallbackChain` is a struct with `next()`; `fallback_chain(locale)` on the catalog returns it as a list.
"""

from rune_core.tracked.mod import Tracked, TrackedState, TrackedToken
from std.os import abort
from rune_i18n.catalog.spans import (
    BlobBuilder,
    Messages,
    WebAssets,
    blob,
    validate_spans,
)
from rune_i18n.catalog.storage import MessageStore, StrTable, published
from rune_i18n.format.mod import PLURAL_OTHER, plural_all, plural_name
from rune_i18n.packed_keys import KeyTable, PackedKeys, find_sorted
from rune_json.cursor import node_to_value
from rune_json.error import JsonError
from rune_json.parser import ParseOptions, parse_with

comptime MISSING_FORM = 0xFFFFFFFF


@fieldwise_init
struct LocaleInfo(Copyable, ImplicitlyCopyable):
    """One supported locale: the app's id for it, its BCP 47 tag, its picker label, and RTL flag."""

    var _id: String
    var _tag: String
    var _label: String
    var _rtl: Bool

    @staticmethod
    def new(id: String, tag: String, label: String, rtl: Bool) -> LocaleInfo:
        return LocaleInfo(id, tag, label, rtl)

    @staticmethod
    def from_packed(data: String, id_len: Int, tag_len: Int, rtl: Bool) -> LocaleInfo:
        """`id`, `tag` and `label` back-to-back in `data`; out-of-range slices read as empty."""
        var bs = List[UInt8](data.as_bytes())
        var tag_end = id_len + tag_len
        return LocaleInfo(
            _slice_str(bs, 0, id_len),
            _slice_str(bs, id_len, tag_end),
            _slice_str(bs, tag_end, len(bs)),
            rtl,
        )

    def id(self) -> String:
        return self._id

    def tag(self) -> String:
        return self._tag

    def label(self) -> String:
        return self._label

    def rtl(self) -> Bool:
        return self._rtl


def _slice_str(bs: List[UInt8], start: Int, end: Int) -> String:
    if start < 0 or start > end or end > len(bs):
        return String()
    var out = List[UInt8]()
    for i in range(start, end):
        out.append(bs[i])
    # UTF-8 validity: a split inside a character reads as empty.
    var i = 0
    var n = len(out)
    while i < n:
        var b = Int(out[i])
        var need = 0
        if b >= 0xF0:
            need = 3
        elif b >= 0xE0:
            need = 2
        elif b >= 0xC0:
            need = 1
        elif b >= 0x80:
            return String()
        if need > 0 and i + need >= n:
            return String()
        for k in range(1, need + 1):
            if Int(out[i + k]) & 0xC0 != 0x80:
                return String()
        i += need + 1
    return String(unsafe_from_utf8=out)


def no_locale(locale: Int) -> String:
    return "no locale " + String(locale)


def _is_sep(b: UInt8) -> Bool:
    return b == 45 or b == 95


def normalize_tag(tag: String) -> String:
    """Lowercase `-`-separated subtags; `_` is `-`; surrounding whitespace and empty segments are skipped."""
    var bs = List[UInt8](String(tag.strip()).as_bytes())
    var out = List[UInt8]()
    var seg_start = 0
    var i = 0
    var n = len(bs)
    while i <= n:
        if i == n or _is_sep(bs[i]):
            if i > seg_start:
                if len(out) > 0:
                    out.append(45)
                for k in range(seg_start, i):
                    var b = bs[k]
                    if b >= 65 and b <= 90:
                        b = b + 32
                    out.append(b)
            seg_start = i + 1
        i += 1
    return String(unsafe_from_utf8=out)


def _rsplit_dash(tag: String) -> Optional[Tuple[String, String]]:
    var bs = List[UInt8](tag.as_bytes())
    var i = len(bs) - 1
    while i >= 0:
        if bs[i] == 45:
            var a = List[UInt8]()
            var b = List[UInt8]()
            for k in range(0, i):
                a.append(bs[k])
            for k in range(i + 1, len(bs)):
                b.append(bs[k])
            return (String(unsafe_from_utf8=a), String(unsafe_from_utf8=b))
        i -= 1
    return None


def parent_tag(tag: String) -> Optional[String]:
    """The immediate BCP 47 parent of a normalized tag (drops the last subtag and trailing singletons)."""
    var first = _rsplit_dash(tag)
    if not first:
        return None
    var prefix = first.value()[0]
    while True:
        var last = prefix
        var split = _rsplit_dash(prefix)
        if split:
            last = split.value()[1]
        if last.byte_length() != 1:
            return prefix
        if not split:
            return None
        prefix = split.value()[0]


def fallback_parents(tags: List[String]) -> List[Optional[Int]]:
    """Each locale's immediate fallback parent index within `tags` (locale 0 has none)."""
    var normalized = List[String]()
    for t in tags:
        normalized.append(normalize_tag(t))
    var first_index = Dict[String, Int]()
    for idx in range(len(normalized)):
        if normalized[idx].byte_length() > 0 and normalized[idx] not in first_index:
            first_index[normalized[idx]] = idx
    var out = List[Optional[Int]]()
    for idx in range(len(normalized)):
        if idx == 0:
            out.append(None)
            continue
        var found = Optional[Int](0)
        var candidate = normalized[idx]
        while True:
            var parent = parent_tag(candidate)
            if not parent:
                break
            var hit = first_index.get(parent.value())
            if hit:
                found = Optional[Int](hit.value())
                break
            candidate = parent.value()
        out.append(found)
    return out^


struct FallbackChain(Copyable):
    """Yields `locale` followed by its BCP 47 ancestors ending at source locale 0."""

    var parents: List[Optional[Int]]
    var current: Optional[Int]
    var remaining: Int

    def __init__(out self, parents: List[Optional[Int]], locale: Int):
        self.parents = parents.copy()
        self.remaining = len(parents)
        if len(parents) == 0:
            self.current = None
        elif locale >= 0 and locale < len(parents):
            self.current = Optional[Int](locale)
        else:
            self.current = Optional[Int](0)

    def next(mut self) -> Optional[Int]:
        if not self.current:
            return None
        var cur = self.current.value()
        if self.remaining == 0:
            self.current = None
            return None
        self.remaining -= 1
        if cur >= 0 and cur < len(self.parents):
            self.current = self.parents[cur]
        else:
            self.current = None
        return Optional[Int](cur)

    def to_list(mut self) -> List[Int]:
        var out = List[Int]()
        while True:
            var n = self.next()
            if not n:
                break
            out.append(n.value())
        return out^


def _plural_key(key: String, plurals: List[String]) -> Optional[Tuple[String, Int]]:
    var split = _rsplit_dot(key)
    if not split:
        return None
    var base = split.value()[0]
    var suffix = split.value()[1]
    var found = -1
    for c in plural_all():
        if plural_name(c) == suffix:
            found = c
            break
    if found < 0:
        return None
    if not find_sorted(plurals, base):
        return None
    return (base, found)


def _rsplit_dot(s: String) -> Optional[Tuple[String, String]]:
    var bs = List[UInt8](s.as_bytes())
    var i = len(bs) - 1
    while i >= 0:
        if bs[i] == 46:
            var a = List[UInt8]()
            var b = List[UInt8]()
            for k in range(0, i):
                a.append(bs[k])
            for k in range(i + 1, len(bs)):
                b.append(bs[k])
            return (String(unsafe_from_utf8=a), String(unsafe_from_utf8=b))
        i -= 1
    return None


def _ancestor_has_any_plural_form(anc: Int, base: String, messages: List[Dict[String, String]]) -> Bool:
    for c in plural_all():
        if base + "." + plural_name(c) in messages[anc]:
            return True
    return False


def resolve_rtl_fallback(
    key: String,
    plurals: List[String],
    own: Dict[String, String],
    ancestors: List[Int],
    rtl: List[Bool],
    messages: List[Dict[String, String]],
) -> Optional[String]:
    """The LTR fallback message to isolate with LRI/PDI for a missing `key` in an RTL locale,
    walking `ancestors` in BCP 47 parent order (see upstream for the full rule list)."""
    var pk = _plural_key(key, plurals)
    if pk:
        var base = pk.value()[0]
        var category = pk.value()[1]
        if category != PLURAL_OTHER:
            var other_key = base + "." + plural_name(PLURAL_OTHER)
            if other_key in own:
                return None
            for anc in ancestors:
                var msg = messages[anc].get(key)
                if msg:
                    if not rtl[anc]:
                        return msg
                    return None
                if other_key in messages[anc]:
                    return None
            return None
        for anc in ancestors:
            if rtl[anc]:
                if key in messages[anc] or _ancestor_has_any_plural_form(anc, base, messages):
                    return None
            else:
                var msg = messages[anc].get(key)
                if msg:
                    return msg
        return None
    for anc in ancestors:
        var msg = messages[anc].get(key)
        if msg:
            if not rtl[anc]:
                return msg
            return None
    return None


@fieldwise_init
struct Key(Copyable, ImplicitlyCopyable, Equatable):
    """A message key: an index into the catalog's sorted key list."""

    var value: Int

    @staticmethod
    def named(keys: List[String], name: String) -> Key:
        var idx = find_sorted(keys, name)
        if not idx:
            abort("unknown i18n key")
        return Key(idx.value())

    def index(self) -> Int:
        return self.value


@fieldwise_init
struct PluralKey(Copyable, ImplicitlyCopyable, Equatable):
    """A plural base: `base` names `base.one`, `base.other` and the locale's other categories."""

    var value: Int

    @staticmethod
    def named(plurals: List[String], name: String) -> PluralKey:
        var idx = find_sorted(plurals, name)
        if not idx:
            abort("unknown i18n plural key")
        return PluralKey(idx.value())


def find(keys: List[String], name: String) -> Optional[Int]:
    """Binary search for `name` in byte-sorted `keys`."""
    return find_sorted(keys, name)


def _parse_json_messages(json: String) raises -> Dict[String, String]:
    try:
        var tape = parse_with(List[UInt8](json.as_bytes()), ParseOptions())
        var root = node_to_value(tape, 0)
        if not root.is_object():
            raise Error("not a JSON object")
        var map = Dict[String, String]()
        for i in range(len(root.keys)):
            var text = root.items[i].as_str()
            if text:
                map[root.keys[i]] = text.value()
            else:
                _ = map.pop(root.keys[i], String())
        return map^
    except e:
        raise Error(String(e))


struct Catalog(Movable):
    """Everything `codegen.generate` emits, in one value."""

    var keys_table: KeyTable
    var unpacked_keys: List[String]
    var plurals: StrTable
    var plural_forms_table: List[List[Int]]
    var locale_list: List[LocaleInfo]
    var messages: MessageStore
    var parents: List[Optional[Int]]
    var revision_count: Int
    var tracked: Optional[Tracked[Int]]

    def __init__(
        out self,
        var keys: KeyTable,
        var plurals: List[String],
        var plural_forms: List[List[Int]],
        var locales: List[LocaleInfo],
        var messages: List[Messages],
    ):
        self.unpacked_keys = keys.as_slice()
        self.keys_table = keys^
        self.plurals = StrTable.Slice(plurals^)
        self.plural_forms_table = plural_forms^
        self.locale_list = locales^
        self.messages = MessageStore.Slice(messages^)
        var tags = List[String]()
        for l in self.locale_list:
            tags.append(l.tag())
        self.parents = fallback_parents(tags)
        self.revision_count = 0
        self.tracked = None

    @staticmethod
    def new(
        var keys: List[String],
        var plurals: List[String],
        var plural_forms: List[List[Int]],
        var locales: List[LocaleInfo],
        var messages: List[Messages],
    ) -> Catalog:
        return Catalog(KeyTable.Slice(keys^), plurals^, plural_forms^, locales^, messages^)

    @staticmethod
    def new_packed(
        var keys: PackedKeys,
        var plurals: List[String],
        var plural_forms: List[List[Int]],
        var locales: List[LocaleInfo],
        var messages: List[Messages],
    ) -> Catalog:
        return Catalog(KeyTable.Packed(keys^), plurals^, plural_forms^, locales^, messages^)

    def with_packed_plurals(var self, pool: String, offs: List[Int]) -> Catalog:
        self.plurals = StrTable.Packed(pool, offs.copy())
        return self^

    def with_split_messages(
        var self, source: Messages, rest: List[Messages], web_pool: String, web_offs: List[Int]
    ) -> Catalog:
        self.messages = MessageStore.Split(source.copy(), rest.copy(), StrTable.Packed(web_pool, web_offs.copy()))
        return self^

    def with_embedded_messages(
        var self,
        text: String,
        text_offs: List[Int],
        spans: List[UInt8],
        spans_offs: List[Int],
        slots: List[Messages],
    ) -> Catalog:
        self.messages = MessageStore.PackedEmbedded(
            text, text_offs.copy(), spans.copy(), spans_offs.copy(), slots.copy()
        )
        return self^

    def revision(self) -> Int:
        """Counts each time a previously unloaded locale is published. Records no read."""
        return self.revision_count

    def token(mut self, mut st: TrackedState) -> TrackedToken:
        """The reactive token touched whenever a locale is published. Records no read."""
        if not self.tracked:
            self.tracked = Optional[Tracked[Int]](Tracked[Int](0, st))
        return self.tracked.value().token()

    def missing_chain(self, locale: Int) -> List[Int]:
        var out = List[Int]()
        if locale < 0 or locale >= len(self.locale_list):
            return out^
        for idx in self.fallback_chain(locale):
            if not self.present(idx):
                out.append(idx)
        return out^

    def web_assets(self, locale: Int) -> Optional[WebAssets]:
        return self.messages.web_assets(locale)

    def _notify_loaded(mut self, mut st: TrackedState):
        self.revision_count += 1
        if self.tracked:
            self.tracked.value().touch(st)

    def keys(self) -> List[String]:
        return self.unpacked_keys.copy()

    def key_count(self) -> Int:
        return self.keys_table.len()

    def find_key(self, name: String) -> Optional[Key]:
        var idx = self.keys_table.find(name)
        if idx:
            return Key(idx.value())
        return None

    def locales(self) -> List[LocaleInfo]:
        return self.locale_list.copy()

    def get_message(self, locale: Int, key: Int) -> Optional[String]:
        return self.messages.get_message(locale, key)

    def get_message_isolated(self, locale: Int, key: Int) -> Optional[String]:
        return self.messages.get_message_isolated(locale, key)

    def is_rtl(self, locale: Int) -> Bool:
        if locale < 0 or locale >= len(self.locale_list):
            return False
        return self.locale_list[locale].rtl()

    def fallback_chain(self, locale: Int) -> List[Int]:
        """`locale` followed by its BCP 47 parents in this catalog, ending at source locale 0."""
        var chain = FallbackChain(self.parents, locale)
        return chain.to_list()

    def present(self, locale: Int) -> Bool:
        return self.messages.present(locale)

    def load_json(mut self, locale: Int, json: String, mut st: TrackedState) raises:
        """Fills a locale the build left for run time from one JSON object of key to message."""
        if not self.messages.slot(locale):
            raise Error(no_locale(locale))
        if self.messages.present(locale):
            return
        var map = _parse_json_messages(json)
        var built = self.keys_table.blob(map)
        self._publish(locale, built[0].copy(), built[1].copy(), st)

    def _publish(mut self, locale: Int, var text: String, var spans: List[UInt8], mut st: TrackedState):
        var r = published(self.messages, locale, text^, spans^)
        if r[0]:
            self.messages = r[1].copy()
            self._notify_loaded(st)

    def load_blob(mut self, locale: Int, text: String, spans: List[UInt8], mut st: TrackedState) raises:
        """Fills a locale left for run time from a build's `(text, spans)` blob, validating it first."""
        if not self.messages.slot(locale):
            raise Error(no_locale(locale))
        if self.messages.present(locale):
            return
        validate_spans(text, spans, self.key_count())
        self._publish(locale, text.copy(), spans.copy(), st)

    def load_blob_owned(mut self, locale: Int, var text: String, var spans: List[UInt8], mut st: TrackedState) raises:
        self.load_blob(locale, text, spans, st)

    def plural_forms(self, key: PluralKey) -> List[Optional[Int]]:
        """The key index for each CLDR category of a plural base, in category order."""
        var out = List[Optional[Int]]()
        var ok = key.value >= 0 and key.value < len(self.plural_forms_table)
        for c in range(6):
            if ok and c < len(self.plural_forms_table[key.value]):
                var k = self.plural_forms_table[key.value][c]
                if k != MISSING_FORM:
                    out.append(Optional[Int](k))
                    continue
            out.append(None)
        return out^

    def plural_name(self, key: PluralKey) -> String:
        var n = self.plurals.get(key.value)
        if n:
            return n.value()
        return String()
