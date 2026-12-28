use rune_edit::BudgetScope;
use rune_edit::{InputBudget, LengthUnit, TextEdit};
use rune_text_types::segmenter::grapheme_indices;

fn hex(text: &str) -> String {
    text.as_bytes().iter().map(|b| format!("{b:02x}")).collect()
}

fn fit_prefix(text: &str, room: usize, unit: LengthUnit) -> &str {
    if room == 0 || text.is_empty() {
        return "";
    }
    let budget = InputBudget::new(room, unit, BudgetScope::AllEdits);
    if budget.measure(text) <= room {
        return text;
    }
    let mut used = 0usize;
    let end = grapheme_indices(text)
        .take_while(|(_, grapheme)| {
            used = used.saturating_add(budget.measure(grapheme));
            used <= room
        })
        .last()
        .map_or(0, |(index, grapheme)| index + grapheme.len());
    &text[..end]
}

fn emit_prefix(text: &str, room: usize, unit: LengthUnit) {
    let name = match unit { LengthUnit::Chars => "chars", LengthUnit::Utf16 => "utf16" };
    println!("prefix {name} {room} {} {}", hex(text), hex(fit_prefix(text, room, unit)));
}

fn main() {
    let examples = ["", "aé👩‍🔬b", "🇨🇭x", "a\r\nb"];
    for text in examples {
        println!("measure {} {} {}", hex(text), InputBudget::chars(0).measure(text), InputBudget::utf16(0).measure(text));
    }
    for room in 0..10 {
        emit_prefix("a👩‍🔬b", room, LengthUnit::Chars);
        emit_prefix("a👩‍🔬b", room, LengthUnit::Utf16);
        emit_prefix("🇨🇭x", room, LengthUnit::Chars);
    }
    let all = InputBudget::chars(7);
    let user = InputBudget::utf16_user(7);
    println!("scope {} {}", all.max(), usize::from(all.scope() == BudgetScope::AllEdits));
    println!("scope {} {}", user.max(), usize::from(user.scope() == BudgetScope::UserInputOnly));
    let mut replaced = TextEdit::new("ab").with_input_budget(InputBudget::chars(3));
    replaced.set_selection(0, 1);
    replaced.paste("é👩‍🔬x");
    println!("edit {} {} {}", hex(&replaced.text), replaced.anchor, replaced.focus);
    let mut input_only = TextEdit::new("").with_input_budget(InputBudget::utf16_user(3));
    input_only.insert("👩");
    input_only.paste("a👩");
    println!("edit {} {} {}", hex(&input_only.text), input_only.anchor, input_only.focus);
    let mut legacy = TextEdit::new("");
    legacy.set_max_len(Some(2));
    legacy.paste("aéx");
    println!("legacy {} {}", hex(&legacy.text), legacy.max_len().unwrap());
    legacy.set_input_budget(None);
    legacy.insert("x");
    println!("legacy {}", hex(&legacy.text));
}
