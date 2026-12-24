//! Writes markup out as the words a reader sees.

use std::sync::LazyLock;

use regex::Regex;

use super::{find_ignoring_case, parse_template, template_end, without_comments, without_references, Template};

static BOLD: LazyLock<Regex> = LazyLock::new(|| Regex::new("'''(.+?)'''").unwrap());

/// The words of a value as a reader sees them: links by their label, list and
/// language templates written out, everything else that is markup gone, and
/// whitespace run together. Items of a list and broken lines stay on lines of
/// their own.
pub fn plain(value: &str) -> String {
    tidy(&with_quotes(value).replace("'''", "").replace("''", ""))
}

/// What a value sets in bold, in order.
pub fn bold(value: &str) -> Vec<String> {
    BOLD.captures_iter(&with_quotes(value)).map(|found| tidy(&found[1].replace("''", ""))).filter(|words| !words.is_empty()).collect()
}

/// The words of a value with the quotes still in it that make them bold and
/// slanted.
fn with_quotes(value: &str) -> String {
    let without = without_references(&without_comments(value));
    let spoken = speak(&without, 0);
    let linked = links(&spoken);
    let untagged = tags(&linked);
    entities(&untagged)
}

/// `plain` on one line.
pub fn plain_line(value: &str) -> String {
    plain(value).split_whitespace().collect::<Vec<_>>().join(" ")
}

/// The items of a value that lists several: a list template, bullets at the
/// start of a line or between the names, broken lines, or names set apart by
/// commas and semicolons.
pub fn items(value: &str) -> Vec<String> {
    let text = plain(value).replace('•', "\n").replace(" · ", "\n").replace(" ・ ", "\n");
    let lines: Vec<&str> = text.lines().map(|line| line.trim_start_matches(['*', '#', ':', '•', '·', ' '])).collect();
    let several = lines.iter().filter(|line| !line.trim().is_empty()).count() > 1;
    let mut seen = Vec::new();
    for line in lines {
        let pieces: Vec<&str> = if several { vec![line] } else { line.split([',', ';']).collect() };
        for piece in pieces {
            let item = piece.trim().trim_end_matches([',', ';']).trim();
            if !item.is_empty() && !seen.iter().any(|s: &String| s.eq_ignore_ascii_case(item)) {
                seen.push(item.to_string());
            }
        }
    }
    seen
}

/// Replaces every template with what it says, innermost first.
fn speak(text: &str, depth: usize) -> String {
    let mut out = String::with_capacity(text.len());
    let mut at = 0;
    while let Some(open) = text[at..].find("{{") {
        let start = at + open;
        out.push_str(&text[at..start]);
        let Some(end) = template_end(text, start) else {
            out.push_str(&text[start + 2..]);
            return out;
        };
        if depth < 8 {
            out.push_str(&speak(&spoken(&parse_template(&text[start + 2..end - 2])), depth + 1));
        }
        at = end;
    }
    out.push_str(&text[at..]);
    out
}

/// What a template says in an album article. A name this does not know says
/// nothing, which is right for the maintenance notes, footnotes and pictures
/// that make up most of them.
fn spoken(template: &Template) -> String {
    let value = |key: &str| template.get(key).unwrap_or_default().to_string();
    let first = || value("1");
    match template.name.as_str() {
        "flatlist" | "flat list" | "plainlist" | "plain list" | "startflatlist" | "startplainlist" => first(),
        "hlist" | "hlist-comma" | "ubl" | "unbulleted list" | "ublist" | "plainlist2" | "collapsible list" | "bulleted list"
        | "ordered list" | "cslist" | "comma separated entries" | "csv" => {
            format!("\n{}\n", template.numbered().collect::<Vec<_>>().join("\n"))
        }
        "start date" | "startdate" | "start date and age" | "film date" | "dts" | "date" | "release date" | "start-date"
        | "end date" => dashed_date(template),
        "duration" | "dur" | "length" => duration(template),
        "nowrap" | "nobr" | "nobreak" | "small" | "smaller" | "big" | "larger" | "normal" | "nobold" | "noitalic" | "sic" | "no wrap"
        | "abbr" | "tooltip" | "abbrlink" | "ill" | "interlanguage link" | "interlanguage link multi" | "ill2" | "lwoc" | "nihongo2"
        | "strong" | "em" | "italics correction" | "url" | "mono" | "nonitalic" | "visible anchor" | "vanchor" | "anchored" => first(),
        "nihongo" | "nihongo3" | "nihongo foot" | "nihongo krt" | "korean" | "ko-hhrm" => template.numbered().next().unwrap_or_default().to_string(),
        "lang" | "transl" | "transliteration" | "translit" | "rtl-lang" => value("2"),
        "circa" | "c." | "ca." => format!("c. {}", first()),
        "snd" | "spnd" | "spaced ndash" | "dash" | "spaced en dash" | "space en dash" | "spaced en dash space" => " \u{2013} ".into(),
        "ndash" | "en dash" | "nsndns" | "endash" => "\u{2013}".into(),
        "mdash" | "em dash" | "emdash" | "spaced mdash" | "spaced em dash" => " \u{2014} ".into(),
        "nbsp" | "spaces" | "space" | "thinsp" | "wbr" | "zwsp" => " ".into(),
        "'" | "apostrophe" => "\u{2019}".into(),
        "'s" => "\u{2019}s".into(),
        "\"" | "' \"" | "\" '" | "\"'" | "'\"" => "\"".into(),
        "·" | "middot" | "dot" | "•" | "bull" | "bullet" | "bullets" => " • ".into(),
        "&" | "and" => "&".into(),
        "!" => "|".into(),
        "=" => "=".into(),
        "sharp" | "music" => match first().as_str() {
            "" | "sharp" | "#" => "\u{266F}".into(),
            "flat" | "b" => "\u{266D}".into(),
            _ => String::new(),
        },
        "flat" => "\u{266D}".into(),
        "us$" | "usd" | "us dollar" => format!("US${}", first()),
        "£" | "gbp" | "pound sterling" => format!("\u{A3}{}", first()),
        "€" | "eur" => format!("\u{20AC}{}", first()),
        "inflation" | "inflationfn" => String::new(),
        "convert" | "cvt" => format!("{} {}", first(), value("2")),
        "frac" | "sfrac" | "fraction" => template.numbered().collect::<Vec<_>>().join("/"),
        "as of" => format!("As of {}", first()),
        "currentyear" => String::new(),
        "rating" | "rating-5" | "stars" | "star rating" => format!("{}/{}", first(), template.first(&["2", "max"]).unwrap_or("5")),
        "no." | "number" | "numero" | "№" => format!("No. {}", first()),
        "infobox album" => String::new(),
        _ => String::new(),
    }
}

