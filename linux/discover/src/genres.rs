//! Puts the thousands of ways Wikipedia's editors name a genre into one name
//! each, and each name into the family its chip stands for.

use std::collections::HashMap;

use flaccy_shared::discover::album::Family;

/// One name for a genre: "Alternative rock (early)" and "alt-rock" are
/// "Alternative Rock". `None` for what is not a genre.
pub fn named(raw: &str) -> Option<String> {
    let mut name = raw.to_lowercase().replace(['\u{2010}', '\u{2011}', '\u{2013}', '\u{2014}'], "-").replace('\u{2019}', "'").replace("hip-hop", "hip hop");
    if let Some(at) = name.find('(') {
        name.truncate(at);
    }
    let name = name.split_whitespace().collect::<Vec<_>>().join(" ");
    let name = name.trim_matches(|c: char| !c.is_alphanumeric() && c != '&');
    let name = name.strip_suffix(" music").filter(|kind| !matches!(*kind, "world" | "new-age" | "new age" | "christian" | "contemporary christian" | "folk" | "minimal" | "video game" | "children's" | "christmas" | "holiday" | "stage" | "dance")).unwrap_or(name);
    if name.chars().count() < 2 || name.chars().count() > 32 || NOT_GENRES.contains(&name) || name.chars().all(|c| !c.is_alphabetic()) {
        return None;
    }
    let name = SAME.iter().find(|(from, _)| *from == name).map_or(name, |(_, to)| *to);
    Some(shown(name))
}

const NOT_GENRES: &[&str] = &[
    "various", "none", "see below", "n/a", "unknown", "studio", "album", "live", "music", "songs", "vocal", "instrumental", "experimental", "comedy", "spoken word",
    "stand-up comedy", "novelty", "parody", "interview", "audiobook", "poetry", "various genres", "tba", "remix", "acoustic", "a cappella", "lo-fi",
];

/// Spellings that mean the same genre.
const SAME: &[(&str, &str)] = &[
    ("alt-rock", "alternative rock"), ("alternative", "alternative rock"), ("alt rock", "alternative rock"), ("modern rock", "alternative rock"),
    ("alt-country", "alternative country"), ("alternative r&b", "alternative r&b"), ("indie", "indie rock"),
    ("rap", "hip hop"), ("hip hop/rap", "hip hop"), ("r&b/soul", "r&b"), ("christian & gospel", "gospel"), ("christian/gospel", "gospel"), ("dance/electronic", "electronic"), ("worldwide", "world music"), ("música latina", "latin"), ("children's", "children's music"), ("rhythm and blues", "r&b"), ("contemporary r&b", "r&b"), ("rhythm & blues", "r&b"), ("rnb", "r&b"),
    ("synthpop", "synth-pop"), ("synth pop", "synth-pop"), ("electro-pop", "electropop"), ("dance pop", "dance-pop"), ("post punk", "post-punk"),
    ("post rock", "post-rock"), ("post hardcore", "post-hardcore"), ("pop-punk", "pop punk"), ("pop-rock", "pop rock"), ("country-pop", "country pop"),
    ("jazz-funk", "jazz-funk"), ("jazz funk", "jazz-funk"), ("rock & roll", "rock and roll"), ("rock 'n' roll", "rock and roll"), ("rock n' roll", "rock and roll"), ("rock'n'roll", "rock and roll"),
    ("trip-hop", "trip hop"), ("nu-metal", "nu metal"), ("prog rock", "progressive rock"), ("progressive", "progressive rock"), ("prog metal", "progressive metal"),
    ("avant garde", "avant-garde"), ("avant garde jazz", "avant-garde jazz"), ("singer/songwriter", "singer-songwriter"), ("electronic dance", "edm"), ("electronic dance music", "edm"),
    ("drum & bass", "drum and bass"), ("drum'n'bass", "drum and bass"), ("new-age", "new age"), ("new-age music", "new age"), ("new age music", "new age"), ("classical crossover", "classical crossover"),
    ("contemporary classical", "contemporary classical"), ("film score", "film score"), ("soundtracks", "soundtrack"), ("score", "film score"), ("original score", "film score"), ("orchestral score", "film score"),
    ("musical", "musical theatre"), ("musical theater", "musical theatre"), ("show tunes", "show tune"), ("electronica", "electronica"), ("electronic rock", "electronic rock"),
    ("heavy metal", "heavy metal"), ("metal", "heavy metal"), ("hardcore", "hardcore punk"), ("punk", "punk rock"), ("hard-rock", "hard rock"), ("pop/rock", "pop rock"), ("cantopop", "c-pop"), ("mandopop", "c-pop"), ("jam band", "jam rock"),
    ("kpop", "k-pop"), ("jpop", "j-pop"), ("korean pop", "k-pop"), ("japanese pop", "j-pop"), ("christian", "contemporary christian"), ("contemporary christian music", "contemporary christian"),
    ("christian music", "contemporary christian"), ("ccm", "contemporary christian"), ("christmas music", "christmas"), ("holiday music", "christmas"), ("holiday", "christmas"), ("traditional", "folk"), ("folk music", "folk"),
    ("world", "world music"), ("big band music", "big band"), ("neo-soul", "neo soul"), ("reggaetón", "reggaeton"), ("singer-songwriter", "singer-songwriter"),
    ("psychedelic", "psychedelic rock"), ("psychedelia", "psychedelic rock"), ("adult contemporary", "adult contemporary"), ("soul", "soul"),
];

