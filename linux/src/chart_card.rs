//! Chart share cards: the Recap's top artists, albums or tracks, or the period
//! at a glance, drawn with cairo as a 9:16 story or a 4:5 post. Mirrors the
//! Apple `ChartCardRenderer` (`Features/Recap/ChartCardRenderer.swift`) in
//! layout and wording; Linux has no cover art in a recap, so each row carries
//! a tile in the name's own placeholder colours, and there is no collage.

use crate::recap::{Period, RecapData};
use chrono::{Datelike, Duration, Local, Months, NaiveDate};
use flaccy_shared::chart_share::{self, Chart, Entry, Kind as LinkKind, Span};
use gtk::cairo::{Context, Format, ImageSurface, LinearGradient, RadialGradient};
use std::f64::consts::{FRAC_PI_2, PI};

const FONT: &str = "Cantarell";
const SCALE: f64 = 3.0;
const WIDTH: f64 = 360.0;
const MARGIN: f64 = 24.0;
const ACCENT: (f64, f64, f64) = (0.89, 0.76, 0.45);

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum CardKind {
    Artists,
    Albums,
    Tracks,
    Overview,
}

pub const ALL_KINDS: [CardKind; 4] = [
    CardKind::Artists,
    CardKind::Albums,
    CardKind::Tracks,
    CardKind::Overview,
];

impl CardKind {
    pub fn label(self) -> &'static str {
        match self {
            CardKind::Artists => "Artists",
            CardKind::Albums => "Albums",
            CardKind::Tracks => "Tracks",
            CardKind::Overview => "Overview",
        }
    }

    fn caption(self) -> &'static str {
        match self {
            CardKind::Artists => "MY TOP ARTISTS",
            CardKind::Albums => "MY TOP ALBUMS",
            CardKind::Tracks => "MY TOP TRACKS",
            CardKind::Overview => "MY RECAP",
        }
    }

    /// The list a shared link carries: an overview links its top artists.
    fn link_kind(self) -> LinkKind {
        match self {
            CardKind::Albums => LinkKind::Albums,
            CardKind::Tracks => LinkKind::Tracks,
            CardKind::Artists | CardKind::Overview => LinkKind::Artists,
        }
    }
}

/// How a shared card names the period, matching the Apple clients.
pub fn share_title(period: Period) -> &'static str {
    match period {
        Period::Week => "Last 7 Days",
        Period::Month => "Last 30 Days",
        Period::ThreeMonths => "Last 3 Months",
        Period::SixMonths => "Last 6 Months",
        Period::Year => "Last 12 Months",
        Period::AllTime => "All Time",
    }
}

/// The days a card covers, as its footer prints them: "Nov 20 – Dec 19, 2026",
/// or "As of Dec 19, 2026" for all time.
pub fn share_span(period: Period, end: NaiveDate) -> String {
    let start = match period {
        Period::Week => end.checked_sub_signed(Duration::days(6)),
        Period::Month => end.checked_sub_signed(Duration::days(29)),
        Period::ThreeMonths => end.checked_sub_months(Months::new(3)),
        Period::SixMonths => end.checked_sub_months(Months::new(6)),
        Period::Year => end.checked_sub_months(Months::new(12)),
        Period::AllTime => None,
    };
    let full = |date: NaiveDate| date.format("%b %-d, %Y").to_string();
    match start {
        None => format!("As of {}", full(end)),
        Some(start) if start.year() == end.year() => {
            format!("{} – {}", start.format("%b %-d"), full(end))
        }
        Some(start) => format!("{} – {}", full(start), full(end)),
    }
}

fn link_span(period: Period) -> Span {
    match period {
        Period::Week => Span::Week,
        Period::Month => Span::Month,
        Period::ThreeMonths => Span::ThreeMonths,
        Period::SixMonths => Span::SixMonths,
        Period::Year => Span::Year,
        Period::AllTime => Span::AllTime,
    }
}

