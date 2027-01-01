//! The Play On button in the transport and its popover. The music in hand stands at the top with the places a click sends it,
//! and music on another device stands on its own, to control it there or to play it here. While this computer controls another
//! device, that device's level and what it plays next are here too.

use super::{summary, PlayOn};
use crate::events::AppEvent;
use crate::ui::Ui;
use adw::prelude::*;
use flaccy_library::play_on::{DeviceView, RemoteView, View};
use flaccy_shared::play_on::{Board, Kind, Lead, Song, State};
use gtk::{glib, pango};
use std::cell::RefCell;
use std::rc::Rc;

const TITLE: &str = "Play On";
const SEND_TITLE: &str = "Send Music To";
const START_TITLE: &str = "Play Music On";
const START_HINT: &str = "Choose a device, then pick something to play.";
const ELSEWHERE_TITLE: &str = "On Your Other Devices";
const ELSEWHERE_HINT: &str = "Control leaves the music where it is. Play Here moves it to this computer.";
const STOP_CONTROLLING: &str = "Stop Controlling";
const THIS_COMPUTER: &str = "This Computer";
const NOT_PLAYING: &str = "Not playing";
const CONTROL: &str = "Control";
const WIDTH: i32 = 340;
const HAND_COVER: i32 = 72;
const CARD_COVER: i32 = 48;
pub const PLAY_HERE: &str = "Play Here";
const VOLUME: &str = "Volume";
const UP_NEXT: &str = "Up Next";
const CLEAR: &str = "Clear";
const REMOVE: &str = "Remove from Up Next";
const EMPTY_TITLE: &str = "No other devices are online";
const SETUP_TITLE: &str = "Play your music on any of your devices";
const SETUP_BODY: &str = "Play On moves what's playing between your iPhone, iPad, Mac and Linux computer, and works every control from any of them. It runs through your own Flaccy Server.";
const SETUP_ACTION: &str = "Set Up Flaccy Server";
const UP_NEXT_SHOWN: usize = 20;

fn empty_body(server: &str) -> String {
    format!("Open Flaccy on another device connected to {server}, and it shows up here.")
}

fn connecting(server: &str) -> String {
    format!("Connecting to {server}…")
}

pub fn playing_on(device: &str) -> String {
    format!("Playing on {device}")
}

fn paused_on(device: &str) -> String {
    format!("Paused on {device}")
}

/// The icon of a sort of device.
pub fn icon_for(kind: Kind) -> &'static str {
    match kind {
        Kind::Iphone => "flaccy-device-phone-symbolic",
        Kind::Ipad => "flaccy-device-tablet-symbolic",
        Kind::Mac => "flaccy-device-laptop-symbolic",
        Kind::Tv => "flaccy-device-tv-symbolic",
        Kind::Linux => "flaccy-device-desktop-symbolic",
        Kind::Other => "flaccy-speaker-symbolic",
    }
}

/// What the popover was last drawn from, so a view that changes nothing it shows leaves it alone.
#[derive(PartialEq)]
struct Drawn {
    situation: String,
    devices: Vec<(String, String, State, Option<String>)>,
    board: Board,
    hand: Shown,
    own: String,
    target: Option<String>,
    moving: Option<String>,
    next: Vec<String>,
    has_volume: bool,
}

/// A song as the popover shows it: what it is, and the device it is on.
#[derive(Clone, Debug, PartialEq)]
struct Shown {
    title: String,
    artist: String,
    album: String,
    place: String,
    kind: Kind,
    playing: bool,
}

thread_local! {
    static BUTTON: RefCell<Option<glib::WeakRef<gtk::MenuButton>>> = const { RefCell::new(None) };
}

/// Opens the Play On popover from the transport's button.
pub fn open() {
    if let Some(button) = BUTTON.with(|button| button.borrow().as_ref().and_then(|weak| weak.upgrade())) {
        button.set_visible(true);
        button.popup();
    }
}