/// Words that are letters and stay capitals.
const LETTERS: &[&str] = &["r&b", "edm", "idm", "ebm", "uk", "mpb", "aor", "nwobhm", "rio"];

/// Words between the others of a name, which take no capital.
const SMALL: &[&str] = &["and", "of", "the", "in", "en", "'n'"];

/// A genre as it stands on a page, a capital to every word: "Alternative
/// Rock", "Synth-Pop", "West Coast Hip-Hop", "Rock and Roll".
fn shown(name: &str) -> String {
    name.replace("hip hop", "hip-hop").split(' ').enumerate().map(|(place, word)| written(word, place == 0)).collect::<Vec<_>>().join(" ")
}

fn written(word: &str, is_first: bool) -> String {
    if LETTERS.contains(&word) {
        return word.to_uppercase();
    }
    if SMALL.contains(&word) && !is_first {
        return word.to_string();
    }
    word.split('-').map(capital).collect::<Vec<_>>().join("-")
}

fn capital(word: &str) -> String {
    let mut characters = word.chars();
    characters.next().map_or(String::new(), |first| first.to_uppercase().chain(characters).collect())
}

/// What the last word of a genre, or the whole of it, puts it in. The first
/// that fits counts, so what a genre is comes before what it is mixed with:
/// rap rock is rock, and jazz rap is rap.
const WHOLE: &[(&str, Family)] = &[
    ("new wave", Family::Alternative), ("art pop", Family::Alternative), ("dream pop", Family::Alternative), ("chamber pop", Family::Alternative), ("baroque pop", Family::Alternative), ("post-rock", Family::Alternative),
    ("noise rock", Family::Alternative), ("experimental rock", Family::Alternative), ("gothic rock", Family::Alternative), ("college rock", Family::Alternative), ("grunge", Family::Alternative), ("britpop", Family::Alternative),
    ("shoegaze", Family::Alternative), ("jangle pop", Family::Alternative), ("slowcore", Family::Alternative), ("lo-fi", Family::Alternative), ("madchester", Family::Alternative), ("math rock", Family::Alternative), ("dance-punk", Family::Alternative),
    ("post-punk", Family::Alternative), ("post-punk revival", Family::Alternative), ("noise pop", Family::Alternative), ("noise", Family::Alternative), ("neo-psychedelia", Family::Alternative), ("dance-rock", Family::Alternative), ("alternative dance", Family::Alternative), ("alternative pop", Family::Alternative), ("alt-pop", Family::Alternative),
    ("grindcore", Family::Metal), ("metalcore", Family::Metal), ("deathcore", Family::Metal), ("djent", Family::Metal), ("mathcore", Family::Metal),
    ("post-grunge", Family::Alternative), ("garage rock revival", Family::Alternative), ("post-britpop", Family::Alternative), ("baggy", Family::Alternative), ("new rave", Family::Alternative), ("new romantic", Family::Alternative), ("proto-grunge", Family::Alternative), ("sadcore", Family::Alternative), ("cowpunk", Family::Country),
    ("neue deutsche härte", Family::Metal), ("death-doom", Family::Metal), ("crossover thrash", Family::Metal), ("goregrind", Family::Metal), ("melodic metalcore", Family::Metal), ("progressive metalcore", Family::Metal), ("death 'n' roll", Family::Metal), ("black 'n' roll", Family::Metal), ("electronicore", Family::Metal), ("sludge", Family::Metal), ("doom", Family::Metal), ("stoner", Family::Metal),
    ("neo-prog", Family::Rock), ("post-progressive", Family::Rock), ("proto-prog", Family::Rock), ("space", Family::Rock), ("kosmische", Family::Rock), ("freakbeat", Family::Rock), ("san francisco sound", Family::Rock),
    ("eurodisco", Family::Electronic), ("sampledelia", Family::Electronic), ("sound collage", Family::Electronic), ("moombahton", Family::Electronic), ("rave", Family::Electronic), ("acid", Family::Electronic), ("electroacoustic", Family::Electronic), ("brostep", Family::Electronic), ("futurepop", Family::Electronic), ("hardstyle", Family::Electronic), ("complextro", Family::Electronic), ("electronic body", Family::Electronic), ("computer", Family::Electronic),
    ("europop", Family::Pop), ("music hall", Family::Pop), ("bubblegum", Family::Pop), ("bubblegum pop", Family::Pop), ("dark cabaret", Family::Pop), ("c-pop", Family::Pop), ("mashup", Family::Electronic), ("bollywood", Family::Soundtrack), ("afrofunk", Family::World), ("gqom", Family::World), ("gaelic", Family::Folk), ("medieval", Family::Classical), ("impressionism", Family::Classical), ("minimalist", Family::Classical), ("son cubano", Family::Latin), ("danzón", Family::Latin), ("guajira", Family::Latin), ("descarga", Family::Latin), ("new flamenco", Family::Latin),
    ("post-hardcore", Family::Punk), ("emo", Family::Punk), ("screamo", Family::Punk), ("oi!", Family::Punk), ("oi", Family::Punk), ("riot grrrl", Family::Punk), ("emo pop", Family::Punk), ("ska punk", Family::Punk), ("pop punk", Family::Punk), ("hardcore punk", Family::Punk), ("melodic hardcore", Family::Punk), ("skate punk", Family::Punk),
    ("trap", Family::HipHop), ("drill", Family::HipHop), ("grime", Family::HipHop), ("crunk", Family::HipHop), ("g-funk", Family::HipHop), ("phonk", Family::HipHop), ("boom bap", Family::HipHop), ("hyphy", Family::HipHop), ("cloud rap", Family::HipHop), ("turntablism", Family::HipHop), ("pop rap", Family::HipHop), ("rap metal", Family::Metal), ("trap metal", Family::Metal), ("horrorcore", Family::HipHop), ("bounce", Family::HipHop),
    ("trip hop", Family::Electronic), ("downtempo", Family::Electronic), ("ambient", Family::Electronic), ("ambient pop", Family::Electronic), ("industrial", Family::Electronic), ("breakbeat", Family::Electronic), ("big beat", Family::Electronic), ("jungle", Family::Electronic), ("dubstep", Family::Electronic), ("glitch", Family::Electronic), ("glitch pop", Family::Electronic), ("vaporwave", Family::Electronic), ("synthwave", Family::Electronic), ("chillwave", Family::Electronic), ("chill-out", Family::Electronic), ("plunderphonics", Family::Electronic), ("drone", Family::Electronic), ("dark ambient", Family::Electronic), ("indietronica", Family::Electronic), ("folktronica", Family::Electronic), ("electro", Family::Electronic), ("dance", Family::Electronic), ("dance music", Family::Electronic), ("edm", Family::Electronic), ("idm", Family::Electronic), ("ebm", Family::Electronic), ("space music", Family::Electronic), ("new age", Family::Electronic), ("berlin school", Family::Electronic), ("uk garage", Family::Electronic), ("2-step garage", Family::Electronic), ("trance", Family::Electronic), ("eurodance", Family::Electronic), ("freestyle", Family::Electronic), ("hi-nrg", Family::Electronic), ("italo disco", Family::Electronic), ("footwork", Family::Electronic), ("drum and bass", Family::Electronic), ("future bass", Family::Electronic), ("chiptune", Family::Electronic), ("electroclash", Family::Electronic), ("witch house", Family::Electronic), ("wonky", Family::Electronic), ("hyperpop", Family::Pop), ("synth-pop", Family::Pop), ("electropop", Family::Pop),
    ("disco", Family::Soul), ("nu-disco", Family::Soul), ("post-disco", Family::Soul), ("quiet storm", Family::Soul), ("new jack swing", Family::Soul), ("gospel", Family::Soul), ("boogie", Family::Soul), ("doo-wop", Family::Soul), ("philadelphia soul", Family::Soul), ("motown", Family::Soul), ("go-go", Family::Soul), ("jazz-funk", Family::Jazz), ("minneapolis sound", Family::Soul), ("doo wop", Family::Soul), ("urban", Family::Soul), ("sophisti-pop", Family::Pop),
    ("bossa nova", Family::Latin), ("reggaeton", Family::Latin), ("tango", Family::Latin), ("samba", Family::Latin), ("bachata", Family::Latin), ("salsa", Family::Latin), ("cumbia", Family::Latin), ("merengue", Family::Latin), ("mpb", Family::Latin), ("tropicália", Family::Latin), ("ranchera", Family::Latin), ("mariachi", Family::Latin), ("norteño", Family::Latin), ("bolero", Family::Latin), ("vallenato", Family::Latin), ("flamenco", Family::Latin), ("tejano", Family::Latin), ("corridos tumbados", Family::Latin), ("regional mexican", Family::Latin), ("urbano", Family::Latin), ("banda", Family::Latin), ("corrido", Family::Latin), ("corridos", Family::Latin), ("latin", Family::Latin), ("mambo", Family::Latin), ("boogaloo", Family::Latin), ("tropical", Family::Latin), ("grupera", Family::Latin), ("latin trap", Family::Latin), ("latin pop", Family::Latin), ("latin rock", Family::Latin), ("latin jazz", Family::Jazz), ("fado", Family::World), ("nueva canción", Family::Latin), ("dembow", Family::Latin), ("latin urban", Family::Latin), ("sertanejo", Family::Latin), ("forró", Family::Latin), ("nueva trova", Family::Latin), ("chicha", Family::Latin), ("rock en español", Family::Latin),
    ("dub", Family::Reggae), ("ska", Family::Reggae), ("dancehall", Family::Reggae), ("rocksteady", Family::Reggae), ("ragga", Family::Reggae), ("lovers rock", Family::Reggae), ("roots reggae", Family::Reggae), ("2 tone", Family::Reggae), ("two-tone", Family::Reggae), ("soca", Family::Reggae), ("calypso", Family::Reggae), ("raggamuffin", Family::Reggae),
    ("afrobeat", Family::World), ("afrobeats", Family::World), ("highlife", Family::World), ("raï", Family::World), ("world music", Family::World), ("qawwali", Family::World), ("bhangra", Family::World), ("ethio-jazz", Family::Jazz), ("klezmer", Family::World), ("worldbeat", Family::World), ("amapiano", Family::World), ("afropop", Family::World), ("afro-pop", Family::World), ("mbalax", Family::World), ("soukous", Family::World), ("jùjú", Family::World), ("fuji", Family::World), ("hindustani classical", Family::World), ("indian classical", Family::World), ("filmi", Family::Soundtrack), ("arabic", Family::World), ("zydeco", Family::World), ("cajun", Family::World), ("enka", Family::Pop), ("schlager", Family::Pop), ("chanson", Family::Pop), ("dangdut", Family::World), ("exotica", Family::Pop), ("afro-fusion", Family::World), ("desert blues", Family::World), ("tishoumaren", Family::World), ("polka", Family::World), ("hawaiian", Family::World), ("ethnic", Family::World), ("manele", Family::World), ("turbo-folk", Family::World), ("laïko", Family::World), ("tuareg", Family::World),
    ("bebop", Family::Jazz), ("hard bop", Family::Jazz), ("post-bop", Family::Jazz), ("swing", Family::Jazz), ("big band", Family::Jazz), ("cool jazz", Family::Jazz), ("third stream", Family::Jazz), ("free improvisation", Family::Jazz), ("dixieland", Family::Jazz), ("ragtime", Family::Jazz), ("bop", Family::Jazz), ("m-base", Family::Jazz), ("mainstream", Family::Jazz), ("avant-garde", Family::Jazz), ("free funk", Family::Jazz), ("stride", Family::Jazz), ("lounge", Family::Pop), ("easy listening", Family::Pop), ("boogie-woogie", Family::Blues),
    ("americana", Family::Folk), ("singer-songwriter", Family::Folk), ("celtic", Family::Folk), ("anti-folk", Family::Folk), ("freak folk", Family::Folk), ("new weird america", Family::Folk), ("sea shanty", Family::Folk), ("american primitive guitar", Family::Folk), ("skiffle", Family::Folk), ("neofolk", Family::Folk), ("old-time", Family::Folk), ("sea shanties", Family::Folk), ("traditional irish", Family::Folk), ("irish traditional", Family::Folk), ("roots", Family::Folk), ("country folk", Family::Folk),
    ("bluegrass", Family::Country), ("honky-tonk", Family::Country), ("honky tonk", Family::Country), ("western swing", Family::Country), ("outlaw country", Family::Country), ("nashville sound", Family::Country), ("western", Family::Country), ("bakersfield sound", Family::Country), ("countrypolitan", Family::Country), ("rockabilly", Family::Rock), ("newgrass", Family::Country), ("progressive bluegrass", Family::Country),
    ("opera", Family::Classical), ("orchestral", Family::Classical), ("minimalism", Family::Classical), ("minimal music", Family::Classical), ("chamber", Family::Classical), ("choral", Family::Classical), ("baroque", Family::Classical), ("classical crossover", Family::Classical), ("neoclassical", Family::Classical), ("modern classical", Family::Classical), ("operatic pop", Family::Classical), ("gregorian chant", Family::Classical), ("sacred", Family::Classical), ("symphonic", Family::Classical), ("musique concrète", Family::Classical), ("serialism", Family::Classical), ("romantic", Family::Classical), ("piano", Family::Classical), ("solo piano", Family::Classical), ("oratorio", Family::Classical), ("symphony", Family::Classical),
    ("film score", Family::Soundtrack), ("soundtrack", Family::Soundtrack), ("musical theatre", Family::Soundtrack), ("show tune", Family::Soundtrack), ("video game music", Family::Soundtrack), ("video game", Family::Soundtrack), ("film soundtrack", Family::Soundtrack), ("television soundtrack", Family::Soundtrack), ("feature film soundtrack", Family::Soundtrack), ("cast recording", Family::Soundtrack), ("stage & screen", Family::Soundtrack), ("rock musical", Family::Soundtrack), ("rock opera", Family::Rock), ("game soundtrack", Family::Soundtrack), ("world soundtrack", Family::Soundtrack), ("anime", Family::Soundtrack),
    ("aor", Family::Rock), ("krautrock", Family::Rock), ("rock and roll", Family::Rock), ("jam", Family::Rock), ("space rock", Family::Rock), ("proto-punk", Family::Punk), ("merseybeat", Family::Rock), ("beat", Family::Rock), ("surf", Family::Rock), ("arena rock", Family::Rock), ("stoner rock", Family::Metal), ("nwobhm", Family::Metal), ("new wave of british heavy metal", Family::Metal), ("visual kei", Family::Rock), ("j-rock", Family::Rock), ("roots rock", Family::Rock), ("glam", Family::Rock), ("canterbury scene", Family::Rock), ("yacht rock", Family::Rock), ("rio", Family::Rock), ("rock in opposition", Family::Rock), ("zeuhl", Family::Rock), ("instrumental rock", Family::Rock),
    ("adult contemporary", Family::Pop), ("contemporary christian", Family::Pop), ("ccm", Family::Pop), ("christmas", Family::Pop), ("ballad", Family::Pop), ("ballads", Family::Pop), ("k-ballad", Family::Pop), ("children's music", Family::Pop), ("children's", Family::Pop), ("worship", Family::Pop), ("contemporary worship", Family::Pop), ("contemporary worship music", Family::Pop), ("praise and worship", Family::Pop), ("torch song", Family::Pop), ("great american songbook", Family::Jazz), ("teen", Family::Pop), ("contemporary folk", Family::Folk), ("city pop", Family::Pop), ("crooner", Family::Pop), ("standards", Family::Pop), ("cabaret", Family::Pop), ("middle of the road", Family::Pop), ("christian worship", Family::Pop), ("southern gospel", Family::Country), ("christian hip hop", Family::HipHop),
];