/// Splits a recap row of an album or a track, which the recap joins as
/// "Title — Artist", back into its title and artist. The last separator wins,
/// because a title is likelier than an artist to hold one.
pub fn split_joined(joined: &str) -> (&str, &str) {
    joined.rsplit_once(" — ").unwrap_or((joined, ""))
}

fn rows(kind: CardKind, data: &RecapData) -> Vec<(String, String, i64)> {
    match kind {
        CardKind::Artists | CardKind::Overview => data
            .top_artists
            .iter()
            .map(|(name, plays)| (name.clone(), String::new(), *plays))
            .collect(),
        CardKind::Albums => joined_rows(&data.top_albums),
        CardKind::Tracks => joined_rows(&data.top_tracks),
    }
}

fn joined_rows(list: &[(String, i64)]) -> Vec<(String, String, i64)> {
    list.iter()
        .map(|(joined, plays)| {
            let (title, artist) = split_joined(joined);
            (title.to_string(), artist.to_string(), *plays)
        })
        .collect()
}

/// Whether the period has anything for `kind` to show.
pub fn has_content(kind: CardKind, data: &RecapData) -> bool {
    match kind {
        CardKind::Overview => data.total_plays > 0,
        _ => !rows(kind, data).is_empty(),
    }
}

/// The chart page on flaccy.link for what the card shows.
pub fn link(kind: CardKind, data: &RecapData, period: Period) -> Option<String> {
    let link_kind = kind.link_kind();
    let entries = rows(
        match link_kind {
            LinkKind::Albums => CardKind::Albums,
            LinkKind::Tracks => CardKind::Tracks,
            LinkKind::Artists => CardKind::Artists,
        },
        data,
    )
    .into_iter()
    .take(chart_share::MAX_ENTRIES)
    .map(|(title, artist, plays)| Entry { title, artist, plays })
    .collect::<Vec<_>>();
    if entries.is_empty() {
        return None;
    }
    chart_share::url(&Chart {
        kind: link_kind,
        span: link_span(period),
        entries,
    })
}

/// Trades a long chart link for its eight-character one on flaccy.link, or
/// gives the long one back when the Worker cannot be reached in four seconds.
/// Blocking: call it off the main thread.
pub fn shorten(long: &str) -> String {
    let Some((origin, code)) = long.split_once("/c/") else {
        return long.to_string();
    };
    let agent = ureq::AgentBuilder::new()
        .timeout(std::time::Duration::from_secs(4))
        .build();
    let answer = agent
        .post(&format!("{origin}/api/c"))
        .set("Content-Type", "text/plain; charset=utf-8")
        .send_string(code)
        .map_err(|err| err.to_string())
        .and_then(|response| response.into_json::<serde_json::Value>().map_err(|err| err.to_string()));
    match answer {
        Ok(body) => match body.get("url").and_then(|url| url.as_str()) {
            Some(short) if short.starts_with(origin) => short.to_string(),
            _ => long.to_string(),
        },
        Err(err) => {
            crate::logger::info("charts", &format!("chart link stayed long: {err}"));
            long.to_string()
        }
    }
}

/// The file name a saved card suggests.
pub fn file_name(kind: CardKind, period: Period) -> String {
    format!("Flaccy {} {}.png", kind.label(), share_title(period))
}

