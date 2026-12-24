//! The strip over the transport that offers to take over the music another device plays while this computer is quiet: what
//! plays and where, Play Here to bring it to this computer, Control to work it from here, and a way to put the strip away until
//! that music stops.

use super::popover;
use crate::events::AppEvent;
use crate::ui::Ui;
use adw::prelude::*;
use flaccy_library::play_on::DeviceView;
use gtk::pango;
use std::cell::RefCell;
use std::rc::Rc;

const CONTROL: &str = "Control";
const CONTROL_TIP: &str = "Work its controls from here and leave the music where it is";
const PUT_AWAY: &str = "Hide until this music stops";
const COVER: i32 = 40;
const NARROW: f64 = 560.0;

struct Strip {
    ui: Rc<Ui>,
    revealer: gtk::Revealer,
    cover: gtk::Picture,
    song: gtk::Label,
    device: gtk::Label,
    play_here: gtk::Button,
    control: gtk::Button,
    spinner: adw::Spinner,
    /// The device offered, and the cover last asked for.
    shown: RefCell<Option<(String, String)>>,
}

/// Builds the strip, hidden until there is something to offer.
pub fn strip(ui: &Rc<Ui>) -> gtk::Widget {
    let cover = gtk::Picture::builder()
        .width_request(COVER)
        .height_request(COVER)
        .content_fit(gtk::ContentFit::Cover)
        .build();
    cover.set_overflow(gtk::Overflow::Hidden);
    cover.add_css_class("cover");
    let art = gtk::Overlay::builder()
        .child(&gtk::Box::builder().width_request(COVER).height_request(COVER).build())
        .valign(gtk::Align::Center)
        .build();
    art.add_overlay(&cover);
    let song = line("play-on-offer-song");
    let device = line("play-on-offer-device");
    device.add_css_class("caption");
    let labels = gtk::Box::new(gtk::Orientation::Vertical, 1);
    labels.set_hexpand(true);
    labels.set_valign(gtk::Align::Center);
    labels.append(&song);
    labels.append(&device);
    let spinner = adw::Spinner::new();
    spinner.set_visible(false);
    let control = gtk::Button::with_label(CONTROL);
    control.add_css_class("flat");
    control.set_valign(gtk::Align::Center);
    control.set_tooltip_text(Some(CONTROL_TIP));
    let play_here = gtk::Button::with_label(popover::PLAY_HERE);
    play_here.add_css_class("suggested-action");
    play_here.add_css_class("play-on-offer-here");
    play_here.set_valign(gtk::Align::Center);
    let put_away = gtk::Button::from_icon_name("flaccy-close-symbolic");
    put_away.add_css_class("flat");
    put_away.set_valign(gtk::Align::Center);
    put_away.set_tooltip_text(Some(PUT_AWAY));
    put_away.update_property(&[gtk::accessible::Property::Label(PUT_AWAY)]);

    let row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
    row.add_css_class("play-on-offer");
    for child in [
        art.upcast_ref::<gtk::Widget>(),
        labels.upcast_ref(),
        spinner.upcast_ref(),
        control.upcast_ref(),
        play_here.upcast_ref(),
        put_away.upcast_ref(),
    ] {
        row.append(child);
    }
    let revealer = gtk::Revealer::builder()
        .transition_type(gtk::RevealerTransitionType::SlideUp)
        .child(&narrowing(&row, &art, &control))
        .visible(false)
        .build();
    revealer.connect_child_revealed_notify(|revealer| {
        if !revealer.reveals_child() {
            revealer.set_visible(false);
        }
    });

    let strip = Rc::new(Strip {
        ui: Rc::clone(ui),
        revealer: revealer.clone(),
        cover,
        song,
        device,
        play_here,
        control,
        spinner,
        shown: RefCell::new(None),
    });
    strip.play_here.connect_clicked(strip.acts(|strip, device| {
        if let Some(play_on) = strip.ui.core.play_on.get() {
            play_on.bring_here(device);
        }
    }));
    strip.control.connect_clicked(strip.acts(|strip, device| {
        if let Some(play_on) = strip.ui.core.play_on.get() {
            play_on.control(Some(device));
        }
    }));
    put_away.connect_clicked(strip.acts(|strip, device| {
        if let Some(play_on) = strip.ui.core.play_on.get() {
            play_on.decline_offer(device);
        }
    }));
    ui.core.hub.subscribe_widget(&revealer, move |_, event| {
        if matches!(event, AppEvent::PlayOnChanged) {
            strip.draw();
        }
    });
    revealer.upcast()
}

/// Gives the words the room in a narrow window: the cover and Control step aside there, and the Play On list still has Control.
fn narrowing(row: &gtk::Box, art: &gtk::Overlay, control: &gtk::Button) -> adw::BreakpointBin {
    let bin = adw::BreakpointBin::builder().width_request(300).height_request(COVER + 16).child(row).build();
    let narrow = adw::Breakpoint::new(adw::BreakpointCondition::new_length(
        adw::BreakpointConditionLengthType::MaxWidth,
        NARROW,
        adw::LengthUnit::Px,
    ));
    narrow.add_setter(art, "visible", Some(&false.to_value()));
    narrow.add_setter(control, "visible", Some(&false.to_value()));
    bin.add_breakpoint(narrow);
    bin
}

fn line(class: &str) -> gtk::Label {
    let label = gtk::Label::builder().xalign(0.0).ellipsize(pango::EllipsizeMode::End).build();
    label.add_css_class(class);
    label
}

impl Strip {
    /// A click handler that does `act` to the device the strip shows.
    fn acts(self: &Rc<Self>, act: impl Fn(&Strip, String) + 'static) -> impl Fn(&gtk::Button) + 'static {
        let strip = Rc::downgrade(self);
        move |_| {
            let Some(strip) = strip.upgrade() else { return };
            let device = strip.shown.borrow().as_ref().map(|(device, _)| device.clone());
            if let Some(device) = device {
                act(&strip, device);
            }
        }
    }

    fn draw(&self) {
        let view = self.ui.core.play_on.get().map(|play_on| play_on.view()).unwrap_or_default();
        let Some(offered) = view.offered() else {
            self.shown.borrow_mut().take();
            self.revealer.set_reveal_child(false);
            return;
        };
        self.show_song(offered);
        let coming = view.moving.is_some();
        self.spinner.set_visible(coming);
        self.play_here.set_sensitive(!coming);
        self.control.set_sensitive(!coming);
        self.revealer.set_visible(true);
        self.revealer.set_reveal_child(true);
    }

    fn show_song(&self, offered: &DeviceView) {
        self.device.set_label(&popover::playing_on(&offered.name));
        let line = super::summary(offered.state, offered.song.as_ref());
        self.song.set_label(&line);
        self.song.set_tooltip_text(Some(&line));
        let (album, artist) = offered.song.as_ref().map(|song| (song.album.as_str(), song.artist.as_str())).unwrap_or_default();
        let key = format!("{album}|{artist}");
        let drawn = self.shown.borrow().as_ref().is_some_and(|(_, cover)| cover == &key);
        *self.shown.borrow_mut() = Some((offered.id.clone(), key.clone()));
        if drawn {
            return;
        }
        let artwork = &self.ui.core.artwork;
        self.cover.set_paintable(Some(&artwork.placeholder(&key)));
        let picture = self.cover.downgrade();
        artwork.request_for(&self.cover, album, artist, COVER as u32, move |texture, _| {
            if let (Some(picture), Some(texture)) = (picture.upgrade(), texture) {
                picture.set_paintable(Some(texture));
            }
        });
    }
}
