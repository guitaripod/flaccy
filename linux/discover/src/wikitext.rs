//! Reads MediaWiki markup as far as an album article needs it: templates with
//! their named and numbered values, sections, wikitables, the address a
//! reference cites, and the plain words of a value.
//!
//! Nothing here runs a template. The few whose result matters in an album
//! article (lists, dates, durations, ratings, languages) are written out in
//! `spoken`; every other one says nothing.

mod tables;
mod words;

use std::collections::HashMap;

pub use tables::tables;
pub use words::{bold, items, link_target, link_targets, plain, plain_line};

/// A template as written: its name in lower case with single spaces, and its
/// values in order. A numbered value has the key "1", "2" and so on.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Template {
    pub name: String,
    pub values: Vec<(String, String)>,
}

impl Template {
    /// The value under `key`, `None` when it is missing or blank.
    pub fn get(&self, key: &str) -> Option<&str> {
        self.values.iter().rev().find(|(k, _)| k == key).map(|(_, v)| v.trim()).filter(|v| !v.is_empty())
    }

    /// The first of `keys` that holds something.
    pub fn first(&self, keys: &[&str]) -> Option<&str> {
        keys.iter().find_map(|key| self.get(key))
    }

    /// Every numbered value in order, blanks left out.
    pub fn numbered(&self) -> impl Iterator<Item = &str> {
        self.values
            .iter()
            .filter(|(k, _)| k.bytes().all(|b| b.is_ascii_digit()))
            .map(|(_, v)| v.trim())
            .filter(|v| !v.is_empty())
    }
}

/// `text` without `<!-- comments -->`. An unclosed one runs to the end, as
/// MediaWiki reads it.
pub fn without_comments(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(start) = rest.find("<!--") {
        out.push_str(&rest[..start]);
        rest = match rest[start..].find("-->") {
            Some(end) => &rest[start + end + 3..],
            None => "",
        };
    }
    out.push_str(rest);
    out
}

/// The references of an article: the first web address each named one cites.
#[derive(Clone, Debug, Default)]
pub struct References {
    by_name: HashMap<String, String>,
}

impl References {
    pub fn collect(text: &str) -> Self {
        let mut by_name = HashMap::new();
        for reference in references(text) {
            let (Some(name), Some(address)) = (reference.name, address_in(reference.body)) else { continue };
            by_name.entry(name).or_insert(address);
        }
        Self { by_name }
    }

    /// The address behind the first reference in `value`, whether it is
    /// written out there or only named.
    pub fn address(&self, value: &str) -> Option<String> {
        references(value).find_map(|reference| {
            address_in(reference.body).or_else(|| reference.name.and_then(|name| self.by_name.get(&name).cloned()))
        })
    }
}

struct Reference<'a> {
    name: Option<String>,
    body: &'a str,
    end: usize,
}

fn references(text: &str) -> impl Iterator<Item = Reference<'_>> {
    let mut at = 0;
    std::iter::from_fn(move || {
        while let Some(found) = find_ignoring_case(&text[at..], "<ref") {
            let start = at + found;
            let Some(reference) = reference_at(text, start) else {
                at = start + 4;
                continue;
            };
            at = reference.end;
            return Some(reference);
        }
        None
    })
}

/// The reference that opens at `start`, `None` for `<references/>` and a tag
/// that never closes.
fn reference_at(text: &str, start: usize) -> Option<Reference<'_>> {
    let after = text.as_bytes().get(start + 4)?;
    if !(after.is_ascii_whitespace() || *after == b'>' || *after == b'/') {
        return None;
    }
    let close = start + text[start..].find('>')?;
    let tag = &text[start + 4..close];
    let name = ref_name(tag);
    if tag.trim_end().ends_with('/') {
        return Some(Reference { name, body: "", end: close + 1 });
    }
    let body_start = close + 1;
    let length = find_ignoring_case(&text[body_start..], "</ref")?;
    let end = body_start + length;
    let past = text[end..].find('>').map_or(text.len(), |gt| end + gt + 1);
    Some(Reference { name, body: &text[body_start..end], end: past })
}

fn ref_name(tag: &str) -> Option<String> {
    let at = find_ignoring_case(tag, "name")?;
    let value = tag[at + 4..].trim_start().strip_prefix('=')?.trim_start();
    let name = match value.chars().next()? {
        quote @ ('"' | '\'') => value[1..].split(quote).next()?,
        _ => value.split(|c: char| c.is_whitespace() || c == '/').next()?,
    };
    let name = name.trim();
    (!name.is_empty()).then(|| name.to_string())
}

