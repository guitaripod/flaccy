use crate::ui::stage_layout::{
    self, Anchor, Arrangement, LyricsStyle, Placement, Rect, Scrim, Side, StageInput,
};
use adw::prelude::*;
use gtk::gdk;
use gtk::glib;
use gtk::graphene;
use gtk::gsk;
use gtk::subclass::prelude::*;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

/// How long the picture takes to move when a column comes or goes, or the
/// cover opens out into the video.
const TRANSITION_MS: u32 = 340;
/// How far the status pill sits below the top of the picture or the header.
const STATUS_GAP: f64 = 14.0;
/// The width a cover's title is measured at, so a long title reserves its
/// second line however wide the cover ends up.
const TITLE_MEASURE_WIDTH: f64 = 240.0;
/// How far a panel slides in from its edge as it appears, and out to it as it goes.
const PANEL_SLIDE: f64 = 56.0;
/// How much of a panel's own width it still travels once fingers have let go of it on its way out.
const FLUNG_SHARE: f64 = 0.55;
/// How far along its way out a pulled panel, or a pulled cover, has faded.
const PANEL_FADES: f64 = 0.7;
const SONG_FADES: f64 = 0.75;
/// The shade under a column over the picture, darkest at its outer edge.
const SCRIM_STOPS: [(f32, f32); 3] = [(0.0, 0.86), (0.55, 0.68), (1.0, 0.0)];

/// What fingers have hold of: a panel on its way off the stage, or the cover and its title on their way to another song.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Pulled {
    Lyrics,
    Queue,
    Song,
}

/// What is pulled and how far it lies from its place, positive to the right.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pull {
    what: Pulled,
    by: f64,
}

/// Where a panel stands and how much of it is there, from nothing to all of it.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Standing {
    rect: Option<Rect>,
    presence: f64,
}

/// Told after a layout pass that changed where things go.
type ArrangedListener = Rc<dyn Fn(&Arrangement)>;

/// What the stage holds, bottom to top.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Layer {
    Ambient,
    Poster,
    Video,
    Status,
    Lyrics,
    Card,
    Queue,
}

const LAYERS: [Layer; 7] = [
    Layer::Ambient,
    Layer::Poster,
    Layer::Video,
    Layer::Status,
    Layer::Lyrics,
    Layer::Card,
    Layer::Queue,
];

mod imp {
    use super::*;

    #[derive(Default)]
    pub struct VideoStage {
        pub slots: RefCell<[Option<gtk::Widget>; 7]>,
        pub input: Cell<StageInput>,
        pub shown: Cell<Option<Arrangement>>,
        pub from: Cell<Option<Arrangement>>,
        pub progress: Cell<f64>,
        pub animation: RefCell<Option<adw::TimedAnimation>>,
        pub reported: Cell<Option<Arrangement>>,
        pub report_queued: Cell<bool>,
        pub on_arranged: RefCell<Option<ArrangedListener>>,
        pub scrim_alpha: Cell<f64>,
        pub pull: Cell<Option<super::Pull>>,
        /// The lyrics and the side panel as they are drawn, and as they were when the glide under way began.
        pub panels: Cell<[super::Standing; 2]>,
        pub panels_before: Cell<[super::Standing; 2]>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for VideoStage {
        const NAME: &'static str = "FlaccyVideoStage";
        type Type = super::VideoStage;
        type ParentType = gtk::Widget;
    }

    impl ObjectImpl for VideoStage {
        fn constructed(&self) {
            self.parent_constructed();
            self.progress.set(1.0);
            let obj = self.obj();
            obj.set_overflow(gtk::Overflow::Hidden);
            obj.set_hexpand(true);
            obj.set_vexpand(true);
            obj.add_css_class("np-video-stage");
        }

        fn dispose(&self) {
            for slot in self.slots.borrow_mut().iter_mut() {
                if let Some(child) = slot.take() {
                    child.unparent();
                }
            }
        }
    }

