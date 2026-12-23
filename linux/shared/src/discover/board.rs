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
    /// The ranked list of what is trending beside it, 0 when there is no stage.
    pub ranked: f64,
    /// How many of the ranking fit beside today's album.
    pub places: usize,
    /// The calendar of what is coming beside that, 0 when there is no room.
    pub calendar: f64,
    /// How many shelves share a line.
    pub lanes: usize,
    /// How wide a cover is on a shelf.
    pub cover: f64,
}

/// The least room a stage needs.
pub const STAGE_WIDTH: f64 = 1_100.0;
pub const STAGE_HEIGHT: f64 = 620.0;
const CALENDAR_WIDTH: f64 = 1_600.0;
const SIDE_WIDTH: f64 = 700.0;
/// How tall a line of the ranked list is.
pub const PLACE_HEIGHT: f64 = 64.0;

impl Front {
    pub fn new(width: f64, height: f64) -> Self {
        let has_stage = width >= STAGE_WIDTH && height >= STAGE_HEIGHT;
        let margin = if width >= STAGE_WIDTH { 32.0 } else if width >= SIDE_WIDTH { 24.0 } else { 16.0 };
        let gap = if has_stage { 28.0 } else { 16.0 };
        let usable = width - 2.0 * margin;
        let cover = if width >= CALENDAR_WIDTH { 184.0 } else if width >= SIDE_WIDTH { 172.0 } else { 152.0 };
        if !has_stage {
            return Self { margin, gap, today: usable, lies: width >= SIDE_WIDTH, ranked: 0.0, places: 0, calendar: 0.0, lanes: 1, cover };
        }
        let calendar = if width >= CALENDAR_WIDTH { (usable * 0.22).clamp(320.0, 460.0) } else { 0.0 };
        let ranked = (usable * 0.3).clamp(340.0, 520.0);
        let today = usable - ranked - gap - if calendar > 0.0 { calendar + gap } else { 0.0 };
        let places = ((height * 0.62 - 44.0) / PLACE_HEIGHT).floor().clamp(5.0, 10.0) as usize;
        Self { margin, gap, today, lies: true, ranked, places, calendar, lanes: if width >= CALENDAR_WIDTH { 2 } else { 1 }, cover }
    }

    /// How tall the stage is: as tall as its ranked list.
    pub fn stage_height(&self) -> f64 {
        44.0 + self.places as f64 * PLACE_HEIGHT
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
        } else {
            let tracks = (usable * 0.25).clamp(420.0, 640.0);
            let people = (usable * 0.17).clamp(280.0, 420.0);
            vec![
                Column { width: tracks, sections: vec![Tracks] },
                Column { width: usable - tracks - people - aside - 3.0 * gap, sections: vec![Story, More, Near] },
                Column { width: people, sections: vec![People] },
                Column { width: aside, sections: facts },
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
        let margin = if width >= STAGE_WIDTH { 32.0 } else if width >= SIDE_WIDTH { 24.0 } else { 16.0 };
        let gap = if width >= SIDE_WIDTH { 20.0 } else { 14.0 };
        let filters = if width >= STAGE_WIDTH { 248.0 } else { 0.0 };
        let usable = width - 2.0 * margin - if filters > 0.0 { filters + 32.0 } else { 0.0 };
        let least = if width >= SIDE_WIDTH { 164.0 } else { 148.0 };
        let columns = (((usable + gap) / (least + gap)).floor() as usize).max(2);
        let cover = ((usable - gap * (columns as f64 - 1.0)) / columns as f64).floor();
        Self { margin, gap, filters, columns, cover }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn b1_a_narrow_page_has_one_column_and_a_wide_one_a_stage() {
        let phone = Front::new(402.0, 800.0);
        assert_eq!((phone.margin, phone.today, phone.lies, phone.ranked, phone.lanes), (16.0, 370.0, false, 0.0, 1));
        let pad = Front::new(1_024.0, 1_366.0);
        assert_eq!((pad.today, pad.lies, pad.ranked), (976.0, true, 0.0));
        let desk = Front::new(1_440.0, 900.0);
        assert_eq!((desk.today, desk.ranked, desk.calendar, desk.places, desk.lanes), (1_376.0 - 412.8 - 28.0, 412.8, 0.0, 8, 1));
        assert_eq!(desk.stage_height(), 44.0 + 512.0);
        let wall = Front::new(2_560.0, 1_300.0);
        assert_eq!((wall.ranked, wall.calendar, wall.places, wall.lanes), (520.0, 460.0, 10, 2));
        assert_eq!(wall.today + wall.ranked + wall.calendar + 2.0 * wall.gap + 2.0 * wall.margin, 2_560.0);
        assert_eq!(Front::new(1_440.0, 500.0).ranked, 0.0);
    }

    #[test]
    fn b2_a_wider_page_stands_in_more_columns_that_fill_it() {
        for (width, count) in [(390.0, 1), (1_099.0, 1), (1_100.0, 2), (1_499.0, 2), (1_500.0, 3), (1_800.0, 4), (3_440.0, 4)] {
            let sheet = Sheet::new(width, 900.0);
            assert_eq!(sheet.columns.len(), count, "{width}");
            let used: f64 = sheet.columns.iter().map(|column| column.width).sum::<f64>() + sheet.gap * (count - 1) as f64 + 2.0 * sheet.margin;
            assert!((used - width).abs() < 1e-9, "{width}: {used}");
            let mut sections: Vec<Section> = sheet.columns.iter().flat_map(|column| column.sections.clone()).collect();
            sections.sort_by_key(|section| format!("{section:?}"));
            sections.dedup();
            assert_eq!(sections.len(), 10, "{width}");
        }
        assert_eq!(Sheet::new(1_440.0, 600.0).columns.len(), 1);
    }

    #[test]
    fn b3_covers_fill_the_grid() {
        assert_eq!(Grid::new(402.0), Grid { margin: 16.0, gap: 14.0, filters: 0.0, columns: 2, cover: 178.0 });
        assert_eq!(Grid::new(1_440.0), Grid { margin: 32.0, gap: 20.0, filters: 248.0, columns: 6, cover: 166.0 });
        assert_eq!(Grid::new(320.0).columns, 2);
    }
}
