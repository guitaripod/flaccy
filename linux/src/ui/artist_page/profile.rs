//! What MusicBrainz, Wikipedia and Wikidata add to the artist page: the words
//! over and under the name (a band and where it formed, when it formed and
//! how many play in it), the members as round portraits that open their own
//! pages, the facts and links under About, and the line naming every source.
//! Mirrors the Apple clients' `ArtistPageCopy`.

use super::{decode_photo, Arrival, Page, PORTRAIT_SIDE};
use crate::library::{Album, Library};
use crate::ui::discover::cite;
use crate::ui::{context, home_parts, Ui};
use flaccy_library::artist_profile::{self, ArtistStory, ProfileRecord};
use adw::prelude::*;
use flaccy_shared::artist::profile::{
    ArtistKind, ArtistLife, ArtistLink, ArtistMember, ArtistProfile, LinkKind, MembershipStatus,
    PartialDate, GENRE_LIMIT,
};
use flaccy_shared::dotted_line::dots_kept;
use gtk::{gdk, pango};
use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Rc;

const MEMBER_PORTRAIT: i32 = 136;
pub(crate) const USER_AGENT: &str = "flaccy/1.0 (https://github.com/guitaripod/flaccy)";
/// How many of the artist's records, the fullest first, the profile lookup may
/// ask MusicBrainz about.
const PROFILE_RECORDS: usize = 2;
const FACT_WIDTH: i32 = 230;
/// How wide a fact may be before its words go on in another line.
const WIDEST_FACT: f64 = 252.0;
const ROLE_LIMIT: usize = 3;
const MONTHS: [&str; 12] = [
    "January",
    "February",
    "March",
    "April",
    "May",
    "June",
    "July",
    "August",
    "September",
    "October",
    "November",
    "December",
];

pub fn kind_text(kind: ArtistKind) -> &'static str {
    match kind {
        ArtistKind::Person => "Solo Artist",
        ArtistKind::Group => "Band",
        ArtistKind::Orchestra => "Orchestra",
        ArtistKind::Choir => "Choir",
        ArtistKind::Character => "Character",
        ArtistKind::Other => "Artist",
    }
}

/// The small capitals over the name: "Band · Aberdeen".
pub fn eyebrow(profile: &ArtistProfile) -> String {
    let place = profile.begin_area.as_ref().or(profile.area.as_ref());
    std::iter::once(kind_text(profile.kind).to_string())
        .chain(place.cloned())
        .collect::<Vec<_>>()
        .join("  ·  ")
}

/// The line under the name: when a band formed and how many play in it, or
/// when a person was born and their age.
pub fn life_line(profile: &ArtistProfile, today: PartialDate) -> Option<String> {
    match profile.life(today) {
        ArtistLife::Person {
            born,
            died,
            has_died,
            age,
            ..
        } => {
            let born = born?;
            if let (true, Some(died)) = (has_died, died) {
                return Some(format!("{}–{}", born.year, died.year));
            }
            let line = format!("Born {}", format_date(born));
            Some(match age.filter(|_| !has_died) {
                Some(age) => format!("{line}  ·  Age {age}"),
                None => line,
            })
        }
        ArtistLife::Group {
            formed,
            disbanded,
            has_disbanded,
            ..
        } => {
            let formed = formed?;
            if has_disbanded {
                return Some(match disbanded {
                    Some(disbanded) => format!("{}–{}", formed.year, disbanded.year),
                    None => format!("Formed {}  ·  Disbanded", formed.year),
                });
            }
            let members = profile.current_member_count();
            Some(if members > 1 {
                format!("Formed {}  ·  {members} members", formed.year)
            } else {
                format!("Formed {}", formed.year)
            })
        }
    }
}