/// The transport's Play On button: shown while a Flaccy Server is connected, lit and wearing the device's icon while this
/// computer controls another.
pub fn button(ui: &Rc<Ui>) -> gtk::MenuButton {
    let button = gtk::MenuButton::builder()
        .icon_name("flaccy-play-on-symbolic")
        .tooltip_text(TITLE)
        .build();
    button.add_css_class("flat");
    button.add_css_class("play-on-button");
    button.update_property(&[gtk::accessible::Property::Label(TITLE)]);
    let popover = build(ui);
    button.set_popover(Some(&popover));
    BUTTON.with(|shown| *shown.borrow_mut() = Some(button.downgrade()));
    refresh_button(ui, &button);
    ui.core.hub.subscribe_widget(&button, {
        let ui = Rc::clone(ui);
        move |button, event| {
            if matches!(event, AppEvent::PlayOnChanged | AppEvent::ServerSyncChanged) {
                refresh_button(&ui, button);
            }
        }
    });
    button
}

fn refresh_button(ui: &Rc<Ui>, button: &gtk::MenuButton) {
    let connected = ui.core.server_sync.get().is_some_and(|service| service.connected());
    let play_on = ui.core.play_on.get();
    let controlling = play_on.is_some_and(|play_on| play_on.controls_another());
    button.set_visible(connected || controlling);
    let view = play_on.map(|play_on| play_on.view()).unwrap_or_default();
    let target_kind = view
        .target
        .as_ref()
        .and_then(|target| view.remote.as_ref().filter(|remote| &remote.device == target).map(|remote| remote.kind));
    match (controlling, target_kind) {
        (true, kind) => {
            button.set_icon_name(icon_for(kind.unwrap_or(Kind::Other)));
            button.add_css_class("accent-toggle");
            let name = play_on.and_then(|play_on| play_on.target_name()).unwrap_or_default();
            button.set_tooltip_text(Some(&playing_on(&name)));
        }
        (false, _) => {
            button.set_icon_name("flaccy-play-on-symbolic");
            button.remove_css_class("accent-toggle");
            button.set_tooltip_text(Some(TITLE));
        }
    }
}

fn build(ui: &Rc<Ui>) -> gtk::Popover {
    let body = gtk::Box::new(gtk::Orientation::Vertical, 16);
    body.add_css_class("play-on");
    body.set_margin_top(14);
    body.set_margin_bottom(14);
    body.set_margin_start(14);
    body.set_margin_end(14);
    body.set_width_request(WIDTH);
    let scroller = gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::Never)
        .propagate_natural_height(true)
        .max_content_height(620)
        .child(&body)
        .build();

    let popover = gtk::Popover::builder().child(&scroller).build();
    popover.add_css_class("play-on-popover");

    let drawn: Rc<RefCell<Option<Drawn>>> = Rc::new(RefCell::new(None));
    let volume = volume_slider(ui);
    let draw = {
        let ui = Rc::clone(ui);
        let popover = popover.downgrade();
        move |force: bool| {
            let Some(popover) = popover.upgrade() else { return };
            if popover.is_visible() || force {
                redraw(&ui, &popover, &body, &volume, &drawn, force);
            }
        }
    };
    let draw = Rc::new(draw);
    popover.connect_show({
        let draw = Rc::clone(&draw);
        move |_| draw(true)
    });
    ui.core.hub.subscribe_widget(&popover, {
        let draw = Rc::clone(&draw);
        move |_, event| {
            if matches!(
                event,
                AppEvent::PlayOnChanged | AppEvent::ServerSyncChanged | AppEvent::TrackChanged(_) | AppEvent::PlayingChanged(_)
            ) {
                draw(false);
            }
        }
    });
    popover
}

/// Whether the devices can be shown, and what the popover says in their place when they cannot.
enum Situation {
    NoServer,
    Connecting(String),
    Alone(String),
    Devices,
}

impl Situation {
    fn of(ui: &Rc<Ui>, view: &View) -> Situation {
        let Some(service) = ui.core.server_sync.get().filter(|service| service.connected()) else {
            return Situation::NoServer;
        };
        if !view.available {
            return Situation::Connecting(service.name());
        }
        if view.devices.is_empty() && view.target.is_none() {
            return Situation::Alone(service.name());
        }
        Situation::Devices
    }

    fn word(&self) -> String {
        match self {
            Situation::NoServer => "none".to_owned(),
            Situation::Connecting(server) => format!("connecting {server}"),
            Situation::Alone(server) => format!("alone {server}"),
            Situation::Devices => "devices".to_owned(),
        }
    }
}

