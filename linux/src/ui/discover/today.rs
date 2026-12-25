//! Today's album: what it is, why it was picked for this person, what the
//! critics gave it and how its story begins, over its own cover in a blur. It
//! lies beside its cover, and stands under it in a narrow window and on a stage
//! nearly as tall as it is wide. Across a wide page its story has a column of
//! its own, and what room is left over goes to the critics. On Home it lies
//! lower and says less.

use super::art::{self, Art};
use super::buttons::{self, Actions};
use super::deeds::Deeds;
use super::ink::{self, px, Font, Frame, Ink, BLACK, WHITE};
use super::marks::{self, VERDICT};
use super::states;
use super::touch::{self, Touch};
use crate::ui::{home_backdrop, ui_scale};
use adw::prelude::*;
use adw::subclass::prelude::*;
use flaccy_shared::discover::album::Album;
use flaccy_shared::discover::board::{Banner, Lying, Span};
use flaccy_shared::discover::person::Place;
use flaccy_shared::discover::words::TodayWords;
use flaccy_shared::discover::{copy, covers};
use gtk::pango::Weight;
use gtk::{gdk, glib, graphene, gsk};
use std::rc::Rc;
use std::time::Duration;

/// How tall the card is at least where it lies across the page, in points.
const LYING: f64 = 300.0;
const PAD: f64 = 22.0;
/// What is between a lying card's cover and its words.
const BESIDE_COVER: f64 = 26.0;
const UNDER_EYEBROW: f64 = 8.0;
const UNDER_TITLE: f64 = 3.0;
const RADIUS: f64 = 22.0;
const OVER_BUTTONS: f64 = 16.0;
/// How far a score on the cover stands from its edges.
const ON_COVER: f64 = 7.0;
/// How large the cover of a card that stands in a narrow window may be.
const STANDING_COVER: f64 = 260.0;
const LIFT_MS: u32 = 200;
const UNVEIL_MS: u32 = 450;
/// How long the card waits for its cover and its story before it is shown with what there is.
const PATIENCE: Duration = Duration::from_millis(2_500);
/// How dark the blocks of its outline are.
const OUTLINE: f32 = 0.08;

const EYEBROW: Font = Font::new(11.0, Weight::Bold);

/// How the card stands.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Pose {
    /// Across the page, its cover beside its words, with room for so many
    /// lines of its story under them where none is left beside them.
    Lying(usize),
    /// In a narrow window, its words under its cover.
    Standing,
    /// On a stage beside a ranking, where its words are larger.
    Stage,
    /// On Home, no taller than its cover, as a `Banner` lays it out.
    Low,
}

impl Default for Pose {
    fn default() -> Self {
        Self::Lying(2)
    }
}

/// The sizes its words are set in.
struct Type {
    title: Font,
    title_lines: i32,
    artist: Font,
    reason: Font,
    reason_lines: i32,
    facts: Font,
    story: Font,
    under_artist: f64,
    under_reason: f64,
}

const SMALL: Type = Type {
    title: Font::new(26.0, Weight::Bold),
    title_lines: 2,
    artist: Font::new(16.0, Weight::Medium),
    reason: Font::new(13.0, Weight::Semibold),
    reason_lines: 1,
    facts: Font::new(13.0, Weight::Medium),
    story: Font::new(14.0, Weight::Normal),
    under_artist: 9.0,
    under_reason: 10.0,
};

const LARGE: Type = Type {
    title: Font::new(34.0, Weight::Bold),
    title_lines: 3,
    artist: Font::new(19.0, Weight::Medium),
    reason: Font::new(15.0, Weight::Semibold),
    reason_lines: 1,
    facts: Font::new(14.0, Weight::Medium),
    story: Font::new(15.0, Weight::Normal),
    under_artist: 12.0,
    under_reason: 16.0,
};

/// On Home beside a cover with the buttons under them.
const LOW: Type = Type { title: Font::new(21.0, Weight::Bold), artist: Font::new(15.0, Weight::Medium), under_artist: 6.0, under_reason: 4.0, ..SMALL };