/// "August 18, 1971", "August 1971" or "1971", as much as is known.
pub fn format_date(date: PartialDate) -> String {
    let month = date
        .month
        .and_then(|month| MONTHS.get(month.checked_sub(1)? as usize));
    match (month, date.day) {
        (Some(month), Some(day)) => format!("{month} {day}, {}", date.year),
        (Some(month), None) => format!("{month} {}", date.year),
        _ => date.year.to_string(),
    }
}

pub fn today() -> PartialDate {
    use chrono::Datelike;
    let now = chrono::Local::now().date_naive();
    PartialDate::new(now.year(), Some(now.month()), Some(now.day()))
}

pub fn role(key: &str) -> String {
    match key {
        "vocals" => "Vocals".to_string(),
        "guitar" => "Guitar".to_string(),
        "bass" => "Bass".to_string(),
        "drums" => "Drums".to_string(),
        "keyboards" => "Keyboards".to_string(),
        "synthesizer" => "Synthesizer".to_string(),
        "piano" => "Piano".to_string(),
        "percussion" => "Percussion".to_string(),
        "turntables" => "Turntables".to_string(),
        other => {
            let mut chars = other.chars();
            chars
                .next()
                .map(|first| first.to_uppercase().chain(chars).collect())
                .unwrap_or_default()
        }
    }
}

/// "Vocals, Guitar and Bass".
pub fn roles(member: &ArtistMember) -> Option<String> {
    let words: Vec<String> = member.roles.iter().take(ROLE_LIMIT).map(|key| role(key)).collect();
    match words.as_slice() {
        [] => None,
        [one] => Some(one.clone()),
        [rest @ .., last] => Some(format!("{} and {last}", rest.join(", "))),
    }
}

/// "1987–1994", "Since 2003".
pub fn years(member: &ArtistMember) -> Option<String> {
    let first = member.first_year()?;
    if member.status == MembershipStatus::Current {
        return Some(format!("Since {first}"));
    }
    Some(match member.last_year() {
        Some(last) if last != first => format!("{first}–{last}"),
        _ => first.to_string(),
    })
}

pub fn link_label(kind: LinkKind) -> &'static str {
    match kind {
        LinkKind::Official => "Official Website",
        LinkKind::Bandcamp => "Bandcamp",
        LinkKind::Soundcloud => "SoundCloud",
        LinkKind::Youtube => "YouTube",
        LinkKind::Instagram => "Instagram",
        LinkKind::X => "X",
        LinkKind::Tiktok => "TikTok",
        LinkKind::Facebook => "Facebook",
        LinkKind::Bluesky => "Bluesky",
        LinkKind::Discogs => "Discogs",
    }
}

fn link_icon(kind: LinkKind) -> &'static str {
    match kind {
        LinkKind::Official => "web-browser-symbolic",
        LinkKind::Bandcamp | LinkKind::Soundcloud => "audio-x-generic-symbolic",
        LinkKind::Youtube | LinkKind::Tiktok => "video-x-generic-symbolic",
        LinkKind::Instagram => "camera-photo-symbolic",
        LinkKind::X | LinkKind::Facebook | LinkKind::Bluesky => "system-users-symbolic",
        LinkKind::Discogs => "media-optical-symbolic",
    }
}

/// One labelled fact of the About section.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Fact {
    pub label: String,
    pub value: String,
}

fn fact(label: &str, value: String) -> Fact {
    Fact {
        label: label.to_string(),
        value,
    }
}

/// The genres MusicBrainz gives, else Last.fm's tags.
pub fn genres(profile: Option<&ArtistProfile>, tags: &[String]) -> Vec<String> {
    match profile.filter(|profile| !profile.genres.is_empty()) {
        Some(profile) => profile.genres.clone(),
        None => tags.iter().take(GENRE_LIMIT).cloned().collect(),
    }
}