    impl WidgetImpl for VideoStage {
        fn measure(&self, _orientation: gtk::Orientation, _for_size: i32) -> (i32, i32, i32, i32) {
            (0, 0, -1, -1)
        }

        fn size_allocate(&self, width: i32, height: i32, _baseline: i32) {
            self.obj().arrange_children(width as f64, height as f64);
        }

        fn snapshot(&self, snapshot: &gtk::Snapshot) {
            let obj = self.obj();
            let slots = self.slots.borrow();
            for (layer, child) in LAYERS.iter().zip(slots.iter()) {
                if *layer == Layer::Lyrics {
                    if let Some(scrim) = self.shown.get().and_then(|shown| shown.scrim) {
                        draw_scrim(snapshot, scrim, self.scrim_alpha.get());
                    }
                }
                if let Some(child) = child {
                    obj.snapshot_child(child, snapshot);
                }
            }
        }
    }

    fn draw_scrim(snapshot: &gtk::Snapshot, scrim: Scrim, alpha: f64) {
        if alpha <= 0.0 || scrim.rect.width <= 0.0 {
            return;
        }
        let rect = scrim.rect;
        let bounds = graphene::Rect::new(
            rect.x as f32,
            rect.y as f32,
            rect.width as f32,
            rect.height as f32,
        );
        let (from, to) = match scrim.side {
            Side::Left => (rect.x, rect.right()),
            Side::Right => (rect.right(), rect.x),
        };
        let stops: Vec<gsk::ColorStop> = SCRIM_STOPS
            .iter()
            .map(|(offset, shade)| {
                gsk::ColorStop::new(*offset, gdk::RGBA::new(0.0, 0.0, 0.0, shade * alpha as f32))
            })
            .collect();
        snapshot.append_linear_gradient(
            &bounds,
            &graphene::Point::new(from as f32, 0.0),
            &graphene::Point::new(to as f32, 0.0),
            &stops,
        );
    }
}

glib::wrapper! {
    /// Now Playing: the music video as large as the window allows and the
    /// glow it casts around it, or the cover with its title under it while
    /// there is no video, and the lyrics, Up Next or Comments and title card
    /// laid beside, under or over it as `stage_layout` decides. Columns coming
    /// and going and the cover opening out into the video move the picture
    /// with a short glide and fade; a resize just lays everything out again.
    pub struct VideoStage(ObjectSubclass<imp::VideoStage>)
        @extends gtk::Widget,
        @implements gtk::Accessible, gtk::Buildable, gtk::ConstraintTarget;
}

impl Default for VideoStage {
    fn default() -> Self {
        glib::Object::new()
    }
}

impl VideoStage {
    /// Puts `child` in `layer`, replacing whatever was there.
    pub fn set_layer(&self, layer: Layer, child: Option<&impl IsA<gtk::Widget>>) {
        let index = layer_index(layer);
        let imp = self.imp();
        if let Some(old) = imp.slots.borrow_mut()[index].take() {
            old.unparent();
        }
        if let Some(child) = child {
            let child = child.as_ref();
            let above = imp.slots.borrow()[index + 1..]
                .iter()
                .flatten()
                .next()
                .cloned();
            match above {
                Some(above) => child.insert_before(self, Some(&above)),
                None => child.set_parent(self),
            }
            imp.slots.borrow_mut()[index] = Some(child.clone());
        }
        self.queue_allocate();
    }

    pub fn layer(&self, layer: Layer) -> Option<gtk::Widget> {
        self.imp().slots.borrow()[layer_index(layer)].clone()
    }

    pub fn set_lyrics(&self, lyrics: Option<LyricsStyle>) {
        self.change(|input| input.lyrics = lyrics);
    }

    pub fn set_queue(&self, queue: bool) {
        self.change(|input| input.queue = queue);
    }

