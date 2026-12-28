// Golden driver: prints the same lines as golden/remote/remote_golden.mojo. The upstream
// rune-media-av remote/protocol.rs and remote/cache.rs are compiled unchanged (via #[path]).
// RemoteError is copied verbatim from upstream remote/mod.rs because mod.rs declares submodules
// (fetch, probe, stream, url, prefetch, state) that belong to later parts. Diff the two outputs.
#![allow(dead_code)]

use std::fmt;
use std::io;
use std::time::Duration;

#[path = "../../../../../upstream/src/crates/rune-media-av/src/remote/protocol.rs"]
mod protocol;
#[path = "../../../../../upstream/src/crates/rune-media-av/src/remote/cache.rs"]
mod cache;

use cache::{ChunkCache, ChunkCacheConfig, ChunkInsertOutcome};
use protocol::{
    ByteRange, ContentRange, ResourceValidators, ValidatedRangeBody, infer_mime_and_ext,
    parse_retry_after_secs, validate_range_response,
};

#[derive(Clone, Debug, PartialEq, Eq)]

pub enum RemoteError {
    /// The URL was empty, malformed, too long, or used a forbidden scheme (anything other than
    /// `http` or `https`, or `http` when HTTPS-only policy is active).
    InvalidUrl(String),
    /// The URL target host or IP address is blocked by [`UrlPolicy`] SSRF / allowlist rules.
    BlockedHost(String),
    /// A redirect exceeded the hop ceiling, formed a loop, downgraded `https` to `http`, or
    /// pointed to a disallowed target.
    RedirectRejected(String),
    /// A caller-supplied HTTP header name or value was malformed or reserved.
    InvalidHeader(String),
    /// A configuration parameter (chunk size, cache budget, prefetch window, timeout) was out of
    /// bounds.
    InvalidConfig(String),
    /// A byte range or `Content-Range` header was malformed, empty, overflowed, or did not match
    /// the requested range.
    InvalidRange(String),
    /// The server returned a response exceeding the configured byte ceiling.
    PayloadTooLarge {
        /// Bytes observed or advertised by the server.
        actual: u64,
        /// Configured hard byte ceiling.
        limit: u64,
    },
    /// The remote resource changed mid-stream (`ETag` or `Last-Modified` mismatch, or `412`).
    ValidatorMismatch {
        /// Previously pinned validator value.
        expected: String,
        /// Conflicting validator value returned by the server.
        actual: String,
    },
    /// The total byte length advertised by the server changed across requests.
    SizeMismatch {
        /// Previously known total length in bytes.
        expected: u64,
        /// Newly reported total length in bytes.
        actual: u64,
    },
    /// The server refused byte-range requests (`Accept-Ranges: none` or unsupported `200 OK`
    /// fallback when range support is required).
    RangeUnsupported(String),
    /// Non-retryable HTTP status code returned by the origin server.
    HttpStatus {
        /// HTTP status code (for example `403`, `404`, `410`).
        status: u16,
    },
    /// Transient transport failure persisted past the configured reconnect window or attempt cap.
    Offline {
        /// Human-readable description of the last failure.
        reason: String,
        /// Elapsed milliseconds spent offline during this outage.
        offline_elapsed_ms: u64,
    },
    /// Underlying transport reported a non-retryable failure (such as TLS verification failure).
    Transport(String),
    /// The stream or active read was cancelled.
    Cancelled,
    /// Optional disk cache storage failed with a filesystem error.
    DiskCache(String),
}

impl RemoteError {
    /// Converts this error into an [`io::Error`] suitable for [`crate::ByteStream::read_at`].
    #[must_use]
    pub fn into_io_error(self) -> io::Error {
        let kind = match &self {
            Self::Cancelled => io::ErrorKind::Interrupted,
            Self::Offline { .. } => io::ErrorKind::TimedOut,
            Self::BlockedHost(_) | Self::RedirectRejected(_) => io::ErrorKind::PermissionDenied,
            Self::InvalidUrl(_) | Self::InvalidHeader(_) | Self::InvalidConfig(_) => {
                io::ErrorKind::InvalidInput
            }
            Self::InvalidRange(_)
            | Self::PayloadTooLarge { .. }
            | Self::ValidatorMismatch { .. }
            | Self::SizeMismatch { .. } => io::ErrorKind::InvalidData,
            Self::RangeUnsupported(_) => io::ErrorKind::Unsupported,
            Self::HttpStatus { status } if *status == 404 || *status == 410 => {
                io::ErrorKind::NotFound
            }
            Self::HttpStatus { status } if *status == 401 || *status == 403 => {
                io::ErrorKind::PermissionDenied
            }
            Self::HttpStatus { .. } | Self::Transport(_) | Self::DiskCache(_) => {
                io::ErrorKind::Other
            }
        };
        io::Error::new(kind, self)
    }
}

