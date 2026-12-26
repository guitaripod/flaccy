use flaccy_shared::player_stage;

/// The aspect a picture is assumed to have before its first frame says
/// otherwise.
pub const DEFAULT_ASPECT: f64 = 16.0 / 9.0;

/// The lyrics column's share of the stage width, and the narrowest and widest
/// it gets, in logical pixels at 100 % zoom.
const COLUMN_SHARE: f64 = 0.34;
const COLUMN_MIN: f64 = 320.0;
const COLUMN_MAX: f64 = 560.0;
/// The same for Up Next.
const QUEUE_SHARE: f64 = 0.28;
const QUEUE_MIN: f64 = 300.0;
const QUEUE_MAX: f64 = 420.0;
/// The same beside a cover with no lyrics open, which leaves more room than either would fill.
const LONE_LIST_SHARE: f64 = 0.38;
const LONE_LIST_MAX: f64 = 560.0;
/// The least share of the height between the header and the dock that lyrics under a cover get.
const BELOW_COVER_SHARE: f64 = 0.5;
/// Neither column may take more than this share of the stage.
const COLUMN_CEILING: f64 = 0.6;
/// The least height lyrics under the picture are given, and the widest that
/// column is set.
const BELOW_MIN: f64 = 240.0;
const BELOW_MAX_WIDTH: f64 = 760.0;
/// Room around a picture that shares the stage with a column, and between the
/// two.
const MARGIN: f64 = 24.0;
const GUTTER: f64 = 28.0;
/// A column only moves beside or under the picture when the picture keeps at
/// least this share of the area it has on its own; otherwise it lies over it.
const KEEP_SHARE: f64 = 0.85;
/// The same for the cover, which is there to be recognised rather than
/// watched, so it gives way to the columns far sooner.
const COVER_KEEP_SHARE: f64 = 0.3;
/// The least a cover is drawn beside or above a panel. It is also the least
/// place a cover takes beside a column, so that the title under it, which may
/// be wider than the cover, reaches half into the gutter and no further.
const COVER_LEAST: f64 = COVER_TITLE_MIN - GUTTER;
/// The narrowest the lyrics stand beside a cover; with less than that they take its place.
const LYRICS_COLUMN_LEAST: f64 = 280.0;
/// The least height lyrics are given under a title that has lost its cover;
/// below it they take the title's place too.
const LYRICS_LEAST: f64 = 160.0;
/// The widest the cover is drawn, in logical pixels at 100 % zoom: past this
/// a cover only shows its pixels, and the stage reads as empty around it.
pub const COVER_MAX: f64 = 600.0;
/// The space between the cover and the title under it.
const COVER_TITLE_GAP: f64 = 22.0;
/// The narrowest a title under the cover is set.
const COVER_TITLE_MIN: f64 = 220.0;
/// The picture fills the stage edge to edge, the background everything else
/// floats on, unless that crops more than this share of it: a widescreen or
/// 4:3 video fills any desktop window from 4:3 to 21:9, and only a window far
/// off the picture's shape — a portrait one, a 32:9 one — frames it instead
/// and sets the columns beside or under it.
const FILL_CROP: f64 = 0.4;
/// Automatic lyrics turn into captions once a column would cover more than
/// this share of the picture's width.
const CAPTIONS_WHEN_COVERING: f64 = 0.42;
/// How far the shade under a column reaches past the column itself.
const SCRIM_REACH: f64 = 1.55;
/// The captions band: its share of the picture height, its least height, how
/// far above the picture's foot the text sits, and the picture height their
/// scale is measured against.
const CAPTION_BAND: f64 = 0.45;
const CAPTION_BAND_MIN: f64 = 160.0;
const CAPTION_LIFT: f64 = 0.06;
const CAPTION_REFERENCE_HEIGHT: f64 = 620.0;
const CAPTION_BASE_SCALE: f64 = 1.4;
/// The title card's inset from the picture's corner and its lift off the
/// dock or the picture's foot.
const CARD_INSET: f64 = 24.0;
const CARD_LIFT: f64 = 20.0;
/// The narrowest picture that still gets a title card, and the share of the
/// picture's width the card may take.
const CARD_MIN_WIDTH: f64 = 280.0;
const CARD_SHARE: f64 = 0.6;
/// The gap between a floating Up Next sheet and the stage edge and chrome.
const SHEET_GAP: f64 = 12.0;

/// A rectangle in the stage's coordinates, in logical pixels.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    pub const fn new(x: f64, y: f64, width: f64, height: f64) -> Self {
        Self {
            x,
            y,
            width,
            height,
        }
    }

    pub fn right(self) -> f64 {
        self.x + self.width
    }

    pub fn bottom(self) -> f64 {
        self.y + self.height
    }

    pub fn area(self) -> f64 {
        self.width.max(0.0) * self.height.max(0.0)
    }

    pub fn intersection(self, other: Rect) -> Rect {
        let x = self.x.max(other.x);
        let y = self.y.max(other.y);
        let right = self.right().min(other.right());
        let bottom = self.bottom().min(other.bottom());
        Rect::new(x, y, (right - x).max(0.0), (bottom - y).max(0.0))
    }

    pub fn lerp(self, to: Rect, t: f64) -> Rect {
        let mix = |a: f64, b: f64| a + (b - a) * t;
        Rect::new(
            mix(self.x, to.x),
            mix(self.y, to.y),
            mix(self.width, to.width),
            mix(self.height, to.height),
        )
    }

    /// The largest rectangle of `aspect` that fits inside this one, centred.
    pub fn fit(self, aspect: f64) -> Rect {
        let (width, height) = if self.width / self.height > aspect {
            (self.height * aspect, self.height)
        } else {
            (self.width, self.width / aspect)
        };
        Rect::new(
            self.x + (self.width - width) / 2.0,
            self.y + (self.height - height) / 2.0,
            width,
            height,
        )
    }

    /// The smallest rectangle of `aspect` that covers this one, centred.
    pub fn cover(self, aspect: f64) -> Rect {
        let (width, height) = if self.width / self.height > aspect {
            (self.width, self.width / aspect)
        } else {
            (self.height * aspect, self.height)
        };
        Rect::new(
            self.x + (self.width - width) / 2.0,
            self.y + (self.height - height) / 2.0,
            width,
            height,
        )
    }
}

/// Which side of the stage the lyrics column keeps to; Up Next takes the
/// other.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Side {
    Left,
    Right,
}

/// How lyrics are shown over a music video, as chosen in its options.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LyricsStyle {
    /// A column beside, under or over the picture, and captions once a column
    /// would hide too much of it.
    Auto,
    Column,
    Captions,
}

impl LyricsStyle {
    pub const ALL: [LyricsStyle; 3] = [
        LyricsStyle::Auto,
        LyricsStyle::Column,
        LyricsStyle::Captions,
    ];

