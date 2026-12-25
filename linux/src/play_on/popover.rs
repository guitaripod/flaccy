//! The Play On button in the transport and its popover: this computer and the person's other devices, what each one plays,
//! and choosing where the music plays; while this computer controls another device, its level and what it plays next.

use super::{summary, PlayOn};
use crate::events::AppEvent;
use crate::ui::Ui;
use adw::prelude::*;
use flaccy_library::play_on::{DeviceView, View};
use flaccy_shared::play_on::{Choice, Kind, State};
use gtk::{gio, glib};
use std::cell::RefCell;
use std::rc::Rc;

const TITLE: &str = "Play On";
const PROMPT: &str = "Choose where your music plays.";
const HOW_IT_WORKS: &str =
    "Choosing a device moves what's playing to it. When nothing is playing, you take control of it as it is.";
const THIS_COMPUTER: &str = "This Computer";
const CONTROL: &str = "Control Without Moving";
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

fn moving_to(device: &str) -> String {
    format!("Moving to {device}…")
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
    devices: Vec<(String, String, State, Option<String>, Choice)>,
    own: String,
    target: Option<String>,
    moving: Option<String>,
    next: Vec<String>,
    has_volume: bool,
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
    let content = gtk::Box::new(gtk::Orientation::Vertical, 12);
    content.add_css_class("play-on");
    content.set_margin_top(12);
    content.set_margin_bottom(12);
    content.set_margin_start(12);
    content.set_margin_end(12);
    content.set_width_request(340);

    let title = gtk::Label::builder().label(TITLE).xalign(0.0).build();
    title.add_css_class("title-3");
    let prompt = gtk::Label::builder().label(PROMPT).xalign(0.0).wrap(true).build();
    prompt.add_css_class("dim");
    let header = gtk::Box::new(gtk::Orientation::Vertical, 2);
    header.append(&title);
    header.append(&prompt);

    let body = gtk::Box::new(gtk::Orientation::Vertical, 12);
    let footer = gtk::Label::builder().label(HOW_IT_WORKS).xalign(0.0).wrap(true).max_width_chars(44).build();
    footer.add_css_class("dim");
    footer.add_css_class("caption");

    let scroller = gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::Never)
        .propagate_natural_height(true)
        .max_content_height(520)
        .child(&body)
        .build();

    content.append(&header);
    content.append(&scroller);
    content.append(&footer);

    let popover = gtk::Popover::builder().child(&content).build();
    popover.add_css_class("play-on-popover");
    install_actions(ui, &popover);

    let drawn: Rc<RefCell<Option<Drawn>>> = Rc::new(RefCell::new(None));
    let volume = volume_slider(ui);
    let draw = {
        let ui = Rc::clone(ui);
        let popover = popover.clone();
        let drawn = Rc::clone(&drawn);
        let volume = volume.clone();
        move |force: bool| {
            if !popover.is_visible() && !force {
                return;
            }
            redraw(&ui, &popover, &prompt, &body, &volume, &drawn, force);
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

fn install_actions(ui: &Rc<Ui>, popover: &gtk::Popover) {
    let group = gio::SimpleActionGroup::new();
    let control = gio::SimpleAction::new("control", Some(glib::VariantTy::STRING));
    control.connect_activate({
        let ui = Rc::clone(ui);
        let popover = popover.clone();
        move |_, parameter| {
            if let (Some(play_on), Some(device)) = (ui.core.play_on.get(), parameter.and_then(|value| value.get::<String>())) {
                play_on.control(Some(device));
                popover.popdown();
            }
        }
    });
    group.add_action(&control);
    let bring = gio::SimpleAction::new("bring", Some(glib::VariantTy::STRING));
    bring.connect_activate({
        let ui = Rc::clone(ui);
        move |_, parameter| {
            if let (Some(play_on), Some(device)) = (ui.core.play_on.get(), parameter.and_then(|value| value.get::<String>())) {
                play_on.bring_here(device);
            }
        }
    });
    group.add_action(&bring);
    popover.insert_action_group("playon", Some(&group));
}

/// What the popover says before its list, and the message in place of the list when there is none.
enum Situation {
    NoServer,
    Connecting(String),
    Alone(String),
    Devices,
}

fn situation(ui: &Rc<Ui>, view: &View) -> Situation {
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

#[allow(clippy::too_many_arguments)]
fn redraw(
    ui: &Rc<Ui>,
    popover: &gtk::Popover,
    prompt: &gtk::Label,
    body: &gtk::Box,
    volume: &gtk::Scale,
    drawn: &RefCell<Option<Drawn>>,
    force: bool,
) {
    let Some(play_on) = ui.core.play_on.get() else { return };
    let view = play_on.view();
    let remote = play_on.remote();
    let situation = situation(ui, &view);
    let own = local_summary(ui);
    prompt.set_label(&prompt_line(&view, play_on));
    let next: Vec<String> = remote
        .as_ref()
        .filter(|remote| remote.can_queue)
        .map(|remote| remote.next.iter().take(UP_NEXT_SHOWN).map(|song| summary(State::Playing, Some(song))).collect())
        .unwrap_or_default();
    let signature = Drawn {
        situation: match &situation {
            Situation::NoServer => "none".to_owned(),
            Situation::Connecting(server) => format!("connecting {server}"),
            Situation::Alone(server) => format!("alone {server}"),
            Situation::Devices => "devices".to_owned(),
        },
        devices: view
            .devices
            .iter()
            .map(|device| (device.id.clone(), device.name.clone(), device.state, device.song.as_ref().map(|song| song.song_key.clone()), device.choice))
            .collect(),
        own: own.clone(),
        target: view.target.clone(),
        moving: view.moving.as_ref().map(|(to, _)| to.clone()),
        next: next.clone(),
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
    *drawn.borrow_mut() = Some(signature);
    while let Some(child) = body.first_child() {
        body.remove(&child);
    }
    match situation {
        Situation::NoServer => body.append(&message(SETUP_TITLE, SETUP_BODY, Some((SETUP_ACTION, ui, popover)))),
        Situation::Connecting(server) => body.append(&message(&connecting(&server), "", None)),
        Situation::Alone(server) => {
            body.append(&device_list(ui, popover, &view, &own));
            body.append(&message(EMPTY_TITLE, &empty_body(&server), None));
        }
        Situation::Devices => {
            body.append(&device_list(ui, popover, &view, &own));
            if let Some(remote) = remote.as_ref() {
                if remote.volume.is_some() {
                    body.append(&labelled(VOLUME, volume));
                }
                if !next.is_empty() {
                    body.append(&up_next(ui, &next));
                }
            }
        }
    }
}

fn prompt_line(view: &View, play_on: &PlayOn) -> String {
    if let Some((to, _)) = &view.moving {
        let name = view.name_of(to).map(str::to_owned).unwrap_or_else(|| view.own_name.clone());
        return moving_to(&name);
    }
    match play_on.target_name() {
        Some(name) => playing_on(&name),
        None => PROMPT.to_owned(),
    }
}

fn local_summary(ui: &Rc<Ui>) -> String {
    let player = &ui.core.player;
    let Some(track) = player.current_track() else { return "Not playing".to_owned() };
    let line = if track.artist.is_empty() { track.title.clone() } else { format!("{} · {}", track.title, track.artist) };
    if player.is_playing() {
        line
    } else {
        format!("Paused: {line}")
    }
}

fn device_list(ui: &Rc<Ui>, popover: &gtk::Popover, view: &View, own: &str) -> gtk::ListBox {
    let list = gtk::ListBox::builder().selection_mode(gtk::SelectionMode::None).build();
    list.add_css_class("boxed-list");
    let this = device_row(THIS_COMPUTER, &view.own_name, own, Kind::Linux, view.target.is_none(), false);
    this.connect_activated({
        let ui = Rc::clone(ui);
        let popover = popover.clone();
        move |_| choose(&ui, &popover, None)
    });
    list.append(&this);
    for device in &view.devices {
        list.append(&other_row(ui, popover, view, device));
    }
    list
}

fn other_row(ui: &Rc<Ui>, popover: &gtk::Popover, view: &View, device: &DeviceView) -> adw::ActionRow {
    let chosen = view.target.as_deref() == Some(device.id.as_str());
    let moving = view.moving.as_ref().is_some_and(|(to, _)| *to == device.id);
    let row = device_row(&device.name, "", &summary(device.state, device.song.as_ref()), device.kind, chosen, moving);
    row.connect_activated({
        let ui = Rc::clone(ui);
        let popover = popover.clone();
        let id = device.id.clone();
        move |_| choose(&ui, &popover, Some(id.clone()))
    });
    let menu = gio::Menu::new();
    let control = gio::MenuItem::new(Some(CONTROL), None);
    control.set_action_and_target_value(Some("playon.control"), Some(&device.id.to_variant()));
    menu.append_item(&control);
    let more = gtk::MenuButton::builder().icon_name("flaccy-more-symbolic").menu_model(&menu).valign(gtk::Align::Center).build();
    more.add_css_class("flat");
    more.set_tooltip_text(Some("More"));
    if device.state != State::Idle && view.moving.is_none() {
        row.add_suffix(&play_here(&device.name, &device.id));
    }
    row.add_suffix(&more);
    row
}

/// Brings the music of a device to this computer, one press from the list.
fn play_here(name: &str, device: &str) -> gtk::Button {
    let button = gtk::Button::with_label(PLAY_HERE);
    button.set_valign(gtk::Align::Center);
    button.add_css_class("play-on-here");
    button.set_tooltip_text(Some(&format!("Move the music on {name} to this computer")));
    button.set_action_target_value(Some(&device.to_variant()));
    button.set_action_name(Some("playon.bring"));
    button
}

fn device_row(name: &str, caption: &str, line: &str, kind: Kind, chosen: bool, moving: bool) -> adw::ActionRow {
    let row = adw::ActionRow::builder().title(glib::markup_escape_text(name).as_str()).subtitle(glib::markup_escape_text(line).as_str()).activatable(true).build();
    row.set_subtitle_lines(1);
    if !caption.is_empty() {
        row.set_tooltip_text(Some(caption));
    }
    let icon = gtk::Image::from_icon_name(icon_for(kind));
    icon.set_pixel_size(24);
    row.add_prefix(&icon);
    if moving {
        let spinner = adw::Spinner::new();
        row.add_suffix(&spinner);
    } else if chosen {
        let check = gtk::Image::from_icon_name("flaccy-check-symbolic");
        check.add_css_class("accent");
        row.add_suffix(&check);
        row.add_css_class("play-on-chosen");
    }
    row
}

fn choose(ui: &Rc<Ui>, popover: &gtk::Popover, device: Option<String>) {
    let Some(play_on) = ui.core.play_on.get() else { return };
    let view = play_on.view();
    let choice = match &device {
        Some(id) => view.devices.iter().find(|shown| &shown.id == id).map(|shown| shown.choice),
        None => view.own_choice,
    };
    play_on.choose(device);
    if choice == Some(Choice::Control) {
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

fn labelled(label: &str, child: &impl IsA<gtk::Widget>) -> gtk::Box {
    let column = gtk::Box::new(gtk::Orientation::Vertical, 4);
    let heading = gtk::Label::builder().label(label).xalign(0.0).build();
    heading.add_css_class("heading");
    column.append(&heading);
    if let Some(parent) = child.as_ref().parent() {
        if let Ok(parent) = parent.downcast::<gtk::Box>() {
            parent.remove(child);
        }
    }
    column.append(child);
    column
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
            let popover = popover.clone();
            move |_| {
                popover.popdown();
                crate::ui::prefs::present_page(&ui, crate::ui::prefs::SERVERS_PAGE);
            }
        });
        column.append(&button);
    }
    column
}
