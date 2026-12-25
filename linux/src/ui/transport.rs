use crate::discover::{Ask, Clip, Look};
use crate::events::AppEvent;
use crate::library::format_time;
use crate::ui::controls::{
    apply_repeat, build_equalizer_indicator, build_volume_control,
    drive_equalizer, set_adaptive_accent, set_love_appearance,
};
use crate::ui::press::{link, pressable};
use crate::ui::seek_bar;
use crate::ui::slider::SliderMetrics;
use crate::ui::Ui;
use adw::prelude::*;
use flaccy_shared::discover::copy;
use gtk::{gio, glib};
use gtk::pango;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

/// How many points wide the cover of a preview is asked for.
const COVER: u32 = 64;

/// Bottom transport: a `gtk::CenterBox` strip (meta | controls | extras) with a
/// full-width seek bar underneath. The center child sits on the window's true
/// centerline while each wing uses its own flank, so the play cluster stays put
/// as width tiers hide extras from the edges. The seek and volume readouts go
/// into `bubble_host`, an overlay over the whole page, so they can float above
/// the strip's top edge instead of being clipped by it.
pub fn build(ui: &Rc<Ui>, bubble_host: &gtk::Overlay) -> gtk::Widget {
    let root = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(4)
        .build();
    root.add_css_class("transport");

    let artwork = gtk::Picture::builder()
        .width_request(44)
        .height_request(44)
        .content_fit(gtk::ContentFit::Cover)
        .build();
    artwork.set_overflow(gtk::Overflow::Hidden);
    artwork.add_css_class("cover");
    artwork.set_visible(false);

    let equalizer = build_equalizer();
    let art_frame = gtk::Box::builder()
        .width_request(44)
        .height_request(44)
        .build();
    let art_overlay = gtk::Overlay::new();
    art_overlay.set_child(Some(&art_frame));
    art_overlay.add_overlay(&artwork);
    art_overlay.add_overlay(&equalizer);
    artwork.set_visible(true);
    let cover = pressable(&art_overlay);
    cover.add_css_class("mini-art");
    cover.set_valign(gtk::Align::Center);
    cover.set_tooltip_text(Some("Now Playing (Ctrl+Shift+F)"));
    cover.update_property(&[gtk::accessible::Property::Label("Now Playing")]);
    cover.set_visible(false);
    {
        let elsewhere = Rc::clone(ui);
        crate::ui::context::attach_playing_context_menu(&cover, &ui.core, move || controls_another(&elsewhere) || preview(&elsewhere).is_some());
    }
    let play_on_button = crate::play_on::popover::button(ui);
    {
        let ui = Rc::clone(ui);
        let play_on_button = play_on_button.clone();
        cover.connect_clicked(move |_| {
            if let Some(clip) = preview(&ui) {
                crate::ui::discover::open(&ui, &clip.album);
            } else if controls_another(&ui) {
                play_on_button.popup();
            } else if ui.core.player.current_track().is_some() {
                crate::ui::now_playing::present(&ui);
            }
        });
    }

    let title = gtk::Label::builder()
        .label("Not Playing")
        .xalign(0.0)
        .ellipsize(pango::EllipsizeMode::End)
        .max_width_chars(22)
        .build();
    title.add_css_class("transport-title");
    let artist = gtk::Label::builder()
        .label("")
        .xalign(0.0)
        .ellipsize(pango::EllipsizeMode::End)
        .max_width_chars(24)
        .build();
    artist.add_css_class("dim");
    artist.add_css_class("caption");
    let album_link = link(&title, "Go to Album");
    album_link.set_sensitive(false);
    album_link.connect_clicked({
        let ui = Rc::clone(ui);
        move |_| {
            if let Some(clip) = preview(&ui) {
                crate::ui::discover::open(&ui, &clip.album);
            } else if let Some(song) = remote_song(&ui) {
                crate::ui::goto_album_named(&ui, &song.album, &song.artist);
            } else if let Some(track) = ui.core.player.current_track() {
                crate::ui::goto_album_of_track(&ui, &track.rel_path);
            }
        }
    });
    let artist_link = link(&artist, "Go to Artist");
    artist_link.connect_clicked({
        let (ui, play_on_button) = (Rc::clone(ui), play_on_button.clone());
        move |_| {
            if let Some(clip) = preview(&ui) {
                crate::ui::discover::Deeds::new(&ui).open_artist(&clip.album);
            } else if controls_another(&ui) {
                play_on_button.popup();
            } else if let Some(track) = ui.core.player.current_track() {
                crate::ui::goto_artist(&ui, &track.artist);
            }
        }
    });

    let labels = gtk::Box::new(gtk::Orientation::Vertical, 1);
    labels.set_valign(gtk::Align::Center);
    labels.set_hexpand(true);
    labels.append(&album_link);
    labels.append(&artist_link);

    let love = gtk::Button::from_icon_name("flaccy-heart-symbolic");
    love.add_css_class("flat");
    love.set_valign(gtk::Align::Center);
    love.set_tooltip_text(Some("Love on Last.fm"));
    love.set_sensitive(false);
    let current_rel: Rc<RefCell<Option<String>>> = Rc::new(RefCell::new(None));
    {
        let ui = Rc::clone(ui);
        let current_rel = Rc::clone(&current_rel);
        love.connect_clicked(move |_| {
            let rel = current_rel.borrow().clone();
            if let Some(rel) = rel {
                ui.core.toggle_love(&rel);
            }
        });
    }

    let end_preview = gtk::Button::from_icon_name("flaccy-close-symbolic");
    end_preview.add_css_class("flat");
    end_preview.set_valign(gtk::Align::Center);
    end_preview.set_tooltip_text(Some(copy::STOP_PREVIEW));
    end_preview.update_property(&[gtk::accessible::Property::Label(copy::STOP_PREVIEW)]);
    end_preview.set_visible(false);
    {
        let ui = Rc::clone(ui);
        end_preview.connect_clicked(move |_| {
            if let Some(previews) = ui.core.preview() {
                previews.stop();
            }
        });
    }

    let left = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(10)
        .halign(gtk::Align::Start)
        .valign(gtk::Align::Center)
        .build();
    left.add_css_class("transport-left");
    left.append(&cover);
    left.append(&labels);
    left.append(&love);
    left.append(&end_preview);

    let shuffle = gtk::ToggleButton::builder()
        .icon_name("flaccy-shuffle-symbolic")
        .tooltip_text("Shuffle")
        .build();
    shuffle.add_css_class("flat");
    shuffle.add_css_class("transport-extra");
    {
        let ui = Rc::clone(ui);
        shuffle.connect_clicked(move |button| {
            if ui.core.play_on.get().is_some_and(|play_on| play_on.toggle_shuffle()) {
                return;
            }
            if button.is_active() != ui.core.player.shuffle_enabled() {
                ui.core.player.toggle_shuffle();
            }
        });
    }

    let previous = gtk::Button::from_icon_name("flaccy-skip-back-symbolic");
    previous.add_css_class("flat");
    previous.set_tooltip_text(Some("Previous"));
    {
        let ui = Rc::clone(ui);
        previous.connect_clicked(move |_| ui.core.previous());
    }

    let play = gtk::Button::from_icon_name("flaccy-play-symbolic");
    play.set_tooltip_text(Some("Play/Pause"));
    play.add_css_class("suggested-action");
    play.add_css_class("circular");
    play.add_css_class("play-pill");
    {
        let ui = Rc::clone(ui);
        play.connect_clicked(move |_| ui.core.toggle_play_pause());
    }

    let next = gtk::Button::from_icon_name("flaccy-skip-forward-symbolic");
    next.add_css_class("flat");
    next.set_tooltip_text(Some("Next"));
    {
        let ui = Rc::clone(ui);
        next.connect_clicked(move |_| ui.core.next());
    }

    let repeat = gtk::Button::from_icon_name("flaccy-repeat-symbolic");
    repeat.add_css_class("flat");
    repeat.add_css_class("transport-extra");
    repeat.set_tooltip_text(Some("Repeat"));
    repeat.set_opacity(0.5);
    {
        let ui = Rc::clone(ui);
        repeat.connect_clicked(move |_| {
            if !ui.core.play_on.get().is_some_and(|play_on| play_on.cycle_repeat()) {
                ui.core.player.cycle_repeat();
            }
        });
    }

    let buttons = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(2)
        .halign(gtk::Align::Center)
        .valign(gtk::Align::Center)
        .build();
    buttons.add_css_class("transport-buttons");
    buttons.append(&shuffle);
    buttons.append(&previous);
    buttons.append(&play);
    buttons.append(&next);
    buttons.append(&repeat);

    let seek = seek_bar::build(ui, SliderMetrics::TRANSPORT, true);
    seek.container.set_hexpand(true);
    seek.container.add_css_class("transport-seek");

    let quality = gtk::Label::new(None);
    quality.add_css_class("quality-badge");
    quality.add_css_class("transport-wide-only");
    quality.set_valign(gtk::Align::Center);
    quality.set_visible(false);

    let lyrics_toggle = panel_toggle(ui, "flaccy-lyrics-symbolic", "Lyrics", "Ctrl+Shift+L", AppEvent::LyricsToggled);
    lyrics_toggle.add_css_class("transport-extra");
    let notes_toggle = panel_toggle(
        ui,
        "flaccy-behind-the-song-symbolic",
        "Behind the Song",
        "Ctrl+Shift+N",
        AppEvent::BehindTheSongToggled,
    );
    notes_toggle.add_css_class("transport-extra");
    lyrics_toggle
        .bind_property("visible", &notes_toggle, "visible")
        .sync_create()
        .build();
    let queue_toggle = panel_toggle(ui, "flaccy-queue-symbolic", "Queue", "Ctrl+K", AppEvent::QueueToggled);

    let sleep_menu = gio::Menu::new();
    for minutes in [15, 30, 45, 60, 90] {
        let item = gio::MenuItem::new(Some(&format!("{minutes} minutes")), None);
        item.set_action_and_target_value(
            Some("app.sleep-minutes"),
            Some(&(minutes as i32).to_variant()),
        );
        sleep_menu.append_item(&item);
    }
    sleep_menu.append(Some("End of Track"), Some("app.sleep-end-of-track"));
    sleep_menu.append(Some("Cancel Timer"), Some("app.sleep-cancel"));
    let sleep_button = gtk::MenuButton::builder()
        .icon_name("flaccy-sleep-timer-symbolic")
        .tooltip_text("Sleep Timer")
        .menu_model(&sleep_menu)
        .build();
    sleep_button.add_css_class("flat");
    sleep_button.add_css_class("transport-extra");
    let sleep_label = gtk::Label::new(None);
    sleep_label.add_css_class("time-label");
    sleep_label.add_css_class("transport-wide-only");
    sleep_label.set_visible(false);

    let volume = build_volume_control(ui);

    let right = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(4)
        .hexpand(false)
        .valign(gtk::Align::Center)
        .halign(gtk::Align::End)
        .build();
    right.add_css_class("transport-right");
    right.append(&quality);
    right.append(&sleep_label);
    right.append(&sleep_button);
    right.append(&queue_toggle);
    right.append(&lyrics_toggle);
    right.append(&notes_toggle);
    right.append(&play_on_button);
    right.append(&volume.container);

    let top = gtk::CenterBox::builder()
        .orientation(gtk::Orientation::Horizontal)
        .build();
    top.add_css_class("transport-top");
    top.set_start_widget(Some(&left));
    top.set_center_widget(Some(&buttons));
    top.set_end_widget(Some(&right));

    root.append(&top);
    root.append(&seek.container);

    install_width_adaptation(
        &root,
        &right,
        &artist,
        &title,
        &love,
        &end_preview,
        &shuffle,
        &repeat,
        &lyrics_toggle,
        &sleep_button,
        &queue_toggle,
        &volume.container,
        &quality,
        &sleep_label,
    );

    {
        let ui_ref = Rc::clone(ui);
        let artwork = artwork.clone();
        let cover = cover.clone();
        let album_link = album_link.clone();
        let equalizer = equalizer.clone();
        let bar_ref = root.clone();
        let title = title.clone();
        let artist = artist.clone();
        let quality = quality.clone();
        let love = love.clone();
        let play = play.clone();
        let shuffle = shuffle.clone();
        let repeat = repeat.clone();
        let sleep_label = sleep_label.clone();
        let sleep_button = sleep_button.clone();
        let queue_toggle = queue_toggle.clone();
        let lyrics_toggle = lyrics_toggle.clone();
        let current_rel = Rc::clone(&current_rel);
        let follower = PlayOnFollower {
            ui: Rc::clone(ui),
            artist: artist.clone(),
            love: love.clone(),
            quality: quality.clone(),
            bar: root.clone(),
            shown: RefCell::new(None),
            ticker: RefCell::new(None),
            artwork: artwork.clone(),
            end_preview: end_preview.clone(),
            clip: RefCell::new(None),
            cover: RefCell::new(None),
        };
        let apply: Rc<dyn Fn(&AppEvent)> = Rc::new(move |event: &AppEvent| match event {
                AppEvent::TrackChanged(track) | AppEvent::PlayingDetailsChanged(track) => match track {
                    Some(track) => {
                        title.set_label(&track.title);
                        album_link.set_sensitive(true);
                        title.set_tooltip_text(Some(&track.title));
                        artist.set_label(&track.artist);
                        artist.set_tooltip_text(Some(&track.artist));
                        match track.quality_badge() {
                            Some(badge) => {
                                quality.set_label(&badge);
                                if !bar_ref.has_css_class("transport-compact")
                                    && !bar_ref.has_css_class("transport-slim")
                                {
                                    quality.set_visible(true);
                                }
                            }
                            None => quality.set_visible(false),
                        }
                        love.set_sensitive(true);
                        set_love_appearance(&love, track.loved);
                        *current_rel.borrow_mut() = Some(track.rel_path.clone());
                        cover.set_visible(true);
                        artwork.set_paintable(Some(
                            &ui_ref
                                .core
                                .artwork
                                .placeholder(&format!("{}|{}", track.album, track.artist)),
                        ));
                        let seed_color = crate::palette::placeholder_colors(&format!(
                            "{}|{}",
                            track.album, track.artist
                        ))
                        .0;
                        if ui_ref.core.player.is_playing() {
                            bar_ref.add_css_class("playing");
                            drive_mini_equalizer(&equalizer, true);
                        }
                        let weak = artwork.downgrade();
                        ui_ref.core.artwork.request(
                            &track.album,
                            &track.artist,
                            52,
                            move |texture, color| {
                                if let (Some(picture), Some(texture)) = (weak.upgrade(), texture) {
                                    picture.set_paintable(Some(texture));
                                }
                                set_adaptive_accent(Some(color.unwrap_or(seed_color)));
                            },
                        );
                    }
                    None => {
                        title.set_label("Not Playing");
                        title.set_tooltip_text(None);
                        album_link.set_sensitive(false);
                        artist.set_label("");
                        quality.set_visible(false);
                        love.set_sensitive(false);
                        cover.set_visible(false);
                        drive_mini_equalizer(&equalizer, false);
                        bar_ref.remove_css_class("playing");
                        set_adaptive_accent(None);
                        *current_rel.borrow_mut() = None;
                    }
                },
                AppEvent::AlbumArtworkChanged {
                    title: changed_title,
                    artist: changed_artist,
                } => {
                    let playing_this = ui_ref
                        .core
                        .player
                        .current_track()
                        .filter(|t| &t.album == changed_title && &t.artist == changed_artist);
                    if let Some(track) = playing_this {
                        let placeholder = ui_ref
                            .core
                            .artwork
                            .placeholder(&format!("{}|{}", track.album, track.artist));
                        let seed_color = crate::palette::placeholder_colors(&format!(
                            "{}|{}",
                            track.album, track.artist
                        ))
                        .0;
                        let weak = artwork.downgrade();
                        ui_ref.core.artwork.request(
                            &track.album,
                            &track.artist,
                            52,
                            move |texture, color| {
                                if let Some(picture) = weak.upgrade() {
                                    match texture {
                                        Some(texture) => picture.set_paintable(Some(texture)),
                                        None => picture.set_paintable(Some(&placeholder)),
                                    }
                                }
                                set_adaptive_accent(Some(color.unwrap_or(seed_color)));
                            },
                        );
                    }
                }
                AppEvent::PlayingChanged(playing) => {
                    play.set_icon_name(if *playing {
                        "flaccy-pause-symbolic"
                    } else {
                        "flaccy-play-symbolic"
                    });
                    if *playing {
                        bar_ref.add_css_class("playing");
                        drive_mini_equalizer(&equalizer, current_rel.borrow().is_some());
                    } else {
                        bar_ref.remove_css_class("playing");
                        drive_mini_equalizer(&equalizer, false);
                    }
                }
                AppEvent::ShuffleChanged(enabled) => {
                    shuffle.set_active(*enabled);
                }
                AppEvent::RepeatChanged(mode) => apply_repeat(&repeat, *mode),
                AppEvent::LovedChanged { rel_path, loved } => {
                    if current_rel.borrow().as_deref() == Some(rel_path.as_str()) {
                        set_love_appearance(&love, *loved);
                    }
                }
                AppEvent::SleepTimerChanged {
                    remaining_seconds,
                    end_of_track,
                } => match (remaining_seconds, end_of_track) {
                    (Some(seconds), _) => {
                        sleep_label.set_label(&format_time(*seconds as f64));
                        if !bar_ref.has_css_class("transport-compact")
                            && !bar_ref.has_css_class("transport-slim")
                        {
                            sleep_label.set_visible(true);
                        }
                        sleep_button.add_css_class("accent-toggle");
                    }
                    (None, true) => {
                        sleep_label.set_label("End");
                        if !bar_ref.has_css_class("transport-compact")
                            && !bar_ref.has_css_class("transport-slim")
                        {
                            sleep_label.set_visible(true);
                        }
                        sleep_button.add_css_class("accent-toggle");
                    }
                    (None, false) => {
                        sleep_label.set_visible(false);
                        sleep_button.remove_css_class("accent-toggle");
                    }
                },
                AppEvent::QueueToggled(shown) => {
                    if queue_toggle.is_active() != *shown {
                        queue_toggle.set_active(*shown);
                    }
                }
                AppEvent::LyricsToggled(shown) => {
                    if lyrics_toggle.is_active() != *shown {
                        lyrics_toggle.set_active(*shown);
                    }
                }
                AppEvent::BehindTheSongToggled(shown) => {
                    if notes_toggle.is_active() != *shown {
                        notes_toggle.set_active(*shown);
                    }
                }
                _ => {}
            });
        follow_play_on(Rc::new(follower), apply);
    }

    bubble_host.add_overlay(&seek.bubble);
    bubble_host.add_overlay(&volume.bubble);
    root.upcast()
}

