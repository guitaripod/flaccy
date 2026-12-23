//! Reads what a publication gave an album, however it writes it, as a number
//! out of 100, and settles the one score an album is shown and ranked by.

use std::sync::LazyLock;

use flaccy_shared::discover::details::{Critics, Review};
use regex::Regex;

use crate::wikitext::{plain_line, template, templates, without_comments, without_references, References, Template};

static OUT_OF: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(\d+(?:\.\d+)?)\s*(\+)?\s*(?:/|out of)\s*(\d+(?:\.\d+)?)").unwrap());
static PERCENT: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^\(?(\d+(?:\.\d+)?)\s*%").unwrap());
static GRADE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^\(?([A-F])\s*([+\-\u{2212}\u{2013}])?\)?(?:[\s,(]|$)").unwrap());
static BASED_ON: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)based on (\d{1,3}|[a-z]+(?:-[a-z]+)?) (?:critic |critics' |professional |mainstream )?reviews").unwrap());
static COUNTED: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?i)\b(?:based (?:up)?on|from|basis of|reported|compiled|aggregat\w+|according to|across|with|out of) (?:an? |the )?(?:(?:total|average|aggregate|weighted average|sample) of |over |about |more than )?(\d{1,3}|[a-z]+(?:-[a-z]+)?)(?: [\w'-]+){0,3} (?:reviews?|critics?|publications?|ratings|reviewers|sources|outlets)\b").unwrap()
});

/// How a rating reads and what it is worth out of 100. The worth is missing
/// for a verdict given in words.
#[derive(Clone, Debug, PartialEq)]
pub struct Verdict {
    pub text: String,
    pub score: Option<u32>,
}

/// Reads one publication's rating as an article writes it, `None` when it says
/// nothing this knows.
pub fn verdict(raw: &str) -> Option<Verdict> {
    let raw = without_comments(raw);
    if let Some(stars) = template(&raw, |name| matches!(name, "rating" | "stars" | "star rating" | "rating-5" | "rating-10")) {
        return star_verdict(&stars);
    }
    if let Some(found) = template(&raw, |name| name.starts_with("rating-christgau") || name == "christgau") {
        return christgau(found.get("1").unwrap_or_default());
    }
    let text = plain_line(&raw);
    if let Some(found) = OUT_OF.captures(&text) {
        let given: f64 = found[1].parse().ok()?;
        let most: f64 = found[3].parse().ok()?;
        if most <= 0.0 || given > most {
            return None;
        }
        let text = format!("{}/{}", trimmed(given), trimmed(most));
        return Some(Verdict { text, score: Some((given * 100.0 / most).round() as u32) });
    }
    if let Some(found) = PERCENT.captures(&text) {
        let given: f64 = found[1].parse().ok()?;
        return (given <= 100.0).then(|| Verdict { text: format!("{}%", trimmed(given)), score: Some(given.round() as u32) });
    }
    if let Some(found) = GRADE.captures(&text) {
        return grade(&found[1], found.get(2).map(|sign| sign.as_str()));
    }
    in_words(&text)
}

fn star_verdict(stars: &Template) -> Option<Verdict> {
    let given: f64 = stars.get("1")?.parse().ok()?;
    let most: f64 = stars.first(&["2", "max"]).and_then(|v| v.parse().ok()).unwrap_or(if stars.name == "rating-10" { 10.0 } else { 5.0 });
    if most <= 0.0 || given > most {
        return None;
    }
    Some(Verdict { text: format!("{}/{}", trimmed(given), trimmed(most)), score: Some((given * 100.0 / most).round() as u32) })
}

fn trimmed(value: f64) -> String {
    let text = format!("{value:.2}");
    text.trim_end_matches('0').trim_end_matches('.').to_string()
}

/// Letter grades on the scale Metacritic reads them by.
fn grade(letter: &str, sign: Option<&str>) -> Option<Verdict> {
    let plus = sign == Some("+");
    let minus = sign.is_some() && !plus;
    let score = match (letter, plus, minus) {
        ("A", true, _) => 100,
        ("A", _, true) => 91,
        ("A", ..) => 95,
        ("B", true, _) => 86,
        ("B", _, true) => 75,
        ("B", ..) => 83,
        ("C", true, _) => 67,
        ("C", _, true) => 50,
        ("C", ..) => 58,
        ("D", true, _) => 42,
        ("D", _, true) => 25,
        ("D", ..) => 33,
        ("E", ..) => 16,
        _ => 0,
    };
    let sign = if plus { "+" } else if minus { "\u{2212}" } else { "" };
    Some(Verdict { text: format!("{letter}{sign}"), score: Some(score) })
}

/// Robert Christgau's own marks, which are words rather than numbers: they are
/// shown and never counted.
fn christgau(mark: &str) -> Option<Verdict> {
    let text = match mark.trim().to_lowercase().as_str() {
        "hm3" | "3" | "***" => "3-star Honorable Mention",
        "hm2" | "2" | "**" => "2-star Honorable Mention",
        "hm1" | "hm" | "1" | "*" => "1-star Honorable Mention",
        "neither" => "Neither",
        "cc" | "choice cut" | "choice cuts" => "Choice Cut",
        "dud" | "bomb" => "Dud",
        _ => return None,
    };
    Some(Verdict { text: text.into(), score: None })
}

fn in_words(text: &str) -> Option<Verdict> {
    let folded = text.to_lowercase();
    let folded = folded.trim_matches(|c: char| !c.is_alphabetic());
    let text = match folded {
        "favorable" | "favourable" | "positive" | "very favorable" | "very positive" | "highly favorable" => "Favorable",
        "mixed" | "average" | "mixed to positive" => "Mixed",
        "unfavorable" | "unfavourable" | "negative" => "Unfavorable",
        _ => return None,
    };
    Some(Verdict { text: text.into(), score: None })
}

/// The critics of an article: every publication in its ratings box with the
/// address of its review, and the score they come to. `None` when no score can
/// stand on what is there.
pub fn critics(text: &str, references: &References) -> Option<Critics> {
    let boxes = templates(text, |name| {
        matches!(name, "music ratings" | "album ratings" | "music reviews" | "album reviews" | "album rating" | "music rating")
    });
    let mut metacritic = None;
    let mut reviews: Vec<Review> = Vec::new();
    for found in &boxes {
        if metacritic.is_none() {
            metacritic = found.get("mc").and_then(aggregate);
        }
        for number in 1..=30 {
            let (Some(by), Some(raw)) = (
                found.first(&[&format!("rev{number}"), &format!("rev{number}name")]),
                found.first(&[&format!("rev{number}score"), &format!("rev{number} score"), &format!("rev{number}rating")]),
            ) else {
                continue;
            };
            let by = plain_line(by);
            let Some(verdict) = verdict(raw) else { continue };
            if by.is_empty() || reviews.iter().any(|known| known.by == by) {
                continue;
            }
            let url = references.address(raw).or_else(|| references.address(found.get(&format!("rev{number}")).unwrap_or_default())).unwrap_or_default();
            reviews.push(Review { by, score: verdict.score, verdict: verdict.text, url });
        }
    }
    settle(metacritic, review_count(text), reviews)
}

/// Metacritic's score from the box, "91/100" or a bare "91".
fn aggregate(raw: &str) -> Option<u32> {
    match verdict(raw) {
        Some(Verdict { score: Some(score), .. }) => Some(score),
        _ => plain_line(raw).split(|c: char| !c.is_ascii_digit()).next()?.parse().ok().filter(|score| *score <= 100 && *score > 0),
    }
}

/// How many reviews Metacritic's score stands on: the last part of the template
/// that says it, or the sentence that does.
fn review_count(text: &str) -> Option<u32> {
    if let Some(count) = template(text, |name| name == "metacritic album prose").and_then(|found| plain_line(found.first(&["count", "4"])?).parse().ok()) {
        return Some(count);
    }
    let said = text.match_indices("etacritic").find_map(|(at, _)| said_count(&around(text, at)));
    said.or_else(|| BASED_ON.captures(text).and_then(|found| in_figures(&found[1].to_lowercase())))
}

/// The article from a little before `at` to the end of what is said there.
fn around(text: &str, at: usize) -> String {
    let edge = |mut at: usize| {
        while !text.is_char_boundary(at) {
            at -= 1;
        }
        at
    };
    let from = edge(at.saturating_sub(320));
    let to = edge((at + 900).min(text.len()));
    plain_line(&without_references(&text[from..to]))
}

fn said_count(sentence: &str) -> Option<u32> {
    COUNTED.captures_iter(sentence).find_map(|found| in_figures(&found[1].to_lowercase()).filter(|count| (4..=90).contains(count)))
}

/// "nineteen" and "twenty-four" in figures.
fn in_figures(word: &str) -> Option<u32> {
    const WORDS: &[&str] = &["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"];
    const TENS: &[&str] = &["twenty", "thirty", "forty", "fifty", "sixty"];
    if let Ok(count) = word.parse() {
        return Some(count);
    }
    let unit = |word: &str| WORDS.iter().position(|known| *known == word).map(|at| at as u32 + 1);
    let (tens, rest) = word.split_once('-').unwrap_or((word, ""));
    match TENS.iter().position(|known| *known == tens) {
        Some(at) => Some(20 + 10 * at as u32 + unit(rest).unwrap_or(0)),
        None => unit(word),
    }
}

/// The fewest scored reviews that make a score of their own.
pub const FEWEST_REVIEWS: usize = 3;

/// Metacritic's score where the article gives one, else the mean of the scored
/// reviews when there are enough of them.
fn settle(metacritic: Option<u32>, count: Option<u32>, reviews: Vec<Review>) -> Option<Critics> {
    let scores: Vec<u32> = reviews.iter().filter_map(|review| review.score).collect();
    if let Some(score) = metacritic {
        let count = count.unwrap_or(0).max(scores.len() as u32).max(4);
        return Some(Critics { score, count, metacritic, reviews });
    }
    if scores.len() < FEWEST_REVIEWS {
        return None;
    }
    let score = (f64::from(scores.iter().sum::<u32>()) / scores.len() as f64).round() as u32;
    Some(Critics { score, count: scores.len() as u32, metacritic: None, reviews })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read(raw: &str) -> Option<(String, Option<u32>)> {
        verdict(raw).map(|verdict| (verdict.text, verdict.score))
    }

    #[test]
    fn every_way_a_publication_scores() {
        let cases: &[(&str, &str, Option<u32>)] = &[
            ("{{Rating|4|5}}<ref>x</ref>", "4/5", Some(80)),
            ("{{rating|4.5}}", "4.5/5", Some(90)),
            ("{{Rating|3.5|4}}", "3.5/4", Some(88)),
            ("9.0/10", "9/10", Some(90)),
            ("7.4 out of 10", "7.4/10", Some(74)),
            ("4+/5", "4/5", Some(80)),
            ("83%", "83%", Some(83)),
            ("A\u{2212}<ref name=\"c\"/>", "A\u{2212}", Some(91)),
            ("(B+)", "B+", Some(86)),
            ("{{Rating-Christgau|hm3}}", "3-star Honorable Mention", None),
            ("(favorable)", "Favorable", None),
            ("Mixed", "Mixed", None),
        ];
        for (raw, text, score) in cases {
            assert_eq!(read(raw), Some((text.to_string(), *score)), "{raw}");
        }
        for raw in ["", "Album of the Week", "TT", "6/5", "Best new music"] {
            assert_eq!(read(raw), None, "{raw}");
        }
    }

    #[test]
    fn metacritic_leads_and_the_reviews_keep_their_addresses() {
        let text = "{{Music ratings\n| MC = 91/100<ref name=mc/>\n| rev1 = ''[[NME]]''\n| rev1score = {{Rating|5|5}}<ref name=\"n\">{{cite web|url=https://www.nme.com/x|title=t}}</ref>\n| rev2 = [[AllMusic]]\n| rev2score = nothing\n}} an average score of 91, based on 22 critic reviews";
        let found = critics(text, &References::collect(text)).unwrap();
        assert_eq!((found.score, found.count, found.metacritic), (91, 22, Some(91)));
        assert_eq!(found.reviews, [Review { by: "NME".into(), score: Some(100), verdict: "5/5".into(), url: "https://www.nme.com/x".into() }]);
    }

    #[test]
    fn the_number_of_reviews_is_read_however_it_is_put() {
        let cases = [
            ("{{Metacritic album prose|Meteora|positive|62|13}}", 13),
            ("At [[Metacritic]], which assigns a [[standard score|normalized]] rating out of 100 to reviews from mainstream critics, the album received an average score of 86, based on 31 reviews.<ref>8 reviews</ref>", 31),
            ("On Metacritic it has a score of 80 out of 100 based on nineteen critics' reviews", 19),
            ("Metacritic, which gave it a score of 91 from twenty-four critic reviews", 24),
            ("aggregating website [[AnyDecentMusic?]] gave it 8.1 out of 10. The review aggregate site [[Metacritic]] reported five published reviews", 5),
        ];
        for (text, count) in cases {
            assert_eq!(review_count(text), Some(count), "{text}");
        }
        assert_eq!(review_count("Metacritic assigned it a score of 80."), None);
    }

    #[test]
    fn three_scored_reviews_make_a_score_and_two_do_not() {
        let one = "|rev1=A|rev1score=8/10|rev2=B|rev2score={{Rating|3|5}}";
        assert_eq!(critics(&format!("{{{{Album ratings{one}}}}}"), &References::default()), None);
        let found = critics(&format!("{{{{Album ratings{one}|rev3=C|rev3score=A}}}}"), &References::default()).unwrap();
        assert_eq!((found.score, found.count, found.metacritic), (78, 3, None));
    }

}
