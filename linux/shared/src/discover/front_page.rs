//! What stands on Discover's page from the top, for the room it has and the
//! chip that is on. Mirrors `DiscoverPageModel` of the Apple clients, without
//! the plan: everything is free on Linux.

use super::board::Front;
use super::shelves::{self, Page, Shelf, ShelfKind};
use super::taste::Day;
use super::world::World;

/// A part of the page, from the top down.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Block {
    /// Why the page is an old one.
    Notice,
    /// The place of today's album while the whole catalogue is still on its way.
    Waiting,
    Today,
    Chips,
    /// Where the personal shelves will stand, while there is too little music
    /// to go by.
    Unknown,
    Shelf(ShelfKind),
    Browse,
    Sources,
}

/// A page and what it was made of.
pub struct FrontPage<'a> {
    pub world: &'a World,
    pub page: &'a Page,
    pub day: Day<'a>,
    /// Whether the whole catalogue is here, and not the day's feed alone.
    pub is_whole: bool,
    /// Whether there is enough music to pick by.
    pub is_known: bool,
    /// Whether the server could not be asked for a newer page.
    pub is_old: bool,
}

impl<'a> FrontPage<'a> {
    pub fn shelf(&self, kind: ShelfKind) -> Option<&'a Shelf> {
        self.page.shelves.iter().find(|shelf| shelf.kind == kind)
    }

    /// Whether today's album has a place on the page: it is picked, or it will
    /// be once the whole catalogue is here.
    fn has_today(&self) -> bool {
        self.page.today.is_some() || !self.is_whole
    }

    /// What stands beside today's album in a big window: a ranking, what is
    /// coming by its days, and on the biggest displays what the critics chose
    /// and what sells. Each place takes the next best shelf when the chip
    /// leaves too little of its own.
    pub fn stage(&self, front: &Front) -> Vec<&'a Shelf> {
        if !self.has_today() {
            return Vec::new();
        }
        use ShelfKind::{BestSellers, MostPlayed, Notable, OnThisDay, Soon, Trending};
        let critics = ShelfKind::Critics(shelves::critics_year(self.world, &self.day));
        let wishes: [&[ShelfKind]; 4] =
            [&[Trending, BestSellers, MostPlayed, critics, Notable], &[Soon, Notable, critics, OnThisDay], &[critics, BestSellers, MostPlayed, Notable, OnThisDay], &[BestSellers, MostPlayed, Notable, OnThisDay]];
        let mut stage: Vec<&'a Shelf> = Vec::new();
        for wish in wishes.into_iter().take(front.lists) {
            let free = wish.iter().filter(|kind| !stage.iter().any(|shelf| shelf.kind == **kind)).find_map(|kind| self.shelf(*kind));
            stage.extend(free);
        }
        stage
    }

    /// What stands on the page where it stands as `front` says. What the stage
    /// shows is not shown again under it.
    pub fn blocks(&self, front: &Front) -> Vec<Block> {
        let mut blocks = Vec::new();
        if self.is_old {
            blocks.push(Block::Notice);
        }
        if self.has_today() {
            blocks.push(if self.page.today.is_some() { Block::Today } else { Block::Waiting });
        }
        blocks.push(Block::Chips);
        if !self.is_known && self.is_whole {
            blocks.push(Block::Unknown);
        }
        let taken: Vec<ShelfKind> = self.stage(front).iter().map(|shelf| shelf.kind).collect();
        blocks.extend(self.page.shelves.iter().map(|shelf| shelf.kind).filter(|kind| !taken.contains(kind)).map(Block::Shelf));
        blocks.extend([Block::Browse, Block::Sources]);
        blocks
    }

    /// The blocks line by line: each on its own, and as many shelves to a line
    /// as there is room for.
    pub fn lines(&self, front: &Front) -> Vec<Vec<Block>> {
        let mut lines: Vec<Vec<Block>> = Vec::new();
        for block in self.blocks(front) {
            match (lines.last_mut(), block) {
                (Some(last), Block::Shelf(_)) if last.len() < front.lanes && matches!(last[0], Block::Shelf(_)) => last.push(block),
                _ => lines.push(vec![block]),
            }
        }
        lines
    }
}

#[cfg(test)]
mod tests {
    use super::super::taste::Pick;
    use super::super::world::sample::world;
    use super::*;

    const DAY: Day = Day { date: "2026-12-24", number: 20_811 };

    fn shelf(kind: ShelfKind) -> Shelf {
        Shelf { kind, cards: Vec::new(), doors: Vec::new() }
    }

