// Golden printer for the ansi_log/filter port (step 138.1). Includes the upstream filter.rs unchanged and
// prints every public function over generated inputs. Output is compared byte for byte with golden.mojo.
// Built and run by run.sh in this directory.

#[path = "../../../../upstream/src/crates/rune-kit-core/src/ansi_log/filter.rs"]
#[allow(dead_code)]
mod filter;

use filter::{detect_file_paths, detect_log_level, detect_timestamp, parse_osc8, LogLevel};

const PIECES: &[&str] = &[
    "INFO", "warn", "WARNING", "err", "Error", "fatal", "PANIC", "dbg", "trace", "x_INFO", "INFO2",
    "2024-01-02T03:04:05.123Z", "2024-01-02 03:04:05,5+02:00", "[12:34:56.7]", "12:34:56", "1234",
    "src/main.rs:12:3", "a/b.txt", "dir\\file.rs:7", "C:\\x\\y.py", "https://example.com/a.rs:1",
    "file.ext", ".hidden", "a/b.", "d/x.verylongextensionnnnnn", "/", "\u{e9}", "\u{fc}/\u{f6}.md", "+5",
    "99999999999", "x.y/z:", ":", "(", ")", "[", "]", "<", ">", "\"", "'", "`", ",", ";", "\t", " ",
    "a/b.c:+3:4", "p/q.r:1:2:3", "::", "_a/b.c", "word.js", "2024-01-02", "T", "ERR:",
];
const SEPS: &[&str] = &["", " ", ":", "/", "\\", ".", "\t", "-", "_", "T", "[", "("];
const PARAMS: &[&str] = &["", "id=1", "a:b"];
const URIS: &[&str] = &[
    "https://a.b/c",
    "javascript:alert(1)",
    "JavaScript:x",
    "data:text/html,x",
    "VBSCRIPT:y",
    "ftp://h/p",
    "mailto:a@b",
    "\u{1}bad",
    "a\u{7f}b",
    "\u{e9}t\u{e9}",
    "",
    "relative/path",
    "x:y",
];

struct G(u64);

impl G {
    fn n(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0
    }
}

fn gen_line(g: &mut G) -> String {
    let k = 1 + (g.n() % 6) as usize;
    let mut s = String::new();
    for j in 0..k {
        if j > 0 {
            s.push_str(SEPS[(g.n() % SEPS.len() as u64) as usize]);
        }
        s.push_str(PIECES[(g.n() % PIECES.len() as u64) as usize]);
    }
    s
}

fn gen_osc(g: &mut G) -> Vec<u8> {
    let prefix: &[u8] = if g.n() % 12 == 0 { b"\x1b]7;" } else { b"\x1b]8;" };
    let mut v = prefix.to_vec();
    let params = PARAMS[(g.n() % PARAMS.len() as u64) as usize];
    v.extend_from_slice(params.as_bytes());
    if g.n() % 10 != 0 {
        v.push(b';');
    }
    let uri = URIS[(g.n() % URIS.len() as u64) as usize];
    v.extend_from_slice(uri.as_bytes());
    if g.n() % 9 == 0 {
        v.extend_from_slice(&[0xff, b'a']);
    }
    v
}

fn opt(v: Option<u32>) -> String {
    match v {
        Some(x) => x.to_string(),
        None => "-".to_string(),
    }
}

fn main() {
    for l in [LogLevel::Trace, LogLevel::Debug, LogLevel::Info, LogLevel::Warn, LogLevel::Error, LogLevel::Fatal] {
        println!("LV {}", l);
    }
    let mut g = G(7);
    for i in 0..400 {
        let line = gen_line(&mut g);
        let lvl = match detect_log_level(&line) {
            Some(l) => l.to_string(),
            None => "-".to_string(),
        };
        let ts = match detect_timestamp(&line) {
            Some(r) => format!("{}..{}:{}", r.start, r.end, &line[r.start..r.end]),
            None => "-".to_string(),
        };
        let paths = detect_file_paths(&line);
        println!("L{} {} {} {}", i, lvl, ts, paths.len());
        for p in &paths {
            println!("F {} {} {} {} {}", p.range.start, p.range.end, p.path, opt(p.line), opt(p.column));
        }
    }
    let mut g2 = G(99);
    for i in 0..200 {
        let v = gen_osc(&mut g2);
        match parse_osc8(&v) {
            None => println!("O{} none", i),
            Some(None) => println!("O{} close", i),
            Some(Some(u)) => println!("O{} open {}", i, u),
        }
    }
}