/// On Home in a narrow window, where they have the cover's height to
/// themselves and little width.
const LOW_NARROW: Type = Type { title: Font::new(17.0, Weight::Bold), artist: Font::new(14.0, Weight::Medium), reason_lines: 2, under_artist: 5.0, ..LOW };

mod imp {
    use super::*;
    use std::cell::{Cell, OnceCell, RefCell};

    #[derive(Default)]
    pub struct Today {
        pub deeds: OnceCell<Rc<Deeds>>,
        pub actions: OnceCell<Rc<Actions>>,
        pub words: RefCell<Option<Rc<TodayWords>>>,
        pub art: RefCell<Option<Rc<Art>>>,
        pub wash: RefCell<Option<gdk::Texture>>,
        /// How much black lies over its ground for its words to be read.
        pub shade: Cell<f32>,
        pub pose: Cell<Pose>,
        pub hover: Cell<f64>,
        pub is_pressed: Cell<bool>,
        pub rising: RefCell<Option<adw::TimedAnimation>>,
        /// How much of its outline is seen in place of the card, from 0 to 1.
        pub veil: Cell<f64>,
        /// Whether everything its words are made of is there.
        pub is_complete: Cell<bool>,
        pub breathing: RefCell<Option<adw::TimedAnimation>>,
        pub unveiling: RefCell<Option<adw::TimedAnimation>>,
        pub patience: RefCell<Option<glib::SourceId>>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for Today {
        const NAME: &'static str = "FlaccyDiscoverToday";
        type Type = super::TodayCard;
        type ParentType = gtk::Widget;

        fn class_init(class: &mut Self::Class) {
            class.set_css_name("discover-today");
            class.set_accessible_role(gtk::AccessibleRole::Button);
        }
    }

    impl ObjectImpl for Today {
        fn dispose(&self) {
            if let Some(patience) = self.patience.take() {
                patience.remove();
            }
            if let Some(actions) = self.actions.get() {
                actions.widget().unparent();
            }
        }
    }

    impl WidgetImpl for Today {
        fn map(&self) {
            self.parent_map();
            self.obj().breathe();
        }

        fn unmap(&self) {
            self.parent_unmap();
            if let Some(breathing) = self.breathing.take() {
                breathing.pause();
            }
        }

        fn request_mode(&self) -> gtk::SizeRequestMode {
            gtk::SizeRequestMode::HeightForWidth
        }

        fn measure(&self, orientation: gtk::Orientation, for_size: i32) -> (i32, i32, i32, i32) {
            if orientation == gtk::Orientation::Horizontal {
                return (0, 0, -1, -1);
            }
            let height = self.obj().tall(for_size);
            (height, height, -1, -1)
        }

        fn size_allocate(&self, width: i32, height: i32, _baseline: i32) {
            let card = self.obj();
            let Some(actions) = self.actions.get() else { return };
            let least = |orientation| actions.widget().measure(orientation, -1).0;
            let (x, foot) = card.buttons_from(width, height);
            let frame = Frame::new(x, height - foot - px(buttons::HEIGHT), least(gtk::Orientation::Horizontal), px(buttons::HEIGHT).max(least(gtk::Orientation::Vertical)));
            let frame = frame.mirrored(width, ink::is_reversed(&*card));
            actions.widget().size_allocate(&gtk::Allocation::new(frame.x, frame.y, frame.width, frame.height), -1);
            if let (Some(art), Some(deeds)) = (&*self.art.borrow(), self.deeds.get()) {
                art.wake(&deeds.discover.covers, &*card, card.cover_side(width, height));
            }
        }

