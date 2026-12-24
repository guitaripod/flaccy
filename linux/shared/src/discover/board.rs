//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverBoard.swift`.
//!
//! What Discover does with the room it has, the same on every client: a bigger
//! window shows more at once and never the same thing larger.

/// How the front page stands. Widths are of the content, in points.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Front {
    /// What is left free on both sides.
    pub margin: f64,
    /// What is between columns.
    pub gap: f64,
    /// Today's album: as wide as the page, or its part of the stage.
    pub today: f64,
    /// Whether today's album lies on its side, its cover beside its words.
    pub lies: bool,
    /// How many lists stand beside it: the ranking of what is trending, the
    /// calendar of what is coming, and more on the biggest displays. 0 when
    /// there is no stage.
    pub lists: usize,
    /// How wide each of them is.
    pub list: f64,
    /// How many albums each of them has room for.
    pub places: usize,
    /// How many shelves share a line.
    pub lanes: usize,
    /// How wide a cover is on a shelf.
    pub cover: f64,
    /// How many lines of its story today's album has under its words where it
    /// lies and they leave no room beside them.
    pub lines: usize,
}

/// The least room a stage needs.
pub const STAGE_WIDTH: f64 = 1_100.0;
pub const STAGE_HEIGHT: f64 = 540.0;
/// From how tall on a page can spare today's album two more lines.
const TALL: f64 = 700.0;
pub const SIDE_WIDTH: f64 = 700.0;
/// From how wide on a second, a third and a fourth list stand beside today's
/// album, and two and three shelves share a line.
const LISTS: [f64; 3] = [1_600.0, 2_500.0, 3_200.0];
const LANES: [f64; 2] = [1_600.0, 3_200.0];
/// The widest today's album gets beside its lists, which take what is over.
const MOST_TODAY: f64 = 1_480.0;
/// From how wide on an album's page has its other albums in a column of their
/// own.
const WALL_WIDTH: f64 = 2_700.0;
/// How tall a line of the ranked list is.
pub const PLACE_HEIGHT: f64 = 64.0;
/// The narrowest cover of two shelves that share a line.
const LEAST_COVER: f64 = 164.0;

impl Front {
    pub fn new(width: f64, height: f64) -> Self {
        let has_stage = width >= STAGE_WIDTH && height >= STAGE_HEIGHT;
        let margin = if width >= STAGE_WIDTH { 32.0 } else if width >= SIDE_WIDTH { 24.0 } else { 16.0 };
        let gap = if has_stage { 28.0 } else { 16.0 };
        let usable = width - 2.0 * margin;
        let cover = if width >= LANES[0] { 184.0 } else if width >= SIDE_WIDTH { 172.0 } else { 152.0 };
        let lines = if height >= TALL { 4 } else { 2 };
        if !has_stage {
            return Self { margin, gap, today: usable, lies: width >= SIDE_WIDTH, lists: 0, list: 0.0, places: 0, lanes: 1, cover, lines };
        }
        let passed = |steps: &[f64]| 1 + steps.iter().filter(|step| width >= **step).count();
        let lists = passed(&LISTS);
        let list = (usable * if lists == 1 { 0.3 } else { 0.25 }).clamp(340.0, 480.0);
        let today = (usable - lists as f64 * (list + gap)).min(MOST_TODAY);
        let list = (usable - today) / lists as f64 - gap;
        let places = ((height * 0.62 - 44.0) / PLACE_HEIGHT).floor().clamp(5.0, 10.0) as usize;
        Self { margin, gap, today, lies: true, lists, list, places, lanes: passed(&LANES), cover, lines }
    }

    /// Whether today's album stands on a stage beside its lists.
    pub fn has_stage(&self) -> bool {
        self.lists > 0
    }

    /// How tall the stage is: as tall as its lists.
    pub fn stage_height(&self) -> f64 {
        44.0 + self.places as f64 * PLACE_HEIGHT
    }

    /// How wide each of the shelves that share a line is.
    pub fn lane(&self) -> f64 {
        let lanes = self.lanes as f64;
        (self.today + self.lists as f64 * (self.list + self.gap) - self.gap * (lanes - 1.0)) / lanes
    }