    pub fn id(self) -> &'static str {
        match self {
            LyricsStyle::Auto => "auto",
            LyricsStyle::Column => "column",
            LyricsStyle::Captions => "captions",
        }
    }

    pub fn from_id(id: &str) -> Self {
        Self::ALL
            .into_iter()
            .find(|style| style.id() == id)
            .unwrap_or(LyricsStyle::Auto)
    }

    pub fn label(self) -> &'static str {
        match self {
            LyricsStyle::Auto => "Auto",
            LyricsStyle::Column => "Column",
            LyricsStyle::Captions => "Captions",
        }
    }
}

/// Where the lyrics ended up.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Placement {
    Beside,
    Below,
    Over,
    Captions,
}

/// Everything the arrangement depends on.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct StageInput {
    pub width: f64,
    pub height: f64,
    /// The picture's aspect once any bars burnt into it are cropped away.
    pub aspect: f64,
    /// `None` while the lyrics are switched off.
    pub lyrics: Option<LyricsStyle>,
    pub queue: bool,
    pub lyrics_side: Side,
    /// The interface zoom, which every minimum and margin scales with.
    pub zoom: f64,
    /// How far the header and the transport dock reach into the stage.
    pub top_inset: f64,
    pub bottom_inset: f64,
    /// How far they reach while they show, which panels beside or over the
    /// picture keep clear of even while the chrome rests.
    pub chrome_top: f64,
    pub chrome_bottom: f64,
    /// The picture is the album cover, because the song has no music video
    /// or its first frame has not arrived: a square kept clear of the header
    /// and the dock with its title under it, which the columns stand beside
    /// rather than over whenever they can.
    pub framed: bool,
    /// How tall the title under a framed cover is.
    pub title_height: f64,
}

impl StageInput {
    /// Around a cover everything keeps clear of the header and the dock whether they show or rest, so nothing moves as
    /// they come and go.
    fn keeping_clear_of_resting_chrome(self) -> Self {
        Self {
            top_inset: self.top_inset.max(self.chrome_top),
            bottom_inset: self.bottom_inset.max(self.chrome_bottom),
            ..self
        }
    }
}

impl Default for StageInput {
    fn default() -> Self {
        Self {
            width: 0.0,
            height: 0.0,
            aspect: DEFAULT_ASPECT,
            lyrics: None,
            queue: false,
            lyrics_side: Side::Left,
            zoom: 1.0,
            top_inset: 0.0,
            bottom_inset: 0.0,
            chrome_top: 0.0,
            chrome_bottom: 0.0,
            framed: false,
            title_height: 0.0,
        }
    }
}

/// The captions band across the foot of the picture: where it lies, how far
/// above its foot the text sits, and how much larger than the lyrics font the
/// text is set.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Captions {
    pub band: Rect,
    pub margin: f64,
    pub scale: f64,
}

/// Where the title card is pinned: a corner point, which way the card grows
/// from it, whether it hangs down from it or stands up on it, and how wide
/// it may grow. A centred card is centred on `x`.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Anchor {
    pub x: f64,
    pub y: f64,
    pub align_right: bool,
    pub centered: bool,
    pub from_top: bool,
    pub max_width: f64,
}

/// The shade laid under a column that lies over the picture, darkest on
/// `side`.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Scrim {
    pub rect: Rect,
    pub side: Side,
}

/// Where everything on the stage goes.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Arrangement {
    /// Where the picture is drawn. A picture filling the stage overhangs it
    /// and is clipped.
    pub video: Rect,
    /// The picture is the album cover (`StageInput::framed`).
    pub framed: bool,
    /// Whether the picture stands clear of every stage edge, so it is drawn
    /// as a framed screen with rounded corners.
    pub floating: bool,
    pub lyrics: Option<(Placement, Rect)>,
    pub captions: Option<Captions>,
    pub scrim: Option<Scrim>,
    /// Up Next and whether it floats over the stage as a sheet rather than
    /// standing beside the picture.
    pub queue: Option<(Rect, bool)>,
    pub card: Option<Anchor>,
    /// The panels stand in the cover's place, so it is not drawn.
    pub covered: bool,
}

impl Arrangement {
    pub fn placement(&self) -> Option<Placement> {
        self.lyrics.map(|(placement, _)| placement)
    }

    /// The part of the picture inside the stage.
    pub fn visible_video(&self, width: f64, height: f64) -> Rect {
        self.video.intersection(Rect::new(0.0, 0.0, width, height))
    }
}

/// Lays the stage out so the picture is as large as the window allows: a
/// column moves beside or under it when that costs the picture little, lies
/// over it under a shade when it does not, and gives way to captions when
/// even that would hide too much of the picture. A cover has rules of its own
/// (`arrange_cover`).
pub fn arrange(input: StageInput) -> Arrangement {
    if input.width < 1.0 || input.height < 1.0 {
        return Arrangement::default();
    }
    let input = StageInput {
        aspect: if input.aspect.is_finite() && input.aspect > 0.05 {
            input.aspect
        } else {
            DEFAULT_ASPECT
        },
        zoom: input.zoom.max(0.25),
        ..input
    };
    let input = if input.framed { input.keeping_clear_of_resting_chrome() } else { input };
    let stage = Rect::new(0.0, 0.0, input.width, input.height);
    let alone = alone_picture(&input).intersection(stage).area();
    let column = (input.width * COLUMN_SHARE)
        .clamp(COLUMN_MIN * input.zoom, COLUMN_MAX * input.zoom)
        .min(input.width * COLUMN_CEILING);
    if input.framed {
        return arrange_cover(&input, alone);
    }
    let least = KEEP_SHARE * alone;
    let queue = input.queue.then(|| queue_width(&input));

    if matches!(input.lyrics, Some(LyricsStyle::Auto | LyricsStyle::Column)) {
        if let Some(queue) = queue {
            if let Some(both) = beside(&input, least, column, queue) {
                return both;
            }
        }
        if let Some(arrangement) = beside(&input, least, column, 0.0) {
            return arrangement;
        }
        if let Some(arrangement) = below(&input, least) {
            return arrangement;
        }
        let over = over(&input, column);
        let visible = over.visible_video(input.width, input.height);
        let column_rect = over.lyrics.map(|(_, rect)| rect).unwrap_or_default();
        let covering = visible.intersection(column_rect).width / visible.width.max(1.0);
        if input.lyrics == Some(LyricsStyle::Column) || covering <= CAPTIONS_WHEN_COVERING {
            return over;
        }
    }

    let captions = input.lyrics.is_some();
    if let Some(queue) = queue {
        if let Some(arrangement) = beside_queue(&input, least, queue, captions) {
            return arrangement;
        }
    }
    let video = alone_picture(&input);
    finish(
        &input,
        video,
        None,
        None,
        queue.map(|_| sheet(&input)),
        captions,
    )
}

