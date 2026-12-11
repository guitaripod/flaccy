//! What MusicBrainz knows about an artist that their files do not: who they
//! are, when and where they began, who plays in the band or which bands they
//! play in, their genres and where they live on the web. Mirrors FlaccyCore
//! `ArtistProfile`; both decode the same fixtures in `Fixtures/MusicBrainz`.

use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};

pub const GENRE_LIMIT: usize = 6;

/// A day MusicBrainz may know only the year or the month of.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct PartialDate {
    pub year: i32,
    pub month: Option<u32>,
    pub day: Option<u32>,
}

impl PartialDate {
    pub fn new(year: i32, month: Option<u32>, day: Option<u32>) -> Self {
        Self { year, month, day }
    }

    pub fn year(year: i32) -> Self {
        Self::new(year, None, None)
    }

    pub fn parse(text: Option<&str>) -> Option<Self> {
        let text = text?;
        if text.is_empty() {
            return None;
        }
        let parts: Vec<Option<i64>> = text
            .split('-')
            .map(|part| part.parse::<i64>().ok())
            .collect();
        let year = (*parts.first()?)?;
        if year <= 0 {
            return None;
        }
        let month = parts
            .get(1)
            .copied()
            .flatten()
            .filter(|month| (1..=12).contains(month))
            .map(|month| month as u32);
        let day = if month.is_some() {
            parts
                .get(2)
                .copied()
                .flatten()
                .filter(|day| (1..=31).contains(day))
                .map(|day| day as u32)
        } else {
            None
        };
        Some(Self::new(year as i32, month, day))
    }

    fn sort_key(&self) -> (i32, u32, u32) {
        (self.year, self.month.unwrap_or(0), self.day.unwrap_or(0))
    }

    /// Whole years from `self` to `later`, `None` unless both are whole days.
    pub fn years_until(&self, later: &PartialDate) -> Option<i32> {
        let (month, day) = (self.month?, self.day?);
        let (later_month, later_day) = (later.month?, later.day?);
        let before = (later_month, later_day) < (month, day);
        Some((later.year - self.year - i32::from(before)).max(0))
    }
}

impl PartialOrd for PartialDate {
    fn partial_cmp(&self, other: &Self) -> Option<std::cmp::Ordering> {
        Some(self.cmp(other))
    }
}

impl Ord for PartialDate {
    fn cmp(&self, other: &Self) -> std::cmp::Ordering {
        self.sort_key().cmp(&other.sort_key())
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ArtistKind {
    Person,
    Group,
    Orchestra,
    Choir,
    Character,
    Other,
}

impl ArtistKind {
    pub fn is_person_like(self) -> bool {
        matches!(self, ArtistKind::Person | ArtistKind::Character)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct ArtistSpan {
    pub begin: Option<PartialDate>,
    pub end: Option<PartialDate>,
    pub ended: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum MembershipStatus {
    Current,
    Former,
    Unknown,
}

impl MembershipStatus {
    fn rank(self) -> u8 {
        match self {
            MembershipStatus::Current => 0,
            MembershipStatus::Former => 1,
            MembershipStatus::Unknown => 2,
        }
    }
}

/// A member of a band, or a band someone is in, with what they play and when.
#[derive(Clone, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct ArtistMember {
    pub mbid: String,
    pub name: String,
    /// Canonical keys first in [`KNOWN_ROLES`] order, then any other
    /// instrument MusicBrainz names, as it names it.
    pub roles: Vec<String>,
    pub founder: bool,
    pub spans: Vec<ArtistSpan>,
    pub status: MembershipStatus,
}

impl ArtistMember {
    pub fn first_year(&self) -> Option<i32> {
        self.spans
            .iter()
            .filter_map(|span| span.begin.map(|date| date.year))
            .min()
    }

    /// The last year of a membership that ended, `None` for a current one or
    /// one without an end date.
    pub fn last_year(&self) -> Option<i32> {
        if self.status == MembershipStatus::Current {
            return None;
        }
        self.spans
            .iter()
            .filter_map(|span| span.end.map(|date| date.year))
            .max()
    }

    fn earliest_begin(&self) -> Option<PartialDate> {
        self.spans.iter().filter_map(|span| span.begin).min()
    }
}

/// The places an artist keeps elsewhere on the web, in the order shown.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum LinkKind {
    Official,
    Bandcamp,
    Soundcloud,
    Youtube,
    Instagram,
    X,
    Tiktok,
    Facebook,
    Bluesky,
    Discogs,
}

pub const LINK_ORDER: [LinkKind; 10] = [
    LinkKind::Official,
    LinkKind::Bandcamp,
    LinkKind::Soundcloud,
    LinkKind::Youtube,
    LinkKind::Instagram,
    LinkKind::X,
    LinkKind::Tiktok,
    LinkKind::Facebook,
    LinkKind::Bluesky,
    LinkKind::Discogs,
];

#[derive(Clone, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct ArtistLink {
    pub kind: LinkKind,
    pub url: String,
}

/// An artist's life as the hero and the facts tell it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ArtistLife {
    Person {
        born: Option<PartialDate>,
        died: Option<PartialDate>,
        has_died: bool,
        birthplace: Option<String>,
        age: Option<i32>,
    },
    Group {
        formed: Option<PartialDate>,
        disbanded: Option<PartialDate>,
        has_disbanded: bool,
        origin: Option<String>,
    },
}

#[derive(Clone, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct ArtistProfile {
    pub mbid: String,
    pub name: String,
    pub kind: ArtistKind,
    pub disambiguation: Option<String>,
    pub begin: Option<PartialDate>,
    pub end: Option<PartialDate>,
    pub ended: bool,
    pub area: Option<String>,
    pub begin_area: Option<String>,
    pub genres: Vec<String>,
    pub members: Vec<ArtistMember>,
    pub member_of: Vec<ArtistMember>,
    pub links: Vec<ArtistLink>,
    pub wikidata: Option<String>,
}