/// Draws the card as PNG bytes: 1080×1920 for a story, 1080×1350 for a post.
pub fn render(kind: CardKind, data: &RecapData, period: Period, story: bool, theme: usize) -> Option<Vec<u8>> {
    let height = if story { 640.0 } else { 450.0 };
    let surface = ImageSurface::create(
        Format::ARgb32,
        (WIDTH * SCALE) as i32,
        (height * SCALE) as i32,
    )
    .ok()?;
    let cr = Context::new(&surface).ok()?;
    cr.scale(SCALE, SCALE);
    let accent = theme_accent(theme);
    background(&cr, height, data, accent);
    chrome(&cr, height, period, story, accent);
    let mut cursor = if story { 74.0 } else { 62.0 };
    let bottom = height - 70.0;
    caption(&cr, kind.caption(), &mut cursor);
    if story {
        title(&cr, share_title(period), &mut cursor);
    }
    match kind {
        CardKind::Overview => overview(&cr, data, story, accent, cursor, bottom),
        _ => list(&cr, &rows(kind, data), data.total_plays, accent, cursor, bottom),
    }
    drop(cr);
    let mut bytes = Vec::new();
    surface.write_to_png(&mut bytes).ok()?;
    Some(bytes)
}

/// The accent of each theme the dialog offers, the Apple clients' first five.
pub const THEMES: [(f64, f64, f64); 5] = [
    ACCENT,
    (0.94, 0.55, 0.42),
    (0.45, 0.82, 0.90),
    (0.78, 0.55, 0.96),
    (0.96, 0.96, 0.96),
];

fn theme_accent(theme: usize) -> (f64, f64, f64) {
    THEMES[theme % THEMES.len()]
}

fn background(cr: &Context, height: f64, data: &RecapData, accent: (f64, f64, f64)) {
    let seed = data
        .top_artists
        .first()
        .map(|(name, _)| name.as_str())
        .unwrap_or("flaccy-chart");
    let (first, _) = crate::palette::placeholder_colors(seed);
    let base = LinearGradient::new(0.0, 0.0, WIDTH, height);
    base.add_color_stop_rgb(0.0, mix(first.0, 0.22), mix(first.1, 0.22), mix(first.2, 0.22));
    base.add_color_stop_rgb(0.55, 0.07, 0.07, 0.08);
    base.add_color_stop_rgb(1.0, 0.03, 0.03, 0.035);
    let _ = cr.set_source(&base);
    cr.rectangle(0.0, 0.0, WIDTH, height);
    let _ = cr.fill();
    let glow = RadialGradient::new(WIDTH * 0.8, 40.0, 0.0, WIDTH * 0.8, 40.0, 220.0);
    glow.add_color_stop_rgba(0.0, accent.0, accent.1, accent.2, 0.22);
    glow.add_color_stop_rgba(1.0, accent.0, accent.1, accent.2, 0.0);
    let _ = cr.set_source(&glow);
    cr.rectangle(0.0, 0.0, WIDTH, height);
    let _ = cr.fill();
}

fn mix(channel: u8, factor: f64) -> f64 {
    channel as f64 / 255.0 * factor
}

fn chrome(cr: &Context, height: f64, period: Period, story: bool, accent: (f64, f64, f64)) {
    let corner = if story { "RECAP".to_string() } else { share_title(period).to_uppercase() };
    let footer = if story {
        share_span(period, Local::now().date_naive()).to_uppercase()
    } else {
        "RECAP".to_string()
    };
    cr.set_source_rgba(1.0, 1.0, 1.0, 0.75);
    spaced(cr, MARGIN, 40.0, "FLACCY", 9.0, 2.6);
    let width = spaced_width(cr, &corner, 9.0, 2.6);
    spaced(cr, WIDTH - MARGIN - width, 40.0, &corner, 9.0, 2.6);
    let rule = height - 52.0;
    cr.set_source_rgba(1.0, 1.0, 1.0, 0.14);
    cr.rectangle(MARGIN, rule, WIDTH - 2.0 * MARGIN, 0.5);
    let _ = cr.fill();
    cr.set_source_rgba(1.0, 1.0, 1.0, 0.6);
    spaced(cr, MARGIN, rule + 22.0, &footer, 8.0, 2.2);
    cr.set_source_rgb(accent.0, accent.1, accent.2);
    sparkle(cr, WIDTH - MARGIN - 5.0, rule + 18.0, 5.0);
}

