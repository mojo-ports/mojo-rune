// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/lib.rs
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Golden driver (Rust side): same cases and record format as golden/lib/golden.mojo.
// Built by golden/lib/run.sh against copies of upstream login_item.rs, message_dialog.rs and the
// encode_outside_host fn of open_url.rs, with the macOS cfg branches disabled (non-macOS
// behaviour) and the crate-level stubs of lib.rs.
use lib_golden::login_item::{self as li, LoginItemOptions};
use lib_golden::message_dialog::*;
use lib_golden::open_url_encode::encode_outside_host;

fn cp(s: &str) -> String {
    s.replace("<NUL>", "\0")
        .replace("<TAB>", "\t")
        .replace("<LF>", "\n")
        .replace("<CR>", "\r")
        .replace("<DEL>", "\u{7f}")
        .replace("<C1>", "\u{85}")
}

fn esc(s: &str) -> String {
    s.replace('\0', "\\0").replace('\n', "\\n")
}

fn ok_or_err<T: std::fmt::Debug>(r: Result<T, li::LoginItemError>) -> String {
    match r {
        Ok(v) => format!("Ok:{:?}", v),
        Err(e) => format!("Err:{}", e),
    }
}

fn unit_res(r: Result<(), li::LoginItemError>) -> String {
    match r {
        Ok(()) => "Ok".to_string(),
        Err(e) => format!("Err:{}", e),
    }
}

fn id_res(r: Result<&str, li::LoginItemError>) -> String {
    match r {
        Ok(v) => format!("Ok:{}", esc(v)),
        Err(e) => format!("Err:{}", e),
    }
}

fn role_name(r: MessageButtonRole) -> &'static str {
    match r {
        MessageButtonRole::Normal => "Normal",
        MessageButtonRole::Default => "Default",
        MessageButtonRole::Cancel => "Cancel",
        MessageButtonRole::Destructive => "Destructive",
    }
}

fn kind_name(k: MessageKind) -> &'static str {
    match k {
        MessageKind::Info => "Info",
        MessageKind::Warning => "Warning",
        MessageKind::Error => "Error",
    }
}

fn idx(o: Option<usize>) -> String {
    match o {
        Some(i) => i.to_string(),
        None => "<none>".to_string(),
    }
}

fn dialog_record(name: &str, d: &MessageDialog) -> String {
    let buttons: Vec<String> = d
        .effective_buttons()
        .iter()
        .map(|b| format!("{}:{}", b.label(), role_name(b.role())))
        .collect();
    format!(
        "dialog|{}|kind={}|title={}|msg={}|detail={}|buttons={}|default={}|cancel={}",
        name,
        kind_name(d.message_kind()),
        d.title_text(),
        d.message_text(),
        d.detail_text().unwrap_or("<none>"),
        buttons.join(","),
        idx(d.default_button_index()),
        idx(d.cancel_button_index()),
    )
}