/// Lays the stage out around the album cover. It makes room for the panels,
/// beside them or above the lyrics, down to the size a cover can still be
/// told at, and below that the panels stand in its place. No panel ever lies
/// half on the cover, where the ground under its words would change in the
/// middle of a line.
fn arrange_cover(input: &StageInput, alone: f64) -> Arrangement {
    let clear = COVER_KEEP_SHARE * alone;
    let least = clear.min((COVER_LEAST * input.zoom).powi(2));
    let list = if input.queue { queue_width(input) } else { 0.0 };
    let words = words_width(input, list);
    let arrangement = match (input.lyrics.is_some(), input.queue) {
        (false, false) => {
            return finish(input, alone_picture(input), None, None, None, false);
        }
        (true, true) => words.and_then(|words| beside(input, least, words, list)),
        (true, false) => words
            .and_then(|words| beside(input, clear, words, 0.0))
            .or_else(|| below(input, clear))
            .or_else(|| {
                [words.and_then(|words| beside(input, least, words, 0.0)), below(input, least)]
                    .into_iter()
                    .flatten()
                    .max_by(|a, b| a.video.area().total_cmp(&b.video.area()))
            }),
        (false, true) => beside_queue(input, least, list, false),
    };
    arrangement.unwrap_or_else(|| in_place_of_the_cover(input))
}

/// How wide the lyrics stand beside a cover and a list as wide as `list`: they get the larger share of what is left, or
/// nothing where that would be too narrow to read.
fn words_width(input: &StageInput, list: f64) -> Option<f64> {
    let gutter = GUTTER * input.zoom;
    let lists = if list > 0.0 { list + gutter } else { 0.0 };
    let shared = (input.width - 2.0 * MARGIN * input.zoom - gutter - lists) / input.zoom;
    let words = player_stage::lyrics_width(shared);
    (words >= LYRICS_COLUMN_LEAST).then_some(words * input.zoom)
}

/// The panels where the cover was: the lyrics under the song's title, or
/// without it on a low stage, Up Next across the stage, or the two next to
/// each other.
fn in_place_of_the_cover(input: &StageInput) -> Arrangement {
    let zoom = input.zoom;
    let gap = SHEET_GAP * zoom;
    let whole = to_the_foot(input, Rect::new(gap, 0.0, input.width - 2.0 * gap, input.height));
    let half = Rect {
        width: (whole.width - GUTTER * zoom) / 2.0,
        ..whole
    };
    let other_half = Rect {
        x: whole.right() - half.width,
        ..half
    };
    let title = Anchor {
        x: input.width / 2.0,
        y: whole.y + gap,
        align_right: false,
        centered: true,
        from_top: true,
        max_width: whole.width,
    };
    let taken = gap + input.title_height + GUTTER * zoom / 2.0;
    let under_title = Rect::new(whole.x, whole.y + taken, whole.width, whole.height - taken);
    let (lyrics, queue, card) = match (input.lyrics.is_some(), input.queue) {
        (true, true) if input.lyrics_side == Side::Left => (Some(half), Some(other_half), None),
        (true, true) => (Some(other_half), Some(half), None),
        (true, false) if under_title.height - input.bottom_inset >= LYRICS_LEAST * zoom => {
            (Some(under_title), None, Some(title))
        }
        (true, false) => (Some(whole), None, None),
        _ => (None, Some(whole), None),
    };
    let placement = if queue.is_some() {
        Placement::Beside
    } else {
        Placement::Below
    };
    Arrangement {
        lyrics: lyrics.map(|rect| (placement, rect)),
        queue: queue.map(|rect| (rect, false)),
        card,
        covered: true,
        ..finish(input, alone_picture(input), None, None, None, false)
    }
}

/// How wide Up Next stands beside the picture.
fn queue_width(input: &StageInput) -> f64 {
    let (share, most) = if input.framed && input.lyrics.is_none() {
        (LONE_LIST_SHARE, LONE_LIST_MAX)
    } else {
        (QUEUE_SHARE, QUEUE_MAX)
    };
    (input.width * share)
        .clamp(QUEUE_MIN * input.zoom, most * input.zoom)
        .min(input.width * COLUMN_CEILING)
}

/// The picture with nothing beside it: edge to edge when that crops little,
/// otherwise fitted. A cover is always fitted, between the header and the
/// dock with its title under it.
fn alone_picture(input: &StageInput) -> Rect {
    let stage = Rect::new(0.0, 0.0, input.width, input.height);
    if input.framed {
        let margin = MARGIN * input.zoom;
        let (top, height) = picture_band(input);
        let room = Rect::new(margin, top, input.width - 2.0 * margin, height);
        let cover = fit_picture(input, room);
        return Rect::new(
            (input.width - cover.width) / 2.0,
            picture_top(input, cover.height),
            cover.width,
            cover.height,
        );
    }
    let fitted = stage.fit(input.aspect);
    if 1.0 - fitted.area() / stage.area() <= FILL_CROP {
        stage.cover(input.aspect)
    } else {
        fitted
    }
}

/// The stretch of the stage's height a picture beside a column may use: all
/// of it for a video, which the header and the dock float over, and the
/// stretch between them for a cover, less the room its title takes.
fn picture_band(input: &StageInput) -> (f64, f64) {
    let margin = MARGIN * input.zoom;
    if input.framed {
        let top = input.top_inset + margin;
        let bottom = input.height - input.bottom_inset - margin - title_room(input);
        (top, bottom - top)
    } else {
        (margin, input.height - 2.0 * margin)
    }
}

/// Where a picture of `height` starts: centred on the stage for a video, and
/// for a cover centred together with its title between the header and the
/// dock.
fn picture_top(input: &StageInput, height: f64) -> f64 {
    if !input.framed {
        return (input.height - height) / 2.0;
    }
    let margin = MARGIN * input.zoom;
    let top = input.top_inset + margin;
    let room = input.height - input.bottom_inset - margin - top;
    top + ((room - height - title_room(input)) / 2.0).max(0.0)
}

fn title_room(input: &StageInput) -> f64 {
    if input.framed {
        input.title_height + COVER_TITLE_GAP * input.zoom
    } else {
        0.0
    }
}