fn controls_another(ui: &Rc<Ui>) -> bool {
    ui.core.play_on.get().is_some_and(|play_on| play_on.controls_another())
}

/// The half minute of a song that is on, which the transport shows before anything else.
fn preview(ui: &Rc<Ui>) -> Option<Clip> {
    ui.core.preview()?.clip()
}

/// The song the device Play On controls plays, while this computer controls one.
fn remote_song(ui: &Rc<Ui>) -> Option<flaccy_shared::play_on::Song> {
    ui.core.play_on.get()?.remote()?.song
}

/// Whether an event comes from this computer's own player, which the transport leaves aside while it shows another device.
fn is_local_playback(event: &AppEvent) -> bool {
    matches!(
        event,
        AppEvent::TrackChanged(_)
            | AppEvent::PlayingDetailsChanged(_)
            | AppEvent::PlayingChanged(_)
            | AppEvent::ShuffleChanged(_)
            | AppEvent::RepeatChanged(_)
            | AppEvent::SleepTimerChanged { .. }
            | AppEvent::AlbumArtworkChanged { .. }
    )
}

/// One of the bar's buttons for the panel at the window's end, pressed while that panel is open.
fn panel_toggle(ui: &Rc<Ui>, icon: &str, name: &str, keys: &str, toggled: fn(bool) -> AppEvent) -> gtk::ToggleButton {
    let toggle = gtk::ToggleButton::builder()
        .icon_name(icon)
        .tooltip_text(format!("{name} ({keys})"))
        .build();
    toggle.update_property(&[gtk::accessible::Property::Label(name)]);
    toggle.add_css_class("flat");
    let hub = Rc::clone(&ui.core.hub);
    toggle.connect_toggled(move |button| hub.emit(&toggled(button.is_active())));
    toggle
}

