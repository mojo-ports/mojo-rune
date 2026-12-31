// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/interruptions.rs and
// linux_format.rs (step 124.4 shared items) (golden printer)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
//
// Golden printer: prints the shared items of the rune-notify import cycle over a fixed list of
// inputs. Strings are printed as lowercase hex of their UTF-8 bytes so the text is exact. The Mojo
// driver (golden/shared_types_124_4/golden.mojo) prints the same lines; the outputs must be
// identical. Build and run (no cargo project needed):
//   rustc -O --edition 2024 --cfg test crates/rune_notify/golden/shared_types_124_4/rust_printer.rs -o <dir>/printer
// `--cfg test` enables the encode/decode helpers in interruptions.rs (gated on linux or test).
//   <dir>/printer > rust.txt
// The image module is a stand-in (NotificationImage is only stored); mac and the D-Bus crate are
// not part of this printer.
#![allow(dead_code, unused)]

mod image {
    #[derive(Clone, Debug, Default, PartialEq)]
    pub struct NotificationImage {
        pub tag: String,
    }

    // Only referenced by fdo_expire_timeout, which is not part of this golden.
    pub(crate) fn expiry_millis_i32(ttl: Option<std::time::Duration>) -> Option<i32> {
        ttl.map(|d| d.as_millis() as i32)
    }
}

// Stand-ins for the platform modules that interruptions.rs refers to; the golden never calls them.
mod settings {
    pub(crate) fn is_headless() -> bool {
        false
    }
}

mod apple_focus {
    pub(crate) fn interruptions_allowed() -> Option<bool> {
        None
    }
}

// Only the variant names are needed: the permission handler and platform bodies are not part of
// this golden. Variant order matches upstream permission.rs.
mod permission {
    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub enum Permission {
        Allowed,
        Provisional,
        NotDetermined,
        Denied,
        Unavailable,
    }
}

#[path = "../../../../upstream/src/crates/rune-notify/src/model.rs"]
mod model;

#[path = "../../../../upstream/src/crates/rune-notify/src/interruptions.rs"]
mod interruptions;

#[path = "../../../../upstream/src/crates/rune-notify/src/linux_format.rs"]
mod linux_format;

use model::*;
use permission::*;

use linux_format::*;
use std::path::Path;

fn hex(s: &str) -> String {
    s.bytes().map(|b| format!("{:02x}", b)).collect()
}

fn opt_str(s: Option<&str>) -> String {
    match s {
        None => "None".to_string(),
        Some(v) => format!("Some {}", hex(v)),
    }
}

fn opt_bool(s: Option<bool>) -> String {
    match s {
        None => "None".to_string(),
        Some(v) => format!("Some {}", v),
    }
}

fn urgency_name(u: Urgency) -> &'static str {
    match u {
        Urgency::Low => "Low",
        Urgency::Normal => "Normal",
        Urgency::TimeSensitive => "TimeSensitive",
        Urgency::Critical => "Critical",
    }
}

fn perm_name(p: Permission) -> &'static str {
    match p {
        Permission::Allowed => "Allowed",
        Permission::Provisional => "Provisional",
        Permission::NotDetermined => "NotDetermined",
        Permission::Denied => "Denied",
        Permission::Unavailable => "Unavailable",
    }
}

fn opt_perm(p: Option<Permission>) -> String {
    match p {
        None => "None".to_string(),
        Some(v) => format!("Some {}", perm_name(v)),
    }
}

fn fdo_sound_str(s: FdoSound) -> String {
    match s {
        FdoSound::Suppress => "Suppress".to_string(),
        FdoSound::Name(n) => format!("Name {}", hex(n)),
    }
}

fn payload_str(p: &PortalPayload<'_>) -> String {
    let buttons: Vec<String> = p
        .buttons
        .iter()
        .map(|b| format!("{}:{}", hex(b.label), hex(&b.action)))
        .collect();
    format!(
        "id={} title={} body={} priority={} default={} buttons=[{}] sound={} category={}",
        hex(p.id),
        hex(p.title),
        opt_str(p.body),
        p.priority,
        p.default_action,
        buttons.join(";"),
        opt_str(p.sound),
        opt_str(p.category),
    )
}

fn exists_always(_: &Path) -> bool {
    true
}

fn exists_never(_: &Path) -> bool {
    false
}