fn address_in(body: &str) -> Option<String> {
    let at = ["https://", "http://"].iter().filter_map(|scheme| body.find(scheme)).min()?;
    let address: String =
        body[at..].chars().take_while(|c| !c.is_whitespace() && !matches!(c, '|' | '}' | ']' | '<' | '"')).collect();
    (address.len() > 10).then_some(address)
}

/// `text` without its references.
pub fn without_references(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut at = 0;
    for reference in references(text) {
        let start = text[at..reference.end].to_ascii_lowercase().find("<ref").map_or(reference.end, |found| at + found);
        out.push_str(&text[at..start]);
        at = reference.end;
    }
    out.push_str(&text[at..]);
    out
}

fn find_ignoring_case(text: &str, wanted: &str) -> Option<usize> {
    let bytes = text.as_bytes();
    let wanted = wanted.as_bytes();
    (0..bytes.len().saturating_sub(wanted.len() - 1)).find(|&at| bytes[at..at + wanted.len()].eq_ignore_ascii_case(wanted))
}

/// Where the `{{` at `start` closes, past its `}}`. `None` when it never does.
fn template_end(text: &str, start: usize) -> Option<usize> {
    let bytes = text.as_bytes();
    let mut depth = 0usize;
    let mut at = start;
    while at + 1 < bytes.len() {
        match &bytes[at..at + 2] {
            b"{{" => {
                depth += 1;
                at += 2;
            }
            b"}}" => {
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

/// Every template of `text` in the order they open, those inside another one
/// included, whose name `wants` accepts.
pub fn templates(text: &str, wants: impl Fn(&str) -> bool) -> Vec<Template> {
    let mut found = Vec::new();
    let mut at = 0;
    while let Some(open) = text[at..].find("{{") {
        let start = at + open;
        at = start + 2;
        if !wants(&template_name(&text[start + 2..])) {
            continue;
        }
        if let Some(end) = template_end(text, start) {
            found.push(parse_template(&text[start + 2..end - 2]));
        }
    }
    found
}

/// The first template whose name `wants` accepts.
pub fn template(text: &str, wants: impl Fn(&str) -> bool) -> Option<Template> {
    let mut at = 0;
    while let Some(open) = text[at..].find("{{") {
        let start = at + open;
        at = start + 2;
        if wants(&template_name(&text[start + 2..])) {
            if let Some(end) = template_end(text, start) {
                return Some(parse_template(&text[start + 2..end - 2]));
            }
        }
    }
    None
}

fn template_name(body: &str) -> String {
    let name: String = body.chars().take(80).take_while(|c| !matches!(c, '|' | '}' | '{' | '<')).collect();
    normal_name(&name)
}

fn normal_name(name: &str) -> String {
    name.replace('_', " ").split_whitespace().collect::<Vec<_>>().join(" ").to_lowercase()
}

fn parse_template(body: &str) -> Template {
    let mut parts = split_top_level(body, "|").into_iter();
    let name = normal_name(parts.next().unwrap_or_default());
    let mut next_number = 1;
    let values = parts
        .map(|part| match top_level_equals(part) {
            Some(at) => (part[..at].trim().to_lowercase(), part[at + 1..].trim().to_string()),
            None => {
                let key = next_number.to_string();
                next_number += 1;
                (key, part.trim().to_string())
            }
        })
        .collect();
    Template { name, values }
}

/// Where a value's `=` stands: the first outside links, templates and tags.
fn top_level_equals(part: &str) -> Option<usize> {
    let bytes = part.as_bytes();
    let mut depth = 0i32;
    let mut in_tag = false;
    let mut at = 0;
    while at < bytes.len() {
        match bytes[at] {
            b'{' | b'[' if bytes.get(at + 1) == Some(&bytes[at]) => {
                depth += 1;
                at += 2;
                continue;
            }
            b'}' | b']' if bytes.get(at + 1) == Some(&bytes[at]) => {
                depth -= 1;
                at += 2;
                continue;
            }
            b'<' if bytes.get(at + 1).is_some_and(|b| b.is_ascii_alphabetic() || *b == b'/') => in_tag = true,
            b'>' => in_tag = false,
            b'=' if depth <= 0 && !in_tag => return Some(at),
            _ => {}
        }
        at += 1;
    }
    None
}

/// `text` cut at every `separator` that stands outside links, templates and
/// tables.
pub fn split_top_level<'a>(text: &'a str, separator: &str) -> Vec<&'a str> {
    let bytes = text.as_bytes();
    let mark = separator.as_bytes();
    let mut parts = Vec::new();
    let mut depth = 0i32;
    let mut from = 0;
    let mut at = 0;
    while at < bytes.len() {
        let pair = bytes.get(at..at + 2);
        if matches!(pair, Some(b"{{" | b"[[" | b"{|")) {
            depth += 1;
            at += 2;
        } else if matches!(pair, Some(b"}}" | b"]]" | b"|}")) && depth > 0 {
            depth -= 1;
            at += 2;
        } else if depth == 0 && bytes[at..].starts_with(mark) {
            parts.push(&text[from..at]);
            at += mark.len();
            from = at;
        } else {
            at += 1;
        }
    }
    parts.push(&text[from..]);
    parts
}

/// One section of an article: its heading, how deep it stands, and its own
/// text without its subsections.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Section<'a> {
    pub heading: String,
    pub level: usize,
    pub text: &'a str,
}

/// The article cut at its headings. The lead comes first, with no heading.
pub fn sections(text: &str) -> Vec<Section<'_>> {
    let mut found = vec![];
    let (mut heading, mut level, mut from) = (String::new(), 1, 0);
    let mut at = 0;
    for line in text.split_inclusive('\n') {
        let trimmed = line.trim();
        let depth = trimmed.bytes().take_while(|b| *b == b'=').count();
        let closes = trimmed.bytes().rev().take_while(|b| *b == b'=').count();
        if depth >= 2 && closes >= 2 && trimmed.len() > depth + closes {
            found.push(Section { heading: std::mem::take(&mut heading), level, text: &text[from..at] });
            let depth = depth.min(closes);
            heading = plain_line(&trimmed[depth..trimmed.len() - depth]);
            level = depth;
            from = at + line.len();
        }
        at += line.len();
    }
    found.push(Section { heading, level, text: &text[from..] });
    found
}

