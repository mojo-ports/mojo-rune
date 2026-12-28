use rune_edit::BudgetScope;
use rune_edit::{InputBudget, LengthUnit};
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
}