    pub fn set_lyrics_side(&self, side: Side) {
        self.change(|input| input.lyrics_side = side);
    }

    /// What the picture is: the video, at its shape once any bars are
    /// cropped away, or the cover, framed square with its title under it.
    /// The stage glides from one to the other, fading the cover out as the
    /// video opens up out of it.
    pub fn set_picture(&self, framed: bool, aspect: f64) {
        self.change(|input| {
            input.framed = framed;
            input.aspect = aspect;
        });
    }

    pub fn set_insets(&self, top: f64, bottom: f64) {
        let mut input = self.imp().input.get();
        if input.top_inset == top && input.bottom_inset == bottom {
            return;
        }
        input.top_inset = top;
        input.bottom_inset = bottom;
        self.imp().input.set(input);
        self.queue_allocate();
    }

    /// How far the header and the dock reach while they show: the side
    /// panels keep clear of that much even while they rest, so nothing moves
    /// under the pointer as they come and go.
    pub fn set_chrome_insets(&self, top: f64, bottom: f64) {
        let mut input = self.imp().input.get();
        if input.chrome_top == top && input.chrome_bottom == bottom {
            return;
        }
        input.chrome_top = top;
        input.chrome_bottom = bottom;
        self.imp().input.set(input);
        self.queue_allocate();
    }

    pub fn chrome_insets(&self) -> (f64, f64) {
        let input = self.imp().input.get();
        (input.chrome_top, input.chrome_bottom)
    }

    pub fn set_zoom(&self, zoom: f64) {
        let mut input = self.imp().input.get();
        if input.zoom == zoom {
            return;
        }
        input.zoom = zoom;
        self.imp().input.set(input);
        self.queue_allocate();
    }

    /// Draws `what` as far from its place as the fingers that hold it have carried it, fading as it goes.
    pub fn pull(&self, what: Pulled, by: f64) {
        self.imp().pull.set(Some(Pull { what, by }));
        self.queue_allocate();
    }

    /// Everything is back in its place.
    pub fn let_go(&self) {
        if self.imp().pull.take().is_some() {
            self.queue_allocate();
        }
    }

    /// How far `what` lies from its place.
    pub fn pulled(&self, what: Pulled) -> f64 {
        self.imp().pull.get().filter(|pull| pull.what == what).map_or(0.0, |pull| pull.by)
    }

    /// How far the cover travels on its way to another song.
    pub fn song_travel(&self) -> f64 {
        self.arrangement().map_or(200.0, |shown| (shown.video.width * 0.8).max(200.0))
    }

    /// Which way a panel leaves the stage: -1 to the left and 1 to the right.
    pub fn way_out(&self, what: Pulled) -> f64 {
        match (what, self.imp().input.get().lyrics_side) {
            (Pulled::Lyrics, Side::Left) | (Pulled::Queue, Side::Right) => -1.0,
            _ => 1.0,
        }
    }

    /// What two fingers at this point of the stage would carry sideways. A panel answers for the room between it and its
    /// edge of the stage too.
    pub fn under(&self, x: f64, y: f64) -> Option<Pulled> {
        let shown = self.arrangement()?;
        let high = |rect: Rect| y >= rect.y && y < rect.bottom();
        let panel = |what: Pulled, rect: Rect| {
            high(rect) && if self.way_out(what) > 0.0 { x >= rect.x } else { x < rect.right() }
        };
        if shown.queue.is_some_and(|(rect, _)| panel(Pulled::Queue, rect)) {
            return Some(Pulled::Queue);
        }
        let column = shown.lyrics.filter(|(placement, _)| *placement != Placement::Captions);
        if column.is_some_and(|(_, rect)| panel(Pulled::Lyrics, rect)) {
            return Some(Pulled::Lyrics);
        }
        let cover = shown.video;
        (shown.framed && !shown.covered && high(cover) && x >= cover.x && x < cover.right()).then_some(Pulled::Song)
    }