impl ArtistProfile {
    /// The place they began, with the country or region it belongs to when
    /// that is another name: "Aberdeen, United States".
    pub fn origin(&self) -> Option<String> {
        match (&self.begin_area, &self.area) {
            (Some(begin), Some(area)) if begin != area => Some(format!("{begin}, {area}")),
            (Some(begin), _) => Some(begin.clone()),
            (None, Some(area)) => Some(area.clone()),
            (None, None) => None,
        }
    }

    /// The account of the artist's life, ages counted to `today`.
    pub fn life(&self, today: PartialDate) -> ArtistLife {
        if self.kind.is_person_like() {
            let age_until = if self.ended { self.end } else { Some(today) };
            let age =
                age_until.and_then(|until| self.begin.and_then(|born| born.years_until(&until)));
            return ArtistLife::Person {
                born: self.begin,
                died: self.end,
                has_died: self.ended,
                birthplace: self.begin_area.clone(),
                age,
            };
        }
        ArtistLife::Group {
            formed: self.begin,
            disbanded: self.end,
            has_disbanded: self.ended,
            origin: self.origin(),
        }
    }

    /// A group's years together, `None` for a person.
    pub fn active_years(&self) -> Option<(i32, Option<i32>)> {
        if self.kind.is_person_like() {
            return None;
        }
        Some((self.begin?.year, self.end.map(|date| date.year)))
    }

    /// The members of a band still going that MusicBrainz does not mark as
    /// gone: a member listed with no dates at all (Beach House's two) still
    /// plays in it.
    pub fn current_member_count(&self) -> usize {
        if self.ended {
            return 0;
        }
        self.members
            .iter()
            .filter(|member| member.status != MembershipStatus::Former)
            .count()
    }

    /// Reads MusicBrainz's `/ws/2/artist/<mbid>?inc=artist-rels+url-rels+genres&fmt=json` answer.
    pub fn decode(text: &str) -> Option<ArtistProfile> {
        let wire: wire::Artist = serde_json::from_str(text).ok()?;
        if wire.id.is_empty() {
            return None;
        }
        let relations = wire.relations.unwrap_or_default();
        let life = wire.life_span.unwrap_or_default();
        let ended = life.ended.unwrap_or(false);
        let non_empty = |text: Option<String>| text.filter(|text| !text.is_empty());
        Some(ArtistProfile {
            mbid: wire.id,
            name: wire.name,
            kind: kind(wire.kind.as_deref()),
            disambiguation: non_empty(wire.disambiguation),
            begin: PartialDate::parse(life.begin.as_deref()),
            end: PartialDate::parse(life.end.as_deref()),
            ended,
            area: non_empty(wire.area.and_then(|area| area.name)),
            begin_area: non_empty(wire.begin_area.and_then(|area| area.name)),
            genres: genres(wire.genres.unwrap_or_default()),
            members: memberships(&relations, "backward", ended),
            member_of: memberships(&relations, "forward", false),
            links: links(&relations),
            wikidata: relations
                .iter()
                .find(|relation| {
                    relation.kind == "wikidata" && relation.target_type.as_deref() == Some("url")
                })
                .and_then(|relation| relation.url.as_ref())
                .and_then(|url| wikidata_id(&url.resource)),
        })
    }
}