        fn snapshot(&self, snapshot: &gtk::Snapshot) {
            let (card, veil) = (self.obj(), self.veil.get());
            let ink = Ink::new(snapshot, card.upcast_ref());
            if veil > 0.0 {
                snapshot.push_opacity(veil * states::breath());
                card.paint_outline(&ink);
                snapshot.pop();
            }
            if veil >= 1.0 {
                return;
            }
            snapshot.push_opacity((1.0 - veil) * if self.is_pressed.get() { 0.9 } else { 1.0 });
            card.paint(&ink);
            if let Some(actions) = self.actions.get() {
                card.snapshot_child(actions.widget(), snapshot);
            }
            snapshot.pop();
        }
    }
}

glib::wrapper! {
    pub struct TodayCard(ObjectSubclass<imp::Today>)
        @extends gtk::Widget,
        @implements gtk::Accessible, gtk::Buildable, gtk::ConstraintTarget;
}

impl TodayCard {
    pub fn new(deeds: &Rc<Deeds>) -> Self {
        let card: Self = glib::Object::new();
        let actions = Actions::new(deeds, false);
        actions.widget().set_parent(&card);
        let _ = card.imp().actions.set(actions);
        let _ = card.imp().deeds.set(Rc::clone(deeds));
        card.set_focusable(true);
        card.set_cursor_from_name(Some("pointer"));
        card.listen();
        card
    }

    fn listen(&self) {
        touch::listen(self, Touch {
            press: Box::new(|card: &Self| card.with_album(|deeds, album| deeds.open(album))),
            menu: Box::new(|card: &Self, at| {
                let (x, y) = at.unwrap_or((f64::from(card.width()) / 2.0, f64::from(card.height()) / 2.0));
                card.with_album(|deeds, album| deeds.show_menu(album, false, card, x, y));
            }),
            pressed: Box::new(|card: &Self, is_pressed| {
                card.imp().is_pressed.set(is_pressed);
                card.queue_draw();
            }),
            hovered: Box::new(|card: &Self, is_hovered| card.hover(is_hovered)),
        });
    }

    fn with_album(&self, act: impl FnOnce(&Rc<Deeds>, &Rc<Album>)) {
        let album = self.imp().art.borrow().as_ref().map(|art| Rc::clone(art.album()));
        if let (Some(deeds), Some(album)) = (self.imp().deeds.get(), album) {
            act(deeds, &album);
        }
    }

    pub fn show(&self, album: &Rc<Album>, words: TodayWords, place: Place) {
        let imp = self.imp();
        self.update_property(&[gtk::accessible::Property::Label(&words.spoken)]);
        let is_another = imp.art.borrow().as_ref().is_none_or(|art| art.album().id != album.id);
        if is_another {
            let (art, card) = (Art::new(Rc::clone(album)), self.downgrade());
            art.on_come(move || {
                let card = card.clone();
                glib::idle_add_local_once(move || {
                    if let Some(card) = card.upgrade() {
                        card.unveil_when_whole();
                    }
                });
            });
            *imp.art.borrow_mut() = Some(art);
            imp.wash.borrow_mut().take();
            let [_, red, green, blue] = album.colour.to_be_bytes();
            imp.shade.set(covers::shade(covers::light([[red, green, blue]])) as f32);
        }
        if let (Some(deeds), Some(actions)) = (imp.deeds.get(), imp.actions.get()) {
            actions.show(album, place, deeds.heard(album), false);
        }
        *imp.words.borrow_mut() = Some(Rc::new(words));
        self.queue_resize();
    }

    /// Shows its outline and no album, until there is one to show.
    pub fn wait(&self) {
        self.update_property(&[gtk::accessible::Property::Label("Getting the catalog. Today's Album is picked from it.")]);
        if self.imp().veil.replace(1.0) == 1.0 {
            return;
        }
        self.set_reachable(false);
        self.breathe();
        self.queue_draw();
    }

    /// Lets the album be seen once its cover is there and, as `is_complete` says, what is told of it.
    pub fn settle(&self, is_complete: bool) {
        self.imp().is_complete.set(is_complete);
        self.unveil_when_whole();
        if !self.is_veiled() || self.imp().patience.borrow().is_some() {
            return;
        }
        let card = self.downgrade();
        *self.imp().patience.borrow_mut() = Some(glib::timeout_add_local_once(PATIENCE, move || {
            if let Some(card) = card.upgrade() {
                card.imp().patience.take();
                card.unveil();
            }
        }));
    }

    fn is_veiled(&self) -> bool {
        self.imp().veil.get() > 0.0 && self.imp().unveiling.borrow().is_none()
    }

