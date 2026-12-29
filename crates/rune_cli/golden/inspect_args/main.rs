// Golden reference: runs upstream inspect/args.rs (typed args, help text) and prints one line per
// value with Rust Debug formatting. The Mojo port prints the same lines (see run.sh).
#![allow(dead_code)]

mod inspect {
    #[path = "args.rs"]
    pub mod args;
}

use inspect::args::*;
use std::path::PathBuf;

fn p(s: &str) -> PathBuf {
    PathBuf::from(s)
}

fn main() {
    let sock = "/tmp/rune.sock";
    let mcp = InspectCommand::Mcp(InspectMcpArgs { socket: p(sock) });
    println!("{:?}", mcp);
    let hello = InspectCommand::Hello(InspectHelloArgs { socket: p(sock), compact: true });
    println!("{:?}", hello);
    let windows = InspectCommand::Windows(InspectWindowsArgs { socket: p(sock), compact: false });
    println!("{:?}", windows);
    let tree = InspectCommand::Tree(InspectTreeArgs {
        socket: p(sock),
        window: Some("main".to_string()),
        compact: false,
    });
    println!("{:?}", tree);
    let tree_diff = InspectCommand::TreeDiff(InspectTreeDiffArgs {
        socket: p(sock),
        window: None,
        since_revision: Some(7),
        allow_keys: vec!["a".to_string(), "b".to_string()],
        compact: true,
    });
    println!("{:?}", tree_diff);
    let a11y = InspectCommand::A11yAudit(InspectA11yAuditArgs {
        socket: p(sock),
        window: None,
        contrast: true,
        min_target_size: Some(24.0),
        disable: vec![],
        allow_keys: vec!["k".to_string()],
        compact: false,
    });
    println!("{:?}", a11y);
    let action_node = InspectCommand::Action(InspectActionArgs {
        socket: p(sock),
        window: Some("w".to_string()),
        revision: 3,
        target: InspectActionTarget::NodeId(42),
        action: "click".to_string(),
        custom_id: None,
        await_frame: Some(false),
        timeout: Some(2.5),
        compact: false,
    });
    println!("{:?}", action_node);
    let action_key = InspectCommand::Action(InspectActionArgs {
        socket: p(sock),
        window: None,
        revision: 0,
        target: InspectActionTarget::Key("ok".to_string()),
        action: "focus".to_string(),
        custom_id: Some("cid".to_string()),
        await_frame: None,
        timeout: None,
        compact: true,
    });
    println!("{:?}", action_key);
    let input_inline = InspectCommand::Input(InspectInputArgs {
        socket: p(sock),
        window: None,
        source: InspectJsonSource::Inline("[]".to_string()),
        await_frame: None,
        timeout: Some(1.0),
        compact: false,
    });
    println!("{:?}", input_inline);
    let input_file = InspectCommand::Input(InspectInputArgs {
        socket: p(sock),
        window: None,
        source: InspectJsonSource::File(p("/tmp/ev.json")),
        await_frame: Some(true),
        timeout: None,
        compact: false,
    });
    println!("{:?}", input_file);
    let snap = InspectCommand::Snap(InspectSnapArgs {
        socket: p(sock),
        out: p("/tmp/out.png"),
        window: None,
        rect: Some([1.0, 2.0, 3.0, 4.0]),
        compact: false,
    });
    println!("{:?}", snap);
    let capture = InspectCommand::CaptureSave(InspectCaptureSaveArgs {
        socket: p(sock),
        out: p("/tmp/out.runecap"),
        window: None,
        max_bytes: Some(4096),
        build_id: Some("b1".to_string()),
        allow_keys: vec![],
        compact: true,
    });
    println!("{:?}", capture);
    let wait = InspectCommand::Wait(InspectWaitArgs {
        socket: p(sock),
        window: None,
        key: Some("k".to_string()),
        text: None,
        idle: true,
        frame: Some(9),
        timeout: Some(0.5),
        compact: false,
    });
    println!("{:?}", wait);
    let clock = InspectCommand::Clock(InspectClockArgs {
        socket: p(sock),
        window: None,
        mode: Some("virtual".to_string()),
        advance: Some(0.25),
        await_frame: Some(false),
        timeout: None,
        compact: false,
    });
    println!("{:?}", clock);
    let call_stdin = InspectCommand::Call(InspectCallArgs {
        socket: p(sock),
        method: "hello".to_string(),
        params: Some(InspectJsonSource::Stdin),
        compact: false,
    });
    println!("{:?}", call_stdin);
    let call_none = InspectCommand::Call(InspectCallArgs {
        socket: p(sock),
        method: "ping".to_string(),
        params: None,
        compact: true,
    });
    println!("{:?}", call_none);
    print!("{}", INSPECT_HELP);
}
