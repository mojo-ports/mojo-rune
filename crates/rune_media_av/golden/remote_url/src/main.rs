// Golden driver: prints the same lines as golden/remote_url/remote_url_golden.mojo. The upstream
// rune-media-av remote/url.rs (copied by build.rs with `//!` turned into `//`) and remote/url/host.rs
// are compiled unchanged. RemoteError is copied from upstream
// remote/mod.rs, restricted to the four variants url.rs and url/host.rs construct; their Display
// text is verbatim. Diff the two outputs.
#![allow(dead_code)]

use std::fmt;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RemoteError {
    InvalidUrl(String),
    BlockedHost(String),
    RedirectRejected(String),
    InvalidHeader(String),
}

impl fmt::Display for RemoteError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidUrl(msg) => write!(f, "invalid remote media URL: {msg}"),
            Self::BlockedHost(msg) => write!(f, "remote host blocked by URL policy: {msg}"),
            Self::RedirectRejected(msg) => write!(f, "remote redirect rejected: {msg}"),
            Self::InvalidHeader(msg) => write!(f, "invalid HTTP header: {msg}"),
        }
    }
}

mod url {
    pub mod host {
        include!(concat!(env!("OUT_DIR"), "/host.rs"));
    }
    include!(concat!(env!("OUT_DIR"), "/url.rs"));
}

use url::{RedirectGuard, UrlPolicy, ValidatedUrl};

struct Lcg(i64);

impl Lcg {
    fn next(&mut self) -> i64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0 >> 8
    }
    fn pick<'a>(&mut self, xs: &[&'a str]) -> &'a str {
        xs[(self.next() as usize) % xs.len()]
    }
}

const SCHEMES: &[&str] = &["http://", "https://", "HTTPS://", "Http://", "ftp://", "", "//", "https:/"];
const HOSTS: &[&str] = &[
    "example.com", "CDN.Example.com", "localhost", "127.0.0.1", "10.1.2.3", "192.168.0.9",
    "169.254.169.254", "[::1]", "[fe80::1]", "[::ffff:127.0.0.1]", "[2001:db8::1]", "evil.test",
    "0x7f.1", "2130706433", "example.com:8080", "example.com:0", "example.com:99999",
    "user:pw@example.com", "exa mple.com", "bad\u{1}host", "", "[::1", "fd00::5",
    "metadata.google.internal", "a.b.c.d.e.f", "cdn.example.com:443", "example.com.",
];
const PATHS: &[&str] = &[
    "", "/", "/a/b.mp4", "/v?x=1&y=2", "/p#frag", "?q=1", "/%zz/x", "/with space", "/u/../v",
    "/a\t", "/media/clip.mp4?token=abc",
];
const LOCATIONS: &[&str] = &[
    "/next", "next.mp4", "?r=2", "//other.test/x", "https://example.com/", "http://example.com/",
    "http://localhost/", "", "  /trim  ", "https://evil.test/x", "ftp://x/y", "/loop",
    "/a\r\nb", "https://example.com:8080/", "../up", "https://127.0.0.1/", "https://user@example.com/",
    "/a b", "/media/clip.mp4", "https://cdn.example.com/x",
];
const HEADER_NAMES: &[&str] = &[
    "Accept", "authorization", "Range", "X-Token", "cookie", "Host", "x-api-key", "bad name", "",
    "X-Ok", "Content-Length", "Set-Cookie", "proxy-authorization", "If-Range", "X-Trace",
];
const HEADER_VALUES: &[&str] = &["v", "a\rb", "a\nb", "a\0b", "ok value", ""];

fn policy(i: usize) -> UrlPolicy {
    match i % 5 {
        0 => UrlPolicy::strict(),
        1 => UrlPolicy::https_only(),
        2 => UrlPolicy::allow_local_dev(),
        3 => UrlPolicy::strict().with_allowed_hosts(vec!["example.com", "cdn.example.com"]),
        _ => {
            let mut p = UrlPolicy::strict();
            p.max_redirects = 2;
            p.allow_https_downgrade = true;
            p.strip_credentials_on_cross_origin = false;
            p
        }
    }
}

fn parse_line(raw: &str, pol: &UrlPolicy) -> Result<ValidatedUrl, String> {
    match ValidatedUrl::parse(raw, pol) {
        Ok(u) => Ok(u),
        Err(e) => Err(e.to_string()),
    }
}

fn main() {
    let mut rng = Lcg(20261229);
    for i in 0..1200usize {
        let pol = policy(i);
        let mut raw = String::new();
        raw.push_str(rng.pick(SCHEMES));
        raw.push_str(rng.pick(HOSTS));
        raw.push_str(rng.pick(PATHS));
        match parse_line(&raw, &pol) {
            Ok(u) => {
                let scheme = u.scheme().as_str();
                let port = match u.port() {
                    Some(p) => p.to_string(),
                    None => "-".to_string(),
                };
                println!(
                    "parse ok {} scheme={} host={} port={} eff={} path={} pq={}",
                    u.as_str(),
                    scheme,
                    u.host(),
                    port,
                    u.effective_port(),
                    u.path(),
                    u.path_and_query()
                );
                let loc1 = rng.pick(LOCATIONS);
                match u.resolve_redirect(loc1, &pol) {
                    Ok(r) => println!("resolve ok {}", r.as_str()),
                    Err(e) => println!("resolve err {}", e),
                }
                let mut guard = RedirectGuard::new(u.clone());
                for _ in 0..3 {
                    let loc = rng.pick(LOCATIONS);
                    match guard.step(loc, &pol) {
                        Ok(s) => println!(
                            "step ok hop={} next={} cross={} strip={}",
                            s.hop,
                            s.next_url.as_str(),
                            s.cross_origin,
                            s.strip_credentials
                        ),
                        Err(e) => println!("step err {}", e),
                    }
                }
            }
            Err(e) => println!("parse err {}", e),
        }
        let name = rng.pick(HEADER_NAMES);
        let value = rng.pick(HEADER_VALUES);
        match url::validate_custom_header(name, value) {
            Ok(()) => println!("hdr ok"),
            Err(e) => println!("hdr err {}", e),
        }
        println!("sensitive {}", url::is_sensitive_header(name));
        let mut headers: Vec<(String, String)> = Vec::new();
        for _ in 0..3 {
            let n = rng.pick(HEADER_NAMES);
            let v = rng.pick(HEADER_VALUES);
            headers.push((n.to_string(), v.to_string()));
        }
        url::strip_sensitive_headers(&mut headers);
        let kept: Vec<String> = headers.iter().map(|(n, _)| n.clone()).collect();
        println!("strip {}", kept.join(","));
    }
}
