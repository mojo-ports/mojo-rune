# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/remote/url_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Step 154.15 test port: 7 upstream tests, 7 ported, 0 not ported.
# Thread rule: none of the ported tests use threads, atomics or locks.
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_media_av.remote.fetch import FETCH_GET, FetchRequest
from rune_media_av.remote.protocol import Header
from rune_media_av.remote.url.host import IpLiteral
from rune_media_av.remote.url.mod import (
    MAX_REDIRECTS_CAP,
    RedirectGuard,
    SCHEME_HTTP,
    SCHEME_HTTPS,
    UrlPolicy,
    ValidatedUrl,
    remote_error_from_error,
    validate_custom_header,
)


def _v4(a: Int, b: Int, c: Int, d: Int) -> IpLiteral:
    var o = List[UInt8]()
    o.append(UInt8(a))
    o.append(UInt8(b))
    o.append(UInt8(c))
    o.append(UInt8(d))
    return IpLiteral(False, o^)


def _v6(segs: List[Int]) -> IpLiteral:
    var o = List[UInt8]()
    for s in segs:
        o.append(UInt8(s >> 8))
        o.append(UInt8(s & 0xFF))
    return IpLiteral(True, o^)


def _ip_ok(policy: UrlPolicy, ip: IpLiteral) -> Bool:
    """True when `policy.validate_ip` accepts `ip`."""
    try:
        policy.validate_ip(ip)
    except:
        return False
    return True


def _parse_kind(raw: String, policy: UrlPolicy) -> String:
    """Error kind (`RemoteError.kind`) for a failed parse, or `OK` when it parses."""
    try:
        _ = ValidatedUrl.parse(raw, policy)
    except e:
        return remote_error_from_error(e).kind
    return "OK"


def _step_kind(mut chain: RedirectGuard, location: String, policy: UrlPolicy) -> String:
    """Error kind of a failed `chain.step`, or `OK` when the hop is accepted."""
    try:
        _ = chain.step(location, policy)
    except e:
        return remote_error_from_error(e).kind
    return "OK"


def _contains(hay: String, needle: String) -> Bool:
    var idx = hay.find(needle)
    if idx:
        return idx.value() >= 0
    return False


def test_parses_valid_http_and_https_urls_and_strips_fragment() raises:
    var policy = UrlPolicy.strict()
    var https = ValidatedUrl.parse("HTTPS://Media.Example.COM:443/clips/a.mp4?tok=1#t=10", policy)
    assert_equal(https.scheme(), SCHEME_HTTPS)
    assert_equal(https.host(), "media.example.com")
    assert_equal(https.effective_port(), UInt16(443))
    assert_equal(https.path(), "/clips/a.mp4")
    assert_equal(https.path_and_query(), "/clips/a.mp4?tok=1")
    assert_equal(https.as_str(), "https://media.example.com/clips/a.mp4?tok=1")

    var custom_port = ValidatedUrl.parse("http://93.184.216.34:8080/video.mp4", policy)
    assert_equal(custom_port.scheme(), SCHEME_HTTP)
    assert_equal(custom_port.port().value(), UInt16(8080))
    assert_equal(custom_port.as_str(), "http://93.184.216.34:8080/video.mp4")

    var public_v6 = ValidatedUrl.parse(
        "https://[2606:2800:220:1:248:1893:25c8:1946]/clip.mp4", policy
    )
    assert_equal(public_v6.host(), "2606:2800:220:1:248:1893:25c8:1946")