    /// How wide a cover is on a shelf and what is between two, at least
    /// `between`. Where shelves share a line, whole covers fill each lane, so
    /// none ends in a sliver of one beside the next one's first.
    pub fn shelf(&self, between: f64) -> (f64, f64) {
        if self.lanes < 2 {
            return (self.cover, between);
        }
        let room = self.lane();
        let count = ((room + between) / (LEAST_COVER + between)).floor().max(2.0);
        let cover = ((room - between * (count - 1.0)) / count).floor();
        (cover, (room - cover * count) / (count - 1.0))
    }
}

/// A part of an album's page.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Section {
    /// "You have played Radiohead 214 times and own 6 of their albums".
    You,
    Critics,
    Tracks,
    Story,
    People,
    /// Chart peaks and certifications by country.
    World,
    Honours,
    Details,
    /// More by the artist.
    More,
    /// Heard with it.
    Near,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Column {
    pub width: f64,
    pub sections: Vec<Section>,
}

impl Column {
    /// Whether it holds other albums alone, which then stand in a grid as wide
    /// as it is.
    pub fn is_wall(&self) -> bool {
        self.sections.iter().all(|section| matches!(section, Section::More | Section::Near))
    }
}

/// How an album's page stands: its columns from the leading edge, each
/// scrolling on its own under a header that stays. One column is a plain page.
#[derive(Clone, Debug, PartialEq)]
pub struct Sheet {
    pub margin: f64,
    pub gap: f64,
    pub columns: Vec<Column>,
}

impl Sheet {
    pub fn new(width: f64, height: f64) -> Self {
        use Section::{Critics, Details, Honours, More, Near, People, Story, Tracks, World, You};
        if width < STAGE_WIDTH || height < STAGE_HEIGHT {
            let margin = if width >= SIDE_WIDTH { 24.0 } else { 16.0 };
            let sections = vec![You, Critics, Tracks, Story, People, World, Honours, Details, More, Near];
            return Self { margin, gap: 0.0, columns: vec![Column { width: width - 2.0 * margin, sections }] };
        }
        let (margin, gap) = (32.0, 32.0);
        let usable = width - 2.0 * margin;
        let aside = (usable * 0.28).clamp(340.0, 480.0);
        let facts = vec![You, Critics, World, Honours, Details];
        let columns = if width < 1_500.0 {
            vec![Column { width: usable - aside - gap, sections: vec![Tracks, Story, People, More, Near] }, Column { width: aside, sections: facts }]
        } else if width < 1_800.0 {
            let tracks = (usable * 0.3).clamp(400.0, 560.0);
            vec![
                Column { width: tracks, sections: vec![Tracks] },
                Column { width: usable - tracks - aside - 2.0 * gap, sections: vec![Story, People, More, Near] },
                Column { width: aside, sections: facts },
            ]
        } else if width < WALL_WIDTH {
            let tracks = (usable * 0.25).clamp(420.0, 640.0);
            let people = (usable * 0.17).clamp(280.0, 420.0);
            vec![
                Column { width: tracks, sections: vec![Tracks] },
                Column { width: usable - tracks - people - aside - 3.0 * gap, sections: vec![Story, More, Near] },
                Column { width: people, sections: vec![People] },
                Column { width: aside, sections: facts },
            ]
        } else {
            let tracks = (usable * 0.16).clamp(440.0, 560.0);
            let story = (usable * 0.22).clamp(600.0, 760.0);
            let people = (usable * 0.12).clamp(320.0, 420.0);
            vec![
                Column { width: tracks, sections: vec![Tracks] },
                Column { width: story, sections: vec![Story] },
                Column { width: people, sections: vec![People] },
                Column { width: aside, sections: facts },
                Column { width: usable - tracks - story - people - aside - 4.0 * gap, sections: vec![More, Near] },
            ]
        };
        Self { margin, gap, columns }
    }
}

/// How a grid of albums stands: whether its filters have a column of their own
/// and how the covers share the rest.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Grid {
    pub margin: f64,
    pub gap: f64,
    /// The column of filters, 0 when they are behind a button.
    pub filters: f64,
    pub columns: usize,
    pub cover: f64,
}