/// What the transport needs to draw the device Play On controls, or the preview that is on, over its own handlers.
struct PlayOnFollower {
    ui: Rc<Ui>,
    artist: gtk::Label,
    love: gtk::Button,
    quality: gtk::Label,
    bar: gtk::Box,
    /// The device and song last drawn, so a presence that only moves the playhead redraws no cover.
    shown: RefCell<Option<String>>,
    /// Counts a sleep timer that ends at a set time down once a second.
    ticker: RefCell<Option<glib::SourceId>>,
    artwork: gtk::Picture,
    end_preview: gtk::Button,
    /// The clip last drawn, by its key.
    clip: RefCell<Option<String>>,
    /// What was asked for its cover.
    cover: RefCell<Option<Ask>>,
}

/// Draws the device Play On controls in the transport while this computer controls one, through the same handlers this
/// computer's player events go through, and this computer's player again once control ends.
fn follow_play_on(follower: Rc<PlayOnFollower>, apply: Rc<dyn Fn(&AppEvent)>) {
    let bar = follower.bar.clone();
    let hub = Rc::clone(&follower.ui.core.hub);
    hub.subscribe_widget(&bar, move |_, event| match event {
        AppEvent::PreviewChanged => follower.draw_preview(&apply),
        AppEvent::PlayOnChanged if follower.clip.borrow().is_some() => {}
        event if is_local_playback(event) && follower.clip.borrow().is_some() => {}
        AppEvent::PlayOnChanged => follower.draw(&apply),
        event if is_local_playback(event) && controls_another(&follower.ui) => {}
        event => apply(event),
    });
}

