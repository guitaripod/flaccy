//! The parts of GStreamer Flaccy plays music with, and how this Linux installs the ones it lacks.
//!
//! GStreamer comes in packages a system may hold in part: many desktops have no decoder for AAC and ALAC, and one
//! without the base plugins plays nothing at all. Whatever is missing is named as this system names it, by a start that
//! cannot go on, by a song that cannot play and by `flaccy --doctor`, which the installer runs.

use adw::prelude::*;
use gtk::{gdk, gio, glib};

/// A package of GStreamer plugins Flaccy needs.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Part {
    Base,
    Good,
    Libav,
}

impl Part {
    const ALL: [Self; 3] = [Self::Base, Self::Good, Self::Libav];

    /// The element that only this package brings.
    fn telltale(self) -> &'static str {
        match self {
            Self::Base => "playbin3",
            Self::Good => "flacdec",
            Self::Libav => "avdec_alac",
        }
    }

    fn plays(self) -> &'static str {
        match self {
            Self::Base => "the player itself, Ogg and Opus",
            Self::Good => "FLAC, MP3 and WAV",
            Self::Libav => "AAC, M4A, ALAC and AIFF",
        }
    }
}

/// The packages this computer does not have. GStreamer has to be started before.
pub fn missing() -> Vec<Part> {
    Part::ALL.into_iter().filter(|part| gst::ElementFactory::find(part.telltale()).is_none()).collect()
}

/// Linux systems by what they call a package and what installs it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum System {
    Arch,
    Debian,
    Fedora,
    Suse,
    /// Any other, which gets the names GStreamer itself uses and no command.
    Other,
}

impl System {
    fn current() -> Self {
        Self::described_by(&std::fs::read_to_string("/etc/os-release").unwrap_or_default())
    }

    /// The system an `os-release` file describes: what it is, or else the nearest one it descends from.
    fn described_by(os_release: &str) -> Self {
        let value = |key: &str| {
            os_release
                .lines()
                .filter_map(|line| line.split_once('='))
                .find(|(name, _)| name.trim() == key)
                .map(|(_, value)| value.trim().trim_matches(['"', '\'']).to_lowercase())
                .unwrap_or_default()
        };
        format!("{} {}", value("ID"), value("ID_LIKE"))
            .split_whitespace()
            .find_map(|name| match name {
                "arch" => Some(Self::Arch),
                "debian" | "ubuntu" => Some(Self::Debian),
                "fedora" | "rhel" | "centos" => Some(Self::Fedora),
                "suse" | "opensuse" => Some(Self::Suse),
                _ => None,
            })
            .unwrap_or(Self::Other)
    }

    fn package(self, part: Part) -> &'static str {
        match (self, part) {
            (Self::Debian, Part::Base) => "gstreamer1.0-plugins-base",
            (Self::Debian, Part::Good) => "gstreamer1.0-plugins-good",
            (Self::Debian, Part::Libav) => "gstreamer1.0-libav",
            (Self::Fedora, Part::Base) => "gstreamer1-plugins-base",
            (Self::Fedora, Part::Good) => "gstreamer1-plugins-good",
            (Self::Fedora, Part::Libav) => "gstreamer1-plugin-libav",
            (Self::Suse, Part::Base) => "gstreamer-plugins-base",
            (Self::Suse, Part::Good) => "gstreamer-plugins-good",
            (Self::Suse, Part::Libav) => "gstreamer-plugins-libav",
            (Self::Arch | Self::Other, Part::Base) => "gst-plugins-base",
            (Self::Arch | Self::Other, Part::Good) => "gst-plugins-good",
            (Self::Arch | Self::Other, Part::Libav) => "gst-libav",
        }
    }

    fn installer(self) -> Option<&'static str> {
        match self {
            Self::Arch => Some("sudo pacman -S"),
            Self::Debian => Some("sudo apt install"),
            Self::Fedora => Some("sudo dnf install"),
            Self::Suse => Some("sudo zypper install"),
            Self::Other => None,
        }
    }

    fn names(self, parts: &[Part]) -> Vec<&'static str> {
        parts.iter().map(|part| self.package(*part)).collect()
    }

    /// The names as a sentence holds them: "a", "a and b", "a, b and c".
    fn listed(self, parts: &[Part]) -> String {
        let names = self.names(parts);
        match names.split_last() {
            Some((last, rest)) if !rest.is_empty() => format!("{} and {last}", rest.join(", ")),
            _ => names.concat(),
        }
    }

    fn command(self, parts: &[Part]) -> Option<String> {
        self.installer().map(|installer| format!("{installer} {}", self.names(parts).join(" ")))
    }

    fn remedy(self, missing: &[Part]) -> String {
        if missing.is_empty() {
            return "Nothing on this computer decodes this music. Try another copy of it.".to_string();
        }
        format!("A codec is missing. Install {}, then restart Flaccy.", self.listed(missing))
    }

    fn report(self, missing: &[Part]) -> String {
        if missing.is_empty() {
            return "Everything Flaccy plays music with is installed.".to_string();
        }
        let lines = missing.iter().map(|part| format!("Missing: {} ({})", self.package(*part), part.plays()));
        let close = self.command(missing).map(|command| format!("Install with:\n  {command}"));
        lines.chain(close).collect::<Vec<_>>().join("\n")
    }
}