impl Grid {
    pub fn new(width: f64) -> Self {
        Self::laid(width, true)
    }

    /// A grid that has nothing to filter, as a search shows, which leaves the whole width to the covers.
    pub fn plain(width: f64) -> Self {
        Self::laid(width, false)
    }

    /// A grid in a column of a page, which has no margins of its own.
    pub fn within(room: f64) -> Self {
        Self::filling(room, Self { margin: 0.0, gap: 20.0, filters: 0.0, columns: 0, cover: 164.0 })
    }

    fn laid(width: f64, has_filters: bool) -> Self {
        let margin = if width >= STAGE_WIDTH { 32.0 } else if width >= SIDE_WIDTH { 24.0 } else { 16.0 };
        let gap = if width >= SIDE_WIDTH { 20.0 } else { 14.0 };
        let filters = if has_filters && width >= STAGE_WIDTH { 248.0 } else { 0.0 };
        let usable = width - 2.0 * margin - if filters > 0.0 { filters + 32.0 } else { 0.0 };
        Self::filling(usable, Self { margin, gap, filters, columns: 0, cover: if width >= SIDE_WIDTH { 164.0 } else { 148.0 } })
    }

    /// As many covers as fit in `room` at the size `least` gives them, grown to
    /// fill it.
    fn filling(room: f64, least: Self) -> Self {
        let columns = (((room + least.gap) / (least.cover + least.gap)).floor() as usize).max(2);
        let cover = ((room - least.gap * (columns as f64 - 1.0)) / columns as f64).floor();
        Self { columns, cover, ..least }
    }
}

/// A part of a card from its leading edge.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Span {
    pub start: f64,
    pub width: f64,
}

/// How the words of today's album and what goes on from them share the room
/// beside its cover where it lies across a page without a stage: with enough of
/// it how its story begins and what the critics gave it stand in a column of
/// their own, and before that under the words.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Lying {
    pub words: Span,
    pub aside: Option<Span>,
}

impl Lying {
    /// The words begin at `start` and the room ends at `end`, both from the
    /// card's leading edge. `has_more` is whether there is a story or a critic
    /// to put beside them.
    pub fn new(start: f64, end: f64, has_more: bool) -> Self {
        let aside = if has_more { beside(end - start) } else { None };
        let words = end - start - aside.map_or(0.0, |aside| aside + BETWEEN);
        Self { words: Span { start, width: words }, aside: aside.map(|width| Span { start: end - width, width }) }
    }
}

/// How today's album lies on Home: a low card, its cover beside its words. With
/// room to spare it goes on to how its story begins and what the critics gave
/// it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Banner {
    pub pad: f64,
    pub height: f64,
    pub cover: f64,
    pub words: Span,
    /// Where its buttons begin: under the words, or in a narrow window under
    /// the cover.
    pub buttons: f64,
    pub story: Option<Span>,
    pub score: Option<Span>,
}

/// The narrowest banner whose buttons stand beside its cover, and the narrowest
/// one that says the score beside its words.
const BANNER_WIDTH: f64 = 520.0;
const SCORE_WIDTH: f64 = 640.0;
/// How wide the score of a banner is, how little its words and its story get,
/// how much of either is still read with ease, and what is between two of them.
const SCORE_ROOM: f64 = 88.0;
const LEAST_WORDS: f64 = 320.0;
const LEAST_STORY: f64 = 260.0;
const MOST_STORY: f64 = 560.0;
const BETWEEN: f64 = 32.0;

/// How wide a story stands beside the words it shares `room` with, unless one
/// of the two would be too narrow to be read with ease.
fn beside(room: f64) -> Option<f64> {
    Some((room * 0.54).min(room - LEAST_WORDS - BETWEEN).min(MOST_STORY)).filter(|width| *width >= LEAST_STORY)
}

/// How wide a banner's cover is at most, which is the size it is brought in
/// ahead in.
pub const WIDEST_COVER: f64 = 148.0;

