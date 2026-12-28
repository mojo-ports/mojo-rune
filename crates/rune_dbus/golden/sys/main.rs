// Golden reference: prints the deterministic sys.rs results for the Mojo port to match.
// run.sh copies this file next to a copy of upstream sys.rs in which `rune_core::time` is
// replaced by a std-backed `crate::shim::time` (rune-core has a large workspace-only dependency
// graph; only Instant/now are needed here). `crate::error` is a local mirror of the Error enum.
#![allow(dead_code)]

mod error {
    use std::fmt;

    #[derive(Debug)]
    pub enum Error {
        Io(std::io::Error),
        TimedOut,
        Cancelled,
        Protocol(String),
    }

    pub type Result<T> = std::result::Result<T, Error>;

    impl From<std::io::Error> for Error {
        fn from(e: std::io::Error) -> Self {
            Error::Io(e)
        }
    }

    impl fmt::Display for Error {
        fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
            write!(f, "{:?}", self)
        }
    }
}

mod shim {
    pub mod time {
        pub use std::time::Instant;

        pub fn now() -> Instant {
            Instant::now()
        }
    }
}

#[path = "sys.rs"]
mod sys;

use std::time::Duration;

use error::Error;
use sys::{MAX_MSG_FDS, POLLERR, POLLHUP, POLLIN, POLLOUT, geteuid, remaining_poll_ms, connect_unix_path};

fn cat(e: &Error) -> String {
    match e {
        Error::TimedOut => "timed_out".to_string(),
        Error::Protocol(_) => "protocol".to_string(),
        Error::Io(_) => "io".to_string(),
        Error::Cancelled => "cancelled".to_string(),
    }
}

fn poll_str(deadline: Option<shim::time::Instant>) -> String {
    match remaining_poll_ms(deadline) {
        Ok(v) => v.to_string(),
        Err(e) => cat(&e),
    }
}

fn poll_far() -> String {
    let deadline = shim::time::now() + Duration::from_secs(60);
    match remaining_poll_ms(Some(deadline)) {
        Ok(v) if v > 59_000 && v <= 60_000 => "in_range".to_string(),
        Ok(v) => format!("bad {v}"),
        Err(e) => cat(&e),
    }
}

fn conn(path: &str, deadline: Option<shim::time::Instant>) -> String {
    match connect_unix_path(path, deadline) {
        Ok(_) => "ok".to_string(),
        Err(e) => cat(&e),
    }
}

fn main() {
    println!("consts {} {} {} {} {}", MAX_MSG_FDS, POLLIN, POLLOUT, POLLERR, POLLHUP);
    println!("euid {}", geteuid());
    println!("poll_none {}", poll_str(None));
    println!("poll_past {}", poll_str(Some(shim::time::now())));
    println!("poll_far {}", poll_far());
    println!("connect_empty {}", conn("", None));
    println!("connect_nul {}", conn("a\0b", None));
    println!("connect_long {}", conn(&"x".repeat(200), None));
    println!("connect_missing {}", conn("/nonexistent-rune-dbus-golden/bus.sock", None));
    println!(
        "connect_missing_deadline {}",
        conn("/nonexistent-rune-dbus-golden/bus.sock", Some(shim::time::now() + Duration::from_secs(5)))
    );
}