/// Born or formed, died or disbanded, where, the genres and Last.fm's reach:
/// only what is known.
pub fn facts(
    profile: Option<&ArtistProfile>,
    genres: &[String],
    reach: Option<(u64, u64)>,
    today: PartialDate,
) -> Vec<Fact> {
    let mut facts = Vec::new();
    if let Some(profile) = profile {
        match profile.life(today) {
            ArtistLife::Person {
                born,
                died,
                has_died,
                birthplace,
                age,
            } => {
                if let Some(born) = born {
                    let value = match age.filter(|_| !has_died) {
                        Some(age) => format!("{} (Age {age})", format_date(born)),
                        None => format_date(born),
                    };
                    facts.push(fact("Born", value));
                }
                if let (true, Some(died)) = (has_died, died) {
                    let value = match age {
                        Some(age) => format!("{} (Age {age})", format_date(died)),
                        None => format_date(died),
                    };
                    facts.push(fact("Died", value));
                }
                if let Some(birthplace) = birthplace {
                    facts.push(fact("Birthplace", birthplace));
                }
            }
            ArtistLife::Group {
                formed,
                disbanded,
                has_disbanded,
                origin,
            } => {
                if let Some(formed) = formed {
                    facts.push(fact("Formed", format_date(formed)));
                }
                if has_disbanded {
                    facts.push(fact(
                        "Disbanded",
                        disbanded.map(format_date).unwrap_or_else(|| "—".to_string()),
                    ));
                }
                if let Some(origin) = origin {
                    facts.push(fact("Origin", origin));
                }
            }
        }
    }
    if !genres.is_empty() {
        facts.push(fact("Genres", english_list(genres)));
    }
    if let Some((listeners, plays)) = reach.filter(|(listeners, _)| *listeners > 0) {
        facts.push(fact(
            "Last.fm",
            format!(
                "{} listeners  ·  {} plays",
                super::people::compact(listeners),
                super::people::compact(plays)
            ),
        ));
    }
    facts
}

fn english_list(words: &[String]) -> String {
    match words {
        [] => String::new(),
        [one] => one.clone(),
        [first, second] => format!("{first} and {second}"),
        [rest @ .., last] => format!("{}, and {last}", rest.join(", ")),
    }
}

/// The members rail and, for a band still going, the former members rail;
/// for a person, the bands they are in.
pub fn member_rails(profile: &ArtistProfile) -> Vec<(&'static str, Vec<ArtistMember>)> {
    if profile.kind.is_person_like() {
        return if profile.member_of.is_empty() {
            Vec::new()
        } else {
            vec![("Member Of", profile.member_of.clone())]
        };
    }
    if profile.ended {
        return if profile.members.is_empty() {
            Vec::new()
        } else {
            vec![("Members", profile.members.clone())]
        };
    }
    let (former, current): (Vec<ArtistMember>, Vec<ArtistMember>) = profile
        .members
        .iter()
        .cloned()
        .partition(|member| member.status == MembershipStatus::Former);
    [("Members", current), ("Former Members", former)]
        .into_iter()
        .filter(|(_, members)| !members.is_empty())
        .collect()
}

/// The line naming where the page's words came from.
pub fn sources(profile: bool, story: bool, last_fm: bool, portraits: bool) -> Option<String> {
    let parts: Vec<&str> = [
        (profile, "Details from MusicBrainz"),
        (story, "Story from Wikipedia"),
        (portraits, "Member photos from Wikimedia Commons"),
        (last_fm, "Listeners from Last.fm"),
    ]
    .into_iter()
    .filter_map(|(shown, text)| shown.then_some(text))
    .collect();
    (!parts.is_empty()).then(|| parts.join("  ·  "))
}

pub fn musicbrainz_url(mbid: &str) -> String {
    format!("https://musicbrainz.org/artist/{mbid}")
}

pub fn open_url(ui: &Rc<Ui>, url: &str) {
    gtk::UriLauncher::new(url).launch(
        Some(&ui.window),
        None::<&gtk::gio::Cancellable>,
        |result| {
            if let Err(err) = result {
                crate::logger::warn("ui", &format!("browser launch failed: {err}"));
            }
        },
    );
}