const ENDINGS: &[(&str, Family)] = &[
    ("hip hop", Family::HipHop), ("rap", Family::HipHop), ("metal", Family::Metal), ("punk", Family::Punk), ("emo", Family::Punk), ("hardcore", Family::Punk), ("grrrl", Family::Punk),
    ("r&b", Family::Soul), ("soul", Family::Soul), ("funk", Family::Soul), ("gospel", Family::Soul), ("disco", Family::Soul),
    ("jazz", Family::Jazz), ("fusion", Family::Jazz), ("bop", Family::Jazz), ("swing", Family::Jazz), ("blues", Family::Blues),
    ("country", Family::Country), ("bluegrass", Family::Country), ("folk", Family::Folk), ("reggae", Family::Reggae), ("dub", Family::Reggae), ("dancehall", Family::Reggae), ("ska", Family::Reggae),
    ("house", Family::Electronic), ("techno", Family::Electronic), ("trance", Family::Electronic), ("electronica", Family::Electronic), ("electronic", Family::Electronic), ("electro", Family::Electronic), ("ambient", Family::Electronic), ("breakbeat", Family::Electronic), ("garage", Family::Electronic), ("dubstep", Family::Electronic), ("dance", Family::Electronic), ("industrial", Family::Electronic), ("bass", Family::Electronic), ("wave", Family::Electronic), ("synth", Family::Electronic), ("drone", Family::Electronic), ("noise", Family::Alternative),
    ("classical", Family::Classical), ("opera", Family::Classical), ("choral", Family::Classical), ("orchestral", Family::Classical), ("chamber music", Family::Classical),
    ("soundtrack", Family::Soundtrack), ("score", Family::Soundtrack), ("musical", Family::Soundtrack), ("shoegaze", Family::Alternative), ("psychedelia", Family::Rock),
    ("trap", Family::HipHop), ("drill", Family::HipHop), ("bachata", Family::Latin), ("salsa", Family::Latin), ("cumbia", Family::Latin), ("samba", Family::Latin), ("corrido", Family::Latin), ("bolero", Family::Latin),
    ("rock", Family::Rock), ("pop", Family::Pop), ("worship", Family::Pop), ("ballad", Family::Pop), ("traditional", Family::Folk),
];