    fn unveil_when_whole(&self) {
        let has_cover = self.imp().art.borrow().as_ref().is_some_and(|art| art.has_come());
        if has_cover && self.imp().is_complete.get() {
            self.unveil();
        }
    }

    /// Lets the outline go over into the card.
    fn unveil(&self) {
        if !self.is_veiled() {
            return;
        }
        let imp = self.imp();
        if let Some(patience) = imp.patience.take() {
            patience.remove();
        }
        self.set_reachable(true);
        let card = self.downgrade();
        let target = adw::CallbackAnimationTarget::new(move |veil| {
            let Some(card) = card.upgrade() else { return };
            card.imp().veil.set(veil);
            card.queue_draw();
        });
        let unveiling = adw::TimedAnimation::new(self, 1.0, 0.0, UNVEIL_MS, target);
        unveiling.set_easing(adw::Easing::EaseInOutCubic);
        let card = self.downgrade();
        unveiling.connect_done(move |_| {
            if let Some(card) = card.upgrade() {
                card.imp().unveiling.take();
                if let Some(breathing) = card.imp().breathing.take() {
                    breathing.pause();
                }
            }
        });
        *imp.unveiling.borrow_mut() = Some(unveiling.clone());
        unveiling.play();
    }

    /// Whether the pointer, the keys and a screen reader find the card and its buttons.
    fn set_reachable(&self, is_reachable: bool) {
        self.set_focusable(is_reachable);
        self.set_can_target(is_reachable);
        if let Some(actions) = self.imp().actions.get() {
            actions.widget().set_child_visible(is_reachable);
        }
    }

    /// Has the outline breathe while it is seen.
    fn breathe(&self) {
        if self.is_veiled() && self.is_mapped() && self.imp().breathing.borrow().is_none() {
            let card = self.downgrade();
            *self.imp().breathing.borrow_mut() = states::breathing(self, move || {
                if let Some(card) = card.upgrade() {
                    card.queue_draw();
                }
            });
        }
    }

    /// The card's blocks when it is `width` by `height` pixels, its ground first, from the
    /// edge its lines begin at, each with how round it is.
    pub fn outline(&self, width: i32, height: i32) -> Vec<(Frame, f64)> {
        let (set, side) = (self.type_(), self.cover_side(width, height));
        let (lies, foot) = (self.lies(width, height), height - px(PAD) - px(buttons::HEIGHT));
        let (x, mut y, room) = if lies {
            let start = px(PAD) + side + px(BESIDE_COVER);
            (start, px(PAD), px(self.shares(width, height, true).words.width).min(width - px(PAD) - start))
        } else {
            (px(PAD), px(PAD), width - 2 * px(PAD))
        };
        let mut blocks = vec![(Frame::new(0, 0, width, height), RADIUS)];
        let mut line = |y: &mut i32, share: f64, tall: i32, gap: i32| {
            if *y + tall <= foot - px(OVER_BUTTONS) {
                blocks.push((Frame::new(x, *y + tall / 6, (f64::from(room) * share) as i32, tall * 2 / 3), 5.0));
            }
            *y += tall + gap;
        };
        line(&mut y, 0.26, EYEBROW.height(self), px(if lies { UNDER_EYEBROW } else { 10.0 }));
        if !lies {
            y += side + px(16.0);
        }
        line(&mut y, 0.7, set.title.height(self), px(UNDER_TITLE));
        line(&mut y, 0.42, set.artist.height(self), px(set.under_artist));
        line(&mut y, 0.56, set.reason.height(self), px(set.under_reason));
        for share in [0.96, 0.9, 0.6] {
            line(&mut y, share, set.story.height(self), 0);
        }
        let cover = if lies { (height - side) / 2 } else { px(PAD) + EYEBROW.height(self) + px(10.0) };
        blocks.push((Frame::square(px(PAD), cover, side), 12.0));
        let mut start = x;
        for wide in [118.0, 88.0, buttons::HEIGHT] {
            blocks.push((Frame::new(start, foot, px(wide), px(buttons::HEIGHT)), buttons::HEIGHT / 2.0));
            start += px(wide) + px(8.0);
        }
        blocks
    }

