//! What stands on a page of Discover's when its albums do not: the shape of it
//! while the first files are on their way, why there is nothing, why it is an
//! old one, and what it waits for.

use super::ink::{px, Frame};
use super::shelf::GAP;
use crate::discover::Store;
use crate::ui::{controls, prefs, Ui};
use adw::prelude::*;
use adw::subclass::prelude::*;
use flaccy_library::discover::files::Failure;
use flaccy_shared::discover::board::{Front, PLACE_HEIGHT};
use flaccy_shared::discover::copy;
use flaccy_shared::discover::person::FEWEST_ARTISTS;
use gtk::{glib, graphene, gsk};
use std::rc::Rc;
use std::time::Duration;

/// How long a page may take before its shape is shown in its place.
const PATIENCE: Duration = Duration::from_millis(250);
const BREATH_MS: u32 = 800;
const LEAVE_MS: u32 = 300;
/// How far under the page's bar today's album begins.
const TOP: f64 = 4.0;
const LINKS: [(&str, &str); 5] = [
    ("Wikipedia", "https://en.wikipedia.org"),
    ("MusicBrainz", "https://musicbrainz.org"),
    ("Wikidata", "https://www.wikidata.org"),
    ("ListenBrainz", "https://listenbrainz.org"),
    ("CC BY-SA 4.0", "https://creativecommons.org/licenses/by-sa/4.0/"),
];

pub fn status_of(failure: Failure) -> Option<u16> {
    match failure {
        Failure::Unreachable => None,
        Failure::Server(status) => Some(status),
    }
}

/// Words that run on over as many lines as they need.
pub fn paragraph(class: &str) -> gtk::Label {
    gtk::Label::builder().xalign(0.0).wrap(true).wrap_mode(gtk::pango::WrapMode::WordChar).css_classes([class]).build()
}

/// Where a page has its facts from and under which licence, each name leading
/// there. Wikipedia's words are shared under CC BY-SA 4.0, which asks for both.
/// `article` is the page's own on Wikipedia.
pub fn sources(sentence: &str, article: Option<&str>) -> gtk::Label {
    let label = paragraph("discover-sources");
    cite(&label, sentence, article);
    label.set_halign(gtk::Align::Start);
    label.set_max_width_chars(130);
    label
}

/// Names the sources anew, for a page that has come to know its article.
pub fn cite(label: &gtk::Label, sentence: &str, article: Option<&str>) {
    label.set_markup(&linked(sentence, article));
}

fn linked(sentence: &str, article: Option<&str>) -> String {
    LINKS.iter().fold(glib::markup_escape_text(sentence).to_string(), |words, (name, page)| {
        let page = article.filter(|article| *name == "Wikipedia" && !article.is_empty()).unwrap_or(page);
        words.replacen(name, &format!("<a href=\"{}\">{}</a>", glib::markup_escape_text(page), on_one_line(name)), 1)
    })
}

/// A name that no line breaks in.
fn on_one_line(name: &str) -> String {
    name.replace(' ', "\u{a0}").replace('-', "\u{2011}")
}

/// Why the page is an old one, with a way to ask again.
pub struct Notice {
    root: gtk::Box,
    words: gtk::Label,
}

impl Notice {
    pub fn new(store: &Rc<Store>) -> Self {
        let words = paragraph("discover-notice");
        let again = gtk::Button::builder().label("Try Again").valign(gtk::Align::Center).css_classes(["flat", "discover-link"]).build();
        let store = Rc::clone(store);
        again.connect_clicked(move |_| store.open(true));
        let root = gtk::Box::builder().spacing(px(8.0)).build();
        root.append(&gtk::Image::from_icon_name("flaccy-offline-symbolic"));
        root.append(&words);
        root.append(&again);
        Self { root, words }
    }

    pub fn widget(&self) -> &gtk::Box {
        &self.root
    }

    pub fn show(&self, made: &str, failure: Failure) {
        self.words.set_label(&copy::old(made, status_of(failure)));
    }
}

/// Says why there is nothing, with the way out.
pub struct Trouble {
    page: adw::StatusPage,
}

impl Trouble {
    pub fn new(store: &Rc<Store>) -> Self {
        let again = gtk::Button::builder().label("Try Again").halign(gtk::Align::Center).css_classes(["pill"]).build();
        let store = Rc::clone(store);
        again.connect_clicked(move |_| store.open(true));
        Self { page: adw::StatusPage::builder().icon_name("flaccy-offline-symbolic").vexpand(true).child(&again).build() }
    }

    pub fn widget(&self) -> &adw::StatusPage {
        &self.page
    }

    pub fn show(&self, failure: Failure) {
        let (title, detail) = copy::nothing(status_of(failure));
        self.page.set_title(title);
        self.page.set_description(Some(&detail));
    }
}