fn kind(kind: Option<&str>) -> ArtistKind {
    match kind.map(str::to_lowercase).as_deref() {
        Some("person") => ArtistKind::Person,
        Some("group") => ArtistKind::Group,
        Some("orchestra") => ArtistKind::Orchestra,
        Some("choir") => ArtistKind::Choir,
        Some("character") => ArtistKind::Character,
        _ => ArtistKind::Other,
    }
}

fn genres(mut genres: Vec<wire::Genre>) -> Vec<String> {
    genres.sort_by(|a, b| b.count.cmp(&a.count).then_with(|| a.name.cmp(&b.name)));
    genres
        .into_iter()
        .take(GENRE_LIMIT)
        .map(|genre| genre.name)
        .collect()
}

fn memberships(
    relations: &[wire::Relation],
    direction: &str,
    group_ended: bool,
) -> Vec<ArtistMember> {
    let mut order: Vec<String> = Vec::new();
    let mut by_id: HashMap<String, ArtistMember> = HashMap::new();
    let mut raw_roles: HashMap<String, Vec<String>> = HashMap::new();
    for relation in relations {
        if relation.kind != "member of band" || relation.direction.as_deref() != Some(direction) {
            continue;
        }
        let Some(artist) = relation
            .artist
            .as_ref()
            .filter(|artist| !artist.id.is_empty())
        else {
            continue;
        };
        let attributes = relation.attributes.clone().unwrap_or_default();
        let span = ArtistSpan {
            begin: PartialDate::parse(relation.begin.as_deref()),
            end: PartialDate::parse(relation.end.as_deref()),
            ended: relation.ended.unwrap_or(false),
        };
        let member = by_id.entry(artist.id.clone()).or_insert_with(|| {
            order.push(artist.id.clone());
            ArtistMember {
                mbid: artist.id.clone(),
                name: artist.name.clone(),
                roles: Vec::new(),
                founder: false,
                spans: Vec::new(),
                status: MembershipStatus::Unknown,
            }
        });
        member.founder =
            member.founder || attributes.iter().any(|attribute| attribute == "original");
        if !member.spans.contains(&span) {
            member.spans.push(span);
        }
        raw_roles
            .entry(artist.id.clone())
            .or_default()
            .extend(attributes);
    }
    let far = PartialDate::year(i32::MAX);
    let mut members: Vec<ArtistMember> = order
        .into_iter()
        .filter_map(|id| {
            let mut member = by_id.remove(&id)?;
            member.roles = canonical_roles(raw_roles.get(&id).map(Vec::as_slice).unwrap_or(&[]));
            member.spans.sort_by_key(|span| span.begin.unwrap_or(far));
            member.status = status(&member.spans, group_ended);
            Some(member)
        })
        .collect();
    members.sort_by(|a, b| {
        a.status.rank().cmp(&b.status.rank()).then_with(|| {
            if a.status != MembershipStatus::Unknown {
                let left = a.earliest_begin().unwrap_or(far);
                let right = b.earliest_begin().unwrap_or(far);
                left.cmp(&right)
                    .then_with(|| b.founder.cmp(&a.founder))
                    .then_with(|| a.name.cmp(&b.name))
            } else {
                a.name.cmp(&b.name)
            }
        })
    });
    members
}

fn status(spans: &[ArtistSpan], group_ended: bool) -> MembershipStatus {
    if !group_ended
        && spans
            .iter()
            .any(|span| !span.ended && span.end.is_none() && span.begin.is_some())
    {
        return MembershipStatus::Current;
    }
    if spans.iter().any(|span| span.ended || span.end.is_some())
        || (group_ended && spans.iter().any(|span| span.begin.is_some()))
    {
        return MembershipStatus::Former;
    }
    MembershipStatus::Unknown
}