def test_rejects_disallowed_schemes_and_malformed_urls() raises:
    var policy = UrlPolicy.strict()
    var bad = List[String]()
    bad.append("")
    bad.append("clip.mp4")
    bad.append("file:///etc/passwd")
    bad.append("ftp://example.com/clip.mp4")
    bad.append("javascript:alert(1)")
    bad.append("data:video/mp4;base64,AAAA")
    bad.append("gopher://example.com/1")
    bad.append("https://user:pass@example.com/clip.mp4")
    bad.append("https://example.com\\@169.254.169.254/clip.mp4")
    bad.append("https://example.com/clip.mp4\r\nX-Injected: 1")
    bad.append("https://example.com:0/clip.mp4")
    bad.append("https://example.com:99999/clip.mp4")
    for url in bad:
        assert_true(_parse_kind(url, policy) != "OK")

    var https_only = UrlPolicy.https_only()
    assert_equal(_parse_kind("http://example.com/clip.mp4", https_only), "InvalidUrl")


def test_blocks_ssrf_loopback_private_link_local_metadata_and_obfuscated_ips() raises:
    var policy = UrlPolicy.strict()
    var blocked = List[String]()
    blocked.append("http://localhost/clip.mp4")
    blocked.append("http://sub.localhost/clip.mp4")
    blocked.append("http://localhost./clip.mp4")
    blocked.append("http://printer.local/clip.mp4")
    blocked.append("http://metadata.google.internal/computeMetadata/v1/")
    blocked.append("http://127.0.0.1/clip.mp4")
    blocked.append("http://127.255.0.1/clip.mp4")
    blocked.append("http://10.0.0.1/clip.mp4")
    blocked.append("http://172.16.0.1/clip.mp4")
    blocked.append("http://192.168.1.50/clip.mp4")
    blocked.append("http://169.254.169.254/latest/meta-data/")
    blocked.append("http://0.0.0.0/clip.mp4")
    blocked.append("http://100.64.0.1/clip.mp4")
    blocked.append("http://[::1]/clip.mp4")
    blocked.append("http://[::]/clip.mp4")
    blocked.append("http://[fe80::1]/clip.mp4")
    blocked.append("http://[fc00::1]/clip.mp4")
    blocked.append("http://[fd12:3456::1]/clip.mp4")
    blocked.append("http://[::ffff:127.0.0.1]/clip.mp4")
    blocked.append("http://[::ffff:169.254.169.254]/clip.mp4")
    blocked.append("http://[64:ff9b::169.254.169.254]/clip.mp4")
    blocked.append("http://[2002:7f00:0001::1]/clip.mp4")
    blocked.append("http://[2001::1]/clip.mp4")
    blocked.append("http://[2001::4136:e378:8000:63bf:5601:5601]/clip.mp4")
    blocked.append("http://[2001:0:4136:e378:8000:63bf:80ff:fffe]/clip.mp4")
    blocked.append("http://2130706433/clip.mp4")
    blocked.append("http://0x7f000001/clip.mp4")
    blocked.append("http://0177.0.0.1/clip.mp4")
    for url in blocked:
        assert_equal(_parse_kind(url, policy), "BlockedHost")

    assert_true(_ip_ok(policy, _v4(93, 184, 216, 34)))
    var pub6 = List[Int]()
    pub6.append(0x2001)
    pub6.append(0x4860)
    pub6.append(0x4860)
    pub6.append(0)
    pub6.append(0)
    pub6.append(0)
    pub6.append(0)
    pub6.append(0x8888)
    assert_true(_ip_ok(policy, _v6(pub6)))
    assert_false(_ip_ok(policy, _v4(169, 254, 169, 254)))
    var lo6 = List[Int]()
    for _ in range(7):
        lo6.append(0)
    lo6.append(1)
    assert_false(_ip_ok(policy, _v6(lo6)))
    var teredo = List[Int]()
    teredo.append(0x2001)
    teredo.append(0)
    teredo.append(0x4136)
    teredo.append(0xE378)
    teredo.append(0x8000)
    teredo.append(0x63BF)
    teredo.append(0x5601)
    teredo.append(0x5601)
    assert_false(_ip_ok(policy, _v6(teredo)))