/// How strong a shape that stands for something on its way is at this moment. It goes by the clock, so two of them breathe as
/// one and one can give way to the other unseen.
pub fn breath() -> f64 {
    if !controls::animations_enabled() {
        return 1.0;
    }
    let at = glib::monotonic_time() as f64 / 1_000.0 / f64::from(2 * BREATH_MS);
    0.725 + 0.275 * (at * 2.0 * std::f64::consts::PI).cos()
}

/// Calls `draw` on every frame for as long as what it returns plays. Nothing where animations are off.
pub fn breathing(widget: &impl IsA<gtk::Widget>, draw: impl Fn() + 'static) -> Option<adw::TimedAnimation> {
    if !controls::animations_enabled() {
        return None;
    }
    let breathing = adw::TimedAnimation::new(widget, 0.0, 1.0, BREATH_MS, adw::CallbackAnimationTarget::new(move |_| draw()));
    breathing.set_repeat_count(0);
    breathing.play();
    Some(breathing)
}

/// What stands in place of the personal shelves while there is too little music
/// to go by, with the way to add some.
pub struct Unknown {
    root: gtk::Box,
    title: gtk::Label,
    detail: gtk::Label,
}

impl Unknown {
    pub fn new(ui: &Rc<Ui>) -> Self {
        let root = gtk::Box::builder().orientation(gtk::Orientation::Vertical).css_classes(["discover-card", "prompt"]).build();
        let (title, detail) = (paragraph("discover-title"), paragraph("discover-detail"));
        detail.set_max_width_chars(80);
        detail.set_margin_top(px(5.0));
        let add = gtk::Button::builder().label("Add Music").halign(gtk::Align::Start).margin_top(px(16.0)).css_classes(["pill", "suggested-action"]).build();
        let ui = Rc::clone(ui);
        add.connect_clicked(move |_| prefs::choose_music_folder(&ui, |_| {}));
        root.append(&title);
        root.append(&detail);
        root.append(&add);
        Self { root, title, detail }
    }

    pub fn widget(&self) -> &gtk::Box {
        &self.root
    }

    pub fn show(&self, known: usize) {
        let (title, detail) = copy::unknown(known, FEWEST_ARTISTS);
        self.title.set_label(title);
        self.detail.set_label(&detail);
    }
}

mod imp {
    use super::*;
    use std::cell::{Cell, RefCell};

    #[derive(Default)]
    pub struct Skeleton {
        pub front: Cell<Option<Front>>,
        /// Today's album as its card outlines it, and how tall that is.
        pub today: RefCell<(Vec<(Frame, f64)>, i32)>,
        pub breath: RefCell<Option<adw::TimedAnimation>>,
        pub leaving: RefCell<Option<adw::TimedAnimation>>,
        pub pending: RefCell<Option<glib::SourceId>>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for Skeleton {
        const NAME: &'static str = "FlaccyDiscoverSkeleton";
        type Type = super::Skeleton;
        type ParentType = gtk::Widget;
    }

    impl ObjectImpl for Skeleton {}

    impl WidgetImpl for Skeleton {
        fn unmap(&self) {
            self.parent_unmap();
            self.obj().hush();
        }

        fn snapshot(&self, snapshot: &gtk::Snapshot) {
            let (skeleton, Some(front)) = (self.obj(), self.front.get()) else { return };
            let ink = skeleton.color().with_alpha(0.08);
            let (margin, top, wide) = (px(front.margin), px(TOP), px(front.today));
            let is_reversed = super::super::ink::is_reversed(&*skeleton);
            let x = if is_reversed { skeleton.width() - margin - wide } else { margin };
            for (frame, radius) in &self.today.borrow().0 {
                let frame = frame.mirrored(wide, is_reversed);
                let rect = graphene::Rect::new((x + frame.x) as f32, (top + frame.y) as f32, frame.width as f32, frame.height as f32);
                snapshot.push_rounded_clip(&gsk::RoundedRect::from_rect(rect, px(*radius) as f32));
                snapshot.append_color(&ink, &rect);
                snapshot.pop();
            }
            for (rect, radius) in blocks(&front, &skeleton, self.today.borrow().1) {
                snapshot.push_rounded_clip(&gsk::RoundedRect::from_rect(rect, radius));
                snapshot.append_color(&ink, &rect);
                snapshot.pop();
            }
        }
    }