/// The largest picture that fits `room`, and for a cover no larger than
/// `COVER_MAX`.
fn fit_picture(input: &StageInput, room: Rect) -> Rect {
    if room.width <= 0.0 || room.height <= 0.0 {
        return Rect::new(room.x, room.y, 0.0, 0.0);
    }
    let picture = room.fit(input.aspect);
    let limit = COVER_MAX * input.zoom;
    if !input.framed || picture.width.max(picture.height) <= limit {
        return picture;
    }
    let scale = limit / picture.width.max(picture.height);
    Rect::new(
        picture.x + picture.width * (1.0 - scale) / 2.0,
        picture.y + picture.height * (1.0 - scale) / 2.0,
        picture.width * scale,
        picture.height * scale,
    )
}

/// The width a picture beside a column takes up: its own, and for a cover at
/// least what the title under it needs.
fn slot_width(input: &StageInput, picture: Rect) -> f64 {
    if input.framed {
        picture.width.max(COVER_LEAST * input.zoom)
    } else {
        picture.width
    }
}

/// Up Next beside the picture: all the way to the window's foot beside a cover, where its rows pass under the dock and
/// show in its place while it rests, and between the header and the dock over a video.
fn list_column(input: &StageInput, rect: Rect) -> Rect {
    if input.framed {
        to_the_foot(input, rect)
    } else {
        column_between_chrome(input, rect)
    }
}

/// A column from under the header to the window's foot.
fn to_the_foot(input: &StageInput, rect: Rect) -> Rect {
    let top = input.top_inset;
    Rect::new(rect.x, top, rect.width, (input.height - top).max(1.0))
}

/// Lyrics and, when `queue` is wider than nothing, Up Next as columns either
/// side of a framed picture, if that leaves the picture an area of `least`.
fn beside(input: &StageInput, least: f64, lyrics: f64, queue: f64) -> Option<Arrangement> {
    let zoom = input.zoom;
    let gutter = GUTTER * zoom;
    let margin = MARGIN * zoom;
    let used = lyrics + gutter + if queue > 0.0 { queue + gutter } else { 0.0 };
    let (top, height) = picture_band(input);
    let room = Rect::new(margin, top, input.width - 2.0 * margin - used, height);
    if room.width <= 0.0 || room.height <= 0.0 {
        return None;
    }
    let picture = fit_picture(input, room);
    let slot = slot_width(input, picture);
    if picture.area() < least || slot > room.width {
        return None;
    }
    let group = used + slot;
    let start = ((input.width - group) / 2.0).max(margin);
    let (left_width, right_width) = match input.lyrics_side {
        Side::Left => (lyrics, queue),
        Side::Right => (queue, lyrics),
    };
    let left = (left_width > 0.0).then(|| Rect::new(start, 0.0, left_width, input.height));
    let slot_x = start + left.map_or(0.0, |rect| rect.width + gutter);
    let video = Rect::new(
        slot_x + (slot - picture.width) / 2.0,
        picture_top(input, picture.height),
        picture.width,
        picture.height,
    );
    let right =
        (right_width > 0.0).then(|| Rect::new(slot_x + slot + gutter, 0.0, right_width, input.height));
    let (lyrics_rect, queue_rect) = match input.lyrics_side {
        Side::Left => (left, right),
        Side::Right => (right, left),
    };
    let queue = match queue_rect {
        Some(rect) => Some((list_column(input, rect), false)),
        None => input.queue.then(|| sheet(input)),
    };
    Some(finish(
        input,
        video,
        lyrics_rect.map(|rect| (Placement::Beside, rect)),
        None,
        queue,
        false,
    ))
}

/// Up Next beside a picture that has the lyrics over it as captions, or no
/// lyrics at all.
fn beside_queue(input: &StageInput, least: f64, queue: f64, captions: bool) -> Option<Arrangement> {
    let zoom = input.zoom;
    let gutter = GUTTER * zoom;
    let margin = MARGIN * zoom;
    let (top, height) = picture_band(input);
    let room = Rect::new(margin, top, input.width - 2.0 * margin - queue - gutter, height);
    if room.width <= 0.0 || room.height <= 0.0 {
        return None;
    }
    let picture = fit_picture(input, room);
    let slot = slot_width(input, picture);
    if picture.area() < least || slot > room.width {
        return None;
    }
    let group = queue + gutter + slot;
    let start = ((input.width - group) / 2.0).max(margin);
    let (slot_x, queue_x) = match input.lyrics_side {
        Side::Left => (start, start + slot + gutter),
        Side::Right => (start + queue + gutter, start),
    };
    let video = Rect::new(
        slot_x + (slot - picture.width) / 2.0,
        picture_top(input, picture.height),
        picture.width,
        picture.height,
    );
    let queue = list_column(input, Rect::new(queue_x, 0.0, queue, input.height));
    Some(finish(
        input,
        video,
        None,
        None,
        Some((queue, false)),
        captions,
    ))
}

/// The picture across the top with the lyrics under it, for a window taller
/// than the picture needs.
fn below(input: &StageInput, least: f64) -> Option<Arrangement> {
    let zoom = input.zoom;
    let margin = MARGIN * zoom;
    let top = if input.framed {
        input.top_inset + margin
    } else {
        margin.max(input.top_inset + margin / 2.0)
    };
    let foot = if input.framed { input.bottom_inset } else { 0.0 };
    let words = if input.framed {
        (BELOW_MIN * zoom).max((input.height - top - foot) * BELOW_COVER_SHARE)
    } else {
        BELOW_MIN * zoom
    };
    let room = Rect::new(
        margin,
        top,
        input.width - 2.0 * margin,
        input.height - top - foot - title_room(input) - GUTTER * zoom - words,
    );
    if room.width <= 0.0 || room.height <= 0.0 {
        return None;
    }
    let picture = fit_picture(input, room);
    if picture.area() < least {
        return None;
    }
    let video = Rect::new(
        (input.width - picture.width) / 2.0,
        top,
        picture.width,
        picture.height,
    );
    let lyrics_top = video.bottom() + title_room(input) + GUTTER * zoom / 2.0;
    let lyrics_width = (input.width - 2.0 * margin).min(BELOW_MAX_WIDTH * zoom);
    let lyrics = Rect::new(
        (input.width - lyrics_width) / 2.0,
        lyrics_top,
        lyrics_width,
        input.height - lyrics_top,
    );
    let queue = input.queue.then(|| sheet(input));
    Some(finish(
        input,
        video,
        Some((Placement::Below, lyrics)),
        None,
        queue,
        false,
    ))
}