impl Banner {
    pub fn new(width: f64, has_story: bool, has_score: bool) -> Self {
        if width < BANNER_WIDTH {
            let (pad, cover) = (16.0, 108.0);
            let start = 2.0 * pad + cover;
            return Self { pad, height: 190.0, cover, words: Span { start, width: width - pad - start }, buttons: pad, story: None, score: None };
        }
        let (pad, cover) = (18.0, WIDEST_COVER);
        let start = pad + cover + 22.0;
        let score = (has_score && width >= SCORE_WIDTH).then_some(Span { start: width - pad - SCORE_ROOM, width: SCORE_ROOM });
        let room = score.map_or(width - pad, |score| score.start - BETWEEN) - start;
        let story = if has_story { beside(room) } else { None };
        let words = story.map_or(room, |story| room - story - BETWEEN);
        Self {
            pad,
            height: 2.0 * pad + cover,
            cover,
            words: Span { start, width: words },
            buttons: start,
            story: story.map(|width| Span { start: start + words + BETWEEN, width }),
            score,
        }
    }

    /// Whether the buttons stand beside the cover.
    pub fn is_flat(&self) -> bool {
        self.buttons > self.pad
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn b6_a_banner_says_more_the_wider_it_is_and_nothing_twice() {
        let parts = |width: f64| {
            let banner = Banner::new(width, true, true);
            (banner.buttons == banner.words.start, banner.score.is_some(), banner.story.is_some())
        };
        assert_eq!([519.0, 520.0, 640.0, 937.0, 938.0].map(parts), [(false, false, false), (true, false, false), (true, true, false), (true, true, false), (true, true, true)]);
        for width in 300..2_400 {
            for (has_story, has_score) in [(false, false), (false, true), (true, false), (true, true)] {
                let banner = Banner::new(f64::from(width), has_story, has_score);
                let spans: Vec<Span> = [Some(banner.words), banner.story, banner.score].into_iter().flatten().collect();
                assert!(spans.windows(2).all(|pair| (pair[0].start + pair[0].width + BETWEEN - pair[1].start).abs() < 1e-9), "{width}: {banner:?}");
                assert!((spans[spans.len() - 1].start + spans[spans.len() - 1].width + banner.pad - f64::from(width)).abs() < 1e-9, "{width}: {banner:?}");
                assert!(banner.words.width >= 130.0, "{width}: {banner:?}");
            }
        }
    }

    #[test]
    fn b7_a_story_stands_beside_its_album_as_soon_as_there_is_room_for_both() {
        assert_eq!(Lying::new(304.0, 915.0, true), Lying { words: Span { start: 304.0, width: 611.0 }, aside: None });
        assert_eq!(Lying::new(304.0, 970.0, true), Lying { words: Span { start: 304.0, width: 320.0 }, aside: Some(Span { start: 656.0, width: 314.0 }) });
        assert_eq!(Lying::new(304.0, 970.0, false), Lying { words: Span { start: 304.0, width: 666.0 }, aside: None });
        for end in 612..2_000 {
            let lying = Lying::new(0.0, f64::from(end), true);
            let aside = lying.aside.expect("a column of its own");
            assert!((lying.words.width + BETWEEN - aside.start).abs() < 1e-9 && (aside.start + aside.width - f64::from(end)).abs() < 1e-9, "{end}: {lying:?}");
            assert!(lying.words.width >= LEAST_WORDS && (LEAST_STORY..=MOST_STORY).contains(&aside.width), "{end}: {lying:?}");
        }
        let lines = |width: f64, height: f64| Front::new(width, height).lines;
        assert_eq!([lines(970.0, 620.0), lines(970.0, 699.0), lines(970.0, 700.0), lines(744.0, 933.0)], [2, 2, 4, 4]);
    }

    #[test]
    fn b1_a_narrow_page_has_one_column_and_a_wide_one_a_stage() {
        let phone = Front::new(402.0, 800.0);
        assert_eq!((phone.margin, phone.today, phone.lies, phone.lists, phone.lanes), (16.0, 370.0, false, 0, 1));
        let pad = Front::new(1_024.0, 1_366.0);
        assert_eq!((pad.today, pad.lies, pad.lists), (976.0, true, 0));
        let desk = Front::new(1_440.0, 900.0);
        assert_eq!((desk.lists, desk.places, desk.lanes), (1, 8, 1));
        assert!((desk.list - 412.8).abs() < 1e-9 && (desk.today - 935.2).abs() < 1e-9);
        assert_eq!(desk.stage_height(), 44.0 + 512.0);
        assert_eq!(Front::new(1_440.0, 500.0).lists, 0);
    }

    #[test]
    fn b5_the_bigger_the_display_the_more_lists_and_shelves_stand_side_by_side() {
        let sides = |width: f64| (Front::new(width, 1_300.0).lists, Front::new(width, 1_300.0).lanes);
        assert_eq!([1_599.0, 1_600.0, 2_499.0, 2_500.0, 3_199.0, 3_200.0].map(sides), [(1, 1), (2, 2), (2, 2), (3, 2), (3, 2), (4, 3)]);
        for width in 1_100..5_200 {
            let front = Front::new(f64::from(width), 1_300.0);
            let used = front.today + front.lists as f64 * (front.list + front.gap) + 2.0 * front.margin;
            assert!((used - f64::from(width)).abs() < 1e-9, "{width}: {used}");
            assert!((640.0..=1_480.0).contains(&front.today) && front.list >= 340.0, "{width}: {front:?}");
        }
    }

    #[test]
    fn b2_a_wider_page_stands_in_more_columns_that_fill_it() {
        for (width, count) in [(390.0, 1), (1_099.0, 1), (1_100.0, 2), (1_499.0, 2), (1_500.0, 3), (1_800.0, 4), (2_699.0, 4), (2_700.0, 5), (4_880.0, 5)] {
            let sheet = Sheet::new(width, 900.0);
            assert_eq!(sheet.columns.len(), count, "{width}");
            let used: f64 = sheet.columns.iter().map(|column| column.width).sum::<f64>() + sheet.gap * (count - 1) as f64 + 2.0 * sheet.margin;
            assert!((used - width).abs() < 1e-9, "{width}: {used}");
            let mut sections: Vec<Section> = sheet.columns.iter().flat_map(|column| column.sections.clone()).collect();
            sections.sort_by_key(|section| format!("{section:?}"));
            sections.dedup();
            assert_eq!(sections.len(), 10, "{width}");
        }
        assert_eq!(Sheet::new(1_440.0, 500.0).columns.len(), 1);
        let walls = |width: f64| Sheet::new(width, 900.0).columns.iter().map(Column::is_wall).collect::<Vec<_>>();
        assert_eq!((walls(2_699.0), walls(2_700.0)), (vec![false; 4], vec![false, false, false, false, true]));
        assert!(Grid::within(Sheet::new(2_700.0, 900.0).columns[4].width).columns >= 3);
    }

    #[test]
    fn b4_shelves_that_share_a_line_are_filled_by_whole_covers() {
        assert_eq!(Front::new(1_440.0, 900.0).shelf(18.0), (172.0, 18.0));
        for width in 1_600..4_200 {
            let front = Front::new(f64::from(width), 1_000.0);
            let (cover, between) = front.shelf(18.0);
            let (room, lanes) = (front.lane(), front.lanes as f64);
            assert!((room * lanes + front.gap * (lanes - 1.0) + 2.0 * front.margin - f64::from(width)).abs() < 1e-6, "{width}");
            let count = ((room + between) / (cover + between)).round();
            assert!((count * cover + (count - 1.0) * between - room).abs() < 1e-6, "{width}");
            assert!((164.0..=210.0).contains(&cover) && (18.0..=22.0).contains(&between), "{width}: {cover} {between}");
        }
    }

    #[test]
    fn b3_covers_fill_the_grid() {
        assert_eq!(Grid::new(402.0), Grid { margin: 16.0, gap: 14.0, filters: 0.0, columns: 2, cover: 178.0 });
        assert_eq!(Grid::new(1_440.0), Grid { margin: 32.0, gap: 20.0, filters: 248.0, columns: 6, cover: 166.0 });
        assert_eq!(Grid::new(320.0).columns, 2);
        assert_eq!(Grid::plain(1_440.0), Grid { margin: 32.0, gap: 20.0, filters: 0.0, columns: 7, cover: 179.0 });
        assert_eq!(Grid::plain(402.0), Grid::new(402.0));
    }
}