impl fmt::Display for RemoteError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidUrl(msg) => write!(f, "invalid remote media URL: {msg}"),
            Self::BlockedHost(msg) => write!(f, "remote host blocked by URL policy: {msg}"),
            Self::RedirectRejected(msg) => write!(f, "remote redirect rejected: {msg}"),
            Self::InvalidHeader(msg) => write!(f, "invalid HTTP header: {msg}"),
            Self::InvalidConfig(msg) => write!(f, "invalid remote stream configuration: {msg}"),
            Self::InvalidRange(msg) => write!(f, "invalid HTTP byte range: {msg}"),
            Self::PayloadTooLarge { actual, limit } => {
                write!(f, "remote response too large ({actual} bytes exceeds {limit}-byte limit)")
            }
            Self::ValidatorMismatch { expected, actual } => {
                write!(f, "remote resource changed mid-stream (expected {expected}, got {actual})")
            }
            Self::SizeMismatch { expected, actual } => {
                write!(f, "remote stream size changed (expected {expected} bytes, got {actual})")
            }
            Self::RangeUnsupported(msg) => write!(f, "HTTP byte ranges unsupported: {msg}"),
            Self::HttpStatus { status } => write!(f, "remote server returned HTTP {status}"),
            Self::Offline { reason, offline_elapsed_ms } => {
                write!(f, "remote stream offline after {offline_elapsed_ms}ms: {reason}")
            }
            Self::Transport(msg) => write!(f, "remote transport error: {msg}"),
            Self::Cancelled => f.write_str("remote media stream cancelled"),
            Self::DiskCache(msg) => write!(f, "remote disk cache error: {msg}"),
        }
    }
}

impl std::error::Error for RemoteError {}

fn opt(v: Option<u64>) -> String {
    match v {
        Some(x) => x.to_string(),
        None => "-".to_string(),
    }
}

fn hdrs(pairs: &[(&str, &str)]) -> Vec<(String, String)> {
    pairs.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect()
}

fn show_cr(input: &str) {
    match ContentRange::parse(input) {
        Ok(ContentRange::Bytes { start, end, total }) => {
            println!("CR ok bytes {start} {end} {}", opt(total))
        }
        Ok(ContentRange::Unsatisfied { total }) => println!("CR ok unsat {total}"),
        Err(e) => println!("CR err {e}"),
    }
}

fn show_body(res: Result<(ValidatedRangeBody, ResourceValidators), RemoteError>) {
    match res {
        Ok((ValidatedRangeBody::Partial { start, bytes, total_len, truncated }, _)) => println!(
            "resp ok partial start={start} len={} total={} trunc={truncated}",
            bytes.len(),
            opt(total_len)
        ),
        Ok((ValidatedRangeBody::Full { bytes }, _)) => println!("resp ok full len={}", bytes.len()),
        Ok((ValidatedRangeBody::Unsatisfiable { total_len }, _)) => {
            println!("resp ok unsat total={}", opt(total_len))
        }
        Err(e) => println!("resp err {e}"),
    }
}