/// What to do about a song that nothing on this computer decodes.
pub fn remedy() -> String {
    System::current().remedy(&missing())
}

/// Answers `flaccy --doctor`: what is missing here and the command that brings it. Fails when something is.
pub fn report() -> glib::ExitCode {
    println!("Flaccy {}", env!("CARGO_PKG_VERSION"));
    if let Err(error) = gst::init() {
        println!("GStreamer, which plays the music, did not start: {error}");
        return glib::ExitCode::FAILURE;
    }
    println!("{}", gst::version_string());
    let missing = missing();
    println!("{}", System::current().report(&missing));
    if missing.is_empty() { glib::ExitCode::SUCCESS } else { glib::ExitCode::FAILURE }
}

/// Why the player cannot start here.
pub enum Obstacle {
    /// GStreamer itself failed, for this reason.
    Engine(String),
    /// It runs, but has no player.
    NoPlayer,
}

impl Obstacle {
    fn explanation(&self) -> String {
        match self {
            Self::Engine(reason) => format!("GStreamer, which plays the music, did not start: {reason}"),
            Self::NoPlayer => {
                "GStreamer plays the music, and this computer is missing a part of it. Install it, then open Flaccy again."
                    .to_string()
            }
        }
    }
}

/// Says in a window why Flaccy cannot start and what changes that: opened from the app menu, it used to end without a
/// word. The window stands for itself (`NON_UNIQUE`), so the next start is a new one and not this window again.
pub fn explain(app_id: &str, obstacle: Obstacle) -> glib::ExitCode {
    let application = adw::Application::builder().application_id(app_id).flags(gio::ApplicationFlags::NON_UNIQUE).build();
    application.connect_activate(move |application| {
        let page = adw::StatusPage::builder()
            .icon_name("audio-volume-muted-symbolic")
            .title("Flaccy can't play music yet")
            .description(glib::markup_escape_text(&obstacle.explanation()))
            .build();
        if matches!(obstacle, Obstacle::NoPlayer) {
            page.set_child(Some(&what_to_install(System::current(), &Part::ALL)));
        }
        let content = adw::ToolbarView::new();
        content.add_top_bar(&adw::HeaderBar::builder().show_title(false).build());
        content.set_content(Some(&page));
        adw::ApplicationWindow::builder()
            .application(application)
            .title("Flaccy")
            .default_width(640)
            .default_height(580)
            .content(&content)
            .build()
            .present();
    });
    application.run_with_args::<&str>(&[]);
    glib::ExitCode::FAILURE
}

