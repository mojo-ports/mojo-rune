# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/spotlight.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""System search indexing: item model, validation and argument normalization.

Deviations: errors are raised as `Error` whose text is the Rust Display text with a prefix
(`"Unsupported: ..."`, `"Invalid: ..."`, `"Failed: ..."`), since Mojo 1.3 has no error enum payloads
in `raises`. `headless` is a parameter instead of `app::is_headless()`. Non-macOS behaviour is ported
(`spotlight_available` is False; index/delete return Unsupported after validation). The macOS
CoreSpotlight backend, its queue, and the completion callback of `spotlight_replace_domain_then`
are not ported here (callbacks cannot be closures in Mojo 1.3); `replace_domain_validate` covers the
synchronous validation step.
"""


comptime DEFAULT_CONTENT_TYPE = "public.content"
comptime PNG_SIGNATURE_LEN = 8


def _has_nul(s: String) -> Bool:
    for b in s.as_bytes():
        if b == 0:
            return True
    return False


def _nul() -> String:
    var out = String()
    out.append(Codepoint(unsafe_unchecked_codepoint=UInt32(0)))
    return out


def normalize_text(raw: String) -> String:
    var trimmed = String(raw.strip())
    if trimmed.byte_length() == 0:
        return String()
    if _has_nul(trimmed):
        return String(trimmed.replace(_nul(), "").strip())
    return trimmed


def normalize_optional(raw: String) -> Optional[String]:
    var trimmed = String(raw.strip())
    if trimmed.byte_length() == 0:
        return None
    if _has_nul(trimmed):
        var cleaned = String(trimmed.replace(_nul(), "").strip())
        if cleaned.byte_length() == 0:
            return None
        return cleaned
    return trimmed


def _has_control_or_space(s: String) -> Bool:
    for b in s.as_bytes():
        if b <= 32 or b == 127:
            return True
    return False


def is_valid_png_header(bytes: List[UInt8]) -> Bool:
    var sig: List[UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    if len(bytes) < PNG_SIGNATURE_LEN:
        return False
    for i in range(PNG_SIGNATURE_LEN):
        if bytes[i] != sig[i]:
            return False
    return True


def is_valid_thumbnail_url(url: String) -> Bool:
    for b in url.as_bytes():
        if b < 32 or b == 127:
            return False
    if url.startswith("file://"):
        var rest = String(url[byte=7:])
        if rest.startswith("localhost"):
            var tail = String(rest[byte=9:])
            return tail.startswith("/") and tail.byte_length() > 1
        return rest.startswith("/") and rest.byte_length() > 1
    return url.startswith("/") and url.byte_length() > 1


def system_time_to_unix_secs(after_epoch: Bool, secs: UInt64) -> Int64:
    # Rust: duration_since(UNIX_EPOCH) Ok -> i64::try_from(secs).unwrap_or(MAX);
    # Err -> i64::try_from(secs).map_or(MIN, |v| -v).
    if after_epoch:
        if secs > UInt64(Int64.max):
            return Int64.max
        return Int64(secs)
    if secs > UInt64(Int64.max):
        return Int64.min
    return -Int64(secs)


@fieldwise_init
struct SpotlightItem(Copyable, Movable):
    var id: String
    var title: String
    var domain: Optional[String]
    var description: Optional[String]
    var keywords: List[String]
    var content_type: String
    var thumbnail_png: Optional[List[UInt8]]
    var thumbnail_url: Optional[String]
    var expiration_unix_secs: Optional[Int64]

    def __init__(out self, id: String, title: String):
        self.id = normalize_text(id)
        self.title = normalize_text(title)
        self.domain = None
        self.description = None
        self.keywords = List[String]()
        self.content_type = String(DEFAULT_CONTENT_TYPE)
        self.thumbnail_png = None
        self.thumbnail_url = None
        self.expiration_unix_secs = None

    def domain_set(var self, domain: String) -> SpotlightItem:
        self.domain = normalize_optional(domain)
        return self^

    def description_set(var self, description: String) -> SpotlightItem:
        self.description = normalize_optional(description)
        return self^

    def keyword(var self, keyword: String) -> SpotlightItem:
        var word = normalize_optional(keyword)
        if word:
            var w = word.value()
            var found = False
            for existing in self.keywords:
                if existing == w:
                    found = True
                    break
            if not found:
                self.keywords.append(w^)
        return self^

    def content_type_set(var self, content_type: String) -> SpotlightItem:
        var c = normalize_optional(content_type)
        if c:
            self.content_type = c.value()
        else:
            self.content_type = String(DEFAULT_CONTENT_TYPE)
        return self^

    def thumbnail_png_set(var self, bytes: List[UInt8]) -> SpotlightItem:
        if len(bytes) == 0:
            self.thumbnail_png = None
        else:
            self.thumbnail_png = bytes.copy()
        return self^

    def thumbnail_url_set(var self, url: String) -> SpotlightItem:
        self.thumbnail_url = normalize_optional(url)
        return self^

    def expiration_set(var self, unix_secs: Int64) -> SpotlightItem:
        self.expiration_unix_secs = unix_secs
        return self^

    def validate(self) raises:
        if self.id.byte_length() == 0:
            raise Error("Invalid: spotlight item id must not be empty")
        if self.title.byte_length() == 0:
            raise Error("Invalid: spotlight item title must not be empty")
        if self.content_type.byte_length() == 0 or _has_control_or_space(self.content_type):
            raise Error("Invalid: spotlight content_type must be a valid Uniform Type Identifier")
        if self.thumbnail_png:
            if not is_valid_png_header(self.thumbnail_png.value()):
                raise Error("Invalid: spotlight thumbnail_png must be PNG-encoded bytes")
        if self.thumbnail_url:
            if not is_valid_thumbnail_url(self.thumbnail_url.value()):
                raise Error("Invalid: spotlight thumbnail_url must be a local file:// URL or absolute path")


def spotlight_available(headless: Bool) -> Bool:
    # Non-macOS: always False (the macOS CoreSpotlight probe is not ported).
    return False


def validate_id(raw: String) raises -> String:
    var id = normalize_text(raw)
    if id.byte_length() == 0:
        raise Error("Invalid: spotlight item id must not be empty")
    return id


def validate_ids(raws: List[String]) raises -> List[String]:
    var out = List[String]()
    for raw in raws:
        out.append(validate_id(raw))
    return out^


def validate_domain(domain: String) raises -> String:
    var d = normalize_text(domain)
    if d.byte_length() == 0:
        raise Error("Invalid: spotlight domain must not be empty")
    return d


def effective_domain(item: SpotlightItem, default_domain: Optional[String]) -> Optional[String]:
    if item.domain:
        return item.domain.value()
    return default_domain


def spotlight_index(items: List[SpotlightItem], headless: Bool) raises:
    for item in items:
        item.validate()
    if headless:
        return
    raise Error("Unsupported: Spotlight indexing is unavailable on this platform")


def spotlight_delete(ids: List[String], headless: Bool) raises:
    _ = validate_ids(ids)
    if headless:
        return
    raise Error("Unsupported: Spotlight indexing is unavailable on this platform")


def spotlight_delete_domain(domain: String, headless: Bool) raises:
    _ = validate_domain(domain)
    if headless:
        return
    raise Error("Unsupported: Spotlight indexing is unavailable on this platform")


def spotlight_delete_all(headless: Bool) raises:
    if headless:
        return
    raise Error("Unsupported: Spotlight indexing is unavailable on this platform")


def replace_domain_validate(domain: String, items: List[SpotlightItem], headless: Bool) raises -> String:
    # Validates like replace_domain_with_headless; returns the normalized domain. On a headless
    # run the Rust callback would receive Ok(()) synchronously; here the caller sees the return.
    var d = validate_domain(domain)
    for item in items:
        item.validate()
    if headless:
        return d
    raise Error("Unsupported: Spotlight indexing is unavailable on this platform")
