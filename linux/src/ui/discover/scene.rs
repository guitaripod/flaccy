//! What a page of Discover's was made of, and what an album looks like in it.

use crate::discover::{Store, Today};
use flaccy_library::discover::edition::Edition;
use flaccy_shared::discover::album::Album;
use flaccy_shared::discover::person::{Person, Place};
use flaccy_shared::discover::shelves::{Card, Move, ShelfKind};
use flaccy_shared::discover::words::CardWords;
use flaccy_shared::discover::world::World;
use std::rc::Rc;
use std::sync::Arc;

/// The catalogue, the person and their day as they stood when a page was made.
#[derive(Clone)]
pub struct Scene {
    pub edition: Arc<Edition>,
    pub person: Arc<Person>,
    pub today: Today,
}

impl Scene {
    /// The scene as it stands now, none before the first files are there.
    pub fn now(store: &Store) -> Option<Self> {
        Some(Self { edition: store.edition()?, person: store.person(), today: store.today() })
    }

    pub fn world(&self) -> &World {
        &self.edition.world
    }

    /// Whether nothing a page is made of has changed since `other`.
    pub fn is(&self, other: &Scene) -> bool {
        Arc::ptr_eq(&self.edition, &other.edition) && Arc::ptr_eq(&self.person, &other.person) && self.today == other.today
    }

    pub fn look(&self, card: &Card, on: Option<ShelfKind>) -> AlbumLook {
        AlbumLook {
            album: Rc::new(self.world().album(card.album).clone()),
            words: CardWords::new(card, on, self.world(), &self.person, &self.today.day()),
            place: self.person.place(self.world(), card.album),
            rank: card.rank,
            moved: card.moved,
        }
    }
}

/// An album as a card or a line of a list shows it.
#[derive(Clone)]
pub struct AlbumLook {
    pub album: Rc<Album>,
    pub words: CardWords,
    pub place: Place,
    pub rank: u32,
    pub moved: Move,
}

impl AlbumLook {
    /// An album the catalogue does not hold.
    pub fn unlisted(album: Album, place: Place) -> Self {
        Self { words: CardWords::unlisted(&album, place), album: Rc::new(album), place, rank: 0, moved: Move::Unsaid }
    }

    /// Whether half a minute of it can be offered: Apple has it, and the
    /// library does not.
    pub fn can_be_heard(&self) -> bool {
        self.album.apple > 0 && self.place != Place::Owned
    }
}
