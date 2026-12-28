# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/network.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Network reachability snapshot types (`NetworkKind`, `NetworkStatus`).

Pure data with no OS dependencies. Platform monitors fill them in; the host delivers transitions.
Canonical invariants (kept by every constructor): offline implies not expensive, not constrained and
kind Offline; online never has kind Offline (normalized to Unknown).
"""


enum NetworkKind(Copyable, ImplicitlyCopyable, Equatable):
    """Primary network transport reported by the operating system or browser."""

    case Unknown
    case Offline
    case Wifi
    case Cellular
    case Wired
    case Other


struct NetworkStatus(Copyable, ImplicitlyCopyable, Equatable):
    """Snapshot of the host's current network reachability and path characteristics."""

    var online: Bool
    var expensive: Bool
    var constrained: Bool
    var kind: NetworkKind

    def __init__(out self, online: Bool, expensive: Bool, constrained: Bool, kind: NetworkKind):
        """Raw fields without sanitizing; use `new` for a canonical value."""
        self.online = online
        self.expensive = expensive
        self.constrained = constrained
        self.kind = kind

    @staticmethod
    def unknown() -> NetworkStatus:
        """Optimistic default before a monitor reports: online, unmetered, kind Unknown."""
        return NetworkStatus(True, False, False, NetworkKind.Unknown)

    @staticmethod
    def offline() -> NetworkStatus:
        """Canonical offline status."""
        return NetworkStatus(False, False, False, NetworkKind.Offline)

    @staticmethod
    def new(online: Bool, expensive: Bool, constrained: Bool, kind: NetworkKind) -> NetworkStatus:
        """Sanitized constructor: offline returns `offline()`, online normalizes Offline to Unknown."""
        return NetworkStatus(online, expensive, constrained, kind).sanitized()

    @staticmethod
    def online_with(kind: NetworkKind) -> NetworkStatus:
        """Online, unmetered, unconstrained status for `kind`."""
        return NetworkStatus.new(True, False, False, kind)

    def sanitized(self) -> NetworkStatus:
        """Canonical copy enforcing offline/kind consistency."""
        if not self.online:
            return NetworkStatus.offline()
        var kind = self.kind
        if kind == NetworkKind.Offline:
            kind = NetworkKind.Unknown
        return NetworkStatus(True, self.expensive, self.constrained, kind)

    def is_online(self) -> Bool:
        return self.online

    def is_offline(self) -> Bool:
        return not self.online

    def is_metered(self) -> Bool:
        """Expensive (metered) or data-constrained."""
        return self.expensive or self.constrained

    def __eq__(self, other: NetworkStatus) -> Bool:
        return (
            self.online == other.online
            and self.expensive == other.expensive
            and self.constrained == other.constrained
            and self.kind == other.kind
        )