    fn paint_outline(&self, ink: &Ink) {
        for (frame, radius) in self.outline(self.width(), self.height()) {
            ink.snapshot.push_rounded_clip(&ink.rounded(frame, radius));
            ink.snapshot.append_color(&self.color().with_alpha(OUTLINE), &ink.rect(frame));
            ink.snapshot.pop();
        }
    }

    pub fn follow_preview(&self, place: Place) {
        self.with_album(|deeds, album| {
            if let Some(actions) = self.imp().actions.get() {
                actions.show(album, place, deeds.heard(album), false);
            }
        });
    }

    /// Lays the cover's colours behind the words.
    pub fn set_wash(&self, wash: Option<gdk::Texture>) {
        if let Some(wash) = &wash {
            self.imp().shade.set(covers::shade(home_backdrop::light(wash)) as f32);
        }
        *self.imp().wash.borrow_mut() = wash;
        self.queue_draw();
    }

    pub fn set_pose(&self, pose: Pose) {
        if self.imp().pose.replace(pose) != pose {
            self.queue_resize();
        }
    }

    fn hover(&self, is_hovered: bool) {
        let card = self.downgrade();
        let target = adw::CallbackAnimationTarget::new(move |hover| {
            if let Some(card) = card.upgrade() {
                card.imp().hover.set(hover);
                card.queue_draw();
            }
        });
        let rising = adw::TimedAnimation::new(self, self.imp().hover.get(), if is_hovered { 1.0 } else { 0.0 }, LIFT_MS, target);
        rising.set_easing(adw::Easing::EaseOutCubic);
        rising.play();
        *self.imp().rising.borrow_mut() = Some(rising);
    }

    fn type_(&self) -> &'static Type {
        if self.imp().pose.get() == Pose::Stage { &LARGE } else { &SMALL }
    }

    /// How it lies on Home with `width` pixels.
    fn banner(&self, width: i32) -> Banner {
        let words = self.imp().words.borrow();
        let has = |has: fn(&TodayWords) -> bool| words.as_ref().is_some_and(|words| has(words));
        Banner::new(f64::from(width) / ui_scale::current(), has(|words| !words.story.is_empty()), has(|words| words.score > 0))
    }

    /// How its words and what goes on from them share the room beside its cover.
    /// On a stage they have all of it.
    fn shares(&self, width: i32, height: i32, has_more: bool) -> Lying {
        let points = |pixels: i32| f64::from(pixels) / ui_scale::current();
        let start = px(PAD) + self.cover_side(width, height) + px(BESIDE_COVER);
        Lying::new(points(start), points(width - px(PAD)), has_more && self.imp().pose.get() != Pose::Stage)
    }

    /// How tall it is where it lies: as its words ask for, a name on two lines
    /// where its story stands beside them and `lines` of that story under them
    /// where it does not, and never lower than `LYING`.
    fn lying(&self, width: i32, lines: usize) -> i32 {
        let set = &SMALL;
        let score = marks::score_size(self.upcast_ref(), 100, "8 reviews").1;
        let words = EYEBROW.height(self) + set.title.height(self) + set.artist.height(self) + set.reason.height(self) + score;
        let gaps = px(UNDER_EYEBROW) + px(UNDER_TITLE) + px(set.under_artist) + 2 * px(set.under_reason) + px(OVER_BUTTONS);
        let bare = 2 * px(PAD) + words + gaps + px(buttons::HEIGHT);
        let low = (bare + set.title.height(self)).max(px(LYING));
        if width < 0 || self.shares(width, low, true).aside.is_some() {
            return low;
        }
        (bare + lines as i32 * set.story.height(self)).max(px(LYING))
    }