fn redraw(ui: &Rc<Ui>, popover: &gtk::Popover, body: &gtk::Box, volume: &gtk::Scale, drawn: &RefCell<Option<Drawn>>, force: bool) {
    let Some(play_on) = ui.core.play_on.get() else { return };
    let view = play_on.view();
    let remote = play_on.remote();
    let situation = Situation::of(ui, &view);
    let next: Vec<String> = remote
        .as_ref()
        .filter(|remote| remote.can_queue)
        .map(|remote| remote.next.iter().take(UP_NEXT_SHOWN).map(|song| summary(State::Playing, Some(song))).collect())
        .unwrap_or_default();
    let signature = Drawn {
        situation: situation.word(),
        devices: view
            .devices
            .iter()
            .map(|device| (device.id.clone(), device.name.clone(), device.state, device.song.as_ref().map(|song| song.song_key.clone())))
            .collect(),
        board: view.board.clone(),
        hand: in_hand(ui, play_on, remote.as_ref()),
        own: local_summary(ui),
        target: view.target.clone(),
        moving: view.moving.as_ref().map(|(to, _)| to.clone()),
        next,
        has_volume: remote.as_ref().is_some_and(|remote| remote.volume.is_some()),
    };
    if let Some(level) = remote.as_ref().and_then(|remote| remote.volume) {
        if !volume.has_css_class("dragging") {
            volume.set_value(level);
        }
    }
    if !force && drawn.borrow().as_ref() == Some(&signature) {
        return;
    }
    while let Some(child) = body.first_child() {
        body.remove(&child);
    }
    body.append(&song_view(ui, &signature.hand, HAND_COVER));
    match &situation {
        Situation::NoServer => body.append(&message(SETUP_TITLE, SETUP_BODY, Some((SETUP_ACTION, ui, popover)))),
        Situation::Connecting(server) => body.append(&message(&connecting(server), "", None)),
        Situation::Alone(server) => body.append(&message(EMPTY_TITLE, &empty_body(server), None)),
        Situation::Devices => {
            if signature.has_volume {
                body.append(&volume_row(volume));
            }
            append_halves(ui, popover, body, &view, &signature.own);
            if !signature.next.is_empty() {
                body.append(&up_next(ui, &signature.next));
            }
        }
    }
    *drawn.borrow_mut() = Some(signature);
}

/// The places the music can go and the music that is elsewhere, each under its own heading. With none in hand, the music
/// elsewhere comes first, since it is then what there is to take up.
fn append_halves(ui: &Rc<Ui>, popover: &gtk::Popover, body: &gtk::Box, view: &View, own: &str) {
    let places = places(ui, popover, view, own);
    let elsewhere = elsewhere(ui, popover, view);
    let halves = if view.board.lead == Lead::Start { [elsewhere, places] } else { [places, elsewhere] };
    for half in halves.into_iter().flatten() {
        body.append(&half);
    }
}

/// The music the transport works: the song of the device controlled, or this computer's own.
fn in_hand(ui: &Rc<Ui>, play_on: &PlayOn, remote: Option<&RemoteView>) -> Shown {
    if let Some(name) = play_on.target_name() {
        let kind = remote.map_or(Kind::Other, |remote| remote.kind);
        let state = remote.map_or(State::Idle, |remote| remote.state);
        return shown(&name, kind, state, remote.and_then(|remote| remote.song.as_ref()));
    }
    let player = &ui.core.player;
    let Some(track) = player.current_track() else {
        return Shown { title: THIS_COMPUTER.to_owned(), artist: String::new(), album: String::new(), place: NOT_PLAYING.to_owned(), kind: Kind::Linux, playing: false };
    };
    let playing = player.is_playing();
    Shown {
        title: track.title.clone(),
        artist: track.artist.clone(),
        album: track.album.clone(),
        place: if playing { THIS_COMPUTER.to_owned() } else { format!("{THIS_COMPUTER} · Paused") },
        kind: Kind::Linux,
        playing,
    }
}

/// The song of another device. One that plays nothing is shown by its own name.
fn shown(name: &str, kind: Kind, state: State, song: Option<&Song>) -> Shown {
    let Some(song) = song.filter(|_| matches!(state, State::Playing | State::Paused)) else {
        return Shown { title: name.to_owned(), artist: String::new(), album: String::new(), place: NOT_PLAYING.to_owned(), kind, playing: false };
    };
    let playing = state == State::Playing;
    Shown {
        title: song.title.clone(),
        artist: song.artist.clone(),
        album: song.album.clone(),
        place: if playing { playing_on(name) } else { paused_on(name) },
        kind,
        playing,
    }
}

