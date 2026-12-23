//! Reads wikitables into rows of plain cells, spans written out.

use super::{find_ignoring_case, split_top_level};

/// Every wikitable of `text` as rows of cells, a cell that spans rows or
/// columns repeated in each place it covers. Cells keep their markup.
pub fn tables(text: &str) -> Vec<Vec<Vec<String>>> {
    let mut found = Vec::new();
    let mut lines: Option<Vec<&str>> = None;
    let mut depth = 0usize;
    for line in text.lines() {
        let trimmed = line.trim_start().trim_start_matches(':');
        if trimmed.starts_with("{|") {
            depth += 1;
            if depth == 1 {
                lines = Some(Vec::new());
                continue;
            }
        }
        if trimmed.starts_with("|}") && !trimmed.starts_with("|}}") && depth > 0 {
            depth -= 1;
            if depth == 0 {
                if let Some(lines) = lines.take() {
                    found.push(rows(&lines));
                }
                continue;
            }
        }
        if depth == 1 {
            if let Some(lines) = lines.as_mut() {
                lines.push(line);
            }
        }
    }
    found
}

#[derive(Clone)]
struct Span {
    left: usize,
    text: String,
}

fn rows(lines: &[&str]) -> Vec<Vec<String>> {
    let mut raw: Vec<Vec<(String, usize, usize)>> = vec![vec![]];
    let mut open = 0i32;
    for line in lines {
        let trimmed = line.trim_start();
        if open <= 0 && trimmed.starts_with("|-") {
            raw.push(vec![]);
            open = 0;
            continue;
        }
        if open <= 0 && trimmed.starts_with("|+") {
            continue;
        }
        let row = raw.last_mut().expect("a row is always open");
        let mark = trimmed.chars().next().filter(|c| matches!(c, '|' | '!'));
        match mark {
            Some(mark) if open <= 0 => {
                let body = &trimmed[1..];
                let mut cells = split_top_level(body, if mark == '!' { "!!" } else { "||" });
                if mark == '!' && cells.len() == 1 {
                    cells = split_top_level(body, "||");
                }
                row.extend(cells.into_iter().map(cell));
            }
            _ => {
                if let Some((text, _, _)) = row.last_mut() {
                    text.push('\n');
                    text.push_str(line);
                }
            }
        }
        open += line.matches("{{").count() as i32 - line.matches("}}").count() as i32;
    }
    spread(raw)
}

/// A cell's text and how many rows and columns it covers, from
/// `attributes | text`.
fn cell(raw: &str) -> (String, usize, usize) {
    let parts = split_top_level(raw, "|");
    let (attributes, text) = match parts.as_slice() {
        [attributes, rest @ ..] if !rest.is_empty() && attributes.contains('=') => {
            (*attributes, raw[attributes.len() + 1..].to_string())
        }
        _ => ("", raw.to_string()),
    };
    let span = |name: &str| {
        find_ignoring_case(attributes, name)
            .map(|at| attributes[at + name.len()..].trim_start_matches(['=', ' ', '"', '\'']))
            .map(|value| value.bytes().take_while(u8::is_ascii_digit).fold(0usize, |n, b| (n * 10 + usize::from(b - b'0')).min(200)))
            .filter(|n| *n > 0)
            .unwrap_or(1)
    };
    (text.trim().to_string(), span("rowspan"), span("colspan"))
}

fn spread(raw: Vec<Vec<(String, usize, usize)>>) -> Vec<Vec<String>> {
    let mut spans: Vec<Option<Span>> = Vec::new();
    let mut out = Vec::new();
    for cells in raw {
        if cells.is_empty() {
            continue;
        }
        let mut row = Vec::new();
        let mut cells = cells.into_iter();
        loop {
            let column = row.len();
            if spans.len() <= column {
                spans.resize(column + 1, None);
            }
            if let Some(span) = spans[column].as_mut().filter(|span| span.left > 0) {
                span.left -= 1;
                row.push(span.text.clone());
                continue;
            }
            let Some((text, down, across)) = cells.next() else {
                if spans.iter().skip(column).any(|span| span.as_ref().is_some_and(|span| span.left > 0)) && column < 40 {
                    row.push(String::new());
                    continue;
                }
                break;
            };
            for _ in 0..across.min(20) {
                let place = row.len();
                if spans.len() <= place {
                    spans.resize(place + 1, None);
                }
                spans[place] = (down > 1).then(|| Span { left: down - 1, text: text.clone() });
                row.push(text.clone());
            }
        }
        out.push(row);
    }
    out
}