    /// How tall it is when nothing else says so: a stage does. A width below 0
    /// is any width at all.
    pub fn tall(&self, width: i32) -> i32 {
        match self.imp().pose.get() {
            Pose::Lying(lines) => return self.lying(width, lines),
            Pose::Stage => return px(LYING),
            Pose::Low => return px(self.banner(if width < 0 { i32::MAX } else { width }).height),
            Pose::Standing => {}
        }
        let set = self.type_();
        let side = (f64::from(width - 2 * px(PAD)) * 0.54).min(f64::from(px(STANDING_COVER))) as i32;
        let words = set.title_lines * set.title.height(self) + set.artist.height(self) + set.reason.height(self) + 3 * set.story.height(self);
        2 * px(PAD) + EYEBROW.height(self) + side + words + px(buttons::HEIGHT) + px(10.0 + 16.0 + 3.0 + 10.0 + 12.0 + OVER_BUTTONS)
    }

    /// Whether the words stand beside the cover and not under it.
    fn lies(&self, width: i32, height: i32) -> bool {
        match self.imp().pose.get() {
            Pose::Lying(_) | Pose::Low => true,
            Pose::Standing => false,
            Pose::Stage => f64::from(width) >= f64::from(height) * 1.35,
        }
    }

    fn cover_side(&self, width: i32, height: i32) -> i32 {
        let (wide, tall) = (f64::from(width - 2 * px(PAD)), f64::from(height - 2 * px(PAD)));
        let side = match self.imp().pose.get() {
            Pose::Lying(_) => tall.min(wide * 0.42),
            Pose::Stage if self.lies(width, height) => tall.min(wide * 0.5),
            Pose::Stage => (tall * 0.52).min(wide * 0.54),
            Pose::Standing => (wide * 0.54).min(f64::from(px(STANDING_COVER))),
            Pose::Low => f64::from(px(self.banner(width).cover)),
        };
        side.round().max(0.0) as i32
    }

    /// Where the buttons begin, and what they leave free under them.
    fn buttons_from(&self, width: i32, height: i32) -> (i32, i32) {
        if self.imp().pose.get() == Pose::Low {
            let banner = self.banner(width);
            return (px(banner.buttons), px(banner.pad));
        }
        let start = if self.lies(width, height) { self.cover_side(width, height) + px(BESIDE_COVER) } else { 0 };
        (px(PAD) + start, px(PAD))
    }

    fn paint(&self, ink: &Ink) {
        let (words, art) = (self.imp().words.borrow().clone(), self.imp().art.borrow().clone());
        let (Some(words), Some(art)) = (words, art) else { return };
        self.paint_ground(ink, art.album());
        if self.imp().pose.get() == Pose::Low {
            self.paint_low(ink, &words, &art);
        } else if self.lies(self.width(), self.height()) {
            self.paint_lying(ink, &words, &art);
        } else {
            self.paint_standing(ink, &words, &art);
        }
    }

    /// The cover's own colours in a blur, darkened for white words to be read
    /// on them.
    fn paint_ground(&self, ink: &Ink, album: &Album) {
        let rect = graphene::Rect::new(0.0, 0.0, self.width() as f32, self.height() as f32);
        ink.snapshot.push_rounded_clip(&ink.rounded(Frame::new(0, 0, self.width(), self.height()), RADIUS));
        let ground = if album.colour == 0 { gdk::RGBA::new(0.33, 0.33, 0.33, 1.0) } else { art::colour(album.colour) };
        ink.snapshot.append_color(&ground, &rect);
        if let Some(wash) = &*self.imp().wash.borrow() {
            let side = self.width().max(self.height()) as f32 * 1.1;
            let around = graphene::Rect::new((rect.width() - side) / 2.0, (rect.height() - side) / 2.0, side, side);
            ink.snapshot.append_scaled_texture(wash, gsk::ScalingFilter::Linear, &around);
        }
        let (shade, lit) = (self.imp().shade.get(), 1.0 - 0.14 * self.imp().hover.get() as f32);
        let stops = [gsk::ColorStop::new(0.0, BLACK.with_alpha(shade.max(0.3) * lit)), gsk::ColorStop::new(1.0, BLACK.with_alpha(shade.max(0.6) * lit))];
        ink.snapshot.append_linear_gradient(&rect, &graphene::Point::new(0.0, 0.0), &graphene::Point::new(0.0, rect.height()), &stops);
        ink.snapshot.pop();
    }

