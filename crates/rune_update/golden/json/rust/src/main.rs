use rune_json::{JsonError, JsonSink, JsonWriter, Value};
use std::collections::BTreeMap;
#[allow(dead_code)]
/// Deduplicates nested object keys to last-wins in place (with sorted keys)
/// so persisted [`Value`] trees never retain shadowed duplicate keys.
pub(crate) fn dedup_value_last_wins(root: &mut Value) {
    let mut stack = vec![root];
    while let Some(cur) = stack.pop() {
        match cur {
            Value::Array(items) => stack.extend(items.iter_mut()),
            Value::Object(entries) => {
                let mut deduped = BTreeMap::new();
                for (k, v) in entries.drain(..) {
                    deduped.insert(k, v);
                }
                entries.extend(deduped);
                stack.extend(entries.iter_mut().map(|(_, v)| v));
            }
            Value::Null
            | Value::Bool(_)
            | Value::Int(_)
            | Value::Uint(_)
            | Value::Float(_)
            | Value::String(_) => {}
        }
    }
}

/// Optional unified telemetry fields included in `apply-timing.json` (serialized as `null`
/// when absent so cross-platform consumers see one stable top-level schema).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(crate) struct TimingExtra<'a> {
    pub(crate) click_epoch_us: Option<u64>,
    pub(crate) verify_quick_us: Option<u64>,
    pub(crate) full_hashes: Option<u32>,
    pub(crate) full_dll_hashes: Option<u32>,
    pub(crate) tx_mode: Option<&'a str>,
    pub(crate) helper_age_us: Option<u64>,
    pub(crate) exit_wait_us: Option<u64>,
    pub(crate) identify_staged_us: Option<u64>,
    pub(crate) identify_prior_us: Option<u64>,
    pub(crate) place_us: Option<u64>,
    pub(crate) spawn_us: Option<u64>,
    pub(crate) ready_wait_us: Option<u64>,
    pub(crate) ready_source: Option<&'a str>,
    pub(crate) apply_done_epoch_us: Option<u64>,
    /// Optional Windows pre-wait/warm/lock breakdown fields (omitted when `None` so Linux and
    /// macOS output stay byte-for-byte unchanged).
    pub(crate) pre_wait_us: Option<u64>,
    pub(crate) warm_us: Option<u64>,
    pub(crate) lock_us: Option<u64>,
}

fn write_opt_u64(
    w: &mut JsonWriter<'_, dyn JsonSink>,
    key: &str,
    val: Option<u64>,
) -> Result<(), JsonError> {
    match val {
        Some(v) => w.field_u64(key, v),
        None => w.field_null(key),
    }
}

fn write_opt_str(
    w: &mut JsonWriter<'_, dyn JsonSink>,
    key: &str,
    val: Option<&str>,
) -> Result<(), JsonError> {
    match val {
        Some(s) => w.field_str(key, s),
        None => w.field_null(key),
    }
}

/// Serializes `--apply-update` supervisor milestone timing (`apply-timing.json`), sorting and
/// deduplicating mark keys last-wins to match `BTreeMap` output.
pub(crate) fn encode_timing_json_pretty(
    pid: u32,
    wait_pid: u32,
    version: &str,
    relaunch: bool,
    ok: bool,
    error: Option<&str>,
    swapped_via: Option<&str>,
    launched_via: Option<&str>,
    entered_realtime_us: u64,
    marks: &[(&str, u64, u64)],
) -> Result<Vec<u8>, JsonError> {
    encode_timing_json_pretty_inner(
        pid,
        wait_pid,
        version,
        relaunch,
        ok,
        error,
        swapped_via,
        launched_via,
        entered_realtime_us,
        marks,
        None,
    )
}

/// Like [`encode_timing_json_pretty`], appending the unified [`TimingExtra`] fields.
pub(crate) fn encode_timing_json_pretty_with(
    pid: u32,
    wait_pid: u32,
    version: &str,
    relaunch: bool,
    ok: bool,
    error: Option<&str>,
    swapped_via: Option<&str>,
    launched_via: Option<&str>,
    entered_realtime_us: u64,
    marks: &[(&str, u64, u64)],
    extra: &TimingExtra<'_>,
) -> Result<Vec<u8>, JsonError> {
    encode_timing_json_pretty_inner(
        pid,
        wait_pid,
        version,
        relaunch,
        ok,
        error,
        swapped_via,
        launched_via,
        entered_realtime_us,
        marks,
        Some(extra),
    )
}