    /// Lays the panels out where they would open, without showing them, so that the first time each does costs no frame.
    pub fn warm(&self) {
        let imp = self.imp();
        let mut input = imp.input.get();
        let (lyrics, queue) = (input.lyrics.is_none(), !input.queue);
        input.width = self.width() as f64;
        input.height = self.height() as f64;
        input.title_height = self.title_height(input.zoom);
        input.lyrics = input.lyrics.or((lyrics && input.framed).then_some(LyricsStyle::Auto));
        input.queue |= queue;
        let there = stage_layout::arrange(input);
        for (layer, rect, wanted) in [
            (Layer::Lyrics, there.lyrics.map(|(_, rect)| rect), lyrics),
            (Layer::Queue, there.queue.map(|(rect, _)| rect), queue),
        ] {
            if let (Some(child), Some(rect), true) = (self.layer(layer), rect, wanted) {
                child.set_child_visible(true);
                child.measure(gtk::Orientation::Horizontal, -1);
                child.measure(gtk::Orientation::Vertical, rect.width as i32);
                child.size_allocate(&allocation(rect), -1);
                child.set_child_visible(false);
            }
        }
    }

    /// Runs `f` after a layout pass whenever where things go changed in a way
    /// the lyrics or the picture's frame have to follow; never from inside
    /// the layout pass itself.
    pub fn connect_arranged(&self, f: impl Fn(&Arrangement) + 'static) {
        *self.imp().on_arranged.borrow_mut() = Some(Rc::new(f));
    }

    /// Hands the arrangement over again after the next layout pass, for a
    /// follower that was away: the panels coming back onto the stage.
    pub fn rearrange(&self) {
        self.imp().reported.set(None);
        self.queue_allocate();
    }

    /// Where things went in the last layout pass, transition included.
    pub fn arrangement(&self) -> Option<Arrangement> {
        self.imp().shown.get()
    }

    /// Changes the input and glides from what is on screen to the new
    /// arrangement.
    fn change(&self, edit: impl FnOnce(&mut StageInput)) {
        let imp = self.imp();
        let mut input = imp.input.get();
        let before = input;
        edit(&mut input);
        if input == before {
            return;
        }
        imp.input.set(input);
        if self.is_mapped() && imp.shown.get().is_some() {
            self.start_transition();
        }
        self.queue_allocate();
    }

    /// How long the glide from one arrangement to another takes.
    pub fn transition() -> std::time::Duration {
        std::time::Duration::from_millis(u64::from(TRANSITION_MS))
    }

    fn start_transition(&self) {
        let imp = self.imp();
        if let Some(animation) = imp.animation.borrow_mut().take() {
            animation.skip();
        }
        imp.from.set(imp.shown.get());
        imp.panels_before.set(imp.panels.get());
        imp.progress.set(0.0);
        let weak = self.downgrade();
        let target = adw::CallbackAnimationTarget::new(move |value| {
            if let Some(stage) = weak.upgrade() {
                stage.imp().progress.set(value);
                stage.queue_allocate();
            }
        });
        let animation = adw::TimedAnimation::new(self, 0.0, 1.0, TRANSITION_MS, target);
        animation.set_easing(adw::Easing::EaseOutCubic);
        *imp.animation.borrow_mut() = Some(animation.clone());
        animation.play();
    }