    fn paint_cover(&self, ink: &Ink, art: &Rc<Art>, x: i32, y: i32, side: i32) {
        art.paint(ink, Frame::square(x, y, side), 12.0, Some(0.4 + 0.6 * self.imp().hover.get()));
    }

    fn paint_lying(&self, ink: &Ink, words: &TodayWords, art: &Rc<Art>) {
        let (width, height) = (self.width(), self.height());
        let side = self.cover_side(width, height);
        self.paint_cover(ink, art, px(PAD), (height - side) / 2, side);
        let shares = self.shares(width, height, !words.story.is_empty() || words.verdicts.len() > 1);
        let pen = |span: Span| Pen { ink, x: px(span.start), y: px(PAD), room: px(span.width) };
        let mut names = pen(shares.words);
        names.eyebrow(UNDER_EYEBROW);
        names.names(self.type_(), words);
        names.glance(self.type_(), words);
        let foot = height - px(PAD);
        match shares.aside {
            Some(aside) => pen(aside).rest(self.type_(), words, foot),
            None => names.rest(self.type_(), words, foot - px(buttons::HEIGHT) - px(OVER_BUTTONS)),
        }
    }

    /// The cover and beside it what is known of the album at a glance; the
    /// words under both.
    fn paint_standing(&self, ink: &Ink, words: &TodayWords, art: &Rc<Art>) {
        let (width, height, set) = (self.width(), self.height(), self.type_());
        let side = self.cover_side(width, height);
        let mut pen = Pen { ink, x: px(PAD), y: px(PAD), room: width - 2 * px(PAD) };
        pen.eyebrow(10.0);
        self.paint_cover(ink, art, pen.x, pen.y, side);
        self.paint_aside(ink, words, (pen.x + side + px(22.0), pen.y), pen.room - side - px(22.0), side);
        pen.y += side + px(16.0);
        pen.names(set, words);
        pen.story(set, words, height - px(PAD) - px(buttons::HEIGHT) - px(OVER_BUTTONS));
    }

    /// The words beside the cover, and as far as there is room how its story
    /// begins and what the critics gave it, which a narrow one says on its
    /// cover.
    fn paint_low(&self, ink: &Ink, words: &TodayWords, art: &Rc<Art>) {
        let banner = self.banner(self.width());
        let (pad, side) = (px(banner.pad), px(banner.cover));
        self.paint_cover(ink, art, pad, pad, side);
        let pen = |span: Span| Pen { ink, x: px(span.start), y: pad, room: px(span.width) };
        match banner.score {
            Some(span) => marks::paint_score(ink, words.score, &words.reviews, (px(span.start), pad), px(span.width), &WHITE, true),
            None => marks::paint_badge(ink, words.score, pad + px(ON_COVER), pad + side - px(ON_COVER) - px(marks::BADGE)),
        }
        if let Some(span) = banner.story {
            pen(span).story(&LOW, words, pad + side);
        }
        let set = if banner.is_flat() { &LOW } else { &LOW_NARROW };
        let foot = pad + side - if banner.is_flat() { px(buttons::HEIGHT + 6.0) } else { 0 };
        let mut pen = pen(banner.words);
        pen.names(set, words);
        if pen.y + set.facts.height(ink.widget) <= foot {
            pen.put(&words.facts, set.facts, 1, 0.72, 0.0);
        }
    }

    /// The score, the critics and the kind of album, as tall as the cover they
    /// stand beside.
    fn paint_aside(&self, ink: &Ink, words: &TodayWords, at: (i32, i32), room: i32, tall: i32) {
        if room <= 0 {
            return;
        }
        let facts = ink::set(ink.widget, &facts(words), self.type_().facts, room, 4);
        let low = facts.pixel_size().1;
        ink.words(&facts, at.0, at.1 + tall - low, room, &WHITE.with_alpha(0.72));
        let (wide, score) = marks::score_size(ink.widget, words.score, &words.reviews);
        marks::paint_score(ink, words.score, &words.reviews, at, wide, &WHITE, false);
        let top = at.1 + if score > 0 { score + px(12.0) } else { 0 };
        let lines = (at.1 + tall - low - px(10.0) - top).max(0) / px(VERDICT);
        marks::paint_verdicts(ink, &words.verdicts, (at.0, top), room, lines as usize, 1);
    }
}