/// The command that installs `parts` with a button that copies it, or their names where the command is not known.
fn what_to_install(system: System, parts: &[Part]) -> gtk::Box {
    let command = system.command(parts);
    let text = gtk::Label::builder()
        .label(command.clone().unwrap_or_else(|| system.names(parts).join("\n")))
        .selectable(true)
        .hexpand(true)
        .wrap(true)
        .wrap_mode(gtk::pango::WrapMode::WordChar)
        .xalign(0.0)
        .css_classes(["monospace"])
        .margin_top(12)
        .margin_bottom(12)
        .margin_start(16)
        .margin_end(16)
        .build();
    let card = gtk::Box::builder().css_classes(["card"]).build();
    card.append(&text);
    let column = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(18).build();
    column.append(&card);
    if let Some(command) = command {
        let copy = gtk::Button::builder()
            .label("Copy Command")
            .halign(gtk::Align::Center)
            .css_classes(["pill", "suggested-action"])
            .build();
        copy.connect_clicked(move |button| {
            button.clipboard().set_content(Some(&gdk::ContentProvider::for_value(&command.to_value()))).ok();
            button.set_label("Copied");
        });
        copy.connect_map(|button| {
            button.grab_focus();
        });
        column.append(&copy);
    }
    column
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_system_is_known_by_its_own_name_or_by_what_it_descends_from() {
        for (text, system) in [
            ("NAME=\"Arch Linux\"\nID=arch\n", System::Arch),
            ("ID=cachyos\nID_LIKE=arch\n", System::Arch),
            ("PRETTY_NAME=\"Debian GNU/Linux 13\"\nID=debian\n", System::Debian),
            ("ID=linuxmint\nID_LIKE=\"ubuntu debian\"\n", System::Debian),
            ("ID=fedora\nVERSION_ID=45\n", System::Fedora),
            ("ID=\"nobara\"\nID_LIKE=\"rhel centos fedora\"\n", System::Fedora),
            ("ID=\"opensuse-tumbleweed\"\nID_LIKE=\"opensuse suse\"\n", System::Suse),
            ("ID=nixos\n", System::Other),
            ("VARIANT_ID=arch\n", System::Other),
            ("", System::Other),
        ] {
            assert_eq!(System::described_by(text), system, "{text}");
        }
    }

    #[test]
    fn what_is_missing_is_named_as_the_system_names_it() {
        assert_eq!(
            System::Debian.remedy(&[Part::Libav]),
            "A codec is missing. Install gstreamer1.0-libav, then restart Flaccy."
        );
        assert_eq!(
            System::Fedora.remedy(&[Part::Good, Part::Libav]),
            "A codec is missing. Install gstreamer1-plugins-good and gstreamer1-plugin-libav, then restart Flaccy."
        );
        assert_eq!(System::Arch.listed(&Part::ALL), "gst-plugins-base, gst-plugins-good and gst-libav");
        assert_eq!(
            System::Suse.command(&[Part::Libav]).as_deref(),
            Some("sudo zypper install gstreamer-plugins-libav")
        );
        assert_eq!(System::Other.command(&Part::ALL), None);
    }

    #[test]
    fn a_song_no_codec_plays_is_not_blamed_on_a_package_that_is_there() {
        assert_eq!(
            System::Arch.remedy(&[]),
            "Nothing on this computer decodes this music. Try another copy of it."
        );
    }

    #[test]
    fn the_doctor_names_each_package_what_it_plays_and_one_command_for_all() {
        assert_eq!(
            System::Debian.report(&[Part::Good, Part::Libav]),
            "Missing: gstreamer1.0-plugins-good (FLAC, MP3 and WAV)\n\
             Missing: gstreamer1.0-libav (AAC, M4A, ALAC and AIFF)\n\
             Install with:\n  sudo apt install gstreamer1.0-plugins-good gstreamer1.0-libav"
        );
        assert_eq!(System::Other.report(&[Part::Base]), "Missing: gst-plugins-base (the player itself, Ogg and Opus)");
        assert_eq!(System::Fedora.report(&[]), "Everything Flaccy plays music with is installed.");
    }
}