fn local_summary(ui: &Rc<Ui>) -> String {
    let player = &ui.core.player;
    let Some(track) = player.current_track() else { return NOT_PLAYING.to_owned() };
    let line = if track.artist.is_empty() { track.title.clone() } else { format!("{} · {}", track.title, track.artist) };
    if player.is_playing() {
        line
    } else {
        format!("Paused: {line}")
    }
}

/// A cover with the song's title, its artist, and the device it is on.
fn song_view(ui: &Rc<Ui>, song: &Shown, side: i32) -> gtk::Box {
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 12);
    row.append(&cover(ui, song, side));
    let lines = gtk::Box::new(gtk::Orientation::Vertical, 2);
    lines.set_hexpand(true);
    lines.set_valign(gtk::Align::Center);
    let title = line(&song.title);
    title.add_css_class(if side == HAND_COVER { "title-4" } else { "heading" });
    lines.append(&title);
    if !song.artist.is_empty() {
        let artist = line(&song.artist);
        artist.add_css_class("dim");
        lines.append(&artist);
    }
    let place = gtk::Box::new(gtk::Orientation::Horizontal, 6);
    place.add_css_class("play-on-place");
    if song.playing {
        place.add_css_class("playing");
    }
    let icon = gtk::Image::from_icon_name(icon_for(song.kind));
    icon.set_pixel_size(16);
    place.append(&icon);
    let words = line(&song.place);
    words.add_css_class("caption-heading");
    place.append(&words);
    lines.append(&place);
    row.append(&lines);
    row
}

fn cover(ui: &Rc<Ui>, song: &Shown, side: i32) -> gtk::Overlay {
    let picture = gtk::Picture::builder().width_request(side).height_request(side).content_fit(gtk::ContentFit::Cover).build();
    picture.set_overflow(gtk::Overflow::Hidden);
    picture.add_css_class("cover");
    let frame = gtk::Overlay::builder()
        .child(&gtk::Box::builder().width_request(side).height_request(side).build())
        .valign(gtk::Align::Center)
        .build();
    frame.add_overlay(&picture);
    let artwork = &ui.core.artwork;
    picture.set_paintable(Some(&artwork.placeholder(&format!("{}|{}", song.album, song.artist))));
    if !song.album.is_empty() {
        let shown = picture.downgrade();
        artwork.request_for(&picture, &song.album, &song.artist, side as u32, move |texture, _| {
            if let (Some(picture), Some(texture)) = (shown.upgrade(), texture) {
                picture.set_paintable(Some(texture));
            }
        });
    }
    frame
}

fn line(text: &str) -> gtk::Label {
    gtk::Label::builder().label(text).tooltip_text(text).xalign(0.0).ellipsize(pango::EllipsizeMode::End).build()
}

/// One half of the list: its heading, and a line under it where what can be done there needs words.
fn half(title: &str, hint: Option<&str>) -> gtk::Box {
    let column = gtk::Box::new(gtk::Orientation::Vertical, 8);
    let words = gtk::Box::new(gtk::Orientation::Vertical, 2);
    let heading = gtk::Label::builder().label(title).xalign(0.0).wrap(true).build();
    heading.add_css_class("heading");
    words.append(&heading);
    if let Some(hint) = hint {
        let text = gtk::Label::builder().label(hint).xalign(0.0).wrap(true).max_width_chars(44).build();
        text.add_css_class("dim");
        text.add_css_class("caption");
        words.append(&text);
    }
    column.append(&words);
    column
}