/// The family a genre `named` gave belongs to.
pub fn family(name: &str) -> Option<Family> {
    let name = name.to_lowercase().replace("hip-hop", "hip hop");
    if let Some((_, family)) = WHOLE.iter().find(|(whole, _)| *whole == name) {
        return Some(*family);
    }
    let last = ENDINGS.iter().find(|(ending, _)| name == *ending || name.ends_with(ending) && name[..name.len() - ending.len()].ends_with([' ', '-']))?.1;
    match last {
        Family::Rock | Family::Pop if name.starts_with("indie") || name.starts_with("alternative") => Some(Family::Alternative),
        Family::Rock | Family::Pop if name.starts_with("latin") => Some(Family::Latin),
        Family::Rock if name.starts_with("punk") => Some(Family::Punk),
        found => Some(found),
    }
}

/// The genres an album is filed under: of the names its article gives, each
/// once, those most albums share first when there are more than `most`.
pub fn chosen(names: &[String], common: &HashMap<String, usize>, most: usize) -> Vec<String> {
    let mut found: Vec<String> = Vec::new();
    for name in names.iter().filter_map(|raw| named(raw)) {
        if common.get(&name).copied().unwrap_or(0) >= FEWEST && !found.contains(&name) {
            found.push(name);
        }
    }
    if found.len() > most {
        let mut ranked = found.clone();
        ranked.sort_by_key(|name| std::cmp::Reverse(common.get(name).copied().unwrap_or(0)));
        ranked.truncate(most);
        found.retain(|name| ranked.contains(name));
    }
    found
}