impl PlayOnFollower {
    /// Draws the preview that is on, its cover from Discover's own, and once it has stopped what the transport drives otherwise.
    fn draw_preview(self: &Rc<Self>, apply: &Rc<dyn Fn(&AppEvent)>) {
        let Some((previews, clip)) = self.ui.core.preview().and_then(|previews| Some((Rc::clone(&previews), previews.clip()?))) else {
            return self.end_preview(apply);
        };
        if self.clip.replace(Some(clip.key.clone())).as_ref() != Some(&clip.key) {
            self.stop_ticker();
            self.artist.remove_css_class("play-on-artist");
            self.end_preview.set_visible(true);
            self.love.set_visible(false);
            apply(&AppEvent::TrackChanged(Some(clip.stand_in(previews.duration()))));
            self.artist.set_label(&copy::joined([copy::PREVIEW.to_owned(), clip.artist.clone()]));
            self.quality.set_label("");
            self.quality.set_visible(false);
            let picture = self.artwork.downgrade();
            let pixels = COVER * crate::ui::artwork::display_scale();
            *self.cover.borrow_mut() = Some(self.ui.core.discover().covers.ask(&clip.album.art, Look::Cover(pixels), move |texture| {
                if let Some(picture) = picture.upgrade() {
                    picture.set_paintable(Some(texture));
                }
            }));
        }
        apply(&AppEvent::PlayingChanged(previews.is_playing()));
    }