fn caption(cr: &Context, value: &str, cursor: &mut f64) {
    cr.set_source_rgba(1.0, 1.0, 1.0, 0.6);
    spaced(cr, MARGIN, *cursor + 10.0, value, 9.0, 2.4);
    *cursor += 22.0;
}

fn title(cr: &Context, value: &str, cursor: &mut f64) {
    cr.set_source_rgb(1.0, 1.0, 1.0);
    let mut size = 40.0;
    font(cr, size, true);
    while width_of(cr, value) > WIDTH - 2.0 * MARGIN && size > 22.0 {
        size -= 2.0;
        font(cr, size, true);
    }
    show(cr, MARGIN, *cursor + size * 0.85, value);
    *cursor += size + 18.0;
}

fn list(cr: &Context, rows: &[(String, String, i64)], total: i64, accent: (f64, f64, f64), mut cursor: f64, bottom: f64) {
    let Some((first, rest)) = rows.split_first() else {
        return;
    };
    let hero = 72.0;
    tile(cr, MARGIN, cursor, hero, &first.0);
    let x = MARGIN + hero + 16.0;
    let room = WIDTH - MARGIN - x;
    cr.set_source_rgb(accent.0, accent.1, accent.2);
    font(cr, 13.0, true);
    show(cr, x, cursor + 18.0, "#1");
    cr.set_source_rgb(1.0, 1.0, 1.0);
    font(cr, 19.0, true);
    show(cr, x, cursor + 42.0, &fit(cr, &first.0, room));
    let mut detail = plays_label(first.2);
    if total > 0 {
        detail.push_str(&format!(" · {}% of plays", (first.2 * 100 + total / 2) / total));
    }
    let line = if first.1.is_empty() { detail } else { format!("{} · {}", first.1, plays_label(first.2)) };
    cr.set_source_rgb(accent.0, accent.1, accent.2);
    font(cr, 10.5, false);
    show(cr, x, cursor + 61.0, &fit(cr, &line, room));
    cursor += hero + 18.0;

    let step = 44.0;
    let most = rest.first().map(|row| row.2).unwrap_or(1).max(1) as f64;
    for (index, row) in rest.iter().enumerate() {
        if cursor + step > bottom {
            break;
        }
        rule(cr, cursor);
        let y = cursor + 7.0;
        cr.set_source_rgb(accent.0, accent.1, accent.2);
        font(cr, 15.0, true);
        show(cr, MARGIN, y + 21.0, &format!("{}", index + 2));
        tile(cr, MARGIN + 28.0, y, 30.0, &row.0);
        let x = MARGIN + 70.0;
        let count = row.2.to_string();
        font(cr, 10.0, false);
        let count_width = width_of(cr, &count);
        cr.set_source_rgba(1.0, 1.0, 1.0, 0.6);
        show(cr, WIDTH - MARGIN - count_width, y + 15.0, &count);
        let room = WIDTH - MARGIN - x - count_width - 10.0;
        cr.set_source_rgb(1.0, 1.0, 1.0);
        font(cr, 12.5, true);
        let name = if row.1.is_empty() { row.0.clone() } else { format!("{} · {}", row.0, row.1) };
        show(cr, x, y + 15.0, &fit(cr, &name, room));
        let bar = WIDTH - MARGIN - x - 12.0;
        cr.set_source_rgba(1.0, 1.0, 1.0, 0.1);
        cr.rectangle(x, y + 24.0, bar, 2.0);
        let _ = cr.fill();
        cr.set_source_rgba(accent.0, accent.1, accent.2, 0.85);
        cr.rectangle(x, y + 24.0, bar * (row.2 as f64 / most).clamp(0.04, 1.0), 2.0);
        let _ = cr.fill();
        cursor += step;
    }
    rule(cr, cursor);
}