/// "2007 · Art Rock" over "10 songs · 42 min".
fn facts(words: &TodayWords) -> String {
    [&words.facts, &words.length].into_iter().filter(|part| !part.is_empty()).map(|part| ink::unbroken(part)).collect::<Vec<_>>().join("\n")
}

/// Sets one part of the card under the other.
struct Pen<'a, 'b> {
    ink: &'a Ink<'b>,
    x: i32,
    y: i32,
    room: i32,
}

impl Pen<'_, '_> {
    fn put(&mut self, words: &str, font: Font, lines: i32, white: f32, gap: f64) {
        if words.is_empty() {
            return;
        }
        let set = ink::set(self.ink.widget, words, font, self.room, lines);
        self.ink.words(&set, self.x, self.y, self.room, &WHITE.with_alpha(white));
        self.y += set.pixel_size().1 + px(gap);
    }

    fn eyebrow(&mut self, gap: f64) {
        let set = ink::spaced(self.ink.widget, copy::TODAYS_ALBUM, EYEBROW);
        self.ink.plain(&set, self.x, self.y, &WHITE.with_alpha(0.72));
        self.y += set.pixel_size().1 + px(gap);
    }

    /// The title, the artist and why it was picked.
    fn names(&mut self, set: &Type, words: &TodayWords) {
        self.put(&words.title, set.title, set.title_lines, 1.0, UNDER_TITLE);
        self.put(&words.artist, set.artist, 1, 0.86, set.under_artist);
        let (icon, tall) = (px(17.0), set.reason.height(self.ink.widget));
        self.ink.glyph(if words.is_theirs { "flaccy-headphones-symbolic" } else { "flaccy-trending-symbolic" }, self.x, self.y + (tall - icon) / 2, icon, &WHITE);
        let indent = px(24.0);
        let reason = ink::set(self.ink.widget, &words.reason, set.reason, self.room - indent, set.reason_lines);
        self.ink.words(&reason, self.x + indent, self.y, self.room - indent, &WHITE);
        self.y += reason.pixel_size().1 + px(set.under_reason);
    }

    /// The score and beside it what kind of album it is.
    fn glance(&mut self, set: &Type, words: &TodayWords) {
        let (wide, tall) = marks::score_size(self.ink.widget, words.score, &words.reviews);
        let start = if wide > 0 { wide + px(20.0) } else { 0 };
        let facts = ink::set(self.ink.widget, &facts(words), set.facts, self.room - start, 3);
        let low = if words.facts.is_empty() && words.length.is_empty() { 0 } else { facts.pixel_size().1 };
        let high = tall.max(low);
        if high == 0 {
            return;
        }
        marks::paint_score(self.ink, words.score, &words.reviews, (self.x, self.y + (high - tall) / 2), wide, &WHITE, false);
        self.ink.words(&facts, self.x + start, self.y + (high - low) / 2, self.room - start, &WHITE.with_alpha(0.72));
        self.y += high + px(set.under_reason);
    }

    /// How the story begins, and under it the critics in what is left over
    /// `foot`.
    fn rest(&mut self, set: &Type, words: &TodayWords, foot: i32) {
        if self.story(set, words, foot) {
            self.y += px(14.0);
        }
        let lines = (f64::from(foot - self.y) / f64::from(px(VERDICT))).max(0.0) as usize;
        if lines >= 2 {
            marks::paint_verdicts(self.ink, &words.verdicts, (self.x, self.y), self.room, lines, if self.room >= px(420.0) { 2 } else { 1 });
        }
    }

    /// The story in as many whole lines as fit over `foot`. Answers whether
    /// there was one.
    fn story(&mut self, set: &Type, words: &TodayWords, foot: i32) -> bool {
        let Some(story) = ink::poured(self.ink.widget, &words.story, set.story, self.room, foot - self.y) else { return false };
        self.ink.words(&story, self.x, self.y, self.room, &WHITE.with_alpha(0.8));
        self.y += story.pixel_size().1;
        true
    }
}