fn main() {
    // Both headless switches: the memory backend for login items, and the headless flag that
    // makes MessageDialog report Unsupported. The Mojo driver passes headless = True everywhere.
    // SAFETY: single-threaded driver; set before any other code runs.
    unsafe {
        std::env::set_var("RUNE_LOGIN_ITEM", "memory");
        std::env::set_var("GOLDEN_HEADLESS", "1");
    }

    // validate_app_id
    for input in [
        "com.example.notes", "", " a", "a ", ".hidden", "a..b", "a/b", "a\\b", "a<TAB>b",
        "ok<DEL>", "ok<C1>x", "ü-app", "a<LF>", "<NUL>",
    ] {
        println!("app_id|{}|{}", input, id_res(li::validate_app_id(&cp(input))));
    }
    // validate_display_name
    for input in ["Notes", "", "  ", "Bad<NUL>name", "Tab<TAB>", "ü"] {
        println!("display|{}|{}", input, id_res(li::validate_display_name(&cp(input))));
    }
    // validate_arg
    for input in ["--hidden", "a<LF>b", "a<CR>", "ok", "<NUL>", "a<TAB>b"] {
        println!("arg|{}|{}", input, id_res(li::validate_arg(&cp(input))));
    }
    // validate_macos_agent_plist
    for input in [
        "com.example.job.plist", "job.plist", ".plist", "job", "a/b.plist", "x:y.plist",
        "x..y.plist", " a.plist", "a.plist ", "a\\b.plist", "a<NUL>.plist", "<TAB>a.plist",
    ] {
        println!("plist|{}|{}", input, id_res(li::validate_macos_agent_plist(&cp(input))));
    }
    // validate_explicit over whole option sets
    let option_sets: Vec<(&str, LoginItemOptions)> = vec![
        ("empty", LoginItemOptions::new()),
        ("app_a/b", LoginItemOptions::new().app_id("a/b")),
        ("display_empty", LoginItemOptions::new().display_name("")),
        ("arg_lf", LoginItemOptions::new().arg("a\nb")),
        ("plist_bad", LoginItemOptions::new().macos_agent_plist("job")),
        (
            "all_good",
            LoginItemOptions::new()
                .app_id("com.example.a")
                .display_name("A")
                .arg("--hidden")
                .macos_agent_plist("job.plist"),
        ),
    ];
    for (name, o) in &option_sets {
        println!("explicit|{}|{}", name, unit_res(li::validate_explicit(o)));
    }

    // Headless memory backend, in the order the Mojo driver runs it.
    println!("status_default|{:?}", li::status());
    println!("enable|{}", ok_or_err(li::enable()));
    println!("status_after_enable|{:?}", li::status());
    println!("disable|{}", ok_or_err(li::disable()));
    let a = LoginItemOptions::new().app_id("com.example.a");
    let b = LoginItemOptions::new().app_id("com.example.b");
    println!("enable_a|{}", ok_or_err(li::enable_with(&a)));
    println!("status_a|{:?}", li::status_with(&a));
    println!("status_b|{:?}", li::status_with(&b));
    let bad = LoginItemOptions::new().app_id("a/b");
    println!("enable_bad|{}", ok_or_err(li::enable_with(&bad)));
    println!("status_bad|{:?}", li::status_with(&bad));
    let plist = LoginItemOptions::new().macos_agent_plist("job.plist");
    println!("enable_plist|{}", ok_or_err(li::enable_with(&plist)));
    println!("status_plist|{:?}", li::status_with(&plist));
    println!("status_default_after_plist|{:?}", li::status());
    let keyed = LoginItemOptions::new().app_id("a").macos_agent_plist("job.plist");
    println!("memory_key_a_plist|{}", esc(&li::memory_key(&keyed)));
    println!("memory_key_default|{}", esc(&li::memory_key(&LoginItemOptions::new())));
    println!("set_false|{}", ok_or_err(li::set_enabled(false)));
    println!("set_true|{}", ok_or_err(li::set_enabled(true)));
    println!("disable_plist|{}", ok_or_err(li::disable_with(&plist)));
    println!("status_plist_after|{:?}", li::status_with(&plist));
    println!("open_settings|{}", unit_res(li::open_settings()));
    let lf = LoginItemOptions::new().arg("a\nb");
    println!("enable_lf|{}", ok_or_err(li::enable_with(&lf)));
    println!("status_lf|{:?}", li::status_with(&lf));
    let empty_name = LoginItemOptions::new().app_id("com.example.a").display_name("");
    println!("enable_empty_name|{}", ok_or_err(li::enable_with(&empty_name)));

    // MessageDialog builders and button resolution
    let d = MessageDialog::info("hi");
    println!("{}", dialog_record("info_plain", &d));
    let d = MessageDialog::warning("careful").title("Confirm").detail("more");
    println!("{}", dialog_record("warning_detail", &d));
    let d = MessageDialog::error("boom").detail("");
    println!("{}", dialog_record("error_empty_detail", &d));
    let d = MessageDialog::info("x")
        .button(MessageButton::new("Save"))
        .button(MessageButton::destructive("Delete"))
        .button(MessageButton::cancel("Cancel"));
    println!("{}", dialog_record("normal_destructive_cancel", &d));
    let d = MessageDialog::info("q")
        .button(MessageButton::destructive("Quit"))
        .button(MessageButton::cancel("Cancel"));
    println!("{}", dialog_record("destructive_cancel", &d));
    let d = MessageDialog::info("q")
        .button(MessageButton::destructive("Quit"))
        .button(MessageButton::default_action("Keep"));
    println!("{}", dialog_record("destructive_default", &d));
    let d = MessageDialog::info("q").button(MessageButton::destructive("Quit"));
    println!("{}", dialog_record("destructive_only", &d));
    let d = MessageDialog::info("q").ok_cancel("OK", "Cancel");
    println!("{}", dialog_record("ok_cancel", &d));
    let d = MessageDialog::info("q").button("Plain");
    println!("{}", dialog_record("from_str", &d));
    let d = MessageDialog::info("").detail("d");
    println!("{}", dialog_record("empty_message_detail", &d));
    let d = MessageDialog::info("hi").kind(MessageKind::Error).message("changed");
    println!("{}", dialog_record("kind_message_set", &d));

    // combined_body
    let cases: [(&str, Option<&str>); 6] = [
        ("m", None),
        ("m", Some("d")),
        ("", Some("d")),
        ("", None),
        ("m", Some("")),
        ("", Some("")),
    ];
    for (m, det) in cases {
        let det_text = match det {
            Some(d) => format!("S({})", d),
            None => "N".to_string(),
        };
        println!("body|{}|{}|{}", m, det_text, esc(&combined_body(m, det)));
    }

    // Native show and support, headless (GOLDEN_HEADLESS=1)
    let d = MessageDialog::info("hi");
    println!("is_supported|{}", MessageDialog::is_supported());
    println!("try_show|{:?}", d.try_show());
    println!("show|{:?}", d.show());

    // encode_outside_host
    for input in [
        "https://example.com/a",
        "https://bücher.de/ä?q=ü",
        "http://user:pä@ex.com:8080/ö#ü",
        "mailto:jöhn@ex.com",
        "ftp://x/ä",
        "ünïcode",
        "https://ex.com",
        "https://ä",
        "https://pä@host?x=ö",
        "https://h:ä/",
        "https://a%C3%A4/ä",
    ] {
        println!("encode|{}|{}", input, encode_outside_host(input));
    }
}
