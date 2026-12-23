//! Keeps Korean words in one piece where Pango wraps a line, which it would do
//! between any two syllables.

use std::ops::Range;

use flaccy_shared::lyrics::korean_words;
use gtk::pango;

/// The most letters a word may have for a label to keep it whole. A label asks
/// for the width of the widest piece it cannot break, so a line typed without
/// spaces would push the panel around it wider.
const LONGEST_IN_A_LABEL: usize = 8;

/// What stops a label from ending a line inside a Korean word of `text`, or
/// `None` when it holds no such word.
pub fn whole_words(text: &str) -> Option<pango::AttrList> {
    let mut words = korean_words(text);
    words.retain(|word| text[word.clone()].chars().count() <= LONGEST_IN_A_LABEL);
    if words.is_empty() {
        return None;
    }
    let attributes = pango::AttrList::new();
    keep_together(&words, &attributes);
    Some(attributes)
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
    use gtk::pango::prelude::*;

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
    fn a_label_never_has_to_be_as_wide_as_a_line_typed_without_spaces() {
        let attributes = whole_words("오늘도 사랑했지만그대를사랑했지만 기다리고있었어요").expect("two short words");
        assert_eq!(attributes.attributes().len(), 2);
        assert!(whole_words("사랑했지만그대를사랑했지만").is_none());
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
        assert!(whole_words("Only passing through").is_none());
        let layout = layout("夜空中最安静的那颗星");
        keep_words_whole(&layout);
        assert!(layout.attributes().is_none());
    }
}