/// The member rails: round portraits, initials until Wikidata's photo lands,
/// each opening the member's (or the band's) own page.
pub struct MemberRails {
    pub widget: gtk::Box,
    avatars: RefCell<HashMap<String, adw::Avatar>>,
}

impl MemberRails {
    pub fn new(
        rails: &[(&'static str, Vec<ArtistMember>)],
        page: &gtk::ScrolledWindow,
        open: Rc<dyn Fn(&str, &str)>,
    ) -> Option<Self> {
        if rails.is_empty() {
            return None;
        }
        let widget = gtk::Box::new(gtk::Orientation::Vertical, 32);
        let mut avatars = HashMap::new();
        for (title, members) in rails {
            let rail = gtk::Box::new(gtk::Orientation::Vertical, 12);
            rail.append(&super::discography::section_heading(title));
            let tiles: Vec<gtk::Widget> = members
                .iter()
                .map(|member| {
                    let avatar = adw::Avatar::new(MEMBER_PORTRAIT, Some(&member.name), true);
                    avatar.add_css_class("artist-portrait");
                    avatars.insert(member.mbid.to_lowercase(), avatar.clone());
                    member_tile(member, &avatar, Rc::clone(&open))
                })
                .collect();
            rail.append(&home_parts::shelf(tiles, page));
            widget.append(&rail);
        }
        Some(Self {
            widget,
            avatars: RefCell::new(avatars),
        })
    }

    pub fn mbids(rails: &[(&'static str, Vec<ArtistMember>)]) -> Vec<String> {
        rails
            .iter()
            .flat_map(|(_, members)| members.iter().map(|member| member.mbid.to_lowercase()))
            .collect()
    }

    pub fn set_photo(&self, mbid: &str, texture: &gdk::Texture) {
        if let Some(avatar) = self.avatars.borrow().get(&mbid.to_lowercase()) {
            avatar.set_custom_image(Some(texture));
        }
    }
}

fn member_tile(member: &ArtistMember, avatar: &adw::Avatar, open: Rc<dyn Fn(&str, &str)>) -> gtk::Widget {
    let column = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(4)
        .width_request(MEMBER_PORTRAIT + 16)
        .build();
    column.append(avatar);
    let title = gtk::Label::builder()
        .label(&member.name)
        .ellipsize(pango::EllipsizeMode::End)
        .max_width_chars(16)
        .margin_top(8)
        .build();
    title.add_css_class("home-tile-title");
    column.append(&title);
    for (line, class) in [(roles(member), "caption"), (years(member), "numeric")] {
        if let Some(line) = line {
            let label = gtk::Label::builder()
                .label(&line)
                .ellipsize(pango::EllipsizeMode::End)
                .max_width_chars(18)
                .build();
            label.add_css_class("dim");
            label.add_css_class("caption");
            label.add_css_class(class);
            column.append(&label);
        }
    }
    let button = gtk::Button::builder().child(&column).build();
    button.add_css_class("flat");
    button.add_css_class("artist-portrait-tile");
    button.set_tooltip_text(Some(&member.name));
    button.update_property(&[gtk::accessible::Property::Label(&member.name)]);
    {
        let (name, mbid) = (member.name.clone(), member.mbid.clone());
        button.connect_clicked(move |_| open(&name, &mbid));
    }
    context::attach_artist_context_menu(&button, member.name.clone());
    button.upcast()
}

/// The facts as label over value, as many to a line as the width holds.
pub fn facts_grid(facts: &[Fact]) -> Option<gtk::Widget> {
    if facts.is_empty() {
        return None;
    }
    let grid = adw::WrapBox::builder().child_spacing(20).line_spacing(14).build();
    grid.add_css_class("artist-facts");
    for fact in facts {
        let cell = gtk::Box::builder()
            .orientation(gtk::Orientation::Vertical)
            .spacing(2)
            .width_request(FACT_WIDTH)
            .build();
        let label = gtk::Label::builder()
            .label(fact.label.to_uppercase())
            .xalign(0.0)
            .build();
        label.add_css_class("artist-fact-label");
        let value = gtk::Label::builder()
            .label(dots_kept(&fact.value))
            .xalign(0.0)
            .wrap(true)
            .build();
        value.add_css_class("artist-fact-value");
        cell.append(&label);
        cell.append(&no_wider_than_a_fact(&value));
        cell.update_property(&[gtk::accessible::Property::Label(&format!("{}: {}", fact.label, fact.value))]);
        grid.append(&cell);
    }
    Some(grid.upcast())
}

/// Holds `words` to a fact's width. `max_width_chars` would do the same with a flaw: such a label names one line as the
/// least height it can have and still takes three at any width, and a row that asks how narrow it can be at a given
/// height then finds no answer. The About card came out as low as its photo, with the facts running out of it.
fn no_wider_than_a_fact(words: &gtk::Label) -> adw::Clamp {
    let widest = (WIDEST_FACT * crate::ui::ui_scale::current()).round() as i32;
    adw::Clamp::builder().maximum_size(widest).tightening_threshold(widest).child(words).build()
}

/// The artist's own sites and profiles, as pills that open them.
pub fn links_row(ui: &Rc<Ui>, links: &[ArtistLink]) -> Option<gtk::Widget> {
    if links.is_empty() {
        return None;
    }
    let row = adw::WrapBox::builder().child_spacing(8).line_spacing(8).build();
    for link in links {
        let content = adw::ButtonContent::builder()
            .icon_name(link_icon(link.kind))
            .label(link_label(link.kind))
            .build();
        let button = gtk::Button::builder().child(&content).build();
        button.add_css_class("pill");
        button.add_css_class("artist-link-pill");
        button.set_tooltip_text(Some(&link.url));
        let (ui, url) = (Rc::clone(ui), link.url.clone());
        button.connect_clicked(move |_| open_url(&ui, &url));
        row.append(&button);
    }
    Some(row.upcast())
}

impl Page {
    pub(super) fn story(&self) -> Option<ArtistStory> {
        self.record.borrow().as_ref()?.story.clone()
    }

    pub(super) fn show_profile(self: &Rc<Self>, record: ProfileRecord) {
        let Some(found) = record.profile.clone() else {
            *self.record.borrow_mut() = Some(record);
            self.refresh_about();
            return;
        };
        *self.mbid.borrow_mut() = Some(found.mbid.clone());
        self.lacking.know(&found.mbid);
        self.hero.set_profile(
            &eyebrow(&found),
            life_line(&found, today()).as_deref(),
        );
        if let Some(story) = record.story.as_ref() {
            self.about.set_bio(Some(&story.text), &[story_link(story)]);
        }
        *self.record.borrow_mut() = Some(record);
        let rails = member_rails(&found);
        let open: Rc<dyn Fn(&str, &str)> = {
            let ui = Rc::clone(&self.ui);
            Rc::new(move |name: &str, mbid: &str| {
                super::push_artist_page_with_mbid(&ui, name, Some(mbid.to_string()))
            })
        };
        while let Some(child) = self.rails_slot.first_child() {
            self.rails_slot.remove(&child);
        }
        let shown = MemberRails::new(&rails, &self.scroll, open);
        if let Some(shown) = shown.as_ref() {
            self.rails_slot.append(&shown.widget);
        }
        self.rails_slot.set_visible(shown.is_some());
        *self.rails.borrow_mut() = shown;
        self.refresh_about();
    }

    /// The facts and links under About, from what MusicBrainz and Last.fm
    /// have said so far.
    pub(super) fn refresh_about(&self) {
        let record = self.record.borrow();
        let found = record.as_ref().and_then(|record| record.profile.as_ref());
        let genres = genres(found, &self.tags.borrow());
        let facts = facts(found, &genres, self.reach.get(), today());
        let links = found.and_then(|found| links_row(&self.ui, &found.links));
        self.about.set_details(facts_grid(&facts), links);
        drop(record);
        self.refresh_footer();
    }

    pub(super) fn refresh_footer(&self) {
        let record = self.record.borrow();
        let found = record.as_ref().is_some_and(|record| record.profile.is_some());
        let story = record.as_ref().is_some_and(|record| record.story.is_some());
        let last_fm = self.reach.get().is_some() || (!story && self.lastfm_bio.get());
        let line = sources(found, story, last_fm, self.portraits_shown.get());
        let article = record.as_ref().and_then(|record| record.story.as_ref()).map(|story| story.url.as_str());
        cite(&self.footer, &dots_kept(line.as_deref().unwrap_or_default()), article);
        self.footer.set_visible(line.is_some());
    }
}

/// Asks MusicBrainz, Wikipedia and Wikidata on a worker thread: the profile
/// first (from the cache while it is fresh), then each member's portrait.
pub(super) fn gather(page: &Rc<Page>, library: &Library, credited: &[usize]) {
    let artist = page.artist.clone();
    let mbid = page.mbid.borrow().clone();
    let mut records: Vec<&Album> = credited.iter().map(|&index| &library.albums[index]).collect();
    records.sort_by_key(|album| std::cmp::Reverse(album.tracks.len()));
    let records: Vec<String> = records
        .into_iter()
        .take(PROFILE_RECORDS)
        .map(|album| album.title.clone())
        .collect();
    let (tx, rx) = async_channel::unbounded::<Arrival>();
    std::thread::Builder::new()
        .name("flaccy-artist-profile".into())
        .spawn(move || {
            let sources = artist_profile::Sources::new(USER_AGENT);
            let now = chrono::Utc::now().timestamp();
            let record = sources.profile(&artist, mbid.as_deref(), &records, now);
            let members = record
                .profile
                .as_ref()
                .map(|found| MemberRails::mbids(&member_rails(found)))
                .unwrap_or_default();
            if tx.send_blocking(Arrival::Profile(record)).is_err() || members.is_empty() {
                return;
            }
            for (mbid, url) in sources.portraits(&members, now) {
                if tx.is_closed() {
                    return;
                }
                let photo = portrait_bytes(&sources, &url).and_then(|data| decode_photo(&data, PORTRAIT_SIDE));
                if let Some(photo) = photo {
                    let _ = tx.send_blocking(Arrival::MemberPortrait(mbid, photo));
                }
            }
        })
        .ok();
    super::listen(page, rx);
}

/// A member's portrait from the XDG cache, or from Wikimedia Commons into it.
fn portrait_bytes(sources: &artist_profile::Sources, url: &str) -> Option<Vec<u8>> {
    let portraits = crate::caches::member_portraits();
    let name = format!("{:016x}", crate::palette::fnv1a_64(url));
    if let Some(data) = portraits.read(&name) {
        return Some(data);
    }
    let data = sources.commons_file(url)?;
    let _ = portraits.keep(&name, &data);
    Some(data)
}

/// The artist's page on Last.fm, where its biography comes from.
pub(super) fn lastfm_url(artist: &str) -> String {
    let path: String = artist
        .bytes()
        .map(|byte| match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' => (byte as char).to_string(),
            b' ' => "+".to_string(),
            other => format!("%{other:02X}"),
        })
        .collect();
    format!("https://www.last.fm/music/{path}")
}

#[cfg(test)]
mod tests {
    use super::*;

    macro_rules! fixture {
        ($name:literal) => {
            include_str!(concat!(
                "../../../../Core/FlaccyCore/Tests/FlaccyCoreTests/Fixtures/MusicBrainz/",
                $name,
                ".json"
            ))
        };
    }

    const TODAY: PartialDate = PartialDate {
        year: 2026,
        month: Some(12),
        day: Some(11),
    };

    #[test]
    fn a_band_still_going_reads_its_kind_place_and_members() {
        let profile = ArtistProfile::decode(fixture!("artist-beach-house")).unwrap();
        assert_eq!(eyebrow(&profile), "Band  ·  Baltimore");
        assert_eq!(
            life_line(&profile, TODAY).as_deref(),
            Some("Formed 2004  ·  2 members")
        );
        let rails = member_rails(&profile);
        assert_eq!(rails.len(), 1);
        assert_eq!(rails[0].0, "Members");
        assert_eq!(rails[0].1.len(), 2);
    }

    #[test]
    fn a_band_that_ended_reads_its_years_and_every_member() {
        let profile = ArtistProfile::decode(fixture!("artist-nirvana")).unwrap();
        assert_eq!(life_line(&profile, TODAY).as_deref(), Some("1987–1994"));
        let rails = member_rails(&profile);
        assert_eq!(rails.len(), 1);
        assert!(rails[0].1.iter().any(|member| member.name == "Kurt Cobain"));
        let facts = facts(Some(&profile), &["grunge".to_string()], Some((4_100_000, 182_300_000)), TODAY);
        let labels: Vec<&str> = facts.iter().map(|fact| fact.label.as_str()).collect();
        assert_eq!(labels, ["Formed", "Disbanded", "Origin", "Genres", "Last.fm"]);
        assert_eq!(facts[4].value, "4.1M listeners  ·  182M plays");
    }

    #[test]
    fn a_person_reads_their_birth_and_age() {
        let profile = ArtistProfile::decode(fixture!("artist-dave-grohl")).unwrap();
        assert_eq!(eyebrow(&profile).split("  ·  ").next(), Some("Solo Artist"));
        let line = life_line(&profile, TODAY).unwrap();
        assert!(line.starts_with("Born January 14, 1969"), "{line}");
        assert!(line.ends_with("Age 57"), "{line}");
        let rails = member_rails(&profile);
        assert_eq!(rails[0].0, "Member Of");
    }

    #[test]
    fn dates_say_only_what_is_known() {
        assert_eq!(format_date(PartialDate::new(1971, Some(8), Some(18))), "August 18, 1971");
        assert_eq!(format_date(PartialDate::new(1971, Some(8), None)), "August 1971");
        assert_eq!(format_date(PartialDate::year(1971)), "1971");
        assert_eq!(format_date(PartialDate::new(1971, Some(13), None)), "1971");
    }

    #[test]
    fn a_story_is_read_on_grokipedia_and_on_wikipedia_only_without_it() {
        let mut story = ArtistStory {
            text: "A band.".into(),
            language: "en".into(),
            url: "https://en.wikipedia.org/wiki/Air".into(),
            grokipedia: Some("https://grokipedia.com/page/Air".into()),
        };
        assert_eq!(story_link(&story).1, "https://grokipedia.com/page/Air");
        story.grokipedia = None;
        assert_eq!(story_link(&story).1, "https://en.wikipedia.org/wiki/Air");
    }

    #[test]
    fn sources_name_only_what_the_page_shows() {
        assert_eq!(sources(false, false, false, false), None);
        assert_eq!(
            sources(true, true, true, true).as_deref(),
            Some("Details from MusicBrainz  ·  Story from Wikipedia  ·  Member photos from Wikimedia Commons  ·  Listeners from Last.fm")
        );
        assert_eq!(english_list(&["a".into(), "b".into(), "c".into()]), "a, b, and c");
    }
}

/// The icon a page without a brand mark of its own wears: Last.fm's.
pub(super) const EXTERNAL_LINK_ICON: &str = "adw-external-link-symbolic";

/// The page the story is read on, as `(name, address, icon)`: Grokipedia's
/// when it has the artist, else the Wikipedia article the story came from.
fn story_link(story: &ArtistStory) -> (&str, &str, &str) {
    match story.grokipedia.as_deref() {
        Some(url) => ("Grokipedia", url, "flaccy-grokipedia-symbolic"),
        None => ("Wikipedia", &story.url, "flaccy-wikipedia-symbolic"),
    }
}
