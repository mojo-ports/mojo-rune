# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/src/form.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`application/x-www-form-urlencoded` parser and serializer (WHATWG URL section 5).

Deviations: iterators become eager Lists (`parse` returns List[FormPair]) or Strings
(`byte_serialize` returns the joined text). `Target`/`Serializer<T>` is one `Serializer` over a
String buffer; `finish()` returns the String (the URL write-back is `mutate.commit_query`).
Method chaining (`-> &mut Self`) is replaced by separate calls. `from_utf8_lossy` is
`percent.utf8_lossy`.
"""

from rune_url.percent import APPLICATION_WWW_FORM_URLENCODED, find_byte, find_either, decode_hex_pair, utf8_lossy


struct FormPair(Copyable, Movable):
    var name: String
    var value: String

    def __init__(out self, var name: String, var value: String):
        self.name = name^
        self.value = value^


def _push_hex_percent(mut out: String, byte: UInt8):
    var hex = "0123456789ABCDEF".as_bytes()
    out += "%"
    out.append(Codepoint(unsafe_unchecked_codepoint=UInt32(hex[Int(byte >> 4)])))
    out.append(Codepoint(unsafe_unchecked_codepoint=UInt32(hex[Int(byte & 15)])))


def _push_form_byte(mut out: String, byte: UInt8):
    """One byte of the form serializer: space becomes '+', encoded bytes become %XX."""
    if byte == 32:
        out += "+"
    elif APPLICATION_WWW_FORM_URLENCODED.should_percent_encode(byte):
        _push_hex_percent(out, byte)
    else:
        out.append(Codepoint(unsafe_unchecked_codepoint=UInt32(byte)))


def byte_serialize[o: ImmOrigin](input: Span[UInt8, o]) -> String:
    """Rust `byte_serialize`, with all chunks joined."""
    var out = String()
    for i in range(len(input)):
        _push_form_byte(out, input[i])
    return out^


def _decode_component[o: ImmOrigin](input: Span[UInt8, o]) -> String:
    """`+` becomes a space, valid `%XX` is decoded, the rest is copied; then lossy UTF-8."""
    var out = List[UInt8]()
    var n = len(input)
    var i = 0
    while i < n:
        if input[i] == 43:
            out.append(32)
            i += 1
        elif input[i] == 37 and i + 2 < n and decode_hex_pair(input[i + 1], input[i + 2]) >= 0:
            out.append(UInt8(decode_hex_pair(input[i + 1], input[i + 2])))
            i += 3
        else:
            out.append(input[i])
            i += 1
    return utf8_lossy(Span(out))


def form_parse[o: ImmOrigin](input: Span[UInt8, o]) -> List[FormPair]:
    """Rust `form::parse`: (name, value) pairs of an urlencoded byte string."""
    var pairs = List[FormPair]()
    var rest = input
    while len(rest) > 0:
        var idx = find_either(rest, 38, 61)  # '&' or '='
        if idx >= 0 and rest[idx] == 38:
            var chunk = rest[:idx]
            rest = rest[idx + 1 :]
            if idx == 0:
                continue
            pairs.append(FormPair(_decode_component(chunk), String()))
        elif idx >= 0:
            var name = rest[:idx]
            var after = rest[idx + 1 :]
            var amp = find_byte(after, 38)
            var value: Span[UInt8, o]
            if amp >= 0:
                value = after[:amp]
                rest = after[amp + 1 :]
            else:
                value = after
                rest = after[len(after) :]
            pairs.append(FormPair(_decode_component(name), _decode_component(value)))
        else:
            var chunk = rest
            rest = rest[len(rest) :]
            pairs.append(FormPair(_decode_component(chunk), String()))
    return pairs^


struct Serializer(Movable):
    """Incremental urlencoded serializer over a String, pairs start at `start_position`."""

    var target: String
    var start_position: Int

    def __init__(out self, var target: String, start_position: Int) raises:
        var n = target.byte_length()
        var tb = target.as_bytes()
        if start_position > n or (start_position < n and (tb[start_position] & 0xC0) == 0x80):
            raise Error("start_position out of bounds or not on a UTF-8 char boundary")
        self.target = target^
        self.start_position = start_position

    def clear(mut self):
        var kept = String(unsafe_from_utf8=self.target.as_bytes()[0 : self.start_position])
        self.target = kept^

    def _sep(self) -> Bool:
        return self.target.byte_length() > self.start_position

    def append_pair(mut self, name: String, value: String):
        if self._sep():
            self.target += "&"
        _push_all(self.target, name)
        self.target += "="
        _push_all(self.target, value)

    def append_key_only(mut self, name: String):
        if self._sep():
            self.target += "&"
        _push_all(self.target, name)

    def extend_pairs(mut self, pairs: List[FormPair]):
        for i in range(len(pairs)):
            self.append_pair(pairs[i].name, pairs[i].value)

    def extend_keys_only(mut self, keys: List[String]):
        for i in range(len(keys)):
            self.append_key_only(keys[i])

    def finish(self) -> String:
        return self.target.copy()


def _push_all(mut out: String, text: String):
    var b = text.as_bytes()
    for i in range(len(b)):
        _push_form_byte(out, b[i])


def encode_pairs(pairs: List[FormPair]) raises -> String:
    var ser = Serializer(String(), 0)
    ser.extend_pairs(pairs)
    return ser.finish()