/// The picture as large as the stage allows, shifted away from the column
/// as far as it can go, with the column over it under a shade.
fn over(input: &StageInput, column: f64) -> Arrangement {
    let mut video = alone_picture(input);
    let free = match input.lyrics_side {
        Side::Left => Rect::new(column, 0.0, input.width - column, input.height),
        Side::Right => Rect::new(0.0, 0.0, input.width - column, input.height),
    };
    if video.width < input.width {
        let centred = free.x + (free.width - video.width) / 2.0;
        video.x = centred.clamp(0.0, input.width - video.width);
    }
    let reach = (column * SCRIM_REACH).min(input.width);
    let along_the_side = |width: f64| match input.lyrics_side {
        Side::Left => Rect::new(0.0, 0.0, width, input.height),
        Side::Right => Rect::new(input.width - width, 0.0, width, input.height),
    };
    let scrim = Scrim {
        rect: along_the_side(reach),
        side: input.lyrics_side,
    };
    finish(
        input,
        video,
        Some((Placement::Over, along_the_side(column))),
        Some(scrim),
        input.queue.then(|| sheet(input)),
        false,
    )
}

/// Up Next floating over the stage on the side away from the lyrics, clear of
/// the header and the dock. A stage too narrow for a column people can read
/// gives it the whole width.
fn sheet(input: &StageInput) -> (Rect, bool) {
    let gap = SHEET_GAP * input.zoom;
    let column = queue_width(input);
    let width = if column < QUEUE_MIN * input.zoom {
        input.width - 2.0 * gap
    } else {
        column
    };
    let x = match input.lyrics_side {
        Side::Left => input.width - width - gap,
        Side::Right => gap,
    };
    (
        column_between_chrome(input, Rect::new(x, 0.0, width, input.height)),
        true,
    )
}

/// A column cut down to the stretch between the header and the dock, so a
/// list's first and last rows are never under either, and kept there while
/// they rest.
fn column_between_chrome(input: &StageInput, rect: Rect) -> Rect {
    let gap = SHEET_GAP * input.zoom;
    let top = input.top_inset.max(input.chrome_top) + gap;
    let bottom = input.bottom_inset.max(input.chrome_bottom);
    let height = (input.height - top - bottom - gap).max(120.0 * input.zoom);
    Rect::new(rect.x, top, rect.width, height)
}

/// Fills in what follows from where the picture and the columns went: the
/// floating frame, the captions band and the title card.
fn finish(
    input: &StageInput,
    video: Rect,
    lyrics: Option<(Placement, Rect)>,
    scrim: Option<Scrim>,
    queue: Option<(Rect, bool)>,
    captions: bool,
) -> Arrangement {
    let edge = 0.5;
    let floating = video.x > edge
        && video.y > edge
        && video.right() < input.width - edge
        && video.bottom() < input.height - edge;
    let visible = video.intersection(Rect::new(0.0, 0.0, input.width, input.height));
    let captions = captions.then(|| captions_band(input, visible));
    let lyrics = match captions {
        Some(band) => Some((Placement::Captions, band.band)),
        None => lyrics,
    };
    let card = if input.framed {
        Some(cover_title(input, video))
    } else {
        title_card(
            input,
            visible,
            lyrics.map(|(placement, _)| placement),
            queue,
        )
    };
    Arrangement {
        video,
        framed: input.framed,
        floating,
        lyrics,
        captions,
        scrim,
        queue,
        card,
        covered: false,
    }
}

fn captions_band(input: &StageInput, visible: Rect) -> Captions {
    let height = (visible.height * CAPTION_BAND)
        .max(CAPTION_BAND_MIN * input.zoom)
        .min(visible.height);
    let band = Rect::new(visible.x, visible.bottom() - height, visible.width, height);
    let text_bottom = (input.height - input.bottom_inset - SHEET_GAP * input.zoom)
        .min(visible.bottom() - visible.height * CAPTION_LIFT);
    Captions {
        band,
        margin: (band.bottom() - text_bottom).max(0.0),
        scale: CAPTION_BASE_SCALE
            * (visible.height / (CAPTION_REFERENCE_HEIGHT * input.zoom)).clamp(0.85, 1.9),
    }
}

/// The title card sits in a lower corner of the picture, on the side the
/// lyrics leave free; with captions along the foot it moves to the top.
fn title_card(
    input: &StageInput,
    visible: Rect,
    placement: Option<Placement>,
    queue: Option<(Rect, bool)>,
) -> Option<Anchor> {
    let zoom = input.zoom;
    if visible.width < CARD_MIN_WIDTH * zoom {
        return None;
    }
    let inset = CARD_INSET * zoom;
    let anchor = if placement == Some(Placement::Captions) {
        Anchor {
            x: visible.x + inset,
            y: visible.y.max(input.top_inset) + inset * 0.66,
            align_right: false,
            centered: false,
            from_top: true,
            max_width: visible.width * CARD_SHARE,
        }
    } else {
        let y = visible.bottom().min(input.height - input.bottom_inset) - CARD_LIFT * zoom;
        let right = placement == Some(Placement::Over) && input.lyrics_side == Side::Left;
        Anchor {
            x: if right {
                visible.right() - inset
            } else {
                visible.x + inset
            },
            y,
            align_right: right,
            centered: false,
            from_top: false,
            max_width: visible.width * CARD_SHARE,
        }
    };
    let under_sheet = queue.is_some_and(|(rect, floating)| {
        floating && (anchor.x >= rect.x - inset && anchor.x <= rect.right() + inset)
    });
    (!under_sheet).then_some(anchor)
}