fn overview(cr: &Context, data: &RecapData, story: bool, accent: (f64, f64, f64), mut cursor: f64, bottom: f64) {
    let stats = [
        (format_count(data.total_minutes), "MINUTES"),
        (format_count(data.total_plays), "PLAYS"),
        (data.streak_days.to_string(), "DAY STREAK"),
    ];
    let column = (WIDTH - 2.0 * MARGIN) / 3.0;
    for (index, (value, label)) in stats.iter().enumerate() {
        let x = MARGIN + column * index as f64;
        cr.set_source_rgb(1.0, 1.0, 1.0);
        font(cr, 26.0, true);
        show(cr, x, cursor + 26.0, value);
        cr.set_source_rgba(1.0, 1.0, 1.0, 0.55);
        spaced(cr, x, cursor + 44.0, label, 7.5, 1.6);
    }
    cursor += 66.0;
    let picks = [
        ("TOP ARTIST", data.top_artists.first().map(|(name, plays)| (name.clone(), String::new(), *plays))),
        ("TOP TRACK", data.top_tracks.first().map(|(joined, plays)| {
            let (title, artist) = split_joined(joined);
            (title.to_string(), artist.to_string(), *plays)
        })),
        ("TOP ALBUM", data.top_albums.first().map(|(joined, plays)| {
            let (title, artist) = split_joined(joined);
            (title.to_string(), artist.to_string(), *plays)
        })),
    ];
    let size = if story { 64.0 } else { 52.0 };
    for (label, pick) in picks {
        let Some((name, artist, plays)) = pick else { continue };
        if cursor + size + 14.0 > bottom - if story { 56.0 } else { 0.0 } {
            break;
        }
        rule(cr, cursor);
        cursor += 12.0;
        tile(cr, MARGIN, cursor, size, &name);
        let x = MARGIN + size + 14.0;
        let room = WIDTH - MARGIN - x;
        cr.set_source_rgb(accent.0, accent.1, accent.2);
        spaced(cr, x, cursor + 14.0, label, 7.5, 1.8);
        cr.set_source_rgb(1.0, 1.0, 1.0);
        font(cr, if story { 17.0 } else { 15.0 }, true);
        show(cr, x, cursor + 34.0, &fit(cr, &name, room));
        cr.set_source_rgba(1.0, 1.0, 1.0, 0.6);
        font(cr, 10.0, false);
        let detail = if artist.is_empty() { plays_label(plays) } else { format!("{artist} · {}", plays_label(plays)) };
        show(cr, x, cursor + 50.0, &fit(cr, &detail, room));
        cursor += size + 2.0;
    }
    if story && !data.persona.is_empty() {
        let label = data.persona.to_uppercase();
        font(cr, 10.0, true);
        let width = width_of(cr, &label) + 32.0;
        let y = bottom - 38.0;
        cr.set_source_rgba(accent.0, accent.1, accent.2, 0.18);
        rounded(cr, (WIDTH - width) / 2.0, y, width, 28.0, 14.0);
        let _ = cr.fill();
        cr.set_source_rgb(accent.0, accent.1, accent.2);
        show(cr, (WIDTH - width) / 2.0 + 16.0, y + 18.0, &label);
    }
}

fn plays_label(plays: i64) -> String {
    if plays == 1 { "1 play".into() } else { format!("{plays} plays") }
}

fn format_count(value: i64) -> String {
    let digits = value.max(0).to_string();
    let mut out = String::new();
    for (index, ch) in digits.chars().enumerate() {
        if index > 0 && (digits.len() - index) % 3 == 0 {
            out.push(',');
        }
        out.push(ch);
    }
    out
}

