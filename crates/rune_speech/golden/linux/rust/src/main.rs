// Rust printer for the golden diff of crates/rune_speech/linux (LinuxBackend over SSIP).
// Drives the upstream Linux speech-dispatcher client through Speech::new() (SPEECHD_ADDRESS points
// at an in-process mock daemon) with the same scenarios as ../golden.mojo.
// Linux only (the upstream client is cfg(target_os = "linux")). Run in a Linux container.
use rune_speech::{Speech, SpeechError, SpeechEvent, SpeechOptions};
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixListener;
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

fn serve(stream: std::os::unix::net::UnixStream, ssml_ok: bool, msg: u64, log: Arc<Mutex<Vec<String>>>) {
    let mut reader = BufReader::new(stream.try_clone().unwrap());
    let mut w = stream;
    let mut in_data = false;
    loop {
        let mut raw = String::new();
        if reader.read_line(&mut raw).unwrap_or(0) == 0 {
            return;
        }
        let line = raw.trim_end_matches(['\r', '\n']).to_string();
        if in_data {
            if line == "." {
                in_data = false;
                let block = format!(
                    "225-{m}\r\n225 OK MESSAGE QUEUED\r\n701-{m}\r\n701-1\r\n701 BEGIN\r\n\
                     700-{m}\r\n700-1\r\n700-w0_5\r\n700 INDEX MARK\r\n\
                     700-{m}\r\n700-1\r\n700-w6_11\r\n700 INDEX MARK\r\n\
                     702-{m}\r\n702-1\r\n702 END\r\n",
                    m = msg
                );
                let _ = w.write_all(block.as_bytes());
            } else {
                log.lock().unwrap().push(format!("data {line}"));
            }
            continue;
        }
        log.lock().unwrap().push(format!("cmd {line}"));
        if line == "QUIT" {
            let _ = w.write_all(b"231 HAPPY HACKING\r\n");
            return;
        }
        let reply: &str = if line.starts_with("SET SELF CLIENT_NAME") {
            "208 OK CLIENT NAME SET\r\n"
        } else if line == "SET SELF SSML_MODE ON" {
            if ssml_ok { "200 OK SSML MODE SET\r\n" } else { "500 ERR SSML NOT SUPPORTED\r\n" }
        } else if line == "LIST SYNTHESIS_VOICES" {
            "249-MockVoice\ten_US\tnone\r\n249 OK VOICE LIST SENT\r\n"
        } else if line == "SPEAK" {
            in_data = true;
            "230 OK RECEIVING DATA\r\n"
        } else {
            "200 OK\r\n"
        };
        let _ = w.write_all(reply.as_bytes());
    }
}

fn run(name: &str, ssml_ok: bool, msg: u64, text: &str, opts: SpeechOptions) {
    let path = format!("/tmp/rune-golden-linux-{}-{}.sock", std::process::id(), name);
    let _ = std::fs::remove_file(&path);
    let listener = UnixListener::bind(&path).unwrap();
    let log = Arc::new(Mutex::new(Vec::<String>::new()));
    let server_log = log.clone();
    thread::spawn(move || {
        if let Ok((stream, _)) = listener.accept() {
            serve(stream, ssml_ok, msg, server_log);
        }
    });
    unsafe { std::env::set_var("SPEECHD_ADDRESS", format!("unix_socket:{path}")) };
    println!("scenario {name}");
    let speech = Speech::new();
    println!("avail {}", speech.is_available());
    for v in speech.voices().iter() {
        println!("voice {} {} {}", v.id, v.language, v.is_default);
    }
    let id = speech.speak(text, &opts);
    println!("id {}", id.get());
    let deadline = Instant::now() + Duration::from_secs(5);
    let mut done = false;
    while !done && Instant::now() < deadline {
        for e in speech.take_events() {
            let line = match &e {
                SpeechEvent::VoicesChanged => "ev voices_changed".to_string(),
                SpeechEvent::Started { id } => format!("ev started {}", id.get()),
                SpeechEvent::Word { id, byte_range } => format!("ev word {} {} {}", id.get(), byte_range.start, byte_range.end),
                SpeechEvent::Sentence { id, byte_range } => format!("ev sentence {} {} {}", id.get(), byte_range.start, byte_range.end),
                SpeechEvent::Paused { id } => format!("ev paused {}", id.get()),
                SpeechEvent::Resumed { id } => format!("ev resumed {}", id.get()),
                SpeechEvent::Finished { id } => {
                    done = true;
                    format!("ev finished {}", id.get())
                }
                SpeechEvent::Cancelled { id } => {
                    done = true;
                    format!("ev cancelled {}", id.get())
                }
                SpeechEvent::Failed { id, error } => {
                    done = true;
                    let (k, m) = match error {
                        SpeechError::Unsupported => (0, String::new()),
                        SpeechError::Unavailable(m) => (1, m.clone()),
                        SpeechError::InvalidInput(m) => (2, m.clone()),
                        SpeechError::Backend(m) => (3, m.clone()),
                        _ => (9, String::new()),
                    };
                    format!("ev failed {} {} {}", id.get(), k, m)
                }
                _ => "ev other".to_string(),
            };
            println!("{line}");
        }
        thread::sleep(Duration::from_millis(5));
    }
    for l in log.lock().unwrap().iter() {
        println!("{l}");
    }
    drop(speech);
    let _ = std::fs::remove_file(&path);
}

fn main() {
    run("round", true, 99, "Hello world", SpeechOptions::new().voice("MockVoice").rate(1.25));
    run("ssml_reject", false, 11, ".leading & <tag>", SpeechOptions::new());
}
