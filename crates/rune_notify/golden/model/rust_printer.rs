// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/model.rs (golden printer)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
//
// Golden printer: prints the builders, un_interruption_level and the Click and Identity accessors
// of model.rs over a fixed list of inputs. Strings are printed as lowercase hex of their UTF-8
// bytes so the text is exact. The Mojo driver (golden/model/golden.mojo) prints the same lines.
// Build and run (no cargo project needed):
//   rustc -O --edition 2024 crates/rune_notify/golden/model/rust_printer.rs -o <dir>/printer
//   <dir>/printer > rust.txt
// The image module is a stand-in: NotificationImage is only stored, never inspected, and the Mojo
// driver passes no avatar or image (the golden checks the field is unset on both sides).
#![allow(dead_code, unused)]

mod image {
    #[derive(Clone, Debug, Default, PartialEq)]
    pub struct NotificationImage {
        pub tag: String,
    }
}

#[path = "../../../../upstream/src/crates/rune-notify/src/model.rs"]
mod model;

use model::*;
use std::path::PathBuf;
use std::time::Duration;

fn hex(s: &str) -> String {
    s.bytes().map(|b| format!("{:02x}", b)).collect()
}

fn opt_str(s: &Option<String>) -> String {
    match s {
        None => "None".to_string(),
        Some(v) => format!("Some {}", hex(v)),
    }
}

fn opt_ref(s: Option<&str>) -> String {
    match s {
        None => "None".to_string(),
        Some(v) => format!("Some {}", hex(v)),
    }
}

fn pairs(v: &[(String, String)]) -> String {
    v.iter().map(|(k, v)| format!("{}={}", hex(k), hex(v))).collect::<Vec<_>>().join(";")
}

fn fmt_notif(n: &Notification) -> String {
    let actions: Vec<String> = n
        .actions
        .iter()
        .map(|a| match a {
            Action::Button { id, label } => format!("b:{}:{}", hex(id), hex(label)),
            Action::Reply { id, placeholder, label } => {
                format!("r:{}:{}:{}", hex(id), hex(placeholder), hex(label))
            }
        })
        .collect();
    let expires = match n.expires_after {
        None => "None".to_string(),
        Some(d) => format!("Some {} {}", d.as_secs(), d.subsec_nanos()),
    };
    format!(
        "id={} title={} body={} info=[{}] actions=[{}] sound={} group={} urgency={} avatar={} image={} expires={}",
        hex(&n.id),
        hex(&n.title),
        hex(&n.body),
        pairs(&n.info),
        actions.join(";"),
        n.sound,
        opt_str(&n.group),
        n.urgency as usize,
        if n.avatar.is_some() { "set" } else { "none" },
        if n.image.is_some() { "set" } else { "none" },
        expires,
    )
}

fn fmt_click(c: &Click) -> String {
    format!(
        "id={} info=[{}] action={} input_ans={} input_ans2={} input_empty={} input_dot={} token={} get_ans={}",
        hex(&c.id),
        pairs(&c.info),
        opt_ref(c.action()),
        opt_ref(c.input("ans")),
        opt_ref(c.input("ans2")),
        opt_ref(c.input("")),
        opt_ref(c.input("x.y")),
        opt_ref(c.activation_token()),
        opt_ref(c.get("rune.input.ans")),
    )
}

fn s(x: &str) -> String {
    x.to_string()
}

