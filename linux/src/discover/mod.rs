//! Discover on this computer: the catalogue in hand and what the person's own
//! music says of it, the covers, and half a minute of any song. What can be
//! worked out without a window is in `flaccy_library::discover` and
//! `flaccy_shared::discover`; the pages are in `ui::discover`. The design is
//! `docs/DISCOVER.md`.

mod covers;
mod previews;
mod store;

pub use covers::{Ask, Covers, Look};
pub use previews::{Clip, Command, Previews};
pub use store::{Loan, Marked, Store, Today};

use crate::app::AppCore;
use crate::enrichment::USER_AGENT;
use flaccy_library::discover::files::{self, Files};
use flaccy_library::discover::region;
use flaccy_library::discover::samples::Samples;
use std::rc::Rc;
use std::sync::Arc;

/// What Discover's pages share for as long as Flaccy runs.
pub struct Discover {
    pub store: Rc<Store>,
    pub covers: Rc<Covers>,
    pub previews: Rc<Previews>,
    pub samples: Arc<Samples>,
    pub files: Arc<Files>,
}

impl AppCore {
    /// The preview that is on, paused or not. It stands where the playing song stands until it stops.
    pub fn preview(&self) -> Option<Rc<Previews>> {
        self.discover.get().map(|discover| Rc::clone(&discover.previews)).filter(|previews| previews.is_on())
    }

    /// Asks `command` of the preview that is on, and answers whether there was one.
    pub fn ask_preview(&self, command: Command) -> bool {
        self.preview().is_some_and(|previews| previews.obey(command))
    }

    /// Discover, made the first time a page asks for it.
    pub fn discover(self: &Rc<Self>) -> Rc<Discover> {
        Rc::clone(self.discover.get_or_init(|| {
            let country = stand_in("FLACCY_DISCOVER_COUNTRY").unwrap_or_else(|| region::country(|name| std::env::var(name).ok()));
            let address = stand_in("FLACCY_DISCOVER_URL").unwrap_or_else(|| files::ADDRESS.into());
            let files = Arc::new(Files::new(crate::caches::discover(), &address, USER_AGENT));
            let covers = Covers::new(crate::caches::discover_covers(), USER_AGENT, stand_in("FLACCY_DISCOVER_COVERS"));
            Rc::new(Discover {
                store: Store::new(self, Arc::clone(&files), Rc::clone(&covers), &country),
                covers,
                previews: Previews::new(self),
                samples: Arc::new(Samples::new(&country, USER_AGENT, stand_in("FLACCY_DISCOVER_APPLE"))),
                files,
            })
        }))
    }
}

/// What a demo puts in place of the real thing: a server of its own, drawn
/// covers, the store's answers, another country.
fn stand_in(variable: &str) -> Option<String> {
    std::env::var(variable).ok().filter(|value| crate::config::demo_mode() && !value.is_empty())
}