/// A square in the name's own placeholder colours with its initial, where the
/// Apple clients draw the cover or the artist's picture.
fn tile(cr: &Context, x: f64, y: f64, size: f64, name: &str) {
    let (first, second) = crate::palette::placeholder_colors(name);
    let gradient = LinearGradient::new(x, y, x + size, y + size);
    gradient.add_color_stop_rgb(0.0, mix(first.0, 1.0), mix(first.1, 1.0), mix(first.2, 1.0));
    gradient.add_color_stop_rgb(1.0, mix(second.0, 0.8), mix(second.1, 0.8), mix(second.2, 0.8));
    let _ = cr.set_source(&gradient);
    rounded(cr, x, y, size, size, size * 0.16);
    let _ = cr.fill();
    let initial: String = name.chars().find(|c| c.is_alphanumeric()).map(|c| c.to_uppercase().collect()).unwrap_or_default();
    cr.set_source_rgba(1.0, 1.0, 1.0, 0.92);
    font(cr, size * 0.42, true);
    let width = width_of(cr, &initial);
    show(cr, x + (size - width) / 2.0, y + size * 0.65, &initial);
}

fn rule(cr: &Context, y: f64) {
    cr.set_source_rgba(1.0, 1.0, 1.0, 0.1);
    cr.rectangle(MARGIN, y, WIDTH - 2.0 * MARGIN, 0.5);
    let _ = cr.fill();
}

fn sparkle(cr: &Context, cx: f64, cy: f64, r: f64) {
    cr.move_to(cx, cy - r);
    cr.curve_to(cx + r * 0.15, cy - r * 0.15, cx + r * 0.15, cy - r * 0.15, cx + r, cy);
    cr.curve_to(cx + r * 0.15, cy + r * 0.15, cx + r * 0.15, cy + r * 0.15, cx, cy + r);
    cr.curve_to(cx - r * 0.15, cy + r * 0.15, cx - r * 0.15, cy + r * 0.15, cx - r, cy);
    cr.curve_to(cx - r * 0.15, cy - r * 0.15, cx - r * 0.15, cy - r * 0.15, cx, cy - r);
    cr.close_path();
    let _ = cr.fill();
}

fn rounded(cr: &Context, x: f64, y: f64, w: f64, h: f64, r: f64) {
    cr.new_sub_path();
    cr.arc(x + w - r, y + r, r, -FRAC_PI_2, 0.0);
    cr.arc(x + w - r, y + h - r, r, 0.0, FRAC_PI_2);
    cr.arc(x + r, y + h - r, r, FRAC_PI_2, PI);
    cr.arc(x + r, y + r, r, PI, 3.0 * FRAC_PI_2);
    cr.close_path();
}

fn font(cr: &Context, size: f64, bold: bool) {
    cr.select_font_face(
        FONT,
        gtk::cairo::FontSlant::Normal,
        if bold { gtk::cairo::FontWeight::Bold } else { gtk::cairo::FontWeight::Normal },
    );
    cr.set_font_size(size);
}

fn show(cr: &Context, x: f64, y: f64, value: &str) {
    cr.move_to(x, y);
    let _ = cr.show_text(value);
}

fn width_of(cr: &Context, value: &str) -> f64 {
    cr.text_extents(value).map(|e| e.x_advance()).unwrap_or(0.0)
}

/// Letter-spaced bold capitals, the chrome's look.
fn spaced(cr: &Context, x: f64, y: f64, value: &str, size: f64, tracking: f64) {
    font(cr, size, true);
    let mut at = x;
    for ch in value.chars() {
        let glyph = ch.to_string();
        show(cr, at, y, &glyph);
        at += width_of(cr, &glyph) + tracking;
    }
}

fn spaced_width(cr: &Context, value: &str, size: f64, tracking: f64) -> f64 {
    font(cr, size, true);
    value.chars().map(|ch| width_of(cr, &ch.to_string()) + tracking).sum::<f64>() - tracking
}