fn links(relations: &[wire::Relation]) -> Vec<ArtistLink> {
    let mut found: HashMap<LinkKind, String> = HashMap::new();
    for relation in relations {
        if relation.target_type.as_deref() != Some("url") || relation.ended == Some(true) {
            continue;
        }
        let Some(resource) = relation.url.as_ref().map(|url| url.resource.as_str()) else {
            continue;
        };
        if !(resource.starts_with("https://") || resource.starts_with("http://")) {
            continue;
        }
        if let Some(kind) = link_kind(&relation.kind, resource) {
            found.entry(kind).or_insert_with(|| resource.to_string());
        }
    }
    LINK_ORDER
        .iter()
        .filter_map(|kind| {
            found.get(kind).map(|url| ArtistLink {
                kind: *kind,
                url: url.clone(),
            })
        })
        .collect()
}

fn link_kind(kind: &str, url: &str) -> Option<LinkKind> {
    match kind {
        "official homepage" => Some(LinkKind::Official),
        "bandcamp" => Some(LinkKind::Bandcamp),
        "soundcloud" => Some(LinkKind::Soundcloud),
        "youtube" => Some(LinkKind::Youtube),
        "discogs" => Some(LinkKind::Discogs),
        "social network" => {
            let host = host_of(url);
            [
                ("instagram.com", LinkKind::Instagram),
                ("twitter.com", LinkKind::X),
                ("x.com", LinkKind::X),
                ("tiktok.com", LinkKind::Tiktok),
                ("facebook.com", LinkKind::Facebook),
                ("bsky.app", LinkKind::Bluesky),
            ]
            .into_iter()
            .find(|(domain, _)| host == *domain || host.ends_with(&format!(".{domain}")))
            .map(|(_, kind)| kind)
        }
        _ => None,
    }
}

fn host_of(url: &str) -> String {
    let after_scheme = url.split("://").nth(1).unwrap_or(url);
    after_scheme
        .chars()
        .take_while(|c| !matches!(c, '/' | '?' | '#' | ':'))
        .collect::<String>()
        .to_lowercase()
}

fn wikidata_id(url: &str) -> Option<String> {
    let last = url.split('/').rfind(|part| !part.is_empty())?;
    let digits = last.strip_prefix('Q')?;
    (!digits.is_empty() && digits.chars().all(|c| c.is_ascii_digit())).then(|| last.to_string())
}

/// The instruments the page has its own words for, in the order it lists them.
pub const KNOWN_ROLES: [&str; 9] = [
    "vocals",
    "guitar",
    "bass",
    "drums",
    "keyboards",
    "synthesizer",
    "piano",
    "percussion",
    "turntables",
];

fn role_alias(attribute: &str) -> Option<&'static str> {
    Some(match attribute {
        "vocals" | "vocal" | "lead vocals" | "background vocals" | "other vocals" => "vocals",
        "guitar"
        | "electric guitar"
        | "acoustic guitar"
        | "rhythm guitar"
        | "lead guitar"
        | "slide guitar"
        | "classical guitar"
        | "twelve-string guitar" => "guitar",
        "bass"
        | "bass guitar"
        | "electric bass guitar"
        | "acoustic bass guitar"
        | "double bass"
        | "fretless bass" => "bass",
        "drums" | "drums (drum set)" | "drum set" => "drums",
        "keyboard" | "keyboards" => "keyboards",
        "synthesizer" => "synthesizer",
        "piano" | "grand piano" | "electric piano" | "upright piano" => "piano",
        "percussion" => "percussion",
        "turntables" | "turntable" => "turntables",
        _ => return None,
    })
}

/// Attributes that say how someone was in a band, not what they played.
const IGNORED_ROLES: [&str; 10] = [
    "original",
    "additional",
    "principal",
    "minor",
    "guest",
    "membranophone",
    "idiophone",
    "aerophone",
    "chordophone",
    "electrophone",
];

pub fn canonical_roles(attributes: &[String]) -> Vec<String> {
    let mut known: HashSet<&'static str> = HashSet::new();
    let mut others: Vec<String> = Vec::new();
    for attribute in attributes {
        let lowered = attribute.to_lowercase();
        if IGNORED_ROLES.contains(&lowered.as_str()) {
            continue;
        }
        match role_alias(&lowered) {
            Some(key) => {
                known.insert(key);
            }
            None if !others.contains(&lowered) => others.push(lowered),
            None => {}
        }
    }
    KNOWN_ROLES
        .iter()
        .filter(|key| known.contains(*key))
        .map(|key| key.to_string())
        .chain(others)
        .collect()
}

mod wire {
    use serde::Deserialize;