    fn page(kinds: &[ShelfKind]) -> Page {
        Page { today: Some(Pick { album: 0, because: None, score: 1.0 }), families: Vec::new(), shelves: kinds.iter().map(|kind| shelf(*kind)).collect() }
    }

    fn front_page<'a>(world: &'a World, page: &'a Page) -> FrontPage<'a> {
        FrontPage { world, page, day: DAY, is_whole: true, is_known: true, is_old: false }
    }

    fn kinds(page: &FrontPage, front: &Front) -> Vec<ShelfKind> {
        page.stage(front).iter().map(|shelf| shelf.kind).collect()
    }

    #[test]
    fn fp1_a_small_window_has_one_shelf_to_a_line_and_no_stage() {
        let (world, page) = (world(), page(&[ShelfKind::ForYou, ShelfKind::Trending, ShelfKind::Soon]));
        let (front, page) = (Front::new(900.0, 700.0), front_page(&world, &page));
        assert!(page.stage(&front).is_empty());
        assert_eq!(
            page.blocks(&front),
            [Block::Today, Block::Chips, Block::Shelf(ShelfKind::ForYou), Block::Shelf(ShelfKind::Trending), Block::Shelf(ShelfKind::Soon), Block::Browse, Block::Sources]
        );
        assert!(page.lines(&front).iter().all(|line| line.len() == 1));
    }

    #[test]
    fn fp2_the_stage_takes_its_shelves_off_the_page() {
        let (world, page) = (world(), page(&[ShelfKind::ForYou, ShelfKind::Trending, ShelfKind::Soon, ShelfKind::Missing, ShelfKind::Gems]));
        let page = front_page(&world, &page);
        assert_eq!(kinds(&page, &Front::new(1_440.0, 900.0)), [ShelfKind::Trending]);
        let front = Front::new(1_920.0, 1_000.0);
        assert_eq!(kinds(&page, &front), [ShelfKind::Trending, ShelfKind::Soon]);
        assert_eq!(
            page.lines(&front),
            [
                vec![Block::Today],
                vec![Block::Chips],
                vec![Block::Shelf(ShelfKind::ForYou), Block::Shelf(ShelfKind::Missing)],
                vec![Block::Shelf(ShelfKind::Gems)],
                vec![Block::Browse],
                vec![Block::Sources]
            ]
        );
    }

    #[test]
    fn fp3_a_chip_that_empties_the_rankings_leaves_the_next_best() {
        let (world, page) = (world(), page(&[ShelfKind::ForYou, ShelfKind::Notable, ShelfKind::OnThisDay]));
        assert_eq!(kinds(&front_page(&world, &page), &Front::new(1_920.0, 1_000.0)), [ShelfKind::Notable, ShelfKind::OnThisDay]);
    }

    #[test]
    fn fp5_the_biggest_displays_have_four_lists_and_three_shelves_to_a_line() {
        let shown = [ShelfKind::ForYou, ShelfKind::Trending, ShelfKind::Notable, ShelfKind::Soon, ShelfKind::BestSellers, ShelfKind::MostPlayed, ShelfKind::OnThisDay, ShelfKind::Gems, ShelfKind::Decades];
        let (world, page) = (world(), page(&shown));
        let (front, page) = (Front::new(3_560.0, 1_900.0), front_page(&world, &page));
        assert_eq!(kinds(&page, &front), [ShelfKind::Trending, ShelfKind::Soon, ShelfKind::BestSellers, ShelfKind::MostPlayed]);
        let shelves: Vec<Vec<Block>> = page.lines(&front).into_iter().filter(|line| matches!(line[0], Block::Shelf(_))).collect();
        assert_eq!(shelves, [vec![Block::Shelf(ShelfKind::ForYou), Block::Shelf(ShelfKind::Notable), Block::Shelf(ShelfKind::OnThisDay)], vec![Block::Shelf(ShelfKind::Gems), Block::Shelf(ShelfKind::Decades)]]);
    }

    #[test]
    fn fp4_what_the_page_waits_for_and_what_it_lacks_have_their_places() {
        let world = world();
        let empty = Page { today: None, families: Vec::new(), shelves: Vec::new() };
        let front = Front::new(900.0, 700.0);
        let waiting = FrontPage { is_whole: false, is_known: false, is_old: true, ..front_page(&world, &empty) };
        assert_eq!(waiting.blocks(&front), [Block::Notice, Block::Waiting, Block::Chips, Block::Browse, Block::Sources]);
        let unknown = FrontPage { is_known: false, ..front_page(&world, &empty) };
        assert_eq!(unknown.blocks(&front), [Block::Chips, Block::Unknown, Block::Browse, Block::Sources]);
    }
}
