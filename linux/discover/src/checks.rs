//! What has to be true of what is about to be put out. A source that answers
//! with half of what it should must not become half a Discover.

use std::collections::HashSet;
use std::path::Path;

use flaccy_shared::discover::album::Family;
use flaccy_shared::discover::catalog::Catalog;
use flaccy_shared::discover::details::Shard;

use crate::charts;
use crate::day::read_catalogue;
use crate::pack;
use crate::state::{unpacked, Result};

struct Report {
    broken: Vec<String>,
}

impl Report {
    fn must(&mut self, is_true: bool, what: String) {
        println!("{} {what}", if is_true { "ok  " } else { "FAIL" });
        if !is_true {
            self.broken.push(what);
        }
    }

    /// A share of a whole that has to reach `least` out of a hundred.
    fn share(&mut self, name: &str, part: usize, whole: usize, least: usize) {
        self.must(part * 100 >= least * whole.max(1), format!("{name}: {part} of {whole}, at least {least} in a hundred"));
    }
}

/// Holds the files in `folder` against what they should be, and against
/// `before`, the folder of the ones that are out now, when there is one.
pub fn run(folder: &Path, before: Option<&Path>) -> Result<()> {
    let mut report = Report { broken: Vec::new() };
    let catalogue = read_catalogue(folder)?;
    of_catalogue(&mut report, &catalogue);
    if let Some(before) = before.and_then(|before| read_catalogue(before).ok()) {
        let kept: HashSet<&str> = catalogue.albums.iter().map(|album| album.id.as_str()).collect();
        report.share("albums that stay", before.albums.iter().filter(|album| kept.contains(album.id.as_str())).count(), before.albums.len(), 90);
    }
    let read = |name: &str| std::fs::read(folder.join(name)).map_err(|e| format!("{name}: {e}"));
    let feed = Catalog::decoded(&unpacked(&read("feed.gz")?)).ok_or("the feed does not read")?;
    of_feed(&mut report, &feed);
    let charts = pack::read(&read("charts.pack")?).ok_or("the charts do not read")?;
    of_charts(&mut report, &charts);
    let mut whole = catalogue.clone();
    whole.merge(feed);
    of_details(&mut report, &whole, &pack::read(&read("albums.pack")?).ok_or("the details do not read")?);
    if report.broken.is_empty() { Ok(()) } else { Err(format!("{} things are not as they should be", report.broken.len())) }
}

fn of_catalogue(report: &mut Report, catalog: &Catalog) {
    let count = |wants: &dyn Fn(&flaccy_shared::discover::album::Album) -> bool| catalog.albums.iter().filter(|album| wants(album)).count();
    let all = catalog.albums.len();
    report.must(all >= 25_000, format!("{all} albums"));
    report.must(catalog.artists.len() >= 6_000, format!("{} artists", catalog.artists.len()));
    let ids: HashSet<&str> = catalog.albums.iter().map(|album| album.id.as_str()).collect();
    report.must(ids.len() == all, "every album is there once".into());
    report.share("covers", count(&|album| !album.art.is_empty()), all, 80);
    report.share("colours of those", count(&|album| !album.art.is_empty() && album.colour > 0), count(&|album| !album.art.is_empty()), 95);
    report.share("critics", count(&|album| album.score > 0), all, 55);
    report.share("genres", count(&|album| !album.genres.is_empty()), all, 85);
    report.share("dates", count(&|album| album.date.len() >= 4), all, 97);
    report.share("songs counted", count(&|album| album.songs > 0), all, 95);
    report.share("artists heard with others", catalog.artists.iter().filter(|artist| artist.near.len() >= 8).count(), catalog.artists.len(), 55);
    report.must(catalog.prizes.len() >= 15, format!("{} prizes", catalog.prizes.len()));
    for family in Family::ALL {
        let albums = catalog.albums.iter().filter(|album| catalog.families(album).contains(&family)).count();
        report.must(albums >= 100, format!("{albums} albums of {}", family.key()));
    }
}

fn of_feed(report: &mut Report, feed: &Catalog) {
    let trending = feed.lists.get("trending").map_or(0, Vec::len);
    report.must(trending >= 60, format!("{trending} albums trending"));
    let coming = feed.albums.iter().filter(|album| album.is_coming(&feed.date)).count();
    report.must(coming >= 10, format!("{coming} albums to come"));
    let new = feed.albums.iter().filter(|album| !album.is_coming(&feed.date)).count();
    report.must(new >= 150, format!("{new} albums out"));
}

fn of_charts(report: &mut Report, charts: &[(String, String)]) {
    report.must(charts.len() >= crate::apple::COUNTRIES.len() - 5, format!("charts of {} countries", charts.len()));
    for (country, text) in charts {
        let lists = Catalog::decoded(text).map(|chart| charts::LISTS.map(|list| chart.lists.get(list).map_or(0, Vec::len))).unwrap_or_default();
        if country == "us" || lists == [0, 0] {
            report.must(lists[0] >= 50 && lists[1] >= 50, format!("{country} buys {} and plays {}", lists[0], lists[1]));
        }
    }
}

fn of_details(report: &mut Report, catalog: &Catalog, parts: &[(String, String)]) {
    let mut there: HashSet<String> = HashSet::new();
    for (name, text) in parts {
        match serde_json::from_str::<Shard>(text) {
            Ok(shard) => there.extend(shard.albums.into_keys()),
            Err(trouble) => report.must(false, format!("part {name} reads: {trouble}")),
        }
    }
    report.share("albums with details", catalog.albums.iter().filter(|album| there.contains(&album.id)).count(), catalog.albums.len(), 99);
}