/// The title under a framed cover, centred on it and as wide as the cover and
/// the gutters either side of it allow.
fn cover_title(input: &StageInput, cover: Rect) -> Anchor {
    let zoom = input.zoom;
    let margin = MARGIN * zoom;
    let max_width = (cover.width + GUTTER * zoom)
        .max(COVER_TITLE_MIN * zoom)
        .min(input.width - 2.0 * margin)
        .max(1.0);
    Anchor {
        x: cover.x + cover.width / 2.0,
        y: cover.bottom() + COVER_TITLE_GAP * zoom,
        align_right: false,
        centered: true,
        from_top: true,
        max_width,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn input(width: f64, height: f64) -> StageInput {
        StageInput {
            width,
            height,
            top_inset: 46.0,
            bottom_inset: 130.0,
            ..StageInput::default()
        }
    }

    fn with_lyrics(width: f64, height: f64, style: LyricsStyle) -> StageInput {
        StageInput {
            lyrics: Some(style),
            ..input(width, height)
        }
    }

    fn overlaps(a: Rect, b: Rect) -> bool {
        a.intersection(b).area() > 0.0
    }

    #[test]
    fn a_maximized_sixteen_by_nine_window_lays_the_lyrics_over_the_picture() {
        let arrangement = arrange(with_lyrics(2560.0, 1440.0, LyricsStyle::Auto));
        assert_eq!(arrangement.placement(), Some(Placement::Over));
        assert_eq!(arrangement.video, Rect::new(0.0, 0.0, 2560.0, 1440.0));
        let (_, column) = arrangement.lyrics.unwrap();
        assert_eq!(column, Rect::new(0.0, 0.0, 560.0, 1440.0));
        let scrim = arrangement.scrim.unwrap();
        assert_eq!(scrim.side, Side::Left);
        assert!(scrim.rect.width > column.width);
        assert!(!arrangement.floating);
    }

    #[test]
    fn an_ultrawide_window_is_filled_by_the_picture_with_the_lyrics_over_it() {
        let arrangement = arrange(with_lyrics(3440.0, 1440.0, LyricsStyle::Auto));
        assert_eq!(arrangement.placement(), Some(Placement::Over));
        let visible = arrangement.visible_video(3440.0, 1440.0);
        assert_eq!(visible, Rect::new(0.0, 0.0, 3440.0, 1440.0));
    }

    #[test]
    fn a_super_ultrawide_window_sets_the_lyrics_beside_a_framed_picture() {
        let arrangement = arrange(with_lyrics(5120.0, 1440.0, LyricsStyle::Auto));
        assert_eq!(arrangement.placement(), Some(Placement::Beside));
        let (_, column) = arrangement.lyrics.unwrap();
        assert!(!overlaps(column, arrangement.video));
        assert!(column.right() <= arrangement.video.x);
        assert!(arrangement.floating);
        assert!(arrangement.scrim.is_none());
        let alone = Rect::new(0.0, 0.0, 5120.0, 1440.0)
            .fit(DEFAULT_ASPECT)
            .area();
        assert!(arrangement.video.area() >= KEEP_SHARE * alone);
    }

    #[test]
    fn a_tall_window_puts_the_lyrics_under_the_picture() {
        let arrangement = arrange(with_lyrics(1280.0, 1440.0, LyricsStyle::Auto));
        assert_eq!(arrangement.placement(), Some(Placement::Below));
        let (_, lyrics) = arrangement.lyrics.unwrap();
        assert!(lyrics.y >= arrangement.video.bottom());
        assert!(lyrics.height >= BELOW_MIN);
        assert!(arrangement.video.y >= 46.0);
    }

    #[test]
    fn a_small_window_turns_automatic_lyrics_into_captions() {
        let arrangement = arrange(with_lyrics(700.0, 500.0, LyricsStyle::Auto));
        assert_eq!(arrangement.placement(), Some(Placement::Captions));
        let captions = arrangement.captions.unwrap();
        let visible = arrangement.visible_video(700.0, 500.0);
        assert!(captions.band.bottom() <= visible.bottom() + 1e-9);
        assert_eq!(captions.band.width, visible.width);
        assert!(arrangement.scrim.is_none());
    }

    #[test]
    fn a_column_by_choice_stays_a_column_however_small_the_window() {
        let arrangement = arrange(with_lyrics(700.0, 500.0, LyricsStyle::Column));
        assert_eq!(arrangement.placement(), Some(Placement::Over));
    }

    #[test]
    fn captions_by_choice_ride_over_the_picture_even_on_an_ultrawide() {
        let arrangement = arrange(with_lyrics(3440.0, 1440.0, LyricsStyle::Captions));
        assert_eq!(arrangement.placement(), Some(Placement::Captions));
    }

    #[test]
    fn caption_text_stays_above_the_dock() {
        let stage = with_lyrics(1920.0, 1080.0, LyricsStyle::Captions);
        let arrangement = arrange(stage);
        let captions = arrangement.captions.unwrap();
        let text_bottom = captions.band.bottom() - captions.margin;
        assert!(text_bottom <= 1080.0 - stage.bottom_inset);
    }

    #[test]
    fn captions_grow_with_the_picture() {
        let small = arrange(with_lyrics(800.0, 450.0, LyricsStyle::Captions));
        let large = arrange(with_lyrics(2560.0, 1440.0, LyricsStyle::Captions));
        assert!(large.captions.unwrap().scale > small.captions.unwrap().scale);
    }

    #[test]
    fn a_picture_alone_fills_a_window_of_nearly_its_shape() {
        let arrangement = arrange(input(1920.0, 1050.0));
        let visible = arrangement.visible_video(1920.0, 1050.0);
        assert_eq!(visible, Rect::new(0.0, 0.0, 1920.0, 1050.0));
        assert!(arrangement.video.width >= 1920.0);
        assert!(arrangement.lyrics.is_none());
    }

    #[test]
    fn a_picture_alone_is_fitted_when_filling_would_crop_too_much() {
        let arrangement = arrange(input(1600.0, 1600.0));
        assert_eq!(arrangement.video, Rect::new(0.0, 350.0, 1600.0, 900.0));
        assert!(!arrangement.floating);
    }

    #[test]
    fn a_widescreen_picture_fills_a_sixteen_by_ten_or_squarer_desktop_window() {
        for (width, height, aspect) in [
            (1600.0, 1000.0, DEFAULT_ASPECT),
            (2152.0, 1459.0, DEFAULT_ASPECT),
            (2152.0, 1459.0, 1.85),
        ] {
            let stage = StageInput {
                aspect,
                ..with_lyrics(width, height, LyricsStyle::Auto)
            };
            let arrangement = arrange(stage);
            let visible = arrangement.visible_video(width, height);
            assert_eq!(visible, Rect::new(0.0, 0.0, width, height), "{width}x{height}");
            assert_eq!(arrangement.placement(), Some(Placement::Over));
        }
    }

    #[test]
    fn a_four_by_three_picture_fills_a_wide_window_under_both_columns() {
        let stage = StageInput {
            aspect: 4.0 / 3.0,
            queue: true,
            lyrics_side: Side::Right,
            zoom: 1.4,
            ..with_lyrics(2160.0, 1035.0, LyricsStyle::Auto)
        };
        let arrangement = arrange(stage);
        assert_eq!(arrangement.placement(), Some(Placement::Over));
        assert_eq!(
            arrangement.visible_video(2160.0, 1035.0),
            Rect::new(0.0, 0.0, 2160.0, 1035.0)
        );
        let (_, floating) = arrangement.queue.unwrap();
        assert!(floating);
    }

    #[test]
    fn swapping_sides_mirrors_the_column_and_the_card() {
        let stage = StageInput {
            lyrics_side: Side::Right,
            ..with_lyrics(2560.0, 1440.0, LyricsStyle::Auto)
        };
        let arrangement = arrange(stage);
        let (_, column) = arrangement.lyrics.unwrap();
        assert_eq!(column.right(), 2560.0);
        assert_eq!(arrangement.scrim.unwrap().side, Side::Right);
        assert!(!arrangement.card.unwrap().align_right);
        let left = arrange(with_lyrics(2560.0, 1440.0, LyricsStyle::Auto));
        assert!(left.card.unwrap().align_right);
    }

    #[test]
    fn a_super_ultrawide_window_stands_both_columns_beside_the_picture() {
        let stage = StageInput {
            queue: true,
            ..with_lyrics(5120.0, 1440.0, LyricsStyle::Auto)
        };
        let arrangement = arrange(stage);
        assert_eq!(arrangement.placement(), Some(Placement::Beside));
        let (queue, floating) = arrangement.queue.unwrap();
        assert!(!floating);
        assert!(!overlaps(queue, arrangement.video));
        assert!(queue.x >= arrangement.video.right());
    }

    #[test]
    fn up_next_floats_as_a_sheet_when_there_is_no_room_beside() {
        let stage = StageInput {
            queue: true,
            ..with_lyrics(1600.0, 1000.0, LyricsStyle::Auto)
        };
        let arrangement = arrange(stage);
        let (queue, floating) = arrangement.queue.unwrap();
        assert!(floating);
        assert!(queue.y >= stage.top_inset);
        assert!(queue.bottom() <= 1000.0 - stage.bottom_inset);
        assert!(queue.right() <= 1600.0);
    }

    #[test]
    fn up_next_takes_the_whole_width_of_a_phone_wide_stage() {
        for stage in [cover(410.0, 800.0), input(410.0, 800.0)] {
            let arrangement = arrange(StageInput {
                queue: true,
                ..stage
            });
            let (queue, floating) = arrangement.queue.unwrap();
            assert_eq!(floating, !stage.framed);
            assert_eq!(arrangement.covered, stage.framed);
            assert_eq!(queue.x, SHEET_GAP);
            assert_eq!(queue.right(), 410.0 - SHEET_GAP);
            assert!(queue.y >= stage.top_inset);
            let foot = if stage.framed { 0.0 } else { stage.bottom_inset };
            assert!(queue.bottom() <= 800.0 - foot);
        }
    }

    #[test]
    fn a_sheet_keeps_its_place_while_the_chrome_rests() {
        let shown = StageInput {
            queue: true,
            chrome_top: 46.0,
            chrome_bottom: 130.0,
            ..with_lyrics(1600.0, 1000.0, LyricsStyle::Auto)
        };
        let resting = StageInput {
            top_inset: 0.0,
            bottom_inset: 0.0,
            ..shown
        };
        assert_eq!(arrange(shown).queue, arrange(resting).queue);
        let shown_captions = arrange(StageInput {
            lyrics: Some(LyricsStyle::Captions),
            ..shown
        });
        let resting_captions = arrange(StageInput {
            lyrics: Some(LyricsStyle::Captions),
            ..resting
        });
        assert!(resting_captions.captions.unwrap().margin < shown_captions.captions.unwrap().margin);
    }

    #[test]
    fn the_card_stands_above_the_dock() {
        let stage = input(1920.0, 1080.0);
        let card = arrange(stage).card.unwrap();
        assert!(!card.from_top);
        assert!(card.y <= 1080.0 - stage.bottom_inset);
    }

    #[test]
    fn with_captions_the_card_moves_to_the_top() {
        let card = arrange(with_lyrics(1920.0, 1080.0, LyricsStyle::Captions))
            .card
            .unwrap();
        assert!(card.from_top);
        assert!(card.y >= 46.0);
    }

    #[test]
    fn a_zero_sized_stage_arranges_nothing() {
        assert_eq!(arrange(input(0.0, 0.0)), Arrangement::default());
    }

    #[test]
    fn a_nonsense_aspect_falls_back_to_widescreen() {
        let stage = StageInput {
            aspect: f64::NAN,
            ..input(1600.0, 1600.0)
        };
        assert_eq!(arrange(stage).video, Rect::new(0.0, 350.0, 1600.0, 900.0));
    }

    fn cover(width: f64, height: f64) -> StageInput {
        StageInput {
            aspect: 1.0,
            framed: true,
            title_height: 96.0,
            ..input(width, height)
        }
    }

    #[test]
    fn a_cover_alone_sits_between_the_header_and_the_dock_with_its_title_under_it() {
        let stage = cover(1280.0, 800.0);
        let arrangement = arrange(stage);
        let art = arrangement.video;
        assert!(arrangement.framed && arrangement.floating);
        assert!((art.width - art.height).abs() < 1e-9);
        assert!(art.y >= stage.top_inset);
        let card = arrangement.card.unwrap();
        assert!(card.centered && card.from_top);
        assert!((card.x - (art.x + art.width / 2.0)).abs() < 1e-9);
        assert!(card.y > art.bottom());
        assert!(card.y + stage.title_height <= 800.0 - stage.bottom_inset);
        assert!(card.max_width >= art.width);
        assert!((art.x + art.width / 2.0 - 640.0).abs() < 1e-9);
    }

    #[test]
    fn a_cover_never_grows_past_its_largest_size() {
        let arrangement = arrange(cover(3840.0, 2160.0));
        assert!(arrangement.video.width <= COVER_MAX + 1e-9);
        let zoomed = arrange(StageInput {
            zoom: 1.5,
            ..cover(3840.0, 2160.0)
        });
        assert!(zoomed.video.width > COVER_MAX);
    }

    #[test]
    fn a_cover_stands_both_columns_beside_it_on_an_ordinary_window() {
        let stage = StageInput {
            lyrics: Some(LyricsStyle::Auto),
            queue: true,
            ..cover(1280.0, 800.0)
        };
        let arrangement = arrange(stage);
        assert_eq!(arrangement.placement(), Some(Placement::Beside));
        let (_, lyrics) = arrangement.lyrics.unwrap();
        let (queue, floating) = arrangement.queue.unwrap();
        assert!(!floating);
        for column in [lyrics, queue] {
            assert!(!overlaps(column, arrangement.video));
            assert_eq!(column.bottom(), 800.0, "it goes on under the dock");
        }
        assert!(queue.y >= stage.top_inset);
        assert!(lyrics.width > arrangement.video.width, "the words get the larger share");
        assert!(lyrics.right() <= arrangement.video.x);
        assert!(queue.x >= arrangement.video.right());
    }

    #[test]
    fn a_cover_is_never_captioned_or_shaded() {
        for style in LyricsStyle::ALL {
            let arrangement = arrange(StageInput {
                lyrics: Some(style),
                ..cover(560.0, 520.0)
            });
            assert_ne!(arrangement.placement(), Some(Placement::Captions), "{style:?}");
            assert!(arrangement.captions.is_none());
            assert!(arrangement.scrim.is_none());
        }
    }

    #[test]
    fn a_tall_window_puts_the_lyrics_under_the_cover_and_its_title() {
        let stage = StageInput {
            lyrics: Some(LyricsStyle::Auto),
            ..cover(720.0, 1400.0)
        };
        let arrangement = arrange(stage);
        assert_eq!(arrangement.placement(), Some(Placement::Below));
        let (_, lyrics) = arrangement.lyrics.unwrap();
        let card = arrangement.card.unwrap();
        assert!(lyrics.y >= card.y + stage.title_height);
        assert_eq!(lyrics.bottom(), 1400.0);
        assert!(lyrics.height - stage.bottom_inset >= BELOW_MIN, "enough of them shows above the dock");
    }

    /// The title under a cover, as tall as it is measured and as wide as it
    /// may grow.
    fn title_rect(stage: &StageInput, card: Anchor) -> Rect {
        Rect::new(
            card.x - card.max_width / 2.0,
            card.y,
            card.max_width,
            stage.title_height,
        )
    }

    fn every_panel_choice() -> impl Iterator<Item = (Option<LyricsStyle>, bool, Side)> {
        [
            (Some(LyricsStyle::Auto), false),
            (None, true),
            (Some(LyricsStyle::Auto), true),
        ]
        .into_iter()
        .flat_map(|(lyrics, queue)| {
            [Side::Left, Side::Right].map(|side| (lyrics, queue, side))
        })
    }

    #[test]
    fn no_panel_ever_lies_on_a_cover_its_title_or_another_panel() {
        for width in (330..1500).step_by(13) {
            for height in (400..1300).step_by(37) {
                for (lyrics, queue, lyrics_side) in every_panel_choice() {
                    let stage = StageInput {
                        lyrics,
                        queue,
                        lyrics_side,
                        ..cover(f64::from(width), f64::from(height))
                    };
                    let arrangement = arrange(stage);
                    let between_the_chrome = |rect: Rect| {
                        rect.intersection(Rect::new(0.0, stage.top_inset, stage.width, stage.height - stage.top_inset - stage.bottom_inset))
                    };
                    let mut shown: Vec<Rect> = arrangement
                        .lyrics
                        .map(|(_, rect)| rect)
                        .into_iter()
                        .chain(arrangement.queue.map(|(rect, _)| rect))
                        .map(between_the_chrome)
                        .collect();
                    assert_eq!(shown.len(), usize::from(lyrics.is_some()) + usize::from(queue));
                    shown.extend(arrangement.card.map(|card| title_rect(&stage, card)));
                    if !arrangement.covered {
                        assert!(arrangement.card.is_some());
                        shown.push(arrangement.video);
                    }
                    let at = format!("{width}x{height} {lyrics:?} {queue} {lyrics_side:?} {shown:?}");
                    for (index, rect) in shown.iter().enumerate() {
                        assert!(rect.x >= -1e-9 && rect.right() <= stage.width + 1e-9, "{at}");
                        assert!(rect.y >= stage.top_inset, "{at}");
                        assert!(rect.bottom() <= stage.height - stage.bottom_inset + 1e-9, "{at}");
                        for other in &shown[index + 1..] {
                            assert!(rect.intersection(*other).area() < 1.0, "{at}: {rect:?} {other:?}");
                        }
                    }
                }
            }
        }
    }

    #[test]
    fn a_cover_beside_a_panel_is_large_enough_to_be_told() {
        for width in (330..1500).step_by(13) {
            for (lyrics, queue, lyrics_side) in every_panel_choice() {
                let stage = StageInput {
                    lyrics,
                    queue,
                    lyrics_side,
                    ..cover(f64::from(width), 900.0)
                };
                let arrangement = arrange(stage);
                assert!(
                    arrangement.covered || arrangement.video.width >= COVER_LEAST - 1e-9,
                    "{width} {lyrics:?} {queue}: {:?}",
                    arrangement.video
                );
            }
        }
    }

    #[test]
    fn nothing_around_a_cover_moves_as_the_chrome_comes_and_goes() {
        for (lyrics, queue, lyrics_side) in every_panel_choice() {
            let shown = StageInput {
                lyrics,
                queue,
                lyrics_side,
                chrome_top: 46.0,
                chrome_bottom: 130.0,
                ..cover(1280.0, 800.0)
            };
            let resting = StageInput { top_inset: 0.0, bottom_inset: 0.0, ..shown };
            assert_eq!(arrange(shown), arrange(resting));
        }
    }

    #[test]
    fn the_words_use_what_a_wide_window_offers() {
        for (width, height) in [(1280.0, 900.0), (1920.0, 1080.0), (2560.0, 1440.0)] {
            let arrangement = arrange(StageInput { lyrics: Some(LyricsStyle::Auto), ..cover(width, height) });
            let (_, lyrics) = arrangement.lyrics.unwrap();
            let used = lyrics.width + arrangement.video.width.max(COVER_MAX.min(height - 330.0));
            assert!(lyrics.width >= 0.35 * width && used >= 0.6 * width, "{width}: {lyrics:?} {:?}", arrangement.video);
        }
    }

    #[test]
    fn a_middling_window_keeps_the_cover_beside_the_lyrics() {
        let arrangement = arrange(StageInput {
            lyrics: Some(LyricsStyle::Auto),
            ..cover(630.0, 770.0)
        });
        assert_eq!(arrangement.placement(), Some(Placement::Beside));
        assert!(!arrangement.covered);
    }

    #[test]
    fn a_small_window_keeps_the_title_over_the_lyrics_when_the_cover_is_gone() {
        let small = arrange(StageInput {
            lyrics: Some(LyricsStyle::Auto),
            ..cover(410.0, 600.0)
        });
        assert!(small.covered && small.card.is_some());
        assert_eq!(small.placement(), Some(Placement::Below));
        let low = arrange(StageInput {
            lyrics: Some(LyricsStyle::Auto),
            ..cover(410.0, 440.0)
        });
        assert!(low.covered && low.card.is_none());
    }

    #[test]
    fn two_panels_share_a_stage_with_no_room_for_the_cover_between_them() {
        for lyrics_side in [Side::Left, Side::Right] {
            let arrangement = arrange(StageInput {
                lyrics: Some(LyricsStyle::Auto),
                queue: true,
                lyrics_side,
                ..cover(760.0, 800.0)
            });
            let (_, lyrics) = arrangement.lyrics.unwrap();
            let (queue, _) = arrangement.queue.unwrap();
            assert!(arrangement.covered && arrangement.card.is_none());
            assert!((lyrics.width - queue.width).abs() < 1e-9);
            assert_eq!(lyrics.x < queue.x, lyrics_side == Side::Left);
        }
    }

    #[test]
    fn the_video_arrangement_is_not_framed() {
        assert!(!arrange(input(1600.0, 1000.0)).framed);
    }

    #[test]
    fn lyrics_style_ids_round_trip() {
        for style in LyricsStyle::ALL {
            assert_eq!(LyricsStyle::from_id(style.id()), style);
        }
        assert_eq!(LyricsStyle::from_id("bogus"), LyricsStyle::Auto);
    }
}
