fn cutoff(items: &[(u32, usize)], budget: usize) -> (u32, usize, usize, Option<usize>) {
    if budget == 0 {
        return (0, 0, 0, items.is_empty().then_some(0));
    }
    let total = items.iter().fold(0usize, |sum, item| sum.saturating_add(item.1));
    if items.is_empty() || total <= budget {
        return (u32::MAX, 0, total, Some(total));
    }
    let mut sorted = items.to_vec();
    sorted.sort_by_key(|item| item.0);
    let mut younger = 0usize;
    let mut cutoff = u32::MAX;
    let mut room = 0usize;
    let mut age = u32::MAX;
    let mut used = 0usize;
    for (item_age, cost) in sorted {
        if item_age != age {
            if used > budget {
                break;
            }
            younger = used;
            age = item_age;
            room = budget.saturating_sub(younger);
        }
        used = used.saturating_add(cost);
        if used > budget {
            cutoff = item_age;
            break;
        }
    }
    if cutoff == u32::MAX {
        (u32::MAX, 0, total, Some(total))
    } else {
        (cutoff, room, younger, None)
    }
}

fn admitted(items: &[(u32, usize)], plan: (u32, usize, usize, Option<usize>)) -> usize {
    if let Some(all) = plan.3 {
        return all;
    }
    let mut room = plan.1;
    let mut total = 0usize;
    for &(age, cost) in items {
        if age < plan.0 || age == plan.0 && cost <= room {
            total = total.saturating_add(cost);
            if age == plan.0 {
                room -= cost;
            }
        }
    }
    total
}

fn main() {
    let items = [(1u32, 20usize), (2, 30), (3, 40)];
    let (age, room, younger, all_fit) = cutoff(&items, 60);
    println!("cutoff|{age}|{room}|{younger}|{}", all_fit.unwrap_or(usize::MAX));

    // A shared 200-byte budget admits 150 protected bytes and two 20-byte probationary entries.
    let probationary = [(1u32, 20usize), (1, 20), (1, 20)];
    let reserve_budget = 200 / 5;
    let reserve = cutoff(&probationary, reserve_budget);
    let admitted_probationary = admitted(&probationary, reserve);
    let protected_cap = 200usize.saturating_sub(admitted_probationary);
    let protected = [(2u32, 150usize)];
    let protected_bytes = admitted(&protected, cutoff(&protected, protected_cap));
    let probationary_budget = (200 - protected_bytes).min(200);
    let probationary_bytes = admitted(&probationary, cutoff(&probationary, probationary_budget));
    println!("shared|{}|{}|1", protected_bytes + probationary_bytes, probationary_bytes / 20);
}
