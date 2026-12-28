# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Crate entry point of rune_dbus: a minimal synchronous D-Bus v1 wire codec, SASL transport,
signal watcher, and re-entrant object server.

Deviations from Rust: Mojo has no `pub use` re-export, so each name is imported from its module.
Module map:
- wire codec (every target): `rune_dbus.value` (`Value`), `rune_dbus.encode` (`Encoder`,
  `EncodedBody`, `encode_body`), `rune_dbus.decode` (`Decoder`), `rune_dbus.message` (`Header`,
  `Message`, `parse_header_checked`, `FLAG_*`, `FIELD_*`), `rune_dbus.names` (`ObjectPath`,
  `Signature`, `validate_*`), `rune_dbus.match_rule` (`MatchRule`), `rune_dbus.error` (`MethodError`,
  `is_unavailable_error_name`, `ERR_*`, `REQUEST_NAME_*`, `RELEASE_NAME_*`).
- transport (desktop Unix): `rune_dbus.address` (`Address`), `rune_dbus.auth` (`authenticate`),
  `rune_dbus.connection` (`Connection`, `ObjectServer`, `Interface`, `CallContext`),
  `rune_dbus.poll` (`Wakeup`, `PollSource`, `poll_until`, `WakeChannel`), `rune_dbus.sys`.

The Rust `#[cfg]` gates that keep the transport off macOS, iOS and Android are not ported: the
Mojo transport modules build on macOS too (see `SEND_CHUNK` and `SUN_PATH_LEN` in connection.mojo
and sys.mojo), and the wire tests run on every target.
"""