    fn end_preview(self: &Rc<Self>, apply: &Rc<dyn Fn(&AppEvent)>) {
        if self.clip.take().is_none() {
            return;
        }
        self.cover.take();
        self.end_preview.set_visible(false);
        self.love.set_visible(!self.bar.has_css_class("transport-tiny"));
        if controls_another(&self.ui) {
            *self.shown.borrow_mut() = Some(String::new());
            self.draw(apply);
        } else {
            self.show_local(apply);
        }
    }

    fn draw(self: &Rc<Self>, apply: &Rc<dyn Fn(&AppEvent)>) {
        let Some(play_on) = self.ui.core.play_on.get() else { return };
        if !play_on.controls_another() {
            if self.shown.borrow_mut().take().is_some() {
                self.stop_ticker();
                self.show_local(apply);
            }
            return;
        }
        let remote = play_on.remote();
        let song = remote.as_ref().and_then(|remote| remote.song.clone());
        let key = format!(
            "{}|{}",
            remote.as_ref().map(|remote| remote.device.as_str()).unwrap_or_default(),
            song.as_ref().map(|song| song.song_key.as_str()).unwrap_or_default()
        );
        let started = self.shown.borrow().is_none();
        if self.shown.borrow().as_deref() != Some(key.as_str()) {
            *self.shown.borrow_mut() = Some(key);
            apply(&AppEvent::TrackChanged(song.as_ref().map(crate::play_on::stand_in)));
        }
        if started {
            crate::ui::leave_now_playing(&self.ui);
        }
        let name = play_on.target_name().unwrap_or_default();
        self.artist.set_label(&crate::play_on::popover::playing_on(&name));
        self.artist.set_tooltip_text(song.as_ref().map(|song| song.artist.as_str()).filter(|artist| !artist.is_empty()));
        self.artist.add_css_class("play-on-artist");
        self.love.set_sensitive(false);
        match remote.as_ref().and_then(|remote| remote.format.clone()) {
            Some(format) => {
                self.quality.set_label(&format);
                self.quality.set_visible(!self.bar.has_css_class("transport-compact") && !self.bar.has_css_class("transport-slim"));
            }
            None => self.quality.set_visible(false),
        }
        let Some(remote) = remote else {
            apply(&AppEvent::PlayingChanged(false));
            return;
        };
        apply(&AppEvent::PlayingChanged(remote.playing()));
        apply(&AppEvent::ShuffleChanged(remote.shuffle));
        apply(&AppEvent::RepeatChanged(crate::play_on::mode_of(remote.repeat)));
        self.show_sleep(apply);
    }