    fn arrange_children(&self, width: f64, height: f64) {
        let imp = self.imp();
        let mut input = imp.input.get();
        input.width = width;
        input.height = height;
        input.title_height = self.title_height(input.zoom);
        let target = stage_layout::arrange(input);
        let t = imp.progress.get().clamp(0.0, 1.0);
        let from = if t < 1.0 { imp.from.get() } else { None };
        let video = match from {
            Some(from) => from.video.lerp(target.video, t),
            None => target.video,
        };
        let weight = |holds: fn(&Arrangement) -> bool| {
            let to = f64::from(holds(&target));
            from.map_or(to, |from| f64::from(holds(&from)) * (1.0 - t) + to * t)
        };
        let no_video = weight(|arrangement| arrangement.framed);
        let cover = weight(|arrangement| arrangement.framed && !arrangement.covered);
        let stage = Rect::new(0.0, 0.0, width, height);
        let visible = video.intersection(stage);

        self.place(Layer::Ambient, stage, 1.0 - no_video);
        let song = self.pulled(Pulled::Song);
        let song_shows = 1.0 - SONG_FADES * (song.abs() / self.song_travel()).min(1.0);
        self.place(Layer::Poster, shifted(video, song), cover * song_shows);
        self.place(Layer::Video, video, 1.0 - no_video);
        self.place_status(visible, &input);

        let changed = |kind: fn(&Arrangement) -> Option<(bool, bool)>| {
            from.is_some_and(|from| matches!((kind(&from), kind(&target)), (Some(was), Some(is)) if was != is))
        };
        let lyrics_opacity = self.place_panel(
            Pulled::Lyrics,
            target.lyrics.map(|(_, rect)| rect),
            changed(|arrangement| {
                arrangement
                    .placement()
                    .map(|placement| (placement == Placement::Captions, placement == Placement::Below))
            }),
            t,
            input.zoom,
        );
        let scrim = match (from.and_then(|from| from.scrim), target.scrim) {
            (_, Some(_)) => lyrics_opacity,
            (Some(_), None) => 1.0 - t,
            (None, None) => 0.0,
        };
        imp.scrim_alpha.set(scrim);
        self.place_panel(
            Pulled::Queue,
            target.queue.map(|(rect, _)| rect),
            changed(|arrangement| arrangement.queue.map(|(_, floating)| (floating, arrangement.covered))),
            t,
            input.zoom,
        );
        let card = match (from.and_then(|from| from.card), target.card) {
            (Some(was), Some(to)) if was.centered && to.centered => Some(Anchor {
                x: was.x + (to.x - was.x) * t,
                y: was.y + (to.y - was.y) * t,
                ..to
            }),
            (_, to) => to,
        };
        self.place_card(card.map(|card| Anchor { x: card.x + song, ..card }), song_shows);

        let shown = Arrangement {
            video,
            scrim: target.scrim.or(from.and_then(|from| from.scrim)),
            ..target
        };
        imp.shown.set(Some(shown));
        if t >= 1.0 && imp.from.take().is_some() {
            let gone = imp.pull.get().is_some_and(|pull| match pull.what {
                Pulled::Lyrics => target.lyrics.is_none(),
                Pulled::Queue => target.queue.is_none(),
                Pulled::Song => false,
            });
            if gone {
                imp.pull.set(None);
            }
        }
        self.report(target);
    }

    fn place(&self, layer: Layer, rect: Rect, opacity: f64) {
        let Some(child) = self.layer(layer) else {
            return;
        };
        if !child.is_visible() {
            return;
        }
        if opacity <= 0.0 || rect.width < 1.0 || rect.height < 1.0 {
            child.set_child_visible(false);
            return;
        }
        child.set_child_visible(true);
        child.set_opacity(opacity);
        child.measure(gtk::Orientation::Horizontal, -1);
        child.measure(gtk::Orientation::Vertical, -1);
        child.size_allocate(&allocation(rect), -1);
    }

    /// The status pill at its natural size, centred across the top of the
    /// picture and clear of the header.
    fn place_status(&self, area: Rect, input: &StageInput) {
        let Some(child) = self.layer(Layer::Status) else {
            return;
        };
        if !child.is_visible() {
            return;
        }
        let gap = STATUS_GAP * input.zoom;
        let limit = (area.width - 2.0 * gap).max(1.0) as i32;
        let (minimum, natural, _, _) = child.measure(gtk::Orientation::Horizontal, -1);
        let width = natural.min(limit).max(minimum).max(1);
        let (_, height, _, _) = child.measure(gtk::Orientation::Vertical, width);
        let rect = Rect::new(
            area.x + (area.width - width as f64) / 2.0,
            area.y.max(input.top_inset) + gap,
            width as f64,
            height as f64,
        );
        child.size_allocate(&allocation(rect), -1);
    }