    #[derive(Deserialize)]
    pub struct Artist {
        pub id: String,
        pub name: String,
        #[serde(rename = "type")]
        pub kind: Option<String>,
        pub disambiguation: Option<String>,
        #[serde(rename = "life-span")]
        pub life_span: Option<LifeSpan>,
        pub area: Option<Area>,
        #[serde(rename = "begin-area")]
        pub begin_area: Option<Area>,
        pub genres: Option<Vec<Genre>>,
        pub relations: Option<Vec<Relation>>,
    }

    #[derive(Deserialize, Default)]
    pub struct LifeSpan {
        pub begin: Option<String>,
        pub end: Option<String>,
        pub ended: Option<bool>,
    }

    #[derive(Deserialize)]
    pub struct Area {
        pub name: Option<String>,
    }

    #[derive(Deserialize)]
    pub struct Genre {
        pub name: String,
        pub count: i64,
    }

    #[derive(Deserialize)]
    pub struct Relation {
        #[serde(rename = "type")]
        pub kind: String,
        pub direction: Option<String>,
        #[serde(rename = "target-type")]
        pub target_type: Option<String>,
        pub begin: Option<String>,
        pub end: Option<String>,
        pub ended: Option<bool>,
        pub attributes: Option<Vec<String>>,
        pub artist: Option<Named>,
        pub url: Option<Url>,
    }

    #[derive(Deserialize)]
    pub struct Named {
        pub id: String,
        pub name: String,
    }

    #[derive(Deserialize)]
    pub struct Url {
        pub resource: String,
    }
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

    fn names(members: &[ArtistMember]) -> Vec<&str> {
        members.iter().map(|member| member.name.as_str()).collect()
    }