    /// The transport's sleep timer for the device controlled, counted down here once a second while it ends at a set time.
    fn show_sleep(self: &Rc<Self>, apply: &Rc<dyn Fn(&AppEvent)>) {
        let remote = self.ui.core.play_on.get().and_then(|play_on| play_on.remote());
        let now = flaccy_library::db::now_ms();
        let remaining = remote.as_ref().and_then(|remote| remote.sleep_remaining(now));
        let end_of_song = remote.as_ref().is_some_and(|remote| remote.sleep == Some(flaccy_shared::play_on::Sleep::EndOfSong));
        apply(&AppEvent::SleepTimerChanged {
            remaining_seconds: remaining.map(|ms| (ms + 999) / 1000),
            end_of_track: end_of_song,
        });
        if remaining.is_none() {
            self.stop_ticker();
            return;
        }
        if self.ticker.borrow().is_some() {
            return;
        }
        let weak = Rc::downgrade(self);
        let apply = Rc::clone(apply);
        let id = glib::timeout_add_seconds_local(1, move || {
            let Some(follower) = weak.upgrade() else { return glib::ControlFlow::Break };
            if !controls_another(&follower.ui) {
                follower.ticker.borrow_mut().take();
                return glib::ControlFlow::Break;
            }
            let remaining = follower
                .ui
                .core
                .play_on
                .get()
                .and_then(|play_on| play_on.remote())
                .and_then(|remote| remote.sleep_remaining(flaccy_library::db::now_ms()));
            match remaining {
                Some(ms) => {
                    apply(&AppEvent::SleepTimerChanged { remaining_seconds: Some((ms + 999) / 1000), end_of_track: false });
                    glib::ControlFlow::Continue
                }
                None => {
                    follower.ticker.borrow_mut().take();
                    glib::ControlFlow::Break
                }
            }
        });
        *self.ticker.borrow_mut() = Some(id);
    }