/// How many albums a genre must have to be one people can choose.
pub const FEWEST: usize = 8;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn spellings_meet_in_one_name() {
        for raw in ["Alternative Rock", "alt-rock", "alternative rock (early)", "Alternative"] {
            assert_eq!(named(raw).as_deref(), Some("Alternative Rock"), "{raw}");
        }
        assert_eq!(named("Contemporary R&B").as_deref(), Some("R&B"));
        assert_eq!(named("K-pop").as_deref(), Some("K-Pop"));
        assert_eq!(named("Hip-hop").as_deref(), Some("Hip-Hop"));
        assert_eq!(named("West Coast hip-hop").as_deref(), Some("West Coast Hip-Hop"));
        assert_eq!(named("Rock & roll").as_deref(), Some("Rock and Roll"));
        assert_eq!(named("Neue Deutsche Härte").as_deref(), Some("Neue Deutsche Härte"));
        assert_eq!(named("Latin music").as_deref(), Some("Latin"));
        assert_eq!(named("Various"), None);
    }

    #[test]
    fn a_genre_is_filed_by_what_it_is_before_what_it_is_mixed_with() {
        let cases = [
            ("Rap rock", Family::Rock), ("Jazz rap", Family::HipHop), ("Indie rock", Family::Alternative), ("Indie folk", Family::Folk), ("Alternative metal", Family::Metal),
            ("Alternative country", Family::Country), ("Punk rock", Family::Punk), ("Folk rock", Family::Rock), ("Latin pop", Family::Latin), ("Deep house", Family::Electronic),
            ("Synth-Pop", Family::Pop), ("Psychedelic soul", Family::Soul), ("Progressive metal", Family::Metal), ("Film score", Family::Soundtrack), ("West Coast Hip-Hop", Family::HipHop),
        ];
        for (name, expected) in cases {
            assert_eq!(family(name), Some(expected), "{name}");
        }
        assert_eq!(family("Comedy rock"), Some(Family::Rock));
        assert_eq!(family("Something"), None);
    }
}
