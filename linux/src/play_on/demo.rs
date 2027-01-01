//! Demo mode for Play On, against the throwaway XDG directories and the server `FLACCY_DEMO_SERVER` connects to.
//! `FLACCY_DEMO_PLAY_ON=popover` opens the Play On popover once another device is online, `host` plays the first album here for
//! a second instance to find, `offer` waits for the strip that offers to take it over, `move` plays the first album
//! with three songs or more and moves it to the first other device, then opens the popover, and `drill` moves it, works
//! every control from this computer's transport, brings the music back and logs `PLAY ON DRILL PASSED`.

use super::{popover, PlayOn};
use crate::library::Track;
use crate::ui::Ui;
use flaccy_library::play_on::RemoteView;
use flaccy_shared::play_on::{Sleep, SleepRequest, State};
use gtk::glib;
use gtk::prelude::*;
use std::rc::Rc;
use std::time::{Duration, Instant};

const LOG: &str = "play-on";
/// A value this computer asked for is shown at once and held this long; read after it, the device itself said so.
const CONFIRMED_AFTER: Duration = Duration::from_millis(2_700);
const POLL: Duration = Duration::from_millis(20);

pub fn start(ui: &Rc<Ui>, mode: &str) {
    let ui = Rc::clone(ui);
    let mode = mode.to_owned();
    glib::spawn_future_local(async move {
        let result = match mode.as_str() {
            "popover" => online(&ui).await.map(|_| popover::open()),
            "host" => host(&ui).await,
            "offer" => wait_for("the offer", Duration::from_secs(60), || offered_play_here(&ui).is_some()).await.map(|_| ()),
            "move" => move_album(&ui).await.map(|_| popover::open()),
            "drill" => drill(&ui).await,
            _ => Err("FLACCY_DEMO_PLAY_ON needs popover, host, offer, move or drill".to_owned()),
        };
        match (result, mode.as_str()) {
            (Ok(()), "drill") => crate::logger::info(LOG, "PLAY ON DRILL PASSED"),
            (Ok(()), _) => crate::logger::info(LOG, &format!("PLAY ON DEMO {mode} READY")),
            (Err(why), _) => crate::logger::error(LOG, &format!("PLAY ON DRILL FAILED: {why}")),
        }
    });
}

fn play_on(ui: &Rc<Ui>) -> Result<Rc<PlayOn>, String> {
    ui.core.play_on.get().cloned().ok_or_else(|| "Play On never started".to_owned())
}

fn remote(ui: &Rc<Ui>) -> Option<RemoteView> {
    ui.core.play_on.get()?.remote()
}

fn remote_title(ui: &Rc<Ui>) -> Option<String> {
    remote(ui)?.song.map(|song| song.title)
}

fn remote_position(ui: &Rc<Ui>) -> i64 {
    remote(ui).map(|remote| remote.position_at(flaccy_library::db::now_ms())).unwrap_or(-1)
}

/// Waits up to `within` for `done`, and says how long it took.
async fn wait_for(what: &str, within: Duration, done: impl Fn() -> bool) -> Result<Duration, String> {
    let started = Instant::now();
    loop {
        if done() {
            return Ok(started.elapsed());
        }
        if started.elapsed() > within {
            return Err(format!("{what} did not happen within {within:?}"));
        }
        glib::timeout_future(POLL).await;
    }
}

/// Asks for something, waits for the transport to show it, then checks the device itself still says so once the asked
/// value is no longer held.
async fn control(what: &str, ask: impl FnOnce(), shown: impl Fn() -> bool) -> Result<(), String> {
    let asked = Instant::now();
    ask();
    let took = wait_for(what, Duration::from_secs(5), &shown).await?;
    if let Some(rest) = CONFIRMED_AFTER.checked_sub(asked.elapsed()) {
        glib::timeout_future(rest).await;
    }
    if !shown() {
        return Err(format!("{what} was shown, then the device said otherwise"));
    }
    crate::logger::info(LOG, &format!("drill: {what} shown in {} ms and confirmed", took.as_millis()));
    Ok(())
}

async fn online(ui: &Rc<Ui>) -> Result<(), String> {
    let play_on = play_on(ui)?;
    let took = wait_for("another device coming online", Duration::from_secs(60), || {
        let view = play_on.view();
        view.available && !view.devices.is_empty()
    })
    .await?;
    crate::logger::info(LOG, &format!("drill: another device online after {} ms", took.as_millis()));
    Ok(())
}

/// Plays the first album here, for a second instance to find.
async fn host(ui: &Rc<Ui>) -> Result<(), String> {
    wait_for("the library loading", Duration::from_secs(30), || albums(ui).is_some()).await?;
    let (first, _) = albums(ui).ok_or("the library needs two albums of three songs")?;
    ui.core.play_tracks_here(first, 0, 0.0, None);
    Ok(())
}