fn main() {
    // Cache encoding (interruptions.rs).
    println!(
        "cache enc none={} blocked={} allowed={}",
        interruptions::encode_cached_state(None),
        interruptions::encode_cached_state(Some(false)),
        interruptions::encode_cached_state(Some(true)),
    );
    for raw in [0u8, 1, 2, 9] {
        println!("cache dec {}={}", raw, opt_bool(interruptions::decode_cached_state(raw)));
    }

    // Status transitions: the slot starts empty and each step reports only permission changes.
    let mut slot: Option<BackendStatus> = None;
    for next in [
        BackendStatus::Unavailable,
        BackendStatus::Unavailable,
        BackendStatus::Ready,
        BackendStatus::Denied,
        BackendStatus::Denied,
        BackendStatus::Ready,
    ] {
        let out = apply_status_transition(&mut slot, next);
        println!("transition {:?} -> {} slot={:?}", next, opt_perm(out), slot);
    }
    for st in [BackendStatus::Ready, BackendStatus::Denied, BackendStatus::Unavailable] {
        println!("status {:?} avail={}", st, st.is_available());
    }

    // D-Bus error names and derived kinds.
    let names = [
        "org.freedesktop.DBus.Error.AccessDenied",
        "org.freedesktop.DBus.Error.InteractiveAuthorizationRequired",
        "org.freedesktop.portal.Error.NotAllowed",
        "org.freedesktop.DBus.Error.ServiceUnknown",
        "org.freedesktop.DBus.Error.NameHasNoOwner",
        "org.freedesktop.DBus.Error.Spawn.ServiceNotFound",
        "org.freedesktop.DBus.Error.Timeout",
        "",
    ];
    for name in names {
        let kind = classify_dbus_error_name(name);
        println!(
            "dbus {} kind={:?} status={:?} fallback={:?}",
            hex(name),
            kind,
            status_from_error_kind(kind),
            portal_probe_fallback(kind),
        );
    }

    // Sound and urgency.
    for u in [Urgency::Low, Urgency::Normal, Urgency::TimeSensitive, Urgency::Critical] {
        for sound in [true, false] {
            println!(
                "fdo sound {} {} -> {}",
                urgency_name(u),
                sound,
                fdo_sound_str(fdo_sound_for(sound, u)),
            );
        }
        println!("fdo urgency {} = {}", urgency_name(u), fdo_urgency(u));
        println!("portal priority {} = {}", urgency_name(u), portal_priority(u));
    }
    for version in [1u32, 2, 3] {
        for sound in [true, false] {
            println!(
                "portal sound v{} {} normal = {}",
                version,
                sound,
                opt_str(portal_sound_for(version, sound, Urgency::Normal)),
            );
        }
        println!(
            "portal sound v{} {} low = {}",
            version,
            true,
            opt_str(portal_sound_for(version, true, Urgency::Low)),
        );
        println!("portal category v{} mail = {}", version, opt_str(portal_category(version, Some("mail"))));
        println!("portal category v{} empty = {}", version, opt_str(portal_category(version, Some(""))));
        println!("portal category v{} none = {}", version, opt_str(portal_category(version, None)));
    }

    // Portal action and id wire encodings.
    for id in ["default", "app.quit", "rune.action.x", "reply", "open"] {
        let wire = portal_action_wire(id);
        println!(
            "action wire {} -> {} unwire {}",
            hex(id),
            hex(&wire),
            opt_str(portal_action_unwire(&wire)),
        );
    }
    println!("action unwire default = {}", opt_str(portal_action_unwire("default")));
    for id in ["rune-anon:3", "plain", "rune-id:x", ""] {
        let wire = portal_id_wire(id);
        println!("id wire {} -> {} unwire {}", hex(id), hex(&wire), hex(portal_id_unwire(&wire)));
    }

    // Anonymous ids come from the process-wide counter, which starts at 1.
    for id in ["", "", "x", "rune-id:y", ""] {
        println!("alloc {} -> {}", hex(id), hex(&portal_alloc_wire_id(id)));
    }

    // Themed icon names.
    for name in [
        "dialog-information",
        "mail-unread-symbolic",
        "com.example.App",
        "",
        "-leading",
        ".hidden",
        "trailing.",
        "a..b",
        "a/b",
        "a b",
        "file:x",
        "photo.PNG",
        "tool.exe",
    ] {
        println!("themed {} = {}", hex(name), is_valid_themed_icon_name(name));
    }

    // Freedesktop app icon resolution.
    let cases: [(Option<&str>, Option<&str>, bool); 11] = [
        (Some("dialog-information"), None, false),
        (Some("bad/name"), None, true),
        (None, None, true),
        (None, Some("mail-unread"), false),
        (None, Some("/usr/share/x.png"), true),
        (None, Some("/usr/share/x.png"), false),
        (None, Some("relative/x.png"), true),
        (None, Some("/a/../b.png"), true),
        (None, Some("C:\\x.png"), true),
        (None, Some("file:///tmp/a.png"), true),
        (None, Some("file:///tmp/a%20b.png"), false),
    ];
    for (name, path, always) in cases {
        let path_buf = path.map(std::path::PathBuf::from);
        let got = if always {
            resolve_fdo_app_icon(name, path_buf.as_deref(), exists_always)
        } else {
            resolve_fdo_app_icon(name, path_buf.as_deref(), exists_never)
        };
        println!(
            "icon name={} path={} exists={} -> {}",
            opt_str(name),
            opt_str(path),
            always,
            hex(&got),
        );
    }
    println!(
        "icon file:///tmp/a%2Fb.png exists=true -> {}",
        hex(&resolve_fdo_app_icon(None, Some(Path::new("file:///tmp/a%2Fb.png")), exists_always)),
    );

    // Portal AddNotification payloads.
    let n = Notification::new("id-1", "Title")
        .body("Body")
        .urgency(Urgency::Low)
        .action("open", "Open")
        .action("app.quit", "Quit")
        .group("mail")
        .sound(true);
    println!("payload v2 {}", payload_str(&portal_payload(&n, 2)));
    let bare = Notification::new("x", "t");
    println!("payload v1 {}", payload_str(&portal_payload(&bare, 1)));
}
