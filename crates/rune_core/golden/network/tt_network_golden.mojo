# Golden driver: prints the same lines as golden/network/main.rs.
from rune_core.network import NetworkKind, NetworkStatus


def kind_name(k: NetworkKind) -> String:
    match k:
        case NetworkKind.Unknown:
            return "unknown"
        case NetworkKind.Offline:
            return "offline"
        case NetworkKind.Wifi:
            return "wifi"
        case NetworkKind.Cellular:
            return "cellular"
        case NetworkKind.Wired:
            return "wired"
        case NetworkKind.Other:
            return "other"


def lower(b: Bool) -> String:
    if b:
        return "true"
    return "false"


def show(label: String, s: NetworkStatus):
    print(
        label
        + " online=" + lower(s.online)
        + " expensive=" + lower(s.expensive)
        + " constrained=" + lower(s.constrained)
        + " kind=" + kind_name(s.kind)
        + " offline=" + lower(s.is_offline())
        + " metered=" + lower(s.is_metered())
    )


def main():
    show("unknown", NetworkStatus.unknown())
    show("offline", NetworkStatus.offline())
    show("dirty_offline", NetworkStatus.new(False, True, True, NetworkKind.Wifi))
    show("dirty_online", NetworkStatus.new(True, True, False, NetworkKind.Offline))
    show("wifi", NetworkStatus.online_with(NetworkKind.Wifi))
    show("cellular", NetworkStatus.new(True, True, False, NetworkKind.Cellular))
    show("constrained", NetworkStatus.new(True, False, True, NetworkKind.Wired))
    show("other", NetworkStatus.new(True, False, False, NetworkKind.Other))
    print("default_eq=" + lower(NetworkStatus.unknown() == NetworkStatus.unknown()))
    print("eq_self=" + lower(NetworkStatus.offline() == NetworkStatus.offline()))
    print("eq_diff=" + lower(NetworkStatus.offline() == NetworkStatus.unknown()))