/// Where a click sends the music in hand, or where the next music starts when there is none, and the way to let go of the
/// device controlled.
fn places(ui: &Rc<Ui>, popover: &gtk::Popover, view: &View, own: &str) -> Option<gtk::Box> {
    let board = &view.board;
    if board.places.is_empty() {
        return None;
    }
    let sends = board.lead == Lead::Send;
    let column = if sends { half(SEND_TITLE, None) } else { half(START_TITLE, Some(START_HINT)) };
    let list = gtk::ListBox::builder().selection_mode(gtk::SelectionMode::None).build();
    list.add_css_class("boxed-list");
    for place in &board.places {
        let device = place.as_ref().and_then(|id| view.devices.iter().find(|device| &device.id == id));
        let (name, status, kind) = match device {
            Some(device) => (device.name.as_str(), summary(device.state, device.song.as_ref()), device.kind),
            None => (THIS_COMPUTER, own.to_owned(), Kind::Linux),
        };
        let coming = view.moving.as_ref().is_some_and(|(to, _)| place.as_ref().map_or(view.name_of(to).is_none(), |id| id == to));
        let row = place_row(name, &status, kind, coming);
        row.set_sensitive(view.moving.is_none() || coming);
        row.connect_activated({
            let ui = Rc::clone(ui);
            let popover = popover.downgrade();
            let place = place.clone();
            move |_| {
                let Some(play_on) = ui.core.play_on.get() else { return };
                if sends {
                    play_on.send_to(place.clone());
                } else {
                    take(play_on, &popover, place.clone());
                }
            }
        });
        list.append(&row);
    }
    column.append(&list);
    if sends && view.target.is_some() {
        let let_go = gtk::Button::with_label(STOP_CONTROLLING);
        let_go.set_sensitive(view.moving.is_none());
        let_go.connect_clicked(takes(ui, popover, None));
        column.append(&let_go);
    }
    Some(column)
}

fn place_row(name: &str, status: &str, kind: Kind, coming: bool) -> adw::ActionRow {
    let row = adw::ActionRow::builder()
        .title(glib::markup_escape_text(name).as_str())
        .subtitle(glib::markup_escape_text(status).as_str())
        .activatable(true)
        .build();
    row.set_subtitle_lines(1);
    let icon = gtk::Image::from_icon_name(icon_for(kind));
    icon.set_pixel_size(24);
    icon.add_css_class("accent");
    row.add_prefix(&icon);
    if coming {
        row.add_suffix(&adw::Spinner::new());
    }
    row
}

/// The music on the other devices, each with the two things that can be done with it: control it there, or play it here.
fn elsewhere(ui: &Rc<Ui>, popover: &gtk::Popover, view: &View) -> Option<gtk::Box> {
    let devices: Vec<&DeviceView> =
        view.board.elsewhere.iter().filter_map(|id| view.devices.iter().find(|device| &device.id == id)).collect();
    if devices.is_empty() {
        return None;
    }
    let column = half(ELSEWHERE_TITLE, Some(ELSEWHERE_HINT));
    for device in devices {
        let card = gtk::Box::new(gtk::Orientation::Vertical, 10);
        card.add_css_class("card");
        card.add_css_class("play-on-elsewhere");
        card.append(&song_view(ui, &shown(&device.name, device.kind, device.state, device.song.as_ref()), CARD_COVER));
        let control = gtk::Button::with_label(CONTROL);
        control.update_property(&[gtk::accessible::Property::Label(&format!("Control {}", device.name))]);
        control.connect_clicked(takes(ui, popover, Some(device.id.clone())));
        let here = gtk::Button::with_label(PLAY_HERE);
        here.update_property(&[gtk::accessible::Property::Label(&format!("Play Here from {}", device.name))]);
        here.connect_clicked({
            let ui = Rc::clone(ui);
            let device = device.id.clone();
            move |_| {
                if let Some(play_on) = ui.core.play_on.get() {
                    play_on.bring_here(device.clone());
                }
            }
        });
        let buttons = gtk::Box::builder().spacing(8).homogeneous(true).build();
        for button in [&control, &here] {
            button.set_sensitive(view.moving.is_none());
            buttons.append(button);
        }
        card.append(&buttons);
        column.append(&card);
    }
    Some(column)
}

/// A press that works `device` from here, `None` to come back to this computer, and leaves all music where it is.
fn takes(ui: &Rc<Ui>, popover: &gtk::Popover, device: Option<String>) -> impl Fn(&gtk::Button) + 'static {
    let ui = Rc::clone(ui);
    let popover = popover.downgrade();
    move |_| {
        if let Some(play_on) = ui.core.play_on.get() {
            take(play_on, &popover, device.clone());
        }
    }
}

fn take(play_on: &PlayOn, popover: &glib::WeakRef<gtk::Popover>, device: Option<String>) {
    play_on.control(device);
    if let Some(popover) = popover.upgrade() {
        popover.popdown();
    }
}

