//! Keeps Korean words in one piece where Pango wraps a line, which it would do
//! between any two syllables.

use std::ops::Range;

use flaccy_shared::lyrics::korean_words;
use gtk::pango;
use gtk::prelude::*;

/// The most letters a word may have for a page of text to keep it whole. A line
/// typed without spaces would run out of a narrow page.
const LONGEST_ON_A_PAGE: usize = 8;
const WHOLE_WORD: &str = "whole-word";

/// Keeps the Korean words of a page of text whole where its rows end.
pub fn keep_words_whole_in(buffer: &gtk::TextBuffer) {
    let text = buffer.text(&buffer.start_iter(), &buffer.end_iter(), true);
    let words = words_of_a_page(&text);
    if words.is_empty() {
        return;
    }
    let tags = buffer.tag_table();
    let whole = tags.lookup(WHOLE_WORD).unwrap_or_else(|| {
        let whole = gtk::TextTag::builder().name(WHOLE_WORD).allow_breaks(false).build();
        tags.add(&whole);
        whole
    });
    for (start, end) in words {
        buffer.apply_tag(&whole, &buffer.iter_at_offset(start), &buffer.iter_at_offset(end));
    }
}

/// Where the words to keep whole begin and end, counted in letters.
fn words_of_a_page(text: &str) -> Vec<(i32, i32)> {
    let (mut byte, mut letters) = (0, 0);
    let mut letters_before = |place: usize| {
        letters += text[byte..place].chars().count();
        byte = place;
        letters as i32
    };
    korean_words(text)
        .into_iter()
        .map(|word| (letters_before(word.start), letters_before(word.end)))
        .filter(|(start, end)| (end - start) as usize <= LONGEST_ON_A_PAGE)
        .collect()
}

/// Keeps every Korean word of `layout` whole at the width it wraps at now,
/// except one that is wider than a whole line and would run out of its room.
/// Asked again after every change of the width.
pub fn keep_words_whole(layout: &pango::Layout) {
    let mut words = korean_words(&layout.text());
    if words.is_empty() {
        return;
    }
    if layout.width() >= 0 {
        let unwrapped = layout.copy();
        unwrapped.set_width(-1);
        let place = |index: usize| unwrapped.index_to_pos(index as i32).x();
        words.retain(|word| (place(word.end) - place(word.start)).abs() <= layout.width());
    }
    let attributes = layout.attributes().and_then(|own| own.copy()).unwrap_or_default();
    let _ = attributes.filter(|attribute| attribute.type_() == pango::AttrType::AllowBreaks);
    keep_together(&words, &attributes);
    layout.set_attributes(Some(&attributes));
}

fn keep_together(words: &[Range<usize>], attributes: &pango::AttrList) {
    for word in words {
        let mut together = pango::AttrInt::new_allow_breaks(false);
        together.set_start_index(word.start as u32);
        together.set_end_index(word.end as u32);
        attributes.insert(together);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TEXT: &str = "나는 오늘도 너를 기다리고 있어요 바람이 불어오는 이곳에서";

    fn layout(text: &str) -> pango::Layout {
        let layout = pango::Layout::new(&pangocairo::FontMap::new().create_context());
        layout.set_wrap(pango::WrapMode::WordChar);
        layout.set_text(text);
        layout
    }

    fn rows(layout: &pango::Layout) -> Vec<String> {
        let text = layout.text();
        (0..layout.line_count())
            .filter_map(|index| layout.line_readonly(index))
            .map(|line| text[line.start_index() as usize..][..line.length() as usize].trim_end().to_string())
            .collect()
    }

    #[test]
    fn no_row_ends_inside_a_korean_word_at_any_width() {
        let layout = layout(TEXT);
        let widest = layout.size().0;
        let words: Vec<&str> = TEXT.split(' ').collect();
        for tenths in 2..10 {
            layout.set_width(widest * tenths / 10);
            keep_words_whole(&layout);
            let rows = rows(&layout);
            assert!(rows.len() > 1);
            assert!(
                rows.iter().flat_map(|row| row.split(' ')).all(|piece| words.contains(&piece)),
                "{rows:?} at {tenths} tenths"
            );
        }
    }

    #[test]
    fn a_word_wider_than_a_row_is_split_rather_than_cut() {
        let layout = layout("아주아주아주아주아주아주긴노래제목");
        let narrow = layout.size().0 / 3;
        layout.set_width(narrow);
        keep_words_whole(&layout);
        assert!(layout.line_count() > 1);
        assert!(layout.size().0 <= narrow);
    }

    #[test]
    fn a_word_too_wide_for_a_row_leaves_the_others_whole() {
        let layout = layout("나는 아주아주아주아주아주아주긴노래제목 오늘도 너를 기다리고 있어요");
        let widest = layout.size().0;
        for hundredths in 16..44 {
            layout.set_width(widest * hundredths / 100);
            keep_words_whole(&layout);
            let rows = rows(&layout);
            assert!(layout.size().0 <= layout.width());
            for word in ["나는", "오늘도", "너를", "기다리고", "있어요"] {
                assert!(rows.iter().any(|row| row.contains(word)), "{word} in {rows:?} at {hundredths} hundredths");
            }
        }
    }

    #[test]
    fn words_side_by_side_on_several_lines_are_measured_one_by_one() {
        let layout = layout("오늘도 너를\n기다리고 있어요\n바람이 불어오는");
        layout.set_width(layout.size().0 * 6 / 10);
        keep_words_whole(&layout);
        assert_eq!(layout.attributes().map_or(0, |worn| worn.attributes().len()), 6);
        assert!(layout.size().0 <= layout.width());
    }

    #[test]
    fn a_page_breaks_a_line_typed_without_spaces_and_no_other_word() {
        assert_eq!(words_of_a_page("오늘도 사랑했지만그대를사랑했지만 기다리고있었어요"), [(0, 3), (18, 26)]);
        assert_eq!(words_of_a_page("사랑했지만그대를사랑했지만"), []);
    }

    #[test]
    fn a_page_counts_its_words_in_letters_past_other_scripts() {
        let text = "Déjà vu\n너를 기다리고";
        let letters: Vec<char> = text.chars().collect();
        let kept: Vec<String> =
            words_of_a_page(text).iter().map(|(start, end)| letters[*start as usize..*end as usize].iter().collect()).collect();
        assert_eq!(kept, ["너를", "기다리고"]);
    }

    #[test]
    fn what_the_layout_wore_before_stays() {
        let layout = layout(TEXT);
        let plain = layout.size().1;
        let look = pango::AttrList::new();
        look.insert(pango::AttrFloat::new_scale(2.0));
        layout.set_attributes(Some(&look));
        for _ in 0..2 {
            keep_words_whole(&layout);
        }
        assert!(layout.size().1 > plain);
        let worn = layout.attributes().map_or(0, |attributes| attributes.attributes().len());
        assert_eq!(worn, 1 + TEXT.split(' ').count());
    }

    #[test]
    fn a_text_without_korean_words_is_left_alone() {
        assert_eq!(words_of_a_page("Only passing through"), []);
        let layout = layout("夜空中最安静的那颗星");
        keep_words_whole(&layout);
        assert!(layout.attributes().is_none());
    }
}