/// `value` cut to `room` points with an ellipsis.
fn fit(cr: &Context, value: &str, room: f64) -> String {
    if width_of(cr, value) <= room {
        return value.to_string();
    }
    let mut chars: Vec<char> = value.chars().collect();
    while !chars.is_empty() {
        chars.pop();
        let candidate: String = chars.iter().collect::<String>().trim_end().to_string() + "…";
        if width_of(cr, &candidate) <= room {
            return candidate;
        }
    }
    "…".into()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn empty() -> RecapData {
        RecapData {
            total_plays: 0,
            total_minutes: 0,
            top_artists: Vec::new(),
            top_albums: Vec::new(),
            top_tracks: Vec::new(),
            clock: [0; 24],
            streak_days: 0,
            persona: "",
            heatmap: Default::default(),
            heatmap_start: None,
            period_start: None,
            previous: None,
            has_history: false,
        }
    }

    fn sample() -> RecapData {
        RecapData {
            total_plays: 120,
            total_minutes: 431,
            top_artists: vec![
                ("Massive Attack".into(), 42),
                ("Portishead".into(), 30),
                ("Tricky".into(), 21),
                ("Burial".into(), 17),
                ("Boards of Canada".into(), 12),
                ("Sigur Rós".into(), 9),
                ("Björk".into(), 8),
                ("Mazzy Star".into(), 6),
                ("Slowdive".into(), 5),
                ("Cocteau Twins".into(), 3),
            ],
            top_albums: vec![
                ("Blue Lines — Massive Attack".into(), 20),
                ("Dummy — Portishead".into(), 12),
                ("Maxinquaye — Tricky".into(), 9),
            ],
            top_tracks: vec![("Teardrop — Massive Attack".into(), 9), ("Roads — Portishead".into(), 7)],
            streak_days: 4,
            persona: "Night Owl",
            has_history: true,
            ..empty()
        }
    }

    #[test]
    fn spans_read_like_the_apple_clients() {
        let end = NaiveDate::from_ymd_opt(2026, 12, 19).unwrap();
        assert_eq!(share_span(Period::Week, end), "Dec 13 – Dec 19, 2026");
        assert_eq!(share_span(Period::Month, end), "Nov 20 – Dec 19, 2026");
        assert_eq!(share_span(Period::Year, end), "Dec 19, 2025 – Dec 19, 2026");
        assert_eq!(share_span(Period::AllTime, end), "As of Dec 19, 2026");
    }

    #[test]
    fn joined_rows_split_on_the_last_separator() {
        assert_eq!(split_joined("A — B — Artist"), ("A — B", "Artist"));
        assert_eq!(split_joined("Untitled"), ("Untitled", ""));
    }

    #[test]
    fn album_link_decodes_to_title_and_artist() {
        let url = link(CardKind::Albums, &sample(), Period::Month).unwrap();
        let code = url.rsplit('/').next().unwrap();
        let chart = chart_share::chart_from_code(code).unwrap();
        assert_eq!(chart.kind, LinkKind::Albums);
        assert_eq!(chart.span, Span::Month);
        assert_eq!(chart.entries[0].title, "Blue Lines");
        assert_eq!(chart.entries[0].artist, "Massive Attack");
    }

    #[test]
    fn every_kind_renders_at_full_size() {
        for kind in ALL_KINDS {
            for story in [true, false] {
                let png = render(kind, &sample(), Period::Month, story, 0).unwrap();
                if let Some(dir) = std::env::var_os("FLACCY_CHART_CARD_DIR") {
                    let shape = if story { "story" } else { "post" };
                    std::fs::write(std::path::Path::new(&dir).join(format!("{}-{shape}.png", kind.label())), &png).unwrap();
                }
                let surface = ImageSurface::create_from_png(&mut png.as_slice()).unwrap();
                assert_eq!(surface.width(), 1080);
                assert_eq!(surface.height(), if story { 1920 } else { 1350 });
            }
        }
    }

    #[test]
    fn an_empty_period_has_nothing_to_share() {
        let empty = empty();
        assert!(ALL_KINDS.iter().all(|kind| !has_content(*kind, &empty)));
        assert!(link(CardKind::Artists, &empty, Period::Week).is_none());
    }
}