/// The albums the drill plays: the first with three songs or more, and another one.
fn albums(ui: &Rc<Ui>) -> Option<(Vec<Track>, Vec<Track>)> {
    let library = ui.core.library.borrow();
    let mut long = library.albums.iter().filter(|album| album.tracks.len() >= 3);
    let first = long.next()?.tracks.clone();
    let second = long.next()?.tracks.clone();
    Some((first, second))
}

async fn move_album(ui: &Rc<Ui>) -> Result<(Vec<Track>, Vec<Track>), String> {
    online(ui).await?;
    wait_for("the library loading", Duration::from_secs(30), || albums(ui).is_some()).await?;
    let (first, second) = albums(ui).ok_or("the library needs two albums of three songs")?;
    ui.core.play_tracks_here(first.clone(), 0, 0.0, None);
    wait_for("playing here", Duration::from_secs(10), || ui.core.player.is_playing()).await?;
    glib::timeout_future(Duration::from_millis(1_500)).await;
    let play_on = play_on(ui)?;
    let target = play_on.view().devices.first().cloned().ok_or("no other device")?;
    play_on.send_to(Some(target.id.clone()));
    let title = first[0].title.clone();
    let took = wait_for(&format!("the music landing on {}", target.name), Duration::from_secs(15), || {
        play_on.controls_another()
            && remote_title(ui).as_deref() == Some(title.as_str())
            && remote(ui).is_some_and(|remote| remote.playing())
            && !ui.core.player.is_playing()
    })
    .await?;
    let position = remote_position(ui);
    if !(1_000..=8_000).contains(&position) {
        return Err(format!("the music landed {position} ms into the song, not where it left off"));
    }
    crate::logger::info(
        LOG,
        &format!("drill: moved to {} in {} ms, {position} ms into the song", target.name, took.as_millis()),
    );
    Ok((first, second))
}

/// The transport's second line while this computer controls another device.
fn transport_says(ui: &Rc<Ui>) -> Option<String> {
    let root: gtk::Widget = ui.window.clone().upcast();
    find_label(&root, "play-on-artist").map(|label| label.label().to_string())
}

/// What the desktop's media keys and panels are shown: the song's title and whether it plays.
fn desktop_says(ui: &Rc<Ui>) -> Option<(String, bool)> {
    let player = ui.core.mpris.borrow().clone()?;
    let title = player.metadata().title().unwrap_or_default().to_owned();
    Some((title, player.playback_status() == mpris_server::PlaybackStatus::Playing))
}

/// The strip's Play Here button while it is on screen and can be pressed.
fn offered_play_here(ui: &Rc<Ui>) -> Option<gtk::Button> {
    let root: gtk::Widget = ui.window.clone().upcast();
    find::<gtk::Button>(&root, "play-on-offer-here").filter(|button| button.is_mapped() && button.is_sensitive())
}

fn find_label(widget: &gtk::Widget, class: &str) -> Option<gtk::Label> {
    find(widget, class)
}

fn find<W: IsA<gtk::Widget>>(widget: &gtk::Widget, class: &str) -> Option<W> {
    if widget.has_css_class(class) {
        if let Ok(found) = widget.clone().downcast::<W>() {
            return Some(found);
        }
    }
    let mut child = widget.first_child();
    while let Some(current) = child {
        if let Some(found) = find(&current, class) {
            return Some(found);
        }
        child = current.next_sibling();
    }
    None
}