fn main() {
    // un_interruption_level for each urgency.
    println!("level Low: {}", un_interruption_level(Urgency::Low));
    println!("level Normal: {}", un_interruption_level(Urgency::Normal));
    println!("level TimeSensitive: {}", un_interruption_level(Urgency::TimeSensitive));
    println!("level Critical: {}", un_interruption_level(Urgency::Critical));

    // Notification builders.
    let plain = Notification::new("n1", "Title");
    println!("notif 0: {}", fmt_notif(&plain));

    let body = Notification::new("n2", "T2")
        .body("hi\nthere")
        .info("k", "v")
        .info("k", "w");
    println!("notif 1: {}", fmt_notif(&body));

    let acts = Notification::new("n3", "T3")
        .action("ok", "OK")
        .reply("ans", "Type here", "Send");
    println!("notif 2: {}", fmt_notif(&acts));

    let flags = Notification::new("n4", "T4")
        .sound(true)
        .group("g1")
        .urgency(Urgency::TimeSensitive);
    println!("notif 3: {}", fmt_notif(&flags));

    let cleared = Notification::new("n5", "T5").group("x").group("");
    println!("notif 4: {}", fmt_notif(&cleared));

    let low = Notification::new("n6", "T6").urgency(Urgency::Low).sound(false);
    println!("notif 5: {}", fmt_notif(&low));

    let crit = Notification::new("n7", "T7").urgency(Urgency::Critical);
    println!("notif 6: {}", fmt_notif(&crit));

    let zero = Notification::new("n8", "T8").expires_after(Duration::ZERO);
    println!("notif 7: {}", fmt_notif(&zero));

    let some = Notification::new("n9", "T9").expires_after(Duration::new(5, 250));
    println!("notif 8: {}", fmt_notif(&some));

    let uni = Notification::new("caf\u{e9}", "\u{65e5}\u{672c}").body("\u{1f600}").info("\u{e9}", "");
    println!("notif 9: {}", fmt_notif(&uni));

    let img = Notification::new("n10", "T10")
        .avatar(image::NotificationImage { tag: s("a") })
        .image(image::NotificationImage { tag: s("b") });
    println!("notif 10: {}", fmt_notif(&img));

    let overwrite = Notification::new("n11", "old").body("b1").body("b2");
    println!("notif 11: {}", fmt_notif(&overwrite));

    // Click accessors.
    let c0 = Click {
        id: s("c0"),
        info: vec![
            (s("rune.action"), s("ok")),
            (s("rune.input.ans"), s("hello")),
            (s("rune.activation_token"), s("tok")),
        ],
    };
    println!("click 0: {}", fmt_click(&c0));

    let c1 = Click {
        id: s("c1"),
        info: vec![(s("rune.action"), s("a")), (s("rune.action"), s("b"))],
    };
    println!("click 1: {}", fmt_click(&c1));

    let c2 = Click {
        id: s("c2"),
        info: vec![(s("rune.input."), s("empty")), (s("rune.input.x.y"), s("dotted"))],
    };
    println!("click 2: {}", fmt_click(&c2));

    let c3 = Click {
        id: s("c3"),
        info: vec![(s("rune.input"), s("nodot")), (s("rune.inputx.ans"), s("no"))],
    };
    println!("click 3: {}", fmt_click(&c3));

    let c4 = Click { id: s(""), info: vec![] };
    println!("click 4: {}", fmt_click(&c4));

    let c5 = Click {
        id: s("c5"),
        info: vec![(s("k"), s("v")), (s("rune.activation_token"), s("")), (s("rune.input.ans"), s("first")), (s("rune.input.ans"), s("second"))],
    };
    println!("click 5: {}", fmt_click(&c5));

    // Identity builders.
    let id0 = Identity::new("app.id", "App");
    println!(
        "identity 0: id={} name={} icon={} icon_name={} scheme={}",
        hex(&id0.id),
        hex(&id0.name),
        opt_str(&id0.icon.as_ref().map(|p: &PathBuf| p.to_string_lossy().into_owned())),
        opt_str(&id0.icon_name),
        opt_str(&id0.scheme),
    );

    let id1 = Identity::new("app2", "Name2")
        .icon("/a/b.png")
        .icon_name("dialog-info")
        .activation("myapp");
    println!(
        "identity 1: id={} name={} icon={} icon_name={} scheme={}",
        hex(&id1.id),
        hex(&id1.name),
        opt_str(&id1.icon.as_ref().map(|p: &PathBuf| p.to_string_lossy().into_owned())),
        opt_str(&id1.icon_name),
        opt_str(&id1.scheme),
    );

    // DeliveredNotification fields.
    let d0 = DeliveredNotification { id: s("d0"), group: None, title: s("t0") };
    println!("delivered 0: id={} group={} title={}", hex(&d0.id), opt_str(&d0.group), hex(&d0.title));
    let d1 = DeliveredNotification { id: s("d1"), group: Some(s("g")), title: s("") };
    println!("delivered 1: id={} group={} title={}", hex(&d1.id), opt_str(&d1.group), hex(&d1.title));
}