    /// The page's blocks but for today's album as `front` would lay them out.
    fn blocks(front: &Front, skeleton: &super::Skeleton, today: i32) -> Vec<(graphene::Rect, f32)> {
        let (width, height) = (f64::from(skeleton.width()), f64::from(skeleton.height()));
        let zoom = f64::from(px(100.0)) / 100.0;
        let is_reversed = super::super::ink::is_reversed(skeleton);
        let mut blocks = Vec::new();
        let mut add = |x: f64, y: f64, wide: f64, tall: f64, radius: f64| {
            let (x, wide) = (x * zoom, wide * zoom);
            let x = if is_reversed { width - x - wide } else { x };
            blocks.push((graphene::Rect::new(x as f32, (y * zoom) as f32, wide as f32, (tall * zoom) as f32), (radius * zoom) as f32));
        };
        let top = f64::from(today) / zoom;
        let mut x = front.margin + front.today + front.gap;
        for _ in 0..front.lists {
            for place in 0..front.places {
                add(x, 48.0 + PLACE_HEIGHT * place as f64, front.list, PLACE_HEIGHT - 12.0, 10.0);
            }
            x += front.list + front.gap;
        }
        let (cover, gap) = front.shelf(GAP);
        let mut y = TOP + top + 28.0;
        while y * zoom < height {
            add(front.margin, y, 170.0, 20.0, 6.0);
            let mut x = front.margin;
            while x * zoom < width {
                add(x, y + 54.0, cover, cover, 10.0);
                x += cover + gap;
            }
            y += cover + 146.0;
        }
        blocks
    }
}

glib::wrapper! {
    /// The shape of the page as soft blocks that breathe. It waits a moment
    /// before it shows, so a quick answer goes straight to the page.
    pub struct Skeleton(ObjectSubclass<imp::Skeleton>)
        @extends gtk::Widget,
        @implements gtk::Accessible, gtk::Buildable, gtk::ConstraintTarget;
}

impl Default for Skeleton {
    fn default() -> Self {
        glib::Object::new()
    }
}

impl Skeleton {
    /// Takes the shape of the page as `front` lays it out, with today's album in the shape its card gives it.
    pub fn stand(&self, front: Front, today: Vec<(Frame, f64)>, height: i32) {
        self.imp().front.set(Some(front));
        *self.imp().today.borrow_mut() = (today, height);
        self.queue_draw();
    }

    /// Shows the shape once the page has taken longer than a moment.
    pub fn appear(&self) {
        if self.imp().pending.borrow().is_some() || self.imp().breath.borrow().is_some() {
            return;
        }
        self.set_opacity(0.0);
        let skeleton = self.downgrade();
        let pending = glib::timeout_add_local_once(PATIENCE, move || {
            if let Some(skeleton) = skeleton.upgrade() {
                skeleton.imp().pending.take();
                skeleton.breathe();
            }
        });
        *self.imp().pending.borrow_mut() = Some(pending);
    }

    fn breathe(&self) {
        self.set_opacity(breath());
        if !self.is_mapped() {
            return;
        }
        let skeleton = self.downgrade();
        *self.imp().breath.borrow_mut() = breathing(self, move || {
            if let Some(skeleton) = skeleton.upgrade() {
                skeleton.set_opacity(breath());
            }
        });
    }

    /// Goes over into the page under it. One that was never seen is simply gone.
    pub fn leave(&self) {
        if !self.is_visible() || self.imp().leaving.borrow().is_some() {
            return;
        }
        let was_seen = self.imp().breath.borrow().is_some();
        self.hush();
        if !was_seen {
            return self.set_visible(false);
        }
        let leaving = adw::TimedAnimation::new(self, self.opacity(), 0.0, LEAVE_MS, adw::PropertyAnimationTarget::new(self, "opacity"));
        let skeleton = self.downgrade();
        leaving.connect_done(move |_| {
            if let Some(skeleton) = skeleton.upgrade() {
                skeleton.imp().leaving.take();
                skeleton.set_visible(false);
            }
        });
        *self.imp().leaving.borrow_mut() = Some(leaving.clone());
        leaving.play();
    }

    /// Stops breathing, which nothing on a page that is there may go on doing.
    fn hush(&self) {
        if let Some(pending) = self.imp().pending.take() {
            pending.remove();
        }
        if let Some(breath) = self.imp().breath.take() {
            breath.pause();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_source_named_leads_to_its_page() {
        let words = linked(copy::PAGE_SOURCES, None);
        for (name, page) in LINKS {
            assert!(words.contains(&format!("<a href=\"{page}\">{}</a>", on_one_line(name))), "{name}");
        }
    }

    #[test]
    fn the_name_of_the_licence_stays_on_one_line() {
        assert!(linked(copy::PAGE_SOURCES, None).contains(">CC\u{a0}BY\u{2011}SA\u{a0}4.0</a>"));
    }

    #[test]
    fn an_albums_words_lead_to_its_own_article() {
        let words = linked(copy::ALBUM_SOURCES, Some("https://en.wikipedia.org/wiki/In_Rainbows?a=1&b=2"));
        assert!(words.contains("<a href=\"https://en.wikipedia.org/wiki/In_Rainbows?a=1&amp;b=2\">Wikipedia</a>"));
        assert!(words.contains(">MusicBrainz</a>"));
    }
}