/// The paragraphs of a section as plain text: tables, lists, pictures, quotes
/// set apart and lines that are only markup are not among them.
pub fn paragraphs(text: &str) -> Vec<String> {
    let bare = without_tables(&without_references(&without_comments(text)));
    let mut out = Vec::new();
    for block in blocks(&bare) {
        let head = block.trim_start();
        if head.starts_with(['*', '#', ':', ';', '|', '!', '=']) {
            continue;
        }
        let words = plain_line(&block);
        if words.chars().count() >= 40 {
            out.push(words);
        }
    }
    out
}

/// `text` cut at its blank lines and single line breaks outside templates, as
/// MediaWiki starts a paragraph after a blank line but an infobox may hold
/// any number of them.
fn blocks(text: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut block = String::new();
    let mut depth = 0i32;
    for line in text.lines() {
        if depth <= 0 && line.trim().is_empty() {
            if !block.trim().is_empty() {
                out.push(std::mem::take(&mut block));
            }
            block.clear();
            continue;
        }
        depth += (line.matches("{{").count() as i32) - (line.matches("}}").count() as i32);
        block.push_str(line);
        block.push('\n');
    }
    if !block.trim().is_empty() {
        out.push(block);
    }
    out
}

fn without_tables(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut depth = 0usize;
    for line in text.lines() {
        let trimmed = line.trim_start().trim_start_matches(':');
        if trimmed.starts_with("{|") {
            depth += 1;
        }
        if depth == 0 {
            out.push_str(line);
            out.push('\n');
        }
        if depth > 0 && trimmed.starts_with("|}") {
            depth -= 1;
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn templates_keep_nested_values_whole() {
        let text = "x {{Infobox album\n| name = A | type = studio\n| released = {{Start date|2026|8|14}}\n| studio = [[Sound City|SC]]\n* Two\n}} y";
        let found = template(text, |name| name == "infobox album").unwrap();
        assert_eq!(found.get("type"), Some("studio"));
        assert_eq!(found.get("released").map(plain_line).as_deref(), Some("2026-08-14"));
        assert_eq!(items(found.get("studio").unwrap()), ["SC", "Two"]);
        assert_eq!(templates(text, |name| name == "start date").len(), 1);
    }

    #[test]
    fn a_reference_gives_its_address_by_name_or_in_place() {
        let text = "{{Rating|4|5}}<ref name=\"am\">{{cite web|url=https://www.allmusic.com/album/x |title=y}}</ref> later <ref name=am /> and <references />";
        let refs = References::collect(text);
        assert_eq!(refs.address("8/10<ref name=\"am\"/>").as_deref(), Some("https://www.allmusic.com/album/x"));
        assert_eq!(refs.address("<ref>[http://a.example/b Words]</ref>").as_deref(), Some("http://a.example/b"));
        assert_eq!(refs.address("8/10"), None);
        assert_eq!(without_references("a<ref>b</ref>c<ref name=x/>d <references/>"), "acd <references/>");
    }

    #[test]
    fn plain_words() {
        assert_eq!(plain_line("'''''Lost Weekend''''' is by [[Phoebe Bridgers|her]]<ref>x</ref>, {{circa|2026}} &ndash; [[File:a.jpg|thumb|b]]ok"), "Lost Weekend is by her, c. 2026 \u{2013} ok");
        assert_eq!(plain_line("{{Duration|m=52|s=26}}"), "52:26");
        assert_eq!(plain_line("{{duration|1|2|3}}"), "1:02:03");
        assert_eq!(plain_line("{{lang|fr|Déjà vu}} {{unknown thing|x}}"), "Déjà vu");
        assert_eq!(plain_line("[https://a.example Label here] A&nbsp;B &#233;"), "Label here A B é");
        assert_eq!(plain_line("broken {{template"), "broken template");
    }

    #[test]
    fn what_a_text_sets_in_bold() {
        let text = "{{Infobox album|name='''In the box'''}}\n'''''The Beatles''''', known as the '''White Album''',<ref>'''a note'''</ref> is ''their'' ninth, '''''[[Kid A|Kid]] &amp; Co'''''";
        assert_eq!(bold(text), ["The Beatles", "White Album", "Kid & Co"]);
    }

    #[test]
    fn lists_in_every_shape() {
        let wanted = ["art pop", "ambient"];
        let values = [
            "{{hlist|[[Art pop]]|[[ambient music|Ambient]]}}", "{{flatlist|\n* [[Art pop]]\n* Ambient\n}}", "{{Flat list|\n*[[Art pop]]\n*Ambient\n}}", "[[Art pop]], Ambient",
            "Art pop<br />Ambient", "* Art pop<ref>x</ref>\n*Ambient", "[[Art pop]] · [[ambient]]", "{{hlist|[[Art pop]]{{sfn|A|p=1}} • Ambient}}", "Art pop{{·}}Ambient",
        ];
        for value in values {
            assert_eq!(items(value).iter().map(|item| item.to_lowercase()).collect::<Vec<_>>(), wanted, "{value}");
        }
    }

    #[test]
    fn sections_and_paragraphs() {
        let text = "Lead words that are long enough to be counted as a paragraph here.\n\n== Background ==\n{{main|x}}\nThe first paragraph of the background, which is long enough to keep.\n\n* a list\n\n=== Recording<ref>x</ref> ===\nShort.\n";
        let found = sections(text);
        assert_eq!(found.iter().map(|s| (s.heading.as_str(), s.level)).collect::<Vec<_>>(), [("", 1), ("Background", 2), ("Recording", 3)]);
        assert_eq!(paragraphs(found[1].text), ["The first paragraph of the background, which is long enough to keep."]);
        assert!(paragraphs(found[2].text).is_empty());
    }

    #[test]
    fn a_table_with_spans_gives_every_row_its_cells() {
        let text = "{| class=\"wikitable\"\n|+ Caption\n! Publication !! List !! Rank\n|-\n| rowspan=\"2\" | ''NME'' || Best of 2026 || 1\n|-\n| Best of the decade\n| {{n/a|}}\n|-\n! scope=\"row\" | Pitchfork\n| colspan=2 | Best\n|}";
        let found = tables(text);
        assert_eq!(found.len(), 1);
        let rows: Vec<Vec<String>> = found[0].iter().map(|row| row.iter().map(|cell| plain_line(cell)).collect()).collect();
        assert_eq!(rows[0], ["Publication", "List", "Rank"]);
        assert_eq!(rows[1], ["NME", "Best of 2026", "1"]);
        assert_eq!(rows[2], ["NME", "Best of the decade", ""]);
        assert_eq!(rows[3], ["Pitchfork", "Best", "Best"]);
    }

    #[test]
    fn a_link_target_is_a_page() {
        assert_eq!(link_target("''[[the Record_(album)#Notes|The Record]]''").as_deref(), Some("The Record (album)"));
        assert_eq!(link_target("none"), None);
    }
}
