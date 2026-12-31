// Copies of the pure helpers of rune-update transport/tls (mod.rs, macos.rs); std only.
use std::io;
use std::net::IpAddr;

fn is_ip_literal(host: &str) -> bool {
    host.parse::<IpAddr>().is_ok()
}

fn bare_host(host: &str) -> Result<String, String> {
    let bare = host
        .strip_prefix('[')
        .and_then(|s| s.strip_suffix(']'))
        .unwrap_or(host);
    if bare.is_empty() {
        return Err("Empty host for TLS".to_owned());
    }
    Ok(bare.to_owned())
}

fn is_raw_network_io_kind(kind: io::ErrorKind) -> bool {
    matches!(
        kind,
        io::ErrorKind::ConnectionRefused
            | io::ErrorKind::ConnectionReset
            | io::ErrorKind::ConnectionAborted
            | io::ErrorKind::NotConnected
            | io::ErrorKind::BrokenPipe
            | io::ErrorKind::TimedOut
            | io::ErrorKind::UnexpectedEof
            | io::ErrorKind::Interrupted
            | io::ErrorKind::WouldBlock
            | io::ErrorKind::AddrInUse
            | io::ErrorKind::AddrNotAvailable
            | io::ErrorKind::NetworkUnreachable
            | io::ErrorKind::HostUnreachable
            | io::ErrorKind::NetworkDown
    )
}

fn unauthenticated_eof_error(mid_record: bool) -> io::Error {
    let msg = if mid_record {
        "EOF inside TLS record"
    } else {
        "TLS peer closed without close_notify"
    };
    io::Error::new(io::ErrorKind::UnexpectedEof, msg)
}

const ERR_SEC_IO: i32 = -36;
const ERR_SSL_WOULD_BLOCK: i32 = -9803;
const ERR_SSL_CLOSED_GRACEFUL: i32 = -9805;
const ERR_SSL_CLOSED_ABORT: i32 = -9806;
const ERR_SSL_CLOSED_NO_NOTIFY: i32 = -9816;

fn translate_err(err: &io::Error) -> i32 {
    match err.kind() {
        io::ErrorKind::ConnectionReset => ERR_SSL_CLOSED_ABORT,
        io::ErrorKind::WouldBlock | io::ErrorKind::NotConnected => ERR_SSL_WOULD_BLOCK,
        _ => ERR_SEC_IO,
    }
}

fn map_read_close_status(
    status: i32,
    take_err: impl FnOnce() -> Option<io::Error>,
) -> Option<io::Result<usize>> {
    match status {
        ERR_SSL_CLOSED_GRACEFUL => Some(match take_err() {
            Some(err) => Err(err),
            None => Ok(0),
        }),
        ERR_SSL_CLOSED_ABORT | ERR_SSL_CLOSED_NO_NOTIFY => Some(Err(
            take_err().unwrap_or_else(|| unauthenticated_eof_error(false))
        )),
        _ => None,
    }
}

fn main() {
    for h in ["127.0.0.1", "::1", "2001:db8::1", "example.com", "256.0.0.1", "[::1]", "01.2.3.4", "fe80::1%eth0", "1.2.3", ""] {
        println!("ip {h:?} {}", is_ip_literal(h));
    }
    for h in ["[::1]", "example.com", "[", "]", "[]", "", "[a", "a]", "[[x]]"] {
        println!("bare {h:?} {:?}", bare_host(h));
    }
    for (name, k) in [
        ("TimedOut", io::ErrorKind::TimedOut),
        ("UnexpectedEof", io::ErrorKind::UnexpectedEof),
        ("Interrupted", io::ErrorKind::Interrupted),
        ("WouldBlock", io::ErrorKind::WouldBlock),
        ("Other", io::ErrorKind::Other),
        ("InvalidData", io::ErrorKind::InvalidData),
    ] {
        println!("raw {name} {} translate {}", is_raw_network_io_kind(k), translate_err(&io::Error::new(k, "x")));
    }
    for mid in [false, true] {
        println!("eof {mid} {}", unauthenticated_eof_error(mid));
    }
    for status in [ERR_SSL_CLOSED_GRACEFUL, ERR_SSL_CLOSED_ABORT, ERR_SSL_CLOSED_NO_NOTIFY, -9841, ERR_SEC_IO] {
        for cap in [false, true] {
            let r = map_read_close_status(status, || {
                cap.then(|| io::Error::new(io::ErrorKind::TimedOut, "cap"))
            });
            match r {
                None => println!("close {status} {cap} none"),
                Some(Ok(n)) => println!("close {status} {cap} ok {n}"),
                Some(Err(e)) => println!("close {status} {cap} err {:?} {e}", e.kind()),
            }
        }
    }
}
