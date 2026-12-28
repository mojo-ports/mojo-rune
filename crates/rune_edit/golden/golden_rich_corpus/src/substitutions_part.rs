#![allow(dead_code)]
//! Pure-Rust automatic text substitutions (Smart Quotes, Smart Dashes, and user-defined
//! Text Replacement) applied on user typing as standalone undoable edit steps, matching
//! native macOS `NSTextView` semantics.

use rune_text_types::segmenter::{GeneralCategory, general_category};
use super::prev_char;


const EN_DASH: &str = "\u{2013}";
const EM_DASH: &str = "\u{2014}";

/// Typographic quote strings used by Smart Quotes substitution (`“`/`”` and `‘`/`’` by default).
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct QuoteStyle {
    pub double_open: String,
    pub double_close: String,
    pub single_open: String,
    pub single_close: String,
}

impl Default for QuoteStyle {
    fn default() -> Self {
        Self::english()
    }
}

impl QuoteStyle {
    /// Standard English typographic curly quotes (`“`/`”`, `‘`/`’`).
    pub fn english() -> Self {
        Self {
            double_open: "\u{201C}".into(),
            double_close: "\u{201D}".into(),
            single_open: "\u{2018}".into(),
            single_close: "\u{2019}".into(),
        }
    }

    /// Builds a [`QuoteStyle`] from `[double_open, double_close, single_open, single_close]`
    /// (matching macOS `NSSpellChecker.userQuotesArrayForLanguage:`), falling back to English
    /// curly quotes for any empty slot.
    pub fn from_quad([double_open, double_close, single_open, single_close]: [String; 4]) -> Self {
        let fallback = Self::english();
        Self {
            double_open: if double_open.is_empty() { fallback.double_open } else { double_open },
            double_close: if double_close.is_empty() { fallback.double_close } else { double_close },
            single_open: if single_open.is_empty() { fallback.single_open } else { single_open },
            single_close: if single_close.is_empty() { fallback.single_close } else { single_close },
        }
    }

    #[inline]
    pub fn double_quote(&self, opening: bool) -> &str {
        if opening { &self.double_open } else { &self.double_close }
    }

    #[inline]
    pub fn single_quote(&self, opening: bool) -> &str {
        if opening { &self.single_open } else { &self.single_close }
    }
}

/// Configurable automatic text substitutions for a [`TextEdit`] or text field
/// (`El::text_substitutions`).
///
/// Defaults to [`Self::NONE`] (all flags `false`) so code editors, command inputs, password
/// fields, URL/email inputs, and existing fields are never mutated unexpectedly. Use
/// [`Self::PROSE`] (or individual builders) on prose inputs.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub struct TextSubstitutions {
    /// Convert straight `"` and `'` to context-aware typographic quotes (`“`/`”`, `‘`/`’`).
    pub smart_quotes: bool,
    /// Convert `--` to en-dash (`–`) and `---` (or `–-`) to em-dash (`—`).
    pub smart_dashes: bool,
    /// Expand user-defined text replacements (e.g. macOS System Settings > Keyboard > Text
    /// Replacements such as `omw` -> `On my way!`) when a word boundary is typed.
    pub text_replacement: bool,
    /// Convert two consecutive non-repeat spaces typed quickly after a word or closing delimiter
    /// into `". "` (matching macOS "Add period with double-space").
    pub smart_period: bool,
}

const _: () = assert!(std::mem::size_of::<TextSubstitutions>() == 4);

impl TextSubstitutions {
    /// All automatic text substitutions disabled (the default).
    pub const NONE: Self = Self {
        smart_quotes: false,
        smart_dashes: false,
        text_replacement: false,
        smart_period: false,
    };

    /// All prose substitutions enabled (Smart Quotes, Smart Dashes, Text Replacement, and Smart
    /// Period).
    pub const PROSE: Self = Self {
        smart_quotes: true,
        smart_dashes: true,
        text_replacement: true,
        smart_period: true,
    };

    /// Alias for [`Self::PROSE`].
    pub const ALL: Self = Self::PROSE;

    /// Whether any substitution flag is enabled.
    #[inline]
    pub const fn any(self) -> bool {
        self.smart_quotes || self.smart_dashes || self.text_replacement || self.smart_period
    }

    /// Returns a copy with `smart_quotes` set to `on`.
    #[inline]
    pub const fn with_smart_quotes(mut self, on: bool) -> Self {
        self.smart_quotes = on;
        self
    }

    /// Returns a copy with `smart_dashes` set to `on`.
    #[inline]
    pub const fn with_smart_dashes(mut self, on: bool) -> Self {
        self.smart_dashes = on;
        self
    }

    /// Returns a copy with `text_replacement` set to `on`.
    #[inline]
    pub const fn with_text_replacement(mut self, on: bool) -> Self {
        self.text_replacement = on;
        self
    }

    /// Returns a copy with `smart_period` set to `on`.
    #[inline]
    pub const fn with_smart_period(mut self, on: bool) -> Self {
        self.smart_period = on;
        self
    }
}

/// One user-defined text replacement shortcut (`replace` -> `with`, e.g. `omw` -> `On my way!`).
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct TextReplacement {
    pub replace: String,
    pub with: String,
}

impl TextReplacement {
    /// Creates a replacement mapping `replace` to `with`.
    pub fn new(replace: impl Into<String>, with: impl Into<String>) -> Self {
        Self {
            replace: replace.into(),
            with: with.into(),
        }
    }
}