/// A date template as year-month-day with only the parts it gives. A value
/// that is not a number is passed on as written, for `date` to read.
fn dashed_date(template: &Template) -> String {
    let parts: Vec<&str> = template.numbered().collect();
    let numbers: Vec<u32> = parts.iter().map_while(|part| part.parse().ok()).take(3).collect();
    match numbers.as_slice() {
        [year, month, day] if *year > 999 => format!("{year}-{month:02}-{day:02}"),
        [year, month] if *year > 999 => format!("{year}-{month:02}"),
        [year] if *year > 999 => year.to_string(),
        _ => parts.first().copied().unwrap_or_default().to_string(),
    }
}

/// A duration template as `h:mm:ss` or `m:ss`.
fn duration(template: &Template) -> String {
    let part = |key: &str| template.get(key).and_then(|v| v.trim().parse::<u64>().ok());
    let (h, m, s) = if ["h", "m", "s"].iter().any(|key| template.get(key).is_some()) {
        (part("h"), part("m"), part("s"))
    } else {
        let numbers: Vec<Option<u64>> = (1..=3).map(|n| part(&n.to_string())).collect();
        match numbers.as_slice() {
            [h, m, Some(s)] => (*h, *m, Some(*s)),
            [m, Some(s), None] => (None, *m, Some(*s)),
            _ => return template.get("1").unwrap_or_default().to_string(),
        }
    };
    clock(h.unwrap_or(0) * 3600 + m.unwrap_or(0) * 60 + s.unwrap_or(0))
}

/// Seconds as `h:mm:ss` or `m:ss`.
fn clock(seconds: u64) -> String {
    let (h, m, s) = (seconds / 3600, seconds / 60 % 60, seconds % 60);
    if h > 0 {
        format!("{h}:{m:02}:{s:02}")
    } else {
        format!("{m}:{s:02}")
    }
}

/// `[[links|by label]]`, `[https://addresses by label]`, and pictures and
/// categories gone.
fn links(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut at = 0;
    while let Some(open) = text[at..].find('[') {
        let start = at + open;
        out.push_str(&text[at..start]);
        if text[start..].starts_with("[[") {
            let Some(end) = link_end(text, start) else {
                at = start + 2;
                continue;
            };
            out.push_str(&link_label(&text[start + 2..end - 2]));
            at = end;
        } else if text[start + 1..].starts_with("http") || text[start + 1..].starts_with("//") {
            let Some(length) = text[start..].find(']') else {
                at = start + 1;
                continue;
            };
            let inside = &text[start + 1..start + length];
            if let Some((_, label)) = inside.split_once(' ') {
                out.push_str(label);
            }
            at = start + length + 1;
        } else {
            out.push('[');
            at = start + 1;
        }
    }
    out.push_str(&text[at..]);
    out
}

fn link_end(text: &str, start: usize) -> Option<usize> {
    let bytes = text.as_bytes();
    let mut depth = 0usize;
    let mut at = start;
    while at + 1 < bytes.len() {
        match &bytes[at..at + 2] {
            b"[[" => {
                depth += 1;
                at += 2;
            }
            b"]]" => {
                depth -= 1;
                at += 2;
                if depth == 0 {
                    return Some(at);
                }
            }
            _ => at += 1,
        }
    }
    None
}

