// Golden reference: runs upstream pins.rs (check_pinned_rev, required_patches_from_manifest,
// check_pins) over the cases in cases.txt and prints one block per case. The Mojo port prints the
// same lines (see run.sh and tt_pins_golden.mojo).
//
// Shims, all outside the code under test:
// - `pins` is the upstream file itself (symlinked by run.sh as pins/mod.rs, with pins/entries.rs and
//   pins/lock.rs beside it).
// - `CliError`, `DEFAULT_REPO_URL`, `default_patches`, `cargo_program`, `args` and `config` stand in for the crate root,
//   args/mod.rs and config.rs. Only the items the three functions reach are real; `find_manifest` and
//   `find_workspace_root` are never called by the golden cases (they belong to run_check).
// - `git_rev` is the upstream file itself (symlinked by run.sh).
// - `rune_json` and `rune_toml` are upstream crates passed with --extern.
#![allow(dead_code, unused_imports)]

use std::fmt;

mod git_rev;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CliError {
    pub message: String,
    pub exit_code: i32,
}

impl CliError {
    pub fn new(message: impl Into<String>) -> Self {
        Self { message: message.into(), exit_code: 1 }
    }

    pub fn with_code(message: impl Into<String>, exit_code: i32) -> Self {
        Self { message: message.into(), exit_code }
    }
}

impl fmt::Display for CliError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.message)
    }
}

pub const DEFAULT_REPO_URL: &str = "https://github.com/anomalyco/rune";

pub fn default_patches() -> Vec<String> {
    Vec::new()
}

/// Upstream lib.rs item, copied: `run_check` (not in the golden cases) spawns it.
pub fn cargo_program() -> std::ffi::OsString {
    std::env::var_os("CARGO").unwrap_or_else(|| std::ffi::OsString::from("cargo"))
}

mod args {
    use std::path::PathBuf;

    use crate::CliError;

    #[derive(Debug, Clone, Default)]
    pub struct CheckArgs {
        pub manifest_path: Option<PathBuf>,
        pub lock_path: Option<PathBuf>,
        pub rune_manifest: Option<PathBuf>,
        pub wasm_bindgen_cli: Option<String>,
        pub pins_only: bool,
        pub cargo_args: Vec<String>,
    }

    pub(crate) fn error_fmt(args: std::fmt::Arguments<'_>) -> CliError {
        CliError::new(std::fmt::format(args))
    }
}

mod config {
    use std::path::{Path, PathBuf};

    use rune_toml::DocumentMut;

    use crate::CliError;

    pub fn find_manifest(_explicit: Option<&Path>, _start_dir: &Path) -> Result<PathBuf, CliError> {
        unimplemented!("not used by the golden cases")
    }

    pub fn find_workspace_root(_crate_dir: &Path) -> Result<PathBuf, CliError> {
        unimplemented!("not used by the golden cases")
    }

    pub(crate) fn parse_toml(text: &str, path: &Path) -> Result<DocumentMut, CliError> {
        text.parse::<DocumentMut>().map_err(|err| {
            CliError::new(format!("invalid TOML in {}: {err}", path.display()))
        })
    }
}

#[path = "pins/mod.rs"]
mod pins;

mod driver;

fn main() {
    let path = std::env::args().nth(1).expect("cases file");
    driver::run(&path);
}