impl From<(String, String)> for TextReplacement {
    fn from((replace, with): (String, String)) -> Self {
        Self { replace, with }
    }
}

impl From<(&str, &str)> for TextReplacement {
    fn from((replace, with): (&str, &str)) -> Self {
        Self::new(replace, with)
    }
}

/// Whether a quote inserted immediately after `before` should be an opening quote (`“` / `‘`)
/// rather than a closing quote or apostrophe (`”` / `’`).
pub(crate) fn is_opening_quote_context(before: &str) -> bool {
    match before.chars().next_back() {
        None => true,
        Some(c) => {
            c.is_whitespace()
                || matches!(
                    c,
                    '(' | '[' | '{' | '<' | '/' | '-' | '\u{2013}' | '\u{2014}' | '\u{201C}' | '\u{2018}'
                )
        }
    }
}

/// Checks whether a newly typed `-` at `insert_start..insert_start + 1` completes a Smart Dash
/// (`--` -> `–`, `–-` / `---` -> `—`), returning `(replace_start, replacement)`.
pub(crate) fn smart_dash_match(before: &str, insert_start: usize) -> Option<(usize, &'static str)> {
    if before.ends_with(EN_DASH) {
        Some((insert_start - EN_DASH.len(), EM_DASH))
    } else if before.ends_with("--") {
        Some((insert_start - 2, EM_DASH))
    } else if before.ends_with('-') {
        Some((insert_start - 1, EN_DASH))
    } else {
        None
    }
}

/// Whether `ch` (a base scalar after stripping trailing combining marks) can end a sentence and
/// trigger `". "` substitution. Excludes whitespace, sentence/clause punctuation, and the inline
/// pill sentinel `'\u{FFFC}'`.
#[inline]
fn is_period_preceding_char(ch: char) -> bool {
    ch.is_alphanumeric()
        || matches!(ch, '"' | '\'')
        || matches!(
            general_category(ch),
            GeneralCategory::ClosePunctuation | GeneralCategory::FinalPunctuation
        )
}

/// Whether a non-ASCII extended grapheme cluster is a pictographic emoji (excluding punctuation
/// pictographs such as `‼`/`⁉`), a regional-indicator flag, or a keycap sequence.
#[inline]
fn is_period_preceding_emoji(cluster: &str) -> bool {
    let is_keycap = cluster.contains('\u{20E3}')
        && matches!(cluster.as_bytes().first(), Some(b'0'..=b'9' | b'#' | b'*'));
    is_keycap
        || cluster.chars().any(|c| {
            (rune_text_types::is_pictographic(c)
                && general_category(c) != GeneralCategory::OtherPunctuation)
                || matches!(c, '\u{1F1E6}'..='\u{1F1FF}')
        })
}

#[inline]
pub fn has_period_preceding_char(text: &str, space_start: usize) -> bool {
    let bytes = text.as_bytes();
    // An ASCII `' '` byte guarantees `space_start` is a valid UTF-8 char boundary.
    if space_start == 0 || bytes.get(space_start) != Some(&b' ') {
        return false;
    }
    let prev = bytes[space_start - 1];
    if prev.is_ascii() {
        return prev.is_ascii_alphanumeric() || matches!(prev, b')' | b']' | b'}' | b'"' | b'\'');
    }
    let start = prev_char(text, space_start);
    let cluster = &text[start..space_start];
    if cluster
        .chars()
        .rev()
        .find(|&c| !general_category(c).is_mark())
        .is_some_and(is_period_preceding_char)
    {
        return true;
    }
    is_period_preceding_emoji(cluster)
}

/// Whether typing `c` terminates a word and triggers user text replacements.
pub(crate) fn is_replacement_boundary(c: char) -> bool {
    c.is_whitespace()
        || matches!(
            c,
            '.' | ',' | '!' | '?' | ';' | ':' | ')' | ']' | '}' | '"' | '\'' | '\u{201D}' | '\u{2019}'
        )
}

/// Whether `c` can immediately precede a replacement shortcut (`start-of-text`, whitespace, or
/// opening punctuation/quotes/dashes), preventing false expansions inside longer words.
fn is_replacement_prefix_boundary(c: Option<char>) -> bool {
    match c {
        None => true,
        Some(ch) => {
            ch.is_whitespace()
                || matches!(
                    ch,
                    '(' | '[' | '{' | '<' | '/' | '"' | '\'' | '\u{201C}' | '\u{2018}' | '\u{2013}' | '\u{2014}'
                )
        }
    }
}

/// Finds the longest matching replacement in `replacements` ending at the end of `before`.
/// Returns `(match_start_byte, replacement_text)`.
pub(crate) fn match_text_replacement<'a>(
    before: &str,
    replacements: &'a [TextReplacement],
) -> Option<(usize, &'a str)> {
    let mut best: Option<(usize, &'a str)> = None;
    let mut best_len = 0usize;
    for entry in replacements {
        let key = entry.replace.as_str();
        if key.is_empty() || key == entry.with.as_str() || key.len() <= best_len {
            continue;
        }
        if let Some(prefix) = before.strip_suffix(key)
            && is_replacement_prefix_boundary(prefix.chars().next_back())
        {
            best_len = key.len();
            best = Some((prefix.len(), entry.with.as_str()));
        }
    }
    best
}
