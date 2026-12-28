// Golden reference: prints network.rs values for the Mojo port to match.
#[path = "../../../../upstream/src/crates/rune-core/src/network.rs"]
#[allow(dead_code)]
mod network;

use network::{NetworkKind, NetworkStatus};

fn kind_name(k: NetworkKind) -> &'static str {
    match k {
        NetworkKind::Unknown => "unknown",
        NetworkKind::Offline => "offline",
        NetworkKind::Wifi => "wifi",
        NetworkKind::Cellular => "cellular",
        NetworkKind::Wired => "wired",
        NetworkKind::Other => "other",
    }
}

fn show(label: &str, s: NetworkStatus) {
    println!(
        "{label} online={} expensive={} constrained={} kind={} offline={} metered={}",
        s.online,
        s.expensive,
        s.constrained,
        kind_name(s.kind),
        s.is_offline(),
        s.is_metered()
    );
}

fn main() {
    show("unknown", NetworkStatus::UNKNOWN);
    show("offline", NetworkStatus::OFFLINE);
    show("dirty_offline", NetworkStatus::new(false, true, true, NetworkKind::Wifi));
    show("dirty_online", NetworkStatus::new(true, true, false, NetworkKind::Offline));
    show("wifi", NetworkStatus::online_with(NetworkKind::Wifi));
    show("cellular", NetworkStatus::new(true, true, false, NetworkKind::Cellular));
    show("constrained", NetworkStatus::new(true, false, true, NetworkKind::Wired));
    show("other", NetworkStatus::new(true, false, false, NetworkKind::Other));
    println!("default_eq={}", NetworkStatus::default() == NetworkStatus::UNKNOWN);
    println!("eq_self={}", NetworkStatus::OFFLINE == NetworkStatus::OFFLINE);
    println!("eq_diff={}", NetworkStatus::OFFLINE == NetworkStatus::UNKNOWN);
}