fn link_label(inside: &str) -> String {
    let target = inside.split('|').next().unwrap_or_default().trim();
    let lower = target.to_lowercase();
    if ["file:", "image:", "category:", "media:"].iter().any(|kind| lower.starts_with(kind)) {
        return String::new();
    }
    let label = inside.split_once('|').map_or(target, |(_, label)| label);
    links(label.trim_start_matches(':'))
}

/// The page a link names, without its label or the part after `#`.
pub fn link_target(value: &str) -> Option<String> {
    link_targets(value).into_iter().next()
}

/// The pages every link in `value` leads to, in order.
pub fn link_targets(value: &str) -> Vec<String> {
    let mut found = Vec::new();
    let mut at = 0;
    while let Some(open) = value[at..].find("[[") {
        let start = at + open;
        let Some(end) = link_end(value, start) else { break };
        at = end;
        let target = value[start + 2..end - 2].split(['|', '#']).next().unwrap_or_default().replace('_', " ");
        let mut letters = target.trim().trim_start_matches(':').chars();
        if let Some(head) = letters.next() {
            found.push(head.to_uppercase().chain(letters).collect());
        }
    }
    found
}

fn tags(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut at = 0;
    while let Some(open) = text[at..].find('<') {
        let start = at + open;
        out.push_str(&text[at..start]);
        let next = text.as_bytes().get(start + 1).copied().unwrap_or(b' ');
        if !(next.is_ascii_alphabetic() || next == b'/') {
            out.push('<');
            at = start + 1;
            continue;
        }
        let Some(length) = text[start..].find('>') else {
            out.push_str(&text[start..]);
            return out;
        };
        let name = text[start + 1..start + length].to_ascii_lowercase();
        if name.starts_with("br") || name.starts_with("/br") || name.starts_with("li") || name.starts_with("p>") {
            out.push('\n');
        }
        at = start + length + 1;
        for hidden in ["gallery", "math", "score", "timeline", "syntaxhighlight"] {
            if name.starts_with(hidden) {
                let closing = format!("</{hidden}");
                if let Some(end) = find_ignoring_case(&text[at..], &closing) {
                    at += end;
                }
            }
        }
    }
    out.push_str(&text[at..]);
    out
}

fn entities(text: &str) -> String {
    const NAMED: &[(&str, &str)] = &[
        ("nbsp", " "), ("ndash", "\u{2013}"), ("mdash", "\u{2014}"), ("amp", "&"), ("quot", "\""), ("apos", "'"), ("lt", "<"),
        ("gt", ">"), ("thinsp", " "), ("hairsp", " "), ("ensp", " "), ("emsp", " "), ("minus", "\u{2212}"), ("hellip", "\u{2026}"),
        ("rsquo", "\u{2019}"), ("lsquo", "\u{2018}"), ("rdquo", "\u{201D}"), ("ldquo", "\u{201C}"), ("times", "\u{D7}"),
        ("eacute", "é"), ("zwj", ""), ("zwnj", ""), ("shy", ""), ("lrm", ""), ("rlm", ""), ("deg", "°"), ("bull", "•"), ("middot", "·"),
    ];
    if !text.contains('&') {
        return text.to_string();
    }
    let mut out = String::with_capacity(text.len());
    let mut at = 0;
    while let Some(open) = text[at..].find('&') {
        let start = at + open;
        out.push_str(&text[at..start]);
        let end = text[start..].char_indices().take(12).find(|(_, c)| *c == ';').map(|(length, _)| start + length);
        let read = end.and_then(|end| {
            let name = &text[start + 1..end];
            let character = if let Some(hex) = name.strip_prefix("#x").or_else(|| name.strip_prefix("#X")) {
                u32::from_str_radix(hex, 16).ok().and_then(char::from_u32).map(String::from)
            } else if let Some(decimal) = name.strip_prefix('#') {
                decimal.parse::<u32>().ok().and_then(char::from_u32).map(String::from)
            } else {
                NAMED.iter().find(|(known, _)| *known == name).map(|(_, spoken)| spoken.to_string())
            };
            character.map(|character| (character, end + 1))
        });
        match read {
            Some((character, past)) => {
                out.push_str(&character);
                at = past;
            }
            None => {
                out.push('&');
                at = start + 1;
            }
        }
    }
    out.push_str(&text[at..]);
    out
}

/// Runs of spaces as one, blank lines dropped, and no space left before a full
/// stop or comma where a reference stood.
fn tidy(text: &str) -> String {
    let mut lines = Vec::new();
    for line in text.lines() {
        let words = line.split_whitespace().collect::<Vec<_>>().join(" ");
        if !words.is_empty() {
            lines.push(words.replace(" ,", ",").replace(" .", ".").replace(" ;", ";").replace("( ", "(").replace(" )", ")").replace("()", ""));
        }
    }
    lines.join("\n").trim().to_string()
}