fn encode_timing_json_pretty_inner(
    pid: u32,
    wait_pid: u32,
    version: &str,
    relaunch: bool,
    ok: bool,
    error: Option<&str>,
    swapped_via: Option<&str>,
    launched_via: Option<&str>,
    entered_realtime_us: u64,
    marks: &[(&str, u64, u64)],
    extra: Option<&TimingExtra<'_>>,
) -> Result<Vec<u8>, JsonError> {
    let mut marks_wall: BTreeMap<&str, u64> = BTreeMap::new();
    let mut marks_delta: BTreeMap<&str, u64> = BTreeMap::new();
    for &(name, wall, delta) in marks {
        marks_wall.insert(name, wall);
        marks_delta.insert(name, delta);
    }
    let mut out = Vec::with_capacity(if extra.is_some() { 768 } else { 512 });
    let mut w = JsonWriter::pretty(&mut out as &mut dyn JsonSink);
    w.begin_object()?;
    w.field_u64("pid", u64::from(pid))?;
    w.field_u64("wait_pid", u64::from(wait_pid))?;
    w.field_str("version", version)?;
    w.field_bool("relaunch", relaunch)?;
    w.field_bool("ok", ok)?;
    write_opt_str(&mut w, "error", error)?;
    write_opt_str(&mut w, "swapped_via", swapped_via)?;
    write_opt_str(&mut w, "launched_via", launched_via)?;
    w.field_u64("entered_realtime_us", entered_realtime_us)?;
    if let Some(extra) = extra {
        write_opt_u64(&mut w, "click_epoch_us", extra.click_epoch_us)?;
        write_opt_u64(&mut w, "verify_quick_us", extra.verify_quick_us)?;
        write_opt_u64(&mut w, "full_hashes", extra.full_hashes.map(u64::from))?;
        write_opt_u64(
            &mut w,
            "full_dll_hashes",
            extra.full_dll_hashes.map(u64::from),
        )?;
        write_opt_str(&mut w, "tx_mode", extra.tx_mode)?;
        write_opt_u64(&mut w, "helper_age_us", extra.helper_age_us)?;
        write_opt_u64(&mut w, "exit_wait_us", extra.exit_wait_us)?;
        write_opt_u64(&mut w, "identify_staged_us", extra.identify_staged_us)?;
        write_opt_u64(&mut w, "identify_prior_us", extra.identify_prior_us)?;
        write_opt_u64(&mut w, "place_us", extra.place_us)?;
        write_opt_u64(&mut w, "spawn_us", extra.spawn_us)?;
        write_opt_u64(&mut w, "ready_wait_us", extra.ready_wait_us)?;
        write_opt_str(&mut w, "ready_source", extra.ready_source)?;
        write_opt_u64(&mut w, "apply_done_epoch_us", extra.apply_done_epoch_us)?;
        if let Some(v) = extra.pre_wait_us {
            w.field_u64("pre_wait_us", v)?;
        }
        if let Some(v) = extra.warm_us {
            w.field_u64("warm_us", v)?;
        }
        if let Some(v) = extra.lock_us {
            w.field_u64("lock_us", v)?;
        }
    }
    w.key("marks_realtime_us")?;
    w.begin_object()?;
    for (name, wall) in marks_wall {
        w.field_u64(name, wall)?;
    }
    w.end_object()?;
    w.key("marks_delta_us")?;
    w.begin_object()?;
    for (name, delta) in marks_delta {
        w.field_u64(name, delta)?;
    }
    w.end_object()?;
    w.end_object()?;
    w.finish()?;
    Ok(out)
}


fn show(name: &str, r: Result<Vec<u8>, JsonError>) {
    println!("CASE {name}");
    println!("{}", String::from_utf8(r.unwrap()).unwrap());
}

fn marks() -> Vec<(&'static str, u64, u64)> {
    vec![
        ("helper.entered", 1_700_000_000_125_000, 0),
        ("apply.done", 1_700_000_000_140_000, 15_000),
        ("a.x", 5, 1),
        ("apply.done", 1_700_000_000_141_000, 16_000),
    ]
}

fn main() {
    show("legacy", encode_timing_json_pretty(1, 0, "1.0.0", false, false, Some("boom"), None, None, 42, &[]));
    show("default_extra", encode_timing_json_pretty_with(1, 0, "1.0.0", false, false, Some("boom"), None, None, 42, &[], &TimingExtra::default()));
    let full = TimingExtra {
        click_epoch_us: Some(1_700_000_000_123_456), verify_quick_us: Some(420), full_hashes: Some(0),
        full_dll_hashes: Some(0), tx_mode: Some("transacted"), helper_age_us: Some(1_500), exit_wait_us: Some(300),
        identify_staged_us: Some(50), identify_prior_us: Some(60), place_us: Some(900), spawn_us: Some(250),
        ready_wait_us: Some(12_000), ready_source: Some("presented"), apply_done_epoch_us: Some(1_700_000_000_140_000),
        pre_wait_us: Some(330), warm_us: Some(110), lock_us: Some(220),
    };
    show("full", encode_timing_json_pretty_with(10, 9, "2.0.0", true, true, None, Some("transacted"), Some("ready_receipt"), 1_700_000_000_125_000, &marks(), &full));
    let partial = TimingExtra { pre_wait_us: Some(7), tx_mode: Some("x\"y"), ..TimingExtra::default() };
    show("partial", encode_timing_json_pretty_with(3, 2, "v", false, true, None, None, None, 9, &marks()[..2], &partial));
    let doc = rune_json::parse_owned(r#"{"z":1,"a":{"x":"old","x":"new"},"arr":[{"k":1,"k":2}],"z":3}"#).unwrap();
    let mut v: Value = doc;
    dedup_value_last_wins(&mut v);
    println!("CASE dedup");
    println!("{}", rune_json::to_string(&v).unwrap());
}
