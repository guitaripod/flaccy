//! Deciding which upload is a song's music video: what was decided before, and a fresh choice among search results.

use super::{llm, score, Candidate, VideoMatch};
use crate::db::Db;

/// How long a remembered "this song has no music video" stands. Videos get
/// uploaded; a permanent no would be wrong.
const MISS_TTL_DAYS: f64 = 30.0;

/// The aligner that maps a whole song section by section. Matches aligned by
/// an older one are listened to again, once.
pub const ALIGN_VERSION: i64 = 2;

/// The matcher that reads past a track number in the title and passes over
/// still-image art tracks. What an older one decided — a miss, or a match the
/// listener did not pick — is decided again, once.
pub const MATCH_VERSION: i64 = 2;

/// Characters of reasoning the caption can carry before it stops being a
/// caption.
pub const REASON_LIMIT: usize = 90;

/// What the database says about a song's video.
pub enum Remembered {
    Match(VideoMatch),
    /// A match an older matcher made on its own, to be decided again.
    Recheck(VideoMatch),
    Miss,
    Unknown,
}

pub fn remembered(db: &Db, title: &str, artist: &str) -> Remembered {
    let Some(row) = db.fetch_music_video(title, artist) else {
        return Remembered::Unknown;
    };
    let outdated = row.match_version < MATCH_VERSION;
    match row.video_id {
        Some(video_id) => {
            let found = VideoMatch {
                video_id,
                title: row.video_title,
                channel: row.channel,
                duration: row.duration,
                offset: row.offset,
                aligned: row.aligned,
                chosen_by_user: row.chosen_by_user,
                reason: row.reason,
                map: row.map,
                trim: row.trim,
                align_version: row.align_version,
            };
            if outdated && !found.chosen_by_user {
                Remembered::Recheck(found)
            } else {
                Remembered::Match(found)
            }
        }
        None if outdated => Remembered::Unknown,
        None if row.age_days <= MISS_TTL_DAYS => Remembered::Miss,
        None => Remembered::Unknown,
    }
}

pub enum Pick {
    Chosen(VideoMatch),
    Nothing(String),
    Failed(String),
    /// The listener moved on while this was being decided.
    Stale,
}

/// Ranks the search results and — when the ranking is close and `model` names
/// a local model — lets it read the titles and break the tie. `judging` hears
/// the model's name before it is asked, `stale` says the answer is no longer
/// wanted.
pub fn decide(
    title: &str,
    artist: &str,
    duration: f64,
    candidates: &[Candidate],
    model: impl FnOnce() -> Option<String>,
    judging: impl FnOnce(&str),
    stale: impl Fn() -> bool,
) -> Pick {
    let ranked = score::rank(title, artist, duration, candidates);
    if ranked.is_empty() {
        return Pick::Nothing(format!(
            "None of YouTube's {} results looked like this song or ran about as long.",
            candidates.len()
        ));
    }
    if score::decisive(&ranked) {
        return Pick::Chosen(build_match(ranked[0].candidate, "Matched on title, channel and runtime"));
    }
    if let Some(model) = model() {
        judging(&model);
        let shortlist: Vec<&Candidate> = ranked.iter().take(5).map(|s| s.candidate).collect();
        let scores: Vec<f64> = ranked.iter().take(5).map(|s| s.score).collect();
        let verdict = llm::adjudicate(&model, &score::search_title(title), artist, duration, &shortlist);
        if stale() {
            return Pick::Stale;
        }
        if let Some(verdict) = verdict {
            let blended = llm::blend(&scores, &verdict);
            let best = blended.iter().enumerate().max_by(|a, b| a.1.total_cmp(b.1));
            if let Some((index, best_score)) = best {
                if *best_score >= score::ACCEPT {
                    let reason = if verdict.reason.is_empty() {
                        format!("Chosen by {model}")
                    } else {
                        format!("{} — {model}", verdict.reason)
                    };
                    return Pick::Chosen(build_match(shortlist[index], &reason));
                }
            }
            return Pick::Nothing(format!(
                "{model} judged that none of the top {} results is this song's video.",
                shortlist.len()
            ));
        }
    }
    if ranked[0].score >= score::ACCEPT {
        Pick::Chosen(build_match(ranked[0].candidate, "Best match among close results"))
    } else {
        Pick::Nothing(format!(
            "None of YouTube's {} results matched this song's title, channel and length closely enough.",
            candidates.len()
        ))
    }
}

pub fn build_match(candidate: &Candidate, reason: &str) -> VideoMatch {
    VideoMatch {
        video_id: candidate.id.clone(),
        title: candidate.title.clone(),
        channel: candidate.channel.clone(),
        duration: candidate.duration,
        offset: 0.0,
        aligned: false,
        chosen_by_user: false,
        reason: clip_reason(reason),
        map: Default::default(),
        trim: 0.0,
        align_version: 0,
    }
}

/// The caption under the video is one line. A model asked for a short sentence
/// sometimes writes a paragraph, so it is cut to its first sentence and capped.
pub fn clip_reason(reason: &str) -> String {
    let first = reason
        .split_inclusive(['.', '!', '?'])
        .next()
        .unwrap_or(reason)
        .trim();
    let clipped: String = first.chars().take(REASON_LIMIT).collect();
    if clipped.chars().count() < first.chars().count() {
        format!("{}…", clipped.trim_end())
    } else {
        clipped.to_string()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_models_paragraph_is_cut_down_to_a_caption() {
        assert_eq!(clip_reason("Official channel."), "Official channel.");
        assert_eq!(
            clip_reason("It is the official video. It also has the most views by far."),
            "It is the official video."
        );
        let rambling = "The channel is the artist's official YouTube account and the title \
                        format matches their standard music video uploads exactly";
        let clipped = clip_reason(rambling);
        assert!(clipped.chars().count() <= REASON_LIMIT + 1);
        assert!(clipped.ends_with('…'));
        assert_eq!(clip_reason(""), "");
    }

    #[test]
    fn what_was_decided_is_remembered_until_the_matcher_changes() {
        let db = Db::open(std::path::Path::new(":memory:")).unwrap();
        assert!(matches!(remembered(&db, "Song", "Band"), Remembered::Unknown));
        db.save_music_video("Song", "Band", None, 0.0, MATCH_VERSION);
        assert!(matches!(remembered(&db, "Song", "Band"), Remembered::Miss));
        db.save_music_video("Song", "Band", None, 0.0, MATCH_VERSION - 1);
        assert!(matches!(remembered(&db, "Song", "Band"), Remembered::Unknown));
        let mut found = build_match(&Candidate::bare("abc"), "");
        db.save_music_video("Song", "Band", Some(&found), 1.0, MATCH_VERSION - 1);
        assert!(matches!(remembered(&db, "Song", "Band"), Remembered::Recheck(_)));
        found.chosen_by_user = true;
        db.save_music_video("Song", "Band", Some(&found), 1.0, MATCH_VERSION - 1);
        assert!(matches!(remembered(&db, "Song", "Band"), Remembered::Match(_)));
    }
}
