//! Builds what Flaccy's Discover shows. `docs/DISCOVER.md` is the design and
//! `linux/discover/README.md` says how the jobs run.

mod apple;
mod article;
mod catalogue;
mod charts;
mod checks;
mod colours;
mod day;
mod gather;
mod genres;
mod http;
mod inspect;
mod mb;
mod near;
mod news;
mod out;
mod places;
mod publish;
mod readers;
mod scores;
mod state;
mod stores;
mod tidy;
mod trial;
mod whole;
mod wiki;
mod wikitext;

use std::path::PathBuf;

use clap::{Parser, Subcommand};

use crate::http::Http;
use crate::state::{Result, State};

#[derive(Parser)]
#[command(about = "Builds the catalogue, the daily feed and the album details behind Flaccy's Discover")]
struct Arguments {
    /// The folder the builder keeps what it has read in.
    #[arg(long, default_value = "~/.local/share/flaccy-discover")]
    folder: String,
    #[command(subcommand)]
    step: Step,
}

#[derive(Subcommand)]
enum Step {
    /// Lists every album Wikidata ties to MusicBrainz and Wikipedia.
    Known,
    /// Reads those albums from the unpacked tables of a MusicBrainz dump.
    Dump { tables: PathBuf },
    /// Reads the articles of the best-known albums, and again the ones that changed.
    Articles {
        #[arg(long, default_value_t = 46_000)]
        most: usize,
        #[arg(long)]
        changed: bool,
    },
    /// Reads who won the prizes.
    Prizes,
    /// Reads the lists of new and coming albums, their articles and artists.
    News,
    /// Reads how many people read about each album on each of the last days.
    Readers,
    /// Reads who is heard with whom.
    Near {
        #[arg(long, default_value_t = 46_000)]
        most: usize,
    },
    /// Reads what the articles call the artists who go by several names.
    Names {
        #[arg(long, default_value_t = 46_000)]
        most: usize,
    },
    /// Finds the covers in Apple's stores.
    Covers {
        #[arg(long, default_value_t = 46_000)]
        most: usize,
        /// How many albums to look for by name once ids and barcodes are used up.
        #[arg(long, default_value_t = 0)]
        searches: usize,
        /// Only the albums that are news, by name.
        #[arg(long)]
        news: bool,
    },
    /// Finds the colour of every cover that has none yet.
    Colours,
    /// Reads what each country buys and plays today.
    Charts,
    /// Puts the catalogue together from what is stored, in a folder.
    Catalogue {
        #[arg(long, default_value_t = 34_000)]
        most: usize,
        to: PathBuf,
    },
    /// Puts the day's feed, the charts and the details beside the catalogue in a folder.
    Day { folder: PathBuf },
    /// Says whether what is in a folder may be put out.
    Check {
        folder: PathBuf,
        /// The folder of what is out now.
        #[arg(long)]
        before: Option<PathBuf>,
    },
    /// Puts out what a folder has that is not out yet.
    Publish {
        folder: PathBuf,
        /// The folder with a copy of what is out, which is kept up with it.
        out: PathBuf,
        /// The file with the key flaccy-api lets files in with.
        #[arg(long)]
        key: PathBuf,
    },
    /// Shows the page somebody with a certain library would see.
    Try {
        folder: PathBuf,
        /// Flaccy's own database, opened read-only. Without it, somebody new.
        library: Option<PathBuf>,
        #[arg(long, default_value_t = 1)]
        days: i64,
        #[arg(long)]
        family: Option<String>,
        #[arg(long, default_value = "us")]
        country: String,
    },
    /// Lets go of what nothing has used for over a year.
    Tidy,
    /// Says what the readers made of the stored articles.
    Inspect {
        #[arg(long, default_value_t = 46_000)]
        most: usize,
    },
}

fn main() {
    let arguments = Arguments::parse();
    let started = std::time::Instant::now();
    let folder = PathBuf::from(arguments.folder.replacen('~', &std::env::var("HOME").unwrap_or_default(), 1));
    let mut http = Http::new();
    let outcome = State::open(&folder.join("state.sqlite")).and_then(|mut state| run(arguments.step, &mut state, &mut http));
    println!("{} requests, {:.0} s waiting on refusals, {:.0} s in all", http.requests, http.waited.as_secs_f64(), started.elapsed().as_secs_f64());
    if let Err(problem) = outcome {
        eprintln!("{problem}");
        std::process::exit(1);
    }
}

fn run(step: Step, state: &mut State, http: &mut Http) -> Result<()> {
    let today = chrono::Utc::now();
    let (date, day) = (today.format("%Y-%m-%d").to_string(), today.timestamp().div_euclid(86_400));
    match step {
        Step::Known => gather::known(state, http),
        Step::Dump { tables } => gather::dump(state, &tables),
        Step::Articles { most, changed } => gather::articles(state, http, most, changed),
        Step::Prizes => gather::prizes(state, http),
        Step::News => news::read(state, http, &date),
        Step::Readers => {
            let artists = inspect::artist_pages(state)?;
            readers::read(state, day, &artists)
        }
        Step::Near { most } => gather::near(state, http, most),
        Step::Names { most } => gather::pages_of_artists(state, http, most),
        Step::Covers { news: true, .. } => news::covers(state, http, &date),
        Step::Covers { most, searches, .. } => gather::covers(state, http, most, searches),
        Step::Colours => {
            let mut arts = gather::arts(state)?;
            arts.extend(charts::covers(state)?);
            colours::read(state, arts)
        }
        Step::Charts => charts::read(state, http, day),
        Step::Catalogue { most, to } => write_catalogue(state, most, &to, &date),
        Step::Day { folder } => day::write(state, &folder, &date),
        Step::Check { folder, before } => checks::run(&folder, before.as_deref()),
        Step::Publish { folder, out, key } => {
            publish::run(&folder, &out, &publish::Door::new(publish::TAKEN_IN, &key)?)?;
            publish::read_back(&out, publish::READ_AT)
        }
        Step::Try { folder, library, days, family, country } => trial::show(&folder, library.as_deref(), days, family.as_deref(), &country),
        Step::Tidy => tidy::run(state, &date),
        Step::Inspect { most } => inspect::report(state, most),
    }
}

fn write_catalogue(state: &State, most: usize, folder: &std::path::Path, date: &str) -> Result<()> {
    let albums = catalogue::chosen(inspect::stored(state, usize::MAX)?, &readers::Readers::stored(state)?, &catalogue::winners(state)?, most);
    let catalog = catalogue::built(state, &albums, date)?;
    let packed = out::write(folder, out::CATALOG, &catalog.encoded())?;
    println!("{} albums, {} artists, {} genres, {} prizes: {packed} bytes", catalog.albums.len(), catalog.artists.len(), catalog.genres.len(), catalog.prizes.len());
    Ok(())
}
