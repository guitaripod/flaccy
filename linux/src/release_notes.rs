//! What the version that runs brought, for the About window. The release on
//! GitHub shows the same file, so the two cannot tell different stories.

const NOTES: &str = include_str!("../RELEASE_NOTES.md");

/// The notes in the markup an `adw::AboutDialog` reads, an item for each
/// paragraph.
pub fn markup() -> String {
    let items: String = paragraphs().map(|paragraph| format!("<li>{}</li>", item(paragraph))).collect();
    format!("<ul>{items}</ul>")
}

/// What follows the heading, a paragraph at a time.
fn paragraphs() -> impl Iterator<Item = &'static str> {
    NOTES.split("\n\n").skip(1).map(str::trim).filter(|paragraph| !paragraph.is_empty())
}

/// `paragraph` without the stars of its bold beginning, for which the dialog
/// has no markup, and with its commands set as code.
fn item(paragraph: &str) -> String {
    let plain = paragraph.replace("**", "");
    let parts = plain.split('`').enumerate();
    parts
        .map(|(place, part)| {
            let text = gtk::glib::markup_escape_text(part);
            if place % 2 == 1 { format!("<code>{text}</code>") } else { text.into() }
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_notes_are_those_of_the_version_that_runs() {
        assert_eq!(NOTES.lines().next(), Some(concat!("# Flaccy for Linux ", env!("CARGO_PKG_VERSION"))));
        assert!(paragraphs().count() > 0);
    }

    #[test]
    fn a_paragraph_becomes_an_item_the_dialog_can_read() {
        assert_eq!(
            item("**Artists stay whole.** Hest & Holt, and `flaccy --doctor` <now>."),
            "Artists stay whole. Hest &amp; Holt, and <code>flaccy --doctor</code> &lt;now&gt;."
        );
    }

    #[test]
    fn every_command_in_the_notes_is_closed() {
        for paragraph in paragraphs() {
            assert_eq!(paragraph.matches('`').count() % 2, 0, "{paragraph}");
            assert!(!paragraph.starts_with(['#', '-', '*']) || paragraph.starts_with("**"), "{paragraph}");
        }
    }
}