async fn drill(ui: &Rc<Ui>) -> Result<(), String> {
    let (first, second) = move_album(ui).await?;
    let play_on = play_on(ui)?;
    let name = play_on.target_name().unwrap_or_default();
    wait_for("the transport naming the device", Duration::from_secs(2), || {
        transport_says(ui).is_some_and(|said| said == popover::playing_on(&name))
    })
    .await?;

    let core = Rc::clone(&ui.core);
    control("pause", || core.toggle_play_pause(), || remote(ui).is_some_and(|remote| remote.state == State::Paused)).await?;
    control("play", || core.toggle_play_pause(), || remote(ui).is_some_and(|remote| remote.playing())).await?;
    let second_title = first[1].title.clone();
    control("next", || core.next(), || remote_title(ui).as_deref() == Some(second_title.as_str())).await?;
    let first_title = first[0].title.clone();
    control("previous", || core.previous(), || {
        remote_title(ui).as_deref() == Some(first_title.as_str()) || remote_position(ui) < 2_000
    })
    .await?;
    control("seek", || {
        let _ = play_on.seek(60.0);
    }, || (remote_position(ui) - 60_000).abs() < 3_500).await?;
    control("skip ahead", || core.skip_by(15.0), || (74_000..84_000).contains(&remote_position(ui))).await?;
    control("volume", || core.set_volume(0.35), || {
        remote(ui).and_then(|remote| remote.volume).is_some_and(|level| (level - 0.35).abs() < 0.011)
    })
    .await?;
    let shuffled = remote(ui).is_some_and(|remote| remote.shuffle);
    control("shuffle", || {
        let _ = play_on.toggle_shuffle();
    }, || remote(ui).is_some_and(|remote| remote.shuffle != shuffled)).await?;
    control("shuffle back", || {
        let _ = play_on.toggle_shuffle();
    }, || remote(ui).is_some_and(|remote| remote.shuffle == shuffled)).await?;
    let repeat = remote(ui).map(|remote| remote.repeat);
    control("repeat", || {
        let _ = play_on.cycle_repeat();
    }, || remote(ui).is_some_and(|remote| Some(remote.repeat) != repeat)).await?;
    control("sleep in 15 minutes", || {
        let _ = play_on.sleep(SleepRequest::Minutes(15));
    }, || {
        remote(ui)
            .and_then(|remote| remote.sleep_remaining(flaccy_library::db::now_ms()))
            .is_some_and(|left| (14 * 60_000..=15 * 60_000).contains(&left))
    })
    .await?;
    control("sleep at the song's end", || {
        let _ = play_on.sleep(SleepRequest::EndOfSong);
    }, || {
        remote(ui).is_some_and(|remote| remote.sleep == Some(Sleep::EndOfSong))
    })
    .await?;
    control("sleep off", || {
        let _ = play_on.sleep(SleepRequest::Cancel);
    }, || remote(ui).is_some_and(|remote| remote.sleep.is_none())).await?;

    let queued = second[0].clone();
    let before = remote(ui).map(|remote| remote.next.len()).unwrap_or_default();
    let queued_title = queued.title.clone();
    control("add to queue", || core.player.add_to_queue(queued.clone()), || {
        remote(ui).is_some_and(|remote| {
            remote.next.len() == before + 1 && remote.next.last().is_some_and(|song| song.title == queued_title)
        })
    })
    .await?;
    let next_up = second[1].clone();
    let next_title = next_up.title.clone();
    control("play next", || core.player.insert_next(next_up.clone()), || {
        remote(ui).is_some_and(|remote| remote.next.first().is_some_and(|song| song.title == next_title))
    })
    .await?;
    let count = remote(ui).map(|remote| remote.next.len()).unwrap_or_default();
    control("remove from up next", || play_on.remove(1), || remote(ui).is_some_and(|remote| remote.next.len() + 1 == count)).await?;
    let jumped_to = remote(ui).and_then(|remote| remote.next.get(1).map(|song| song.title.clone())).unwrap_or_default();
    control("jump", || play_on.jump(2), || remote_title(ui).as_deref() == Some(jumped_to.as_str())).await?;
    control("clear up next", || play_on.clear_up_next(), || remote(ui).is_some_and(|remote| remote.next.is_empty())).await?;
    let chosen_title = second[2].title.clone();
    control("play an album there", || core.play_tracks_in(second.clone(), 2, None), || {
        remote_title(ui).as_deref() == Some(chosen_title.as_str())
    })
    .await?;

    let bringing = remote_title(ui).unwrap_or_default();
    wait_for("the desktop showing the device controlled", Duration::from_secs(3), || {
        desktop_says(ui) == Some((bringing.clone(), true))
    })
    .await?;
    let device = play_on.view().target.ok_or("no device is controlled")?;
    play_on.control(None);
    wait_for("the offer to take the music over", Duration::from_secs(3), || {
        play_on.view().offer.as_deref() == Some(device.as_str()) && offered_play_here(ui).is_some()
    })
    .await?;
    play_on.control(Some(device));
    wait_for("the offer going away while the device is controlled", Duration::from_secs(3), || {
        offered_play_here(ui).is_none() && remote(ui).is_some()
    })
    .await?;
    play_on.control(None);
    wait_for("the offer coming back", Duration::from_secs(3), || offered_play_here(ui).is_some()).await?;
    offered_play_here(ui).ok_or("the offer has no Play Here")?.emit_clicked();
    let took = wait_for("the music coming back", Duration::from_secs(15), || {
        !play_on.controls_another()
            && ui.core.player.is_playing()
            && ui.core.player.current_track().is_some_and(|track| track.title == bringing)
    })
    .await?;
    wait_for("the transport showing this computer", Duration::from_secs(2), || transport_says(ui).is_none()).await?;
    wait_for("the desktop showing this computer", Duration::from_secs(3), || {
        desktop_says(ui) == Some((bringing.clone(), true))
    })
    .await?;
    wait_for("the offer ending once the music is here", Duration::from_secs(3), || offered_play_here(ui).is_none()).await?;
    crate::logger::info(LOG, &format!("drill: the music came back in {} ms", took.as_millis()));
    Ok(())
}