    fn member<'a>(members: &'a [ArtistMember], name: &str) -> &'a ArtistMember {
        members
            .iter()
            .find(|member| member.name == name)
            .expect(name)
    }

    #[test]
    fn c1_a_group_that_ended_has_its_former_members_in_the_order_they_joined() {
        let nirvana = ArtistProfile::decode(fixture!("artist-nirvana")).unwrap();
        assert_eq!(nirvana.mbid, "5b11f4ce-a62d-471e-81fc-a69a8278c7da");
        assert_eq!(nirvana.kind, ArtistKind::Group);
        assert_eq!(nirvana.begin, Some(PartialDate::year(1987)));
        assert_eq!(nirvana.end, Some(PartialDate::new(1994, Some(4), Some(5))));
        assert!(nirvana.ended);
        assert_eq!(nirvana.origin().as_deref(), Some("Aberdeen, United States"));
        assert_eq!(nirvana.current_member_count(), 0);
        assert_eq!(
            nirvana.genres,
            vec![
                "grunge",
                "alternative rock",
                "rock",
                "noise rock",
                "acoustic rock",
                "sludge metal"
            ]
        );
        assert_eq!(
            names(&nirvana.members)[..4],
            [
                "Aaron Burckhard",
                "Krist Novoselic",
                "Kurt Cobain",
                "Dale Crover"
            ]
        );
        assert_eq!(nirvana.members.len(), 9);
        let kurt = member(&nirvana.members, "Kurt Cobain");
        assert_eq!(kurt.roles, vec!["vocals", "guitar"]);
        assert!(kurt.founder);
        assert_eq!(kurt.status, MembershipStatus::Former);
        assert_eq!(kurt.spans.len(), 1);
        assert_eq!(kurt.first_year(), Some(1987));
        assert_eq!(kurt.last_year(), Some(1994));
        assert_eq!(
            member(&nirvana.members, "Krist Novoselic").roles,
            vec!["vocals", "bass", "accordion"]
        );
        let dale = member(&nirvana.members, "Dale Crover");
        assert_eq!(
            dale.spans
                .iter()
                .map(|span| span.begin.map(|date| date.year))
                .collect::<Vec<_>>(),
            vec![Some(1987), Some(1990)]
        );
        assert_eq!(dale.last_year(), Some(1990));
        assert_eq!(
            nirvana.life(PartialDate::new(2026, Some(12), Some(11))),
            ArtistLife::Group {
                formed: Some(PartialDate::year(1987)),
                disbanded: Some(PartialDate::new(1994, Some(4), Some(5))),
                has_disbanded: true,
                origin: Some("Aberdeen, United States".to_string()),
            }
        );
        assert_eq!(nirvana.active_years(), Some((1987, Some(1994))));
    }

    #[test]
    fn c7_a_band_still_going_counts_members_listed_without_dates() {
        let beach_house = ArtistProfile::decode(fixture!("artist-beach-house")).unwrap();
        assert!(!beach_house.ended);
        let names: Vec<&str> = beach_house
            .members
            .iter()
            .map(|member| member.name.as_str())
            .collect();
        assert_eq!(names, ["Alex Scally", "Victoria Legrand"]);
        assert!(beach_house
            .members
            .iter()
            .all(|member| member.status == MembershipStatus::Unknown));
        assert_eq!(beach_house.current_member_count(), 2);
        let kinds: Vec<LinkKind> = beach_house.links.iter().map(|link| link.kind).collect();
        assert_eq!(
            kinds,
            [
                LinkKind::Official,
                LinkKind::Bandcamp,
                LinkKind::Youtube,
                LinkKind::Instagram,
                LinkKind::X,
                LinkKind::Facebook
            ]
        );
        assert_eq!(beach_house.wikidata.as_deref(), Some("Q812842"));
        assert_eq!(beach_house.begin_area.as_deref(), Some("Baltimore"));
    }

    #[test]
    fn c2_a_group_still_going_puts_current_members_first() {
        let metallica = ArtistProfile::decode(fixture!("artist-metallica")).unwrap();
        assert_eq!(metallica.current_member_count(), 4);
        assert_eq!(
            names(&metallica.members),
            vec![
                "James Hetfield",
                "Lars Ulrich",
                "Kirk Hammett",
                "Robert Trujillo",
                "Dave Mustaine",
                "Ron McGovney",
                "Cliff Burton",
                "Jason Newsted",
            ]
        );
        use MembershipStatus::{Current, Former};
        assert_eq!(
            metallica
                .members
                .iter()
                .map(|member| member.status)
                .collect::<Vec<_>>(),
            vec![Current, Current, Current, Current, Former, Former, Former, Former]
        );
        assert_eq!(metallica.members[1].roles, vec!["drums", "percussion"]);
        assert_eq!(metallica.members[0].last_year(), None);
        assert_eq!(
            metallica.origin().as_deref(),
            Some("Los Angeles, United States")
        );
        assert_eq!(
            metallica.genres,
            vec!["thrash metal", "heavy metal", "metal", "hard rock", "rock"]
        );
        assert_eq!(metallica.wikidata.as_deref(), Some("Q15920"));
        use LinkKind::*;
        assert_eq!(
            metallica
                .links
                .iter()
                .map(|link| link.kind)
                .collect::<Vec<_>>(),
            vec![Official, Soundcloud, Youtube, Instagram, X, Tiktok, Facebook, Bluesky, Discogs]
        );
        assert_eq!(metallica.links[0].url, "https://www.metallica.com/");
        assert_eq!(metallica.active_years(), Some((1981, None)));
    }

    #[test]
    fn c3_a_person_has_a_birthday_an_age_and_the_bands_they_play_in() {
        let grohl = ArtistProfile::decode(fixture!("artist-dave-grohl")).unwrap();
        assert_eq!(grohl.kind, ArtistKind::Person);
        assert!(grohl.members.is_empty());
        let person = |age| ArtistLife::Person {
            born: Some(PartialDate::new(1969, Some(1), Some(14))),
            died: None,
            has_died: false,
            birthplace: Some("Warren".to_string()),
            age: Some(age),
        };
        assert_eq!(
            grohl.life(PartialDate::new(2026, Some(1), Some(13))),
            person(56)
        );
        assert_eq!(
            grohl.life(PartialDate::new(2026, Some(1), Some(14))),
            person(57)
        );
        let bands = &grohl.member_of;
        let with = |status| {
            bands
                .iter()
                .filter(|band| band.status == status)
                .map(|band| band.name.as_str())
                .collect::<Vec<_>>()
        };
        assert_eq!(
            with(MembershipStatus::Current),
            vec!["Foo Fighters", "Them Crooked Vultures"]
        );
        assert_eq!(
            with(MembershipStatus::Former),
            vec![
                "Dain Bramage",
                "Scream",
                "Nirvana",
                "Queens of the Stone Age"
            ]
        );
        let qotsa = member(bands, "Queens of the Stone Age");
        assert_eq!(qotsa.spans.len(), 2);
        assert_eq!(qotsa.last_year(), Some(2013));
        assert_eq!(
            member(bands, "Foo Fighters").roles,
            vec!["vocals", "guitar"]
        );
        assert_eq!(member(bands, "Nirvana").roles, vec!["vocals", "drums"]);
        assert_eq!(
            with(MembershipStatus::Unknown).first().copied(),
            Some("Chevy Metal")
        );
        assert_eq!(grohl.active_years(), None);
    }

    #[test]
    fn c4_a_composer_and_a_duo_that_ended() {
        let zimmer = ArtistProfile::decode(fixture!("artist-hans-zimmer")).unwrap();
        assert_eq!(zimmer.kind, ArtistKind::Person);
        assert_eq!(
            zimmer.disambiguation.as_deref(),
            Some("German score composer")
        );
        assert_eq!(
            zimmer.origin().as_deref(),
            Some("Frankfurt am Main, United States")
        );
        match zimmer.life(PartialDate::new(2026, Some(12), Some(11))) {
            ArtistLife::Person {
                birthplace, age, ..
            } => {
                assert_eq!(birthplace.as_deref(), Some("Frankfurt am Main"));
                assert_eq!(age, Some(69));
            }
            other => panic!("a person, not {other:?}"),
        }
        let daft_punk = ArtistProfile::decode(fixture!("artist-daft-punk")).unwrap();
        assert_eq!(
            names(&daft_punk.members),
            vec!["Guy‐Manuel de Homem‐Christo", "Thomas Bangalter"]
        );
        assert!(daft_punk
            .members
            .iter()
            .all(|member| member.status == MembershipStatus::Former));
        assert_eq!(
            daft_punk.members[0].roles,
            vec!["guitar", "drums", "synthesizer"]
        );
        assert_eq!(
            daft_punk.members[1].roles,
            vec!["bass", "keyboards", "synthesizer"]
        );
        assert_eq!(
            daft_punk.links.first(),
            Some(&ArtistLink {
                kind: LinkKind::Official,
                url: "https://daftpunk.com/".to_string(),
            })
        );
    }

    #[test]
    fn c5_dates_keep_what_is_known_and_ages_need_whole_days() {
        assert_eq!(
            PartialDate::parse(Some("1988-05")),
            Some(PartialDate::new(1988, Some(5), None))
        );
        assert_eq!(PartialDate::parse(Some("")), None);
        assert_eq!(PartialDate::parse(Some("abc")), None);
        assert_eq!(
            PartialDate::year(1969).years_until(&PartialDate::new(2026, Some(1), Some(1))),
            None
        );
        assert_eq!(
            PartialDate::new(1946, Some(1), Some(8)).years_until(&PartialDate::new(
                2016,
                Some(1),
                Some(10)
            )),
            Some(70)
        );
        let attributes: Vec<String> = [
            "original",
            "Lead Vocals",
            "accordion",
            "guitar",
            "accordion",
            "membranophone",
        ]
        .iter()
        .map(|text| text.to_string())
        .collect();
        assert_eq!(
            canonical_roles(&attributes),
            vec!["vocals", "guitar", "accordion"]
        );
    }

    #[test]
    fn c6_links_keep_the_first_of_each_kind_and_skip_ended_ones() {
        let json = r#"{"id":"x","name":"X","type":"Group","relations":[
          {"type":"official homepage","target-type":"url","ended":true,"url":{"resource":"https://old.example"}},
          {"type":"official homepage","target-type":"url","url":{"resource":"https://new.example"}},
          {"type":"social network","target-type":"url","url":{"resource":"https://x.com/band"}},
          {"type":"social network","target-type":"url","url":{"resource":"https://twitter.com/band"}},
          {"type":"social network","target-type":"url","url":{"resource":"https://m.facebook.com/band"}},
          {"type":"social network","target-type":"url","url":{"resource":"https://notfacebook.com/band"}},
          {"type":"youtube","target-type":"url","url":{"resource":"ftp://nope"}}
        ]}"#;
        let profile = ArtistProfile::decode(json).unwrap();
        assert_eq!(profile.kind, ArtistKind::Group);
        let link = |kind, url: &str| ArtistLink {
            kind,
            url: url.to_string(),
        };
        assert_eq!(
            profile.links,
            vec![
                link(LinkKind::Official, "https://new.example"),
                link(LinkKind::X, "https://x.com/band"),
                link(LinkKind::Facebook, "https://m.facebook.com/band"),
            ]
        );
        assert_eq!(ArtistProfile::decode("{}"), None);
    }
}