    /// How tall the title under a cover is, measured on the card itself
    /// rather than on whatever reveals it, which measures nothing while it
    /// is folded away.
    fn title_height(&self, zoom: f64) -> f64 {
        let Some(card) = self.layer(Layer::Card) else {
            return 0.0;
        };
        let body = match card.downcast_ref::<gtk::Revealer>() {
            Some(revealer) => revealer.child(),
            None => Some(card),
        };
        let Some(body) = body else { return 0.0 };
        let width = (TITLE_MEASURE_WIDTH * zoom).round() as i32;
        let (_, natural, _, _) = body.measure(gtk::Orientation::Vertical, width);
        natural as f64
    }

    /// Places a panel that may be appearing, staying or going: it keeps its
    /// target size from the first frame, so its text is wrapped once rather
    /// than on every frame of the glide. It fades and slides in from its side
    /// of the stage or out to it, on from however much of it was there and from
    /// where fingers have pulled it, and one that `changed` what it is comes in
    /// anew. Returns the opacity it was given.
    fn place_panel(&self, what: Pulled, to: Option<Rect>, changed: bool, t: f64, zoom: f64) -> f64 {
        let imp = self.imp();
        let (index, layer) = match what {
            Pulled::Lyrics => (0, Layer::Lyrics),
            _ => (1, Layer::Queue),
        };
        let Some(child) = self.layer(layer) else {
            return 0.0;
        };
        let before = if t < 1.0 { imp.panels_before.get()[index] } else { Standing::default() };
        let was = before.rect.filter(|_| !(changed && to.is_some()));
        let start = if was.is_some() { before.presence } else { 0.0 };
        let presence = start + (f64::from(to.is_some()) - start) * t;
        let way = self.way_out(what);
        let rect = match (to, was) {
            (Some(to), Some(was)) => Some(along_its_side(was, to, way, t)),
            (Some(to), None) => Some(to),
            (None, was) => was.filter(|_| presence > 0.0),
        };
        let mut panels = imp.panels.get();
        panels[index] = Standing { rect, presence };
        imp.panels.set(panels);
        let Some(rect) = rect else {
            child.set_child_visible(false);
            return 0.0;
        };
        let pulled = self.pulled(what);
        let rest = match to {
            None if pulled != 0.0 => way * rect.width * FLUNG_SHARE * t,
            _ => way * PANEL_SLIDE * zoom * (1.0 - presence),
        };
        let opacity = presence * (1.0 - PANEL_FADES * (pulled * way / rect.width).clamp(0.0, 1.0));
        child.set_child_visible(true);
        child.set_opacity(opacity);
        child.measure(gtk::Orientation::Horizontal, -1);
        child.measure(gtk::Orientation::Vertical, rect.width as i32);
        child.size_allocate(&allocation(shifted(rect, pulled + rest)), -1);
        opacity
    }

    fn place_card(&self, anchor: Option<Anchor>, opacity: f64) {
        let Some(child) = self.layer(Layer::Card) else {
            return;
        };
        let Some(anchor) = anchor else {
            child.set_child_visible(false);
            return;
        };
        child.set_child_visible(true);
        child.set_opacity(opacity);
        let limit = anchor.max_width.max(1.0) as i32;
        let (minimum, natural, _, _) = child.measure(gtk::Orientation::Horizontal, -1);
        let width = if anchor.centered {
            limit.max(minimum)
        } else {
            natural.min(limit).max(minimum).max(1)
        };
        let (_, height, _, _) = child.measure(gtk::Orientation::Vertical, width);
        let x = if anchor.centered {
            anchor.x - width as f64 / 2.0
        } else if anchor.align_right {
            anchor.x - width as f64
        } else {
            anchor.x
        };
        let y = if anchor.from_top {
            anchor.y
        } else {
            anchor.y - height as f64
        };
        child.size_allocate(
            &allocation(Rect::new(x, y, width as f64, height as f64)),
            -1,
        );
    }