    fn stop_ticker(&self) {
        if let Some(id) = self.ticker.borrow_mut().take() {
            id.remove();
        }
    }

    /// Draws this computer's own player again.
    fn show_local(&self, apply: &Rc<dyn Fn(&AppEvent)>) {
        self.artist.remove_css_class("play-on-artist");
        let core = &self.ui.core;
        let player = &core.player;
        apply(&AppEvent::TrackChanged(player.current_track()));
        apply(&AppEvent::PlayingChanged(player.is_playing()));
        apply(&AppEvent::ShuffleChanged(player.shuffle_enabled()));
        apply(&AppEvent::RepeatChanged(player.repeat_mode()));
        apply(&AppEvent::SleepTimerChanged {
            remaining_seconds: core.sleep_remaining.get(),
            end_of_track: core.sleep_end_of_track.get(),
        });
    }
}

/// Progressive chrome reduction. Keeps the three-column skeleton intact so
/// the play cluster never drifts off-center as widgets hide.
fn install_width_adaptation(
    root: &gtk::Box,
    right: &gtk::Box,
    artist: &gtk::Label,
    title: &gtk::Label,
    love: &gtk::Button,
    end_preview: &gtk::Button,
    shuffle: &gtk::ToggleButton,
    repeat: &gtk::Button,
    lyrics_toggle: &gtk::ToggleButton,
    sleep_button: &gtk::MenuButton,
    queue_toggle: &gtk::ToggleButton,
    volume: &gtk::Box,
    quality: &gtk::Label,
    sleep_label: &gtk::Label,
) {
    let right = right.clone();
    let artist = artist.clone();
    let title = title.clone();
    let love = love.clone();
    let end_preview = end_preview.clone();
    let shuffle = shuffle.clone();
    let repeat = repeat.clone();
    let lyrics_toggle = lyrics_toggle.clone();
    let sleep_button = sleep_button.clone();
    let queue_toggle = queue_toggle.clone();
    let volume = volume.clone();
    let quality = quality.clone();
    let sleep_label = sleep_label.clone();
    let quality_has_text = Rc::new(Cell::new(false));
    {
        let quality_has_text = Rc::clone(&quality_has_text);
        quality.connect_notify_local(Some("label"), move |label, _| {
            quality_has_text.set(!label.label().is_empty());
        });
    }

    let adapt = {
        let root = root.clone();
        let right = right.clone();
        let artist = artist.clone();
        let title = title.clone();
        let love = love.clone();
        let end_preview = end_preview.clone();
        let shuffle = shuffle.clone();
        let repeat = repeat.clone();
        let lyrics_toggle = lyrics_toggle.clone();
        let sleep_button = sleep_button.clone();
        let queue_toggle = queue_toggle.clone();
        let volume = volume.clone();
        let quality = quality.clone();
        let sleep_label = sleep_label.clone();
        let quality_has_text = Rc::clone(&quality_has_text);
        Rc::new(move || {
            let width = root.width();
            if width <= 1 {
                return;
            }
            // Tiers:
            //   wide     ≥ 900  — full chrome
            //   compact  ≥ 620  — drop volume slider + quality/sleep labels
            //   slim     ≥ 420  — core transport only (prev/play/next + queue)
            //   tiny     < 420  — meta collapses to title only
            let tiny = width < 420;
            let slim = width < 620;
            let compact = width < 900;

            root.remove_css_class("transport-slim");
            root.remove_css_class("transport-compact");
            root.remove_css_class("transport-tiny");
            if tiny {
                root.add_css_class("transport-tiny");
            } else if slim {
                root.add_css_class("transport-slim");
            } else if compact {
                root.add_css_class("transport-compact");
            }

            // Derive every flag from width tiers first. Never read is_visible()
            // after a hide — that checks the parent chain, so a hidden right
            // wing would keep volume "invisible" forever when growing again.
            let show_artist = !tiny && !slim;
            let show_love = !tiny;
            let show_shuffle = !slim;
            let show_repeat = !slim;
            let show_lyrics = !slim;
            let show_sleep = !slim;
            let show_queue = !tiny;
            let show_volume = !compact;
            let show_quality = !compact && quality_has_text.get();
            // Label text survives compact hide — restore when wide again.
            let show_sleep_label = !compact && !sleep_label.label().is_empty();

            artist.set_visible(show_artist && !artist.label().is_empty());
            love.set_visible(show_love && !end_preview.is_visible());
            title.set_max_width_chars(if tiny {
                10
            } else if slim {
                14
            } else if compact {
                18
            } else {
                22
            });
            artist.set_max_width_chars(if compact { 16 } else { 24 });

            shuffle.set_visible(show_shuffle);
            repeat.set_visible(show_repeat);
            lyrics_toggle.set_visible(show_lyrics);
            sleep_button.set_visible(show_sleep);
            queue_toggle.set_visible(show_queue);
            volume.set_visible(show_volume);
            quality.set_visible(show_quality);
            sleep_label.set_visible(show_sleep_label);

            let right_has_visible = show_queue
                || show_lyrics
                || show_sleep
                || show_volume
                || show_quality
                || show_sleep_label;
            right.set_visible(right_has_visible);
        })
    };

    {
        let adapt = Rc::clone(&adapt);
        root.connect_realize(move |_| adapt());
    }
    {
        let adapt = Rc::clone(&adapt);
        artist.connect_label_notify(move |_| adapt());
    }
    crate::ui::resize::watch_width(root, move |_, _| adapt());
}

/// Three-bar now-playing indicator overlaid bottom-trailing on the mini
/// artwork. The bars are the same drawn indicator the track rows use, redrawn
/// by the shared metronome only while the transport shows them and plays.
fn build_equalizer() -> gtk::Box {
    let frame = gtk::Box::builder()
        .halign(gtk::Align::End)
        .valign(gtk::Align::End)
        .build();
    frame.add_css_class("equalizer");
    frame.append(&build_equalizer_indicator());
    frame.set_visible(false);
    frame
}

/// Starts or rests the mini artwork's bars along with the player.
fn drive_mini_equalizer(equalizer: &gtk::Box, playing: bool) {
    equalizer.set_visible(playing);
    if let Some(indicator) = equalizer.first_child().and_downcast::<gtk::DrawingArea>() {
        drive_equalizer(&indicator, playing);
    }
}
