# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-log/tests/log.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Level ordering and parsing, builders, and the logger (the global-logger tests with a Logger value).

Macros are not ported: the test calls `Logger.log` directly and guards argument evaluation with
`Logger.enabled`, which is what `debug!` and friends did implicitly.
"""
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_log.level import Level, LevelFilter, STATIC_MAX_LEVEL
from rune_log.logger import Logger, static_enabled
from rune_log.record import Metadata, MetadataBuilder, Record, RecordBuilder

comptime MODULE = "rune_log.tests.test_log"
comptime FILE = "test_log.mojo"


def _expensive(mut counter: Int) -> Int:
    counter += 1
    return counter


def _summary(records: List[Record]) -> List[String]:
    var out = List[String]()
    for r in records:
        out.append(r.level().as_str() + "|" + r.target() + "|" + r.args)
    return out^


def test_level_and_filter_ordering() raises:
    assert_true(Level.Error.rank() < Level.Warn.rank())
    assert_true(Level.Warn.rank() < Level.Info.rank())
    assert_true(Level.Info.rank() < Level.Debug.rank())
    assert_true(Level.Debug.rank() < Level.Trace.rank())
    assert_equal(Level.max().as_str(), "TRACE")

    assert_true(LevelFilter.Off.rank() < LevelFilter.Error.rank())
    assert_true(LevelFilter.Error.rank() < LevelFilter.Warn.rank())
    assert_true(LevelFilter.Warn.rank() < LevelFilter.Info.rank())
    assert_true(LevelFilter.Info.rank() < LevelFilter.Debug.rank())
    assert_true(LevelFilter.Debug.rank() < LevelFilter.Trace.rank())
    assert_equal(LevelFilter.max().as_str(), "TRACE")

    assert_true(LevelFilter.Off.rank() < Level.Error.rank())
    assert_true(Level.Error.rank() > LevelFilter.Off.rank())

    var pairs: List[Tuple[Level, LevelFilter]] = [
        (Level.Error, LevelFilter.Error),
        (Level.Warn, LevelFilter.Warn),
        (Level.Info, LevelFilter.Info),
        (Level.Debug, LevelFilter.Debug),
        (Level.Trace, LevelFilter.Trace),
    ]
    for p in pairs:
        var level = p[0]
        var filter = p[1]
        assert_equal(level.rank(), filter.rank())
        assert_true(level.rank() <= filter.rank())
        assert_true(level.rank() >= filter.rank())
        assert_equal(level.to_level_filter().rank(), filter.rank())
        assert_equal(filter.to_level().value().rank(), level.rank())
    assert_false(Bool(LevelFilter.Off.to_level()))


def test_level_display_and_parse() raises:
    var levels: List[Tuple[Level, String]] = [
        (Level.Error, "ERROR"),
        (Level.Warn, "WARN"),
        (Level.Info, "INFO"),
        (Level.Debug, "DEBUG"),
        (Level.Trace, "TRACE"),
    ]
    for p in levels:
        var level = p[0]
        var expected = p[1]
        assert_equal(level.as_str(), expected)
        assert_equal(Level.from_str(expected).rank(), level.rank())
        assert_equal(Level.from_str(expected.lower()).rank(), level.rank())

    var filters: List[Tuple[LevelFilter, String]] = [
        (LevelFilter.Off, "OFF"),
        (LevelFilter.Error, "ERROR"),
        (LevelFilter.Warn, "WARN"),
        (LevelFilter.Info, "INFO"),
        (LevelFilter.Debug, "DEBUG"),
        (LevelFilter.Trace, "TRACE"),
    ]
    for p in filters:
        var filter = p[0]
        var expected = p[1]
        assert_equal(filter.as_str(), expected)
        assert_equal(LevelFilter.from_str(expected).rank(), filter.rank())
        assert_equal(LevelFilter.from_str(expected.lower()).rank(), filter.rank())

    var rejected_off = False
    try:
        _ = Level.from_str("off")
    except:
        rejected_off = True
    assert_true(rejected_off)

    var message = String()
    try:
        _ = LevelFilter.from_str("unknown")
    except err:
        message = String(err)
    assert_true(message.byte_length() > 0)


def test_metadata_and_record_builders() raises:
    var default_meta = MetadataBuilder().build()
    assert_equal(default_meta.level.as_str(), "INFO")
    assert_equal(default_meta.target, "")

    var meta = Metadata.builder().level(Level.Error).target("wgpu_hal::dx12").build()
    assert_equal(meta.level.as_str(), "ERROR")
    assert_equal(meta.target, "wgpu_hal::dx12")

    var default_rec = RecordBuilder().build()
    assert_equal(default_rec.level().as_str(), "INFO")
    assert_equal(default_rec.target(), "")
    assert_equal(default_rec.args, "")
    assert_false(Bool(default_rec.module_path_value()))
    assert_false(Bool(default_rec.module_path_static()))
    assert_false(Bool(default_rec.file_value()))
    assert_false(Bool(default_rec.file_static()))
    assert_false(Bool(default_rec.line))

    # Borrowed fields (module_path, file): value is returned, static accessors answer None.
    var rec = (
        Record.builder()
        .args("count=7")
        .level(Level.Warn)
        .target("custom::target")
        .module_path(Optional(String("custom::module")))
        .file(Optional(String("custom.rs")))
        .line(Optional(42))
        .build()
    )
    assert_equal(rec.level().as_str(), "WARN")
    assert_equal(rec.target(), "custom::target")
    assert_equal(rec.metadata_copy().level.as_str(), "WARN")
    assert_equal(rec.metadata_copy().target, "custom::target")
    assert_equal(rec.args, "count=7")
    assert_equal(rec.module_path_value().value(), "custom::module")
    assert_false(Bool(rec.module_path_static()))
    assert_equal(rec.file_value().value(), "custom.rs")
    assert_false(Bool(rec.file_static()))
    assert_equal(rec.line.value(), 42)

    # Static fields: both accessors answer.
    var rec_meta = Metadata.builder().level(Level.Trace).target("meta::target").build()
    var st = (
        Record.builder()
        .args("static")
        .metadata(rec_meta)
        .module_path_static(Optional(String("static::mod")))
        .file_static(Optional(String("static.rs")))
        .line(Optional(99))
        .build()
    )
    assert_equal(st.level().as_str(), "TRACE")
    assert_equal(st.target(), "meta::target")
    assert_equal(st.args, "static")
    assert_equal(st.module_path_value().value(), "static::mod")
    assert_equal(st.module_path_static().value(), "static::mod")
    assert_equal(st.file_value().value(), "static.rs")
    assert_equal(st.file_static().value(), "static.rs")
    assert_equal(st.line.value(), 99)


def test_static_max_level_matches_features() raises:
    # The port has no max_level_* features, so the cap is the upstream default.
    assert_equal(STATIC_MAX_LEVEL.as_str(), "TRACE")
    assert_true(static_enabled(Level.Trace))


def test_set_logger_max_level_gating_and_macros() raises:
    # Default state before installing a sink: Off, backed by the Nop sink.
    var logger = Logger()
    assert_equal(logger.get_max_level().as_str(), "OFF")
    assert_false(logger.enabled(Level.Error, MODULE))

    var evals = 0
    # `error!("skipped while off: {}", expensive())`: the caller guards on `enabled`.
    if logger.enabled(Level.Error, MODULE):
        logger.log(Level.Error, MODULE, "skipped while off: " + String(_expensive(evals)), MODULE, FILE, 1)
    assert_equal(evals, 0)

    logger.set_max_level(LevelFilter.Trace)
    assert_false(logger.enabled(Level.Error, MODULE))
    logger.log(Level.Error, MODULE, "dropped by nop logger", MODULE, FILE, 2)
    assert_equal(len(logger.captured), 0)
    logger.set_max_level(LevelFilter.Off)

    # First install succeeds; subsequent calls raise.
    logger.set_logger_capture()
    var second_rejected = False
    try:
        logger.set_logger_capture()
    except:
        second_rejected = True
    assert_true(second_rejected)

    logger.flush()
    assert_equal(logger.flushes, 1)

    # Disabled levels never evaluate formatting arguments or target expressions.
    logger.set_max_level(LevelFilter.Info)
    assert_equal(logger.get_max_level().as_str(), "INFO")
    if logger.enabled(Level.Debug, MODULE):
        logger.log(Level.Debug, MODULE, "not evaluated: " + String(_expensive(evals)), MODULE, FILE, 3)
    if logger.enabled(Level.Trace, MODULE):
        logger.log(Level.Trace, MODULE, "not evaluated: " + String(_expensive(evals)), MODULE, FILE, 4)
    assert_equal(evals, 0)
    assert_equal(len(logger.take_captured()), 0)

    # Enabled level evaluates arguments once and records exact fields.
    logger.set_max_level(LevelFilter.Debug)
    assert_true(logger.enabled(Level.Error, MODULE))
    assert_true(logger.enabled(Level.Debug, MODULE))
    assert_false(logger.enabled(Level.Trace, MODULE))
    var expected_line = 200
    if logger.enabled(Level.Debug, MODULE):
        logger.log(Level.Debug, MODULE, "evaluated=" + String(_expensive(evals)), MODULE, FILE, expected_line)
    if logger.enabled(Level.Trace, MODULE):
        logger.log(Level.Trace, MODULE, "still skipped=" + String(_expensive(evals)), MODULE, FILE, 201)
    assert_equal(evals, 1)

    var entries = logger.take_captured()
    assert_equal(len(entries), 1)
    assert_equal(entries[0].level().as_str(), "DEBUG")
    assert_equal(entries[0].target(), MODULE)
    assert_equal(entries[0].args, "evaluated=1")
    assert_equal(entries[0].module_path_value().value(), MODULE)
    assert_equal(entries[0].module_path_static().value(), MODULE)
    assert_equal(entries[0].file_value().value(), FILE)
    assert_equal(entries[0].file_static().value(), FILE)
    assert_equal(entries[0].line.value(), expected_line)

    # Formatting with a local value (the Rust hygiene test: `info!("lvl={lvl}")`).
    var lvl = 123
    logger.log(Level.Info, MODULE, "lvl=" + String(lvl), MODULE, FILE, 300)
    assert_equal(logger.take_captured()[0].args, "lvl=123")

    # All five levels, with an explicit target and with the module target.
    logger.set_max_level(LevelFilter.Trace)
    logger.log(Level.Error, "t::err", "e", MODULE, FILE, 1)
    logger.log(Level.Warn, "t::warn", "w " + String(1), MODULE, FILE, 2)
    logger.log(Level.Info, "dyn::target", "i", MODULE, FILE, 3)
    logger.log(Level.Debug, MODULE, "d", MODULE, FILE, 4)
    logger.log(Level.Trace, MODULE, "t", MODULE, FILE, 5)
    var labels: List[Tuple[Level, String]] = [
        (Level.Error, "le"),
        (Level.Warn, "lw"),
        (Level.Info, "li"),
        (Level.Debug, "ld"),
        (Level.Trace, "lt"),
    ]
    for p in labels:
        logger.log(p[0], "t::dyn", p[1], MODULE, FILE, 6)
    var summary = _summary(logger.take_captured())
    var expected = List[String]()
    expected.append("ERROR|t::err|e")
    expected.append("WARN|t::warn|w 1")
    expected.append("INFO|dyn::target|i")
    expected.append("DEBUG|" + MODULE + "|d")
    expected.append("TRACE|" + MODULE + "|t")
    expected.append("ERROR|t::dyn|le")
    expected.append("WARN|t::dyn|lw")
    expected.append("INFO|t::dyn|li")
    expected.append("DEBUG|t::dyn|ld")
    expected.append("TRACE|t::dyn|lt")
    assert_equal(len(summary), len(expected))
    for i in range(len(expected)):
        assert_equal(summary[i], expected[i])

    # Target blocking gates both `enabled` and `log`.
    logger.block_target(Optional(String("muted")))
    assert_false(logger.enabled(Level.Error, "muted"))
    assert_true(logger.enabled(Level.Trace, "allowed"))
    logger.log(Level.Error, "muted", "suppressed", MODULE, FILE, 7)
    logger.log(Level.Error, "allowed", "kept", MODULE, FILE, 8)
    var kept = logger.take_captured()
    assert_equal(len(kept), 1)
    assert_equal(kept[0].target(), "allowed")
    assert_equal(kept[0].args, "kept")
    logger.block_target(None)

    logger.set_max_level(LevelFilter.Off)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