fn main() {
    // ByteRange
    for (o, l) in [(1024u64, 512u64), (0, 0), (u64::MAX, 2)] {
        match ByteRange::from_offset_len(o, l) {
            Ok(r) => println!("range ok {} {} {} {} {}", r.start(), r.end(), r.end_exclusive(), r.len(), r.to_header_value()),
            Err(e) => println!("range err {e}"),
        }
    }
    for (s, e) in [(10u64, 5u64), (0, u64::MAX)] {
        match ByteRange::new(s, e) {
            Ok(r) => println!("new ok {} {}", r.start(), r.end()),
            Err(err) => println!("new err {err}"),
        }
    }
    for v in ["bytes=1024-1535", "items=0-10", "bytes=10", "bytes=a-3"] {
        match ByteRange::parse_header_value(v) {
            Ok(r) => println!("parse ok {} {}", r.start(), r.end()),
            Err(e) => println!("parse err {e}"),
        }
    }

    // ContentRange
    for v in [
        "bytes 0-1023/4096",
        "BYTES 100-199/*",
        "bytes */4096",
        "",
        "items 0-10/20",
        "bytes 10-5/20",
        "bytes 0-20/20",
        "bytes 0-10/0",
        "bytes 0-10/20 extra",
        "bytes -10/20",
        "bytes abc-def/20",
    ] {
        show_cr(v);
    }

    // Validators
    let strong = hdrs(&[("ETag", "\"sha256-v1\""), ("Last-Modified", "Wed, 21 Oct 2025 07:28:00 GMT"), ("Accept-Ranges", "bytes")]);
    let mut pinned = ResourceValidators::from_headers(&strong);
    println!(
        "V etag={} strong={} ifrange={} accept={}",
        pinned.etag.clone().unwrap_or_else(|| "-".into()),
        pinned.is_strong_etag(),
        pinned.if_range_value().unwrap_or("-"),
        match pinned.accept_ranges_bytes { Some(true) => "bytes", Some(false) => "none", None => "-" }
    );
    match pinned.verify_and_merge(&ResourceValidators::from_headers(&strong)) {
        Ok(()) => println!("merge ok"),
        Err(e) => println!("merge err {e}"),
    }
    match pinned.verify_and_merge(&ResourceValidators::from_headers(&hdrs(&[("ETag", "\"sha256-v2\"")]))) {
        Ok(()) => println!("merge ok"),
        Err(e) => println!("merge err {e}"),
    }
    let weak = ResourceValidators::from_headers(&hdrs(&[("ETag", "W/\"weak-1\""), ("Last-Modified", "Wed, 21 Oct 2025 07:28:00 GMT")]));
    println!("V weak strong={} ifrange={}", weak.is_strong_etag(), weak.if_range_value().unwrap_or("-"));

    // validate_range_response
    let req = ByteRange::new(0, 99).unwrap();
    let h206 = hdrs(&[("Content-Range", "bytes 0-99/1000")]);
    show_body(validate_range_response(206, &h206, vec![7u8; 100], req, Some(1000), 4096, 8192, true));
    show_body(validate_range_response(206, &h206, vec![7u8; 40], req, Some(1000), 4096, 8192, true));
    show_body(validate_range_response(206, &h206, vec![7u8; 101], req, Some(1000), 4096, 8192, true));
    show_body(validate_range_response(206, &hdrs(&[("Content-Range", "bytes 10-99/1000")]), vec![7u8; 90], req, Some(1000), 4096, 8192, true));
    show_body(validate_range_response(206, &h206, vec![7u8; 100], req, Some(999), 4096, 8192, true));
    show_body(validate_range_response(200, &hdrs(&[("Content-Length", "200")]), vec![3u8; 200], req, Some(200), 4096, 1024, false));
    show_body(validate_range_response(200, &hdrs(&[("Content-Length", "50000000")]), vec![0u8; 16], req, None, 4096, 1024, false));
    show_body(validate_range_response(200, &hdrs(&[("Content-Length", "200")]), vec![3u8; 200], req, Some(200), 4096, 1024, true));
    show_body(validate_range_response(416, &hdrs(&[("Content-Range", "bytes */512")]), Vec::new(), req, Some(512), 4096, 8192, false));
    show_body(validate_range_response(412, &[], Vec::new(), req, None, 4096, 8192, false));
    show_body(validate_range_response(503, &[], Vec::new(), req, None, 4096, 8192, false));

    // Retry-After
    for v in ["3", "999999", "-5", "Wed, 21 Oct 2025", " 7 ", ""] {
        println!("retry {}", match parse_retry_after_secs(v, Duration::from_secs(15)) {
            Some(d) => d.as_secs().to_string(),
            None => "-".into(),
        });
    }

    // MIME / ext
    for (em, ee, ct, path) in [
        (None, None, Some("video/quicktime; charset=binary"), "/a/b"),
        (None, None, None, "/media/track.m4a"),
        (Some("audio/ogg"), Some(".OGG"), None, "/blob/hash"),
        (None, None, None, "/blob/hash"),
        (None, None, Some("audio/x-wav"), "/x.mp3"),
    ] {
        let (mime, ext) = infer_mime_and_ext(em, ee, ct, path);
        println!("mime {mime} ext {ext}");
    }

    // Cache (memory only)
    let cfg = ChunkCacheConfig { chunk_size: 64, max_memory_bytes: 256, max_chunks: 2, ..ChunkCacheConfig::default() };
    let mut c = ChunkCache::new(cfg, "k").unwrap();
    let blk = |n: u8| std::sync::Arc::<[u8]>::from(vec![n; 64]);
    println!("ins {:?}", c.insert(0, blk(1)));
    println!("ins {:?}", c.insert(1, blk(2)));
    println!("get {}", c.get(0).is_some());
    println!("ins {:?}", c.insert(2, blk(3)));
    println!("ins {:?}", c.insert(0, blk(4)));
    println!("ins {:?}", c.insert(9, std::sync::Arc::<[u8]>::from(vec![0u8; 300])));
    println!("has {} {} {}", c.contains(0), c.contains(1), c.contains(2));
    let s = c.stats();
    println!("stats mem={} chunks={} hits={} misses={} evict={} inval={}", s.memory_bytes, s.memory_chunks, s.memory_hits, s.misses, s.evictions, s.invalidations);
    println!("get miss {}", c.get(1).is_none());
    c.invalidate_all();
    println!("cleared {} {}", c.has_cached_chunks(), c.stats().invalidations);
    let bad = ChunkCacheConfig { chunk_size: 32, ..ChunkCacheConfig::default() };
    match ChunkCache::new(bad, "k") {
        Ok(_) => println!("cfg ok"),
        Err(e) => println!("cfg err {e}"),
    }
    let _ = ChunkInsertOutcome::Inserted;
    let _ = io::Error::other("x");
}
