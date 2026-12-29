# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/src/lib.rs (public API)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Public entry points of rune_url.

Rust `Url::parse`, `Url::join`, `Url::parse_with_params`, `Url::query_pairs`, `Url::origin`,
`Url::from_file_path` and friends become free functions here (see url.mojo for why).
Setters are in mutate.mojo, the form codec in form.mojo, path conversion in file_path.mojo.
"""

from rune_url.error import ParseError, parse_error_display, parse_error_name
from rune_url.file_path import (
    from_directory_path,
    from_file_path,
    from_unix_file_path,
    from_windows_file_path,
    to_file_path,
    to_unix_file_path,
    to_windows_file_path,
)
from rune_url.form import FormPair, Serializer, form_parse
from rune_url.host import Host, host_display
from rune_url.mutate import commit_query, query_pairs_mut
from rune_url.parser.mod import parse_url
from rune_url.percent import utf8_percent_encode
from rune_url.url import Origin, Url, default_port, origin_ascii, origin_is_tuple


def parse(input: String) raises -> Url:
    """Parses an absolute URL string."""
    return parse_url(input, None)


def parse_with_base(input: String, base: Optional[Url]) raises -> Url:
    """Rust `Url::options().base_url(base).parse(input)`."""
    return parse_url(input, base.copy())


def join(base: Url, input: String) raises -> Url:
    """Parses `input` relative to `base`."""
    return parse_url(input, base.copy())


def parse_with_params(input: String, pairs: List[FormPair]) raises -> Url:
    """Parses an absolute URL and appends application/x-www-form-urlencoded pairs."""
    var url = parse(input)
    if len(pairs) > 0:
        var ser = query_pairs_mut(url)
        ser.extend_pairs(pairs)
        commit_query(url, ser)
    return url^


def query_pairs(url: Url) -> List[FormPair]:
    var q = url.query()
    var text = q.value().copy() if q else String()
    return form_parse(text.as_bytes())


def default_port_for_scheme(scheme: String) -> Optional[UInt16]:
    return default_port(scheme)


def origin(url: Url) -> Origin:
    return url.origin()
