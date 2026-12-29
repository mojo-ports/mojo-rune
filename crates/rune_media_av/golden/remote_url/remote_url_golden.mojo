# Golden driver: prints the same lines as golden/remote_url/src/main.rs (the upstream rune-media-av
# remote/url.rs and remote/url/host.rs compiled by rustc). Diff the two outputs.
from rune_media_av.remote.mod import RemoteError
from rune_media_av.remote.protocol import Header
from rune_media_av.remote.url.mod import (
    RedirectGuard,
    RedirectStep,
    UrlPolicy,
    ValidatedUrl,
    is_sensitive_header,
    remote_error_from_error,
    scheme_str,
    strip_sensitive_headers,
    validate_custom_header,
)


comptime N_ITER: Int = 1200
comptime SEED: Int = 20261229

def schemes() -> List[String]:
    return strs("http://", "https://", "HTTPS://", "Http://", "ftp://", "", "//", "https:/")


def strs(*items: String) -> List[String]:
    var out = List[String]()
    for x in items:
        out.append(String(x))
    return out^


def hosts() -> List[String]:
    return strs(
        "example.com", "CDN.Example.com", "localhost", "127.0.0.1", "10.1.2.3", "192.168.0.9",
        "169.254.169.254", "[::1]", "[fe80::1]", "[::ffff:127.0.0.1]", "[2001:db8::1]", "evil.test",
        "0x7f.1", "2130706433", "example.com:8080", "example.com:0", "example.com:99999",
        "user:pw@example.com", "exa mple.com", "bad\x01host", "", "[::1", "fd00::5",
        "metadata.google.internal", "a.b.c.d.e.f", "cdn.example.com:443", "example.com.",
    )


def paths() -> List[String]:
    return strs(
        "", "/", "/a/b.mp4", "/v?x=1&y=2", "/p#frag", "?q=1", "/%zz/x", "/with space", "/u/../v",
        "/a\t", "/media/clip.mp4?token=abc",
    )


def locations() -> List[String]:
    return strs(
        "/next", "next.mp4", "?r=2", "//other.test/x", "https://example.com/", "http://example.com/",
        "http://localhost/", "", "  /trim  ", "https://evil.test/x", "ftp://x/y", "/loop",
        "/a\r\nb", "https://example.com:8080/", "../up", "https://127.0.0.1/", "https://user@example.com/",
        "/a b", "/media/clip.mp4", "https://cdn.example.com/x",
    )


def header_names() -> List[String]:
    return strs(
        "Accept", "authorization", "Range", "X-Token", "cookie", "Host", "x-api-key", "bad name", "",
        "X-Ok", "Content-Length", "Set-Cookie", "proxy-authorization", "If-Range", "X-Trace",
    )


def header_values() -> List[String]:
    return strs("v", "a\rb", "a\nb", "a\x00b", "ok value", "")


struct Lcg(Movable):
    var state: Int

    def __init__(out self, seed: Int):
        self.state = seed

    def next(mut self) -> Int:
        self.state = (self.state * 1103515245 + 12345) % 2147483648
        return self.state >> 8

    def pick(mut self, xs: List[String]) -> String:
        var idx = self.next() % len(xs)
        return xs[idx]


def policy(i: Int) -> UrlPolicy:
    var r = i % 5
    if r == 0:
        return UrlPolicy.strict()
    if r == 1:
        return UrlPolicy.https_only()
    if r == 2:
        return UrlPolicy.allow_local_dev()
    if r == 3:
        var hs = List[String]()
        hs.append("example.com")
        hs.append("cdn.example.com")
        return UrlPolicy.strict().with_allowed_hosts(hs^)
    var p = UrlPolicy.strict()
    p.max_redirects = 2
    p.allow_https_downgrade = True
    p.strip_credentials_on_cross_origin = False
    return p^


def opt_port(u: ValidatedUrl) -> String:
    var p = u.port()
    if p:
        return String(p.value())
    return "-"


def try_parse(raw: String, pol: UrlPolicy, mut err: String) -> Optional[ValidatedUrl]:
    try:
        return ValidatedUrl.parse(raw, pol)
    except e:
        err = remote_error_from_error(e).to_string()
    return None


def try_resolve(u: ValidatedUrl, loc: String, pol: UrlPolicy, mut err: String) -> Optional[ValidatedUrl]:
    try:
        return u.resolve_redirect(loc, pol)
    except e:
        err = remote_error_from_error(e).to_string()
    return None


def try_step(mut chain: RedirectGuard, loc: String, pol: UrlPolicy, mut err: String) -> Optional[RedirectStep]:
    try:
        return chain.step(loc, pol)
    except e:
        err = remote_error_from_error(e).to_string()
    return None


def yn(b: Bool) -> String:
    return "true" if b else "false"


def main() raises:
    var rng = Lcg(SEED)
    var sch_list = schemes()
    var hs = hosts()
    var ps = paths()
    var locs = locations()
    var names = header_names()
    var values = header_values()
    for i in range(N_ITER):
        var pol = policy(i)
        var raw = rng.pick(sch_list) + rng.pick(hs) + rng.pick(ps)
        var err = String()
        var parsed = try_parse(raw, pol, err)
        if parsed:
            var u = parsed.value().copy()
            var uport = opt_port(u)
            var sch = scheme_str(u.scheme())
            print(
                "parse ok " + u.as_str() + " scheme=" + sch + " host=" + u.host() + " port=" + uport
                + " eff=" + String(u.effective_port()) + " path=" + u.path()
                + " pq=" + u.path_and_query()
            )
            var loc1 = rng.pick(locs)
            var rerr = String()
            var resolved = try_resolve(u, loc1, pol, rerr)
            if resolved:
                print("resolve ok " + resolved.value().as_str())
            else:
                print("resolve err " + rerr)
            var chain = RedirectGuard.new(u.copy())
            for _ in range(3):
                var loc = rng.pick(locs)
                var serr = String()
                var step = try_step(chain, loc, pol, serr)
                if step:
                    var s = step.value().copy()
                    print(
                        "step ok hop=" + String(s.hop) + " next=" + s.next_url.as_str()
                        + " cross=" + yn(s.cross_origin) + " strip=" + yn(s.strip_credentials)
                    )
                else:
                    print("step err " + serr)
        else:
            print("parse err " + err)
        var name = rng.pick(names)
        var value = rng.pick(values)
        try:
            validate_custom_header(name, value)
            print("hdr ok")
        except e:
            print("hdr err " + remote_error_from_error(e).to_string())
        print("sensitive " + yn(is_sensitive_header(name)))
        var headers = List[Header]()
        for _ in range(3):
            var n = rng.pick(names)
            var v = rng.pick(values)
            headers.append(Header(n, v))
        strip_sensitive_headers(headers)
        var kept = String()
        for j in range(len(headers)):
            if j > 0:
                kept += ","
            kept += headers[j].name
        print("strip " + kept)
