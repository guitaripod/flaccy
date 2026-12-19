use crate::events::AppEvent;
use crate::library::format_time;
use crate::ui::controls::{
    apply_repeat, attach_label_nav, build_equalizer_indicator, build_volume_control,
    drive_equalizer, set_adaptive_accent, set_love_appearance,
};
use crate::ui::seek_bar;
use crate::ui::slider::SliderMetrics;
use crate::ui::Ui;
use adw::prelude::*;
use gtk::gio;
use gtk::pango;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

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
    art_overlay.set_visible(false);
    artwork.set_visible(true);
    art_overlay.add_css_class("mini-art");
    art_overlay.set_cursor_from_name(Some("pointer"));
    art_overlay.set_tooltip_text(Some("Now Playing"));
    {
        let ui = Rc::clone(ui);
        let click = gtk::GestureClick::new();
        click.connect_released(move |_, _, _, _| {
            if ui.core.player.current_track().is_some() {
                crate::ui::now_playing::present(&ui);
            }
        });
        art_overlay.add_controller(click);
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
    title.set_halign(gtk::Align::Start);
    artist.set_halign(gtk::Align::Start);
    attach_label_nav(ui, &title, "Go to Album", |ui| {
        if let Some(track) = ui.core.player.current_track() {
            crate::ui::goto_album_of_track(ui, &track.rel_path);
        }
    });
    attach_label_nav(ui, &artist, "Go to Artist", |ui| {
        if let Some(track) = ui.core.player.current_track() {
            crate::ui::goto_artist(ui, &track.artist);
        }
    });

    let labels = gtk::Box::new(gtk::Orientation::Vertical, 1);
    labels.set_valign(gtk::Align::Center);
    labels.set_hexpand(true);
    // Allow labels to shrink inside the left column instead of inflating it.
    labels.set_overflow(gtk::Overflow::Hidden);
    labels.append(&title);
    labels.append(&artist);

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

    let left = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(10)
        .halign(gtk::Align::Start)
        .valign(gtk::Align::Center)
        .build();
    left.add_css_class("transport-left");
    left.append(&art_overlay);
    left.append(&labels);
    left.append(&love);

    let shuffle = gtk::ToggleButton::builder()
        .icon_name("flaccy-shuffle-symbolic")
        .tooltip_text("Shuffle")
        .build();
    shuffle.add_css_class("flat");
    shuffle.add_css_class("transport-extra");
    {
        let ui = Rc::clone(ui);
        shuffle.connect_clicked(move |button| {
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
        repeat.connect_clicked(move |_| ui.core.player.cycle_repeat());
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

    let seek = seek_bar::build(ui, SliderMetrics::TRANSPORT);
    seek.container.set_hexpand(true);
    seek.container.add_css_class("transport-seek");

    let quality = gtk::Label::new(None);
    quality.add_css_class("quality-badge");
    quality.add_css_class("transport-wide-only");
    quality.set_visible(false);

    let lyrics_toggle = gtk::ToggleButton::builder()
        .icon_name("flaccy-lyrics-symbolic")
        .tooltip_text("Lyrics")
        .build();
    lyrics_toggle.add_css_class("flat");
    lyrics_toggle.add_css_class("transport-extra");
    {
        let ui = Rc::clone(ui);
        lyrics_toggle.connect_toggled(move |button| {
            ui.core
                .hub
                .emit(&AppEvent::LyricsToggled(button.is_active()));
        });
    }

    let notes_toggle = gtk::ToggleButton::builder()
        .icon_name("flaccy-behind-the-song-symbolic")
        .tooltip_text("Behind the Song")
        .build();
    notes_toggle.add_css_class("flat");
    notes_toggle.add_css_class("transport-extra");
    lyrics_toggle
        .bind_property("visible", &notes_toggle, "visible")
        .sync_create()
        .build();
    {
        let ui = Rc::clone(ui);
        notes_toggle.connect_toggled(move |button| {
            ui.core
                .hub
                .emit(&AppEvent::BehindTheSongToggled(button.is_active()));
        });
    }

    let queue_toggle = gtk::ToggleButton::builder()
        .icon_name("flaccy-queue-symbolic")
        .tooltip_text("Queue")
        .build();
    queue_toggle.add_css_class("flat");
    {
        let ui = Rc::clone(ui);
        queue_toggle.connect_toggled(move |button| {
            ui.core
                .hub
                .emit(&AppEvent::QueueToggled(button.is_active()));
        });
    }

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
        let art_overlay = art_overlay.clone();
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
        ui.core
            .hub
            .subscribe_widget(&root, move |_, event| match event {
                AppEvent::TrackChanged(track) | AppEvent::PlayingDetailsChanged(track) => match track {
                    Some(track) => {
                        title.set_label(&track.title);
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
                        art_overlay.set_visible(true);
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
                        artist.set_label("");
                        quality.set_visible(false);
                        love.set_sensitive(false);
                        art_overlay.set_visible(false);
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
                        sleep_label.set_label("EOT");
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
    }

    bubble_host.add_overlay(&seek.bubble);
    bubble_host.add_overlay(&volume.bubble);
    root.upcast()
}

/// Progressive chrome reduction. Keeps the three-column skeleton intact so
/// the play cluster never drifts off-center as widgets hide.
fn install_width_adaptation(
    root: &gtk::Box,
    right: &gtk::Box,
    artist: &gtk::Label,
    title: &gtk::Label,
    love: &gtk::Button,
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

            artist.set_visible(show_artist);
            love.set_visible(show_love);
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