fn volume_slider(ui: &Rc<Ui>) -> gtk::Scale {
    let scale = gtk::Scale::with_range(gtk::Orientation::Horizontal, 0.0, 1.0, 0.01);
    scale.set_draw_value(false);
    scale.set_hexpand(true);
    scale.update_property(&[gtk::accessible::Property::Label(VOLUME)]);
    scale.connect_value_changed({
        let ui = Rc::clone(ui);
        move |scale| {
            if let Some(play_on) = ui.core.play_on.get() {
                play_on.set_volume(scale.value());
            }
        }
    });
    let press = gtk::GestureClick::new();
    press.connect_pressed({
        let scale = scale.clone();
        move |_, _, _, _| scale.add_css_class("dragging")
    });
    press.connect_stopped({
        let scale = scale.clone();
        move |_| scale.remove_css_class("dragging")
    });
    scale.add_controller(press);
    scale
}

/// The level of the device controlled. The slider outlives every drawing of the popover, so it is taken out of the last one.
fn volume_row(volume: &gtk::Scale) -> gtk::Box {
    if let Some(last) = volume.parent().and_downcast::<gtk::Box>() {
        last.remove(volume);
    }
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 6);
    let icon = gtk::Image::from_icon_name("flaccy-volume-medium-symbolic");
    icon.add_css_class("dim");
    row.append(&icon);
    row.append(volume);
    row
}

fn up_next(ui: &Rc<Ui>, lines: &[String]) -> gtk::Box {
    let column = gtk::Box::new(gtk::Orientation::Vertical, 4);
    let heading_row = gtk::Box::new(gtk::Orientation::Horizontal, 6);
    let heading = gtk::Label::builder().label(UP_NEXT).xalign(0.0).hexpand(true).build();
    heading.add_css_class("heading");
    let clear = gtk::Button::with_label(CLEAR);
    clear.add_css_class("flat");
    clear.connect_clicked({
        let ui = Rc::clone(ui);
        move |_| {
            if let Some(play_on) = ui.core.play_on.get() {
                play_on.clear_up_next();
            }
        }
    });
    heading_row.append(&heading);
    heading_row.append(&clear);
    column.append(&heading_row);
    let list = gtk::ListBox::builder().selection_mode(gtk::SelectionMode::None).build();
    list.add_css_class("boxed-list");
    for (offset, line) in lines.iter().enumerate() {
        let offset = offset as i64 + 1;
        let row = adw::ActionRow::builder().title(glib::markup_escape_text(line).as_str()).activatable(true).build();
        row.set_title_lines(1);
        row.connect_activated({
            let ui = Rc::clone(ui);
            move |_| {
                if let Some(play_on) = ui.core.play_on.get() {
                    play_on.jump(offset);
                }
            }
        });
        let remove = gtk::Button::from_icon_name("flaccy-close-symbolic");
        remove.add_css_class("flat");
        remove.set_valign(gtk::Align::Center);
        remove.set_tooltip_text(Some(REMOVE));
        remove.connect_clicked({
            let ui = Rc::clone(ui);
            move |_| {
                if let Some(play_on) = ui.core.play_on.get() {
                    play_on.remove(offset);
                }
            }
        });
        row.add_suffix(&remove);
        list.append(&row);
    }
    column.append(&list);
    column
}

fn message(title: &str, body: &str, action: Option<(&str, &Rc<Ui>, &gtk::Popover)>) -> gtk::Box {
    let column = gtk::Box::new(gtk::Orientation::Vertical, 6);
    column.add_css_class("play-on-message");
    let heading = gtk::Label::builder().label(title).xalign(0.0).wrap(true).build();
    heading.add_css_class("heading");
    column.append(&heading);
    if !body.is_empty() {
        let text = gtk::Label::builder().label(body).xalign(0.0).wrap(true).max_width_chars(44).build();
        text.add_css_class("dim");
        column.append(&text);
    }
    if let Some((label, ui, popover)) = action {
        let button = gtk::Button::with_label(label);
        button.add_css_class("suggested-action");
        button.set_halign(gtk::Align::Start);
        button.connect_clicked({
            let ui = Rc::clone(ui);
            let popover = popover.downgrade();
            move |_| {
                if let Some(popover) = popover.upgrade() {
                    popover.popdown();
                }
                crate::ui::prefs::present_page(&ui, crate::ui::prefs::SERVERS_PAGE);
            }
        });
        column.append(&button);
    }
    column
}
