#![allow(dead_code)]

use std::io::Write;

// Small reference driver for the dependency-free algorithms in upstream task.rs and handoff.rs.
// Tidy timestamps use nanoseconds here to match the Mojo value representation.
enum Tidy {
    Idle { last: Option<u64> },
    Pending { last: Option<u64>, due: u64 },
}

impl Tidy {
    fn new() -> Self { Self::Idle { last: None } }

    fn on_work_with(self, now: u64, idle: u64, min_gap: u64) -> Self {
        let last = match self {
            Self::Idle { last } | Self::Pending { last, .. } => last,
        };
        let idle_due = now.saturating_add(idle);
        let due = last.map_or(idle_due, |prev| prev.saturating_add(min_gap).max(idle_due));
        Self::Pending { last, due }
    }

    fn due(&self, has_hook: bool) -> Option<u64> {
        if !has_hook { return None; }
        match self { Self::Idle { .. } => None, Self::Pending { due, .. } => Some(*due) }
    }

    fn wait(&self, now: u64, has_hook: bool) -> Option<u64> {
        self.due(has_hook).map(|due| due.saturating_sub(now))
    }

    fn take_due(&mut self, now: u64, has_hook: bool) -> bool {
        if !has_hook { return false; }
        match *self {
            Self::Pending { due, .. } if now >= due => { *self = Self::Idle { last: Some(now) }; true }
            _ => false,
        }
    }

    fn take_on_exit(&mut self, has_hook: bool) -> bool {
        if !has_hook { return false; }
        match *self {
            Self::Pending { .. } => { *self = Self::Idle { last: None }; true }
            Self::Idle { .. } => false,
        }
    }
}

// Mirrors upstream handoff.rs::write_json_str, retaining untouched UTF-8 byte runs.
fn write_json_str(out: &mut dyn Write, s: &str) -> std::io::Result<()> {
    out.write_all(b"\"")?;
    let bytes = s.as_bytes();
    let mut start = 0;
    for (i, &b) in bytes.iter().enumerate() {
        let esc: &[u8] = match b {
            b'"' => br#"\""#,
            b'\\' => br#"\\"#,
            0x08 => br#"\b"#,
            0x0c => br#"\f"#,
            b'\n' => br#"\n"#,
            b'\r' => br#"\r"#,
            b'\t' => br#"\t"#,
            0x00..=0x1f => {
                if start < i { out.write_all(&bytes[start..i])?; }
                write!(out, "\\u{:04x}", b)?;
                start = i + 1;
                continue;
            }
            _ => continue,
        };
        if start < i { out.write_all(&bytes[start..i])?; }
        out.write_all(esc)?;
        start = i + 1;
    }
    if start < bytes.len() { out.write_all(&bytes[start..])?; }
    out.write_all(b"\"")
}

struct ReadyReceipt { pid: u32, bundle_id: String, ready_ms: u64, rune_version: String }

impl ReadyReceipt {
    fn to_json(&self, source: Option<&str>) -> String {
        let mut out = Vec::new();
        write!(out, "{{\"pid\":{},\"bundle_id\":", self.pid).unwrap();
        write_json_str(&mut out, &self.bundle_id).unwrap();
        write!(out, ",\"ready_ms\":{},\"rune\":", self.ready_ms).unwrap();
        write_json_str(&mut out, &self.rune_version).unwrap();
        if let Some(source) = source {
            out.write_all(br#","source":"#).unwrap();
            write_json_str(&mut out, source).unwrap();
        }
        out.write_all(b"}").unwrap();
        String::from_utf8(out).unwrap()
    }

    fn file_name(&self) -> String {
        format!("{}.{}", self.bundle_id.replace(['/', '\\'], "_"), self.pid)
    }
}

fn main() {
    let mut tidy = Tidy::new();
    println!("idle {}", tidy.due(true).map_or_else(|| "none".to_owned(), |v| v.to_string()));
    tidy = tidy.on_work_with(0, 10, 100);
    println!("first {} {} {}", tidy.due(true).unwrap(), tidy.wait(0, true).unwrap(), tidy.wait(10, true).unwrap());
    tidy.take_due(10, true);
    tidy = tidy.on_work_with(11, 10, 100);
    tidy = tidy.on_work_with(80, 10, 100);
    println!("burst {} {}", tidy.due(true).unwrap(), tidy.wait(100, true).unwrap());
    println!("take_due {}", tidy.take_due(110, true));
    tidy = tidy.on_work_with(200, 10, 100);
    println!("before_exit {}", tidy.due(true).unwrap());
    println!("take_exit {}", tidy.take_on_exit(true));
    tidy = tidy.on_work_with(220, 10, 100);
    println!("after_exit {}", tidy.due(true).unwrap());

    let receipt = ReadyReceipt { pid: 43, bundle_id: "café/雪\\台".into(), ready_ms: 124, rune_version: "0.1.0".into() };
    println!("file {}", receipt.file_name());
    println!("json {}", receipt.to_json(None));
    println!("json_source {}", receipt.to_json(Some("presented")));
    let mut escaped = Vec::new();
    write_json_str(&mut escaped, "café 雪\n\u{1}").unwrap();
    println!("escaped {}", String::from_utf8(escaped).unwrap());
    let parts: Vec<_> = "  café\u{3000}雪   ".split_whitespace().collect();
    println!("split {} {}", parts[0], parts[1]);
}