def test_local_dev_policy_allows_localhost_but_still_blocks_non_http_and_userinfo() raises:
    var policy = UrlPolicy.allow_local_dev()
    _ = ValidatedUrl.parse("http://127.0.0.1:3000/media/clip.mp4", policy)
    _ = ValidatedUrl.parse("http://localhost:8080/media/clip.mp4", policy)
    assert_true(_parse_kind("file:///tmp/clip.mp4", policy) != "OK")
    assert_true(_parse_kind("http://user:pass@localhost/clip.mp4", policy) != "OK")


def test_host_allowlist_restricts_targets() raises:
    var hosts = List[String]()
    hosts.append("cdn.example.com")
    var policy = UrlPolicy.strict().with_allowed_hosts(hosts^)
    _ = ValidatedUrl.parse("https://cdn.example.com/a.mp4", policy)
    assert_equal(_parse_kind("https://other.example.com/a.mp4", policy), "BlockedHost")


def test_redirect_guard_enforces_hops_loops_downgrade_ssrf_and_credential_stripping() raises:
    var policy = UrlPolicy.strict()
    policy.max_redirects = 3

    var start = ValidatedUrl.parse("https://origin.example.com/v1/clip.mp4", policy)
    var chain = RedirectGuard.new(start^)

    # Same-origin relative redirect preserves credentials.
    var step1 = chain.step("/v2/clip.mp4", policy)
    assert_false(step1.cross_origin)
    assert_false(step1.strip_credentials)
    assert_equal(step1.next_url.as_str(), "https://origin.example.com/v2/clip.mp4")

    # Cross-origin HTTPS redirect strips credentials.
    var step2 = chain.step("https://cdn.example.net/blobs/abc.mp4", policy)
    assert_true(step2.cross_origin)
    assert_true(step2.strip_credentials)

    # HTTPS to HTTP downgrade rejected.
    assert_equal(
        _step_kind(chain, "http://cdn.example.net/blobs/abc.mp4", policy), "RedirectRejected"
    )
    # SSRF redirect rejected.
    assert_equal(
        _step_kind(chain, "https://169.254.169.254/latest/meta-data/", policy), "BlockedHost"
    )
    # Loop back to a visited URL rejected.
    assert_equal(
        _step_kind(chain, "https://origin.example.com/v1/clip.mp4", policy), "RedirectRejected"
    )

    # 3rd hop succeeds; 4th exceeds max_redirects=3.
    _ = chain.step("https://cdn2.example.net/blobs/abc.mp4", policy)
    assert_equal(
        _step_kind(chain, "https://cdn3.example.net/blobs/abc.mp4", policy), "RedirectRejected"
    )

    # Hard ceiling clamps excessive max_redirects.
    policy.max_redirects = 999
    assert_equal(policy.effective_max_redirects(), MAX_REDIRECTS_CAP)


def test_header_validation_blocks_crlf_and_reserved_headers_and_debug_redacts_secrets() raises:
    validate_custom_header("Authorization", "Bearer secret-token-123")
    validate_custom_header("X-Custom-Id", "abc-123")

    var rejected = List[List[String]]()
    rejected.append(["Authorization", "Bearer ok\r\nX-Evil: 1"])
    rejected.append(["Bad Name", "value"])
    rejected.append(["Range", "bytes=0-10"])
    rejected.append(["Host", "evil.example.com"])
    rejected.append(["Transfer-Encoding", "chunked"])
    for pair in rejected:
        var failed = False
        try:
            validate_custom_header(pair[0], pair[1])
        except:
            failed = True
        assert_true(failed)

    var url = ValidatedUrl.parse("https://cdn.example.com/clip.mp4", UrlPolicy.strict())
    var headers = List[Header]()
    headers.append(Header("Authorization", "Bearer super-secret-xyz"))
    var req = FetchRequest(FETCH_GET, url^, None, headers^, None, 5000, 4096)
    var dbg = req.debug_string()
    assert_true(_contains(dbg, "Authorization"))
    assert_false(_contains(dbg, "super-secret-xyz"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