    /// Hands the arrangement to whoever follows it, once it settles into
    /// something new, from an idle callback so nothing it changes lands inside
    /// this layout pass.
    fn report(&self, target: Arrangement) {
        let imp = self.imp();
        let changed = imp.reported.get().is_none_or(|reported| {
            reported.placement() != target.placement()
                || reported.floating != target.floating
                || reported.framed != target.framed
                || captions_moved(&reported, &target)
                || panels_moved(&reported, &target)
        });
        if !changed || imp.report_queued.replace(true) {
            return;
        }
        let weak = self.downgrade();
        glib::idle_add_local_once(move || {
            let Some(stage) = weak.upgrade() else { return };
            let imp = stage.imp();
            imp.report_queued.set(false);
            let mut input = imp.input.get();
            input.width = stage.width() as f64;
            input.height = stage.height() as f64;
            let target = stage_layout::arrange(input);
            imp.reported.set(Some(target));
            let callback = imp.on_arranged.borrow().clone();
            if let Some(callback) = callback {
                callback(&target);
            }
        });
    }
}

fn captions_moved(before: &Arrangement, after: &Arrangement) -> bool {
    match (before.captions, after.captions) {
        (Some(a), Some(b)) => {
            (a.scale - b.scale).abs() > 0.01
                || (a.margin - b.margin).abs() > 0.5
                || (a.band.width - b.band.width).abs() > 0.5
        }
        (a, b) => a.is_some() != b.is_some(),
    }
}

/// A panel on its way from one place to another at its new size, its outer edge gliding there.
fn along_its_side(was: Rect, to: Rect, way: f64, t: f64) -> Rect {
    let left = if way > 0.0 {
        was.right() + (to.right() - was.right()) * t - to.width
    } else {
        was.x + (to.x - was.x) * t
    };
    Rect { x: left, ..to }
}

/// Whether a panel stands somewhere else from top to foot, which is what the header and the dock reach over.
fn panels_moved(before: &Arrangement, after: &Arrangement) -> bool {
    let heights = |arrangement: &Arrangement| {
        [arrangement.lyrics.map(|(_, rect)| rect), arrangement.queue.map(|(rect, _)| rect)]
            .map(|rect| rect.map(|rect| (rect.y.round() as i32, rect.bottom().round() as i32)))
    };
    heights(before) != heights(after)
}

fn shifted(rect: Rect, by: f64) -> Rect {
    Rect {
        x: rect.x + by,
        ..rect
    }
}

fn layer_index(layer: Layer) -> usize {
    LAYERS
        .iter()
        .position(|candidate| *candidate == layer)
        .unwrap_or(0)
}

fn allocation(rect: Rect) -> gtk::Allocation {
    let x = rect.x.round();
    let y = rect.y.round();
    gtk::Allocation::new(
        x as i32,
        y as i32,
        ((rect.right().round() - x) as i32).max(1),
        ((rect.bottom().round() - y) as i32).max(1),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_panel_that_stays_glides_by_its_outer_edge() {
        let (was, to) = (Rect::new(700.0, 40.0, 300.0, 800.0), Rect::new(560.0, 40.0, 400.0, 800.0));
        assert_eq!(along_its_side(was, to, 1.0, 0.0).right(), was.right());
        assert_eq!(along_its_side(was, to, 1.0, 1.0), to);
        assert_eq!(along_its_side(was, to, -1.0, 0.5).x, 630.0);
    }
}
