//! Whether the person at this computer reads a clock of twelve hours or of twenty-four.

use gtk::glib;
use gtk::prelude::*;

/// Tells the texts that hold a time of day which clock to write it for. The toolkit has read the locale by then.
pub fn tell_the_texts() {
    flaccy_shared::listening_hour::set_twelve_hours(gnome_has_twelve().or_else(locale_has_twelve).unwrap_or(false));
}

/// The choice made in GNOME's settings, on a GNOME desktop. Elsewhere the key is there too and says nothing of the person.
fn gnome_has_twelve() -> Option<bool> {
    const INTERFACE: &str = "org.gnome.desktop.interface";
    const FORMAT: &str = "clock-format";
    std::env::var("XDG_CURRENT_DESKTOP").ok().filter(|desktop| desktop.split(':').any(|name| name == "GNOME"))?;
    let schema = gtk::gio::SettingsSchemaSource::default()?.lookup(INTERFACE, true)?;
    schema.has_key(FORMAT).then(|| gtk::gio::Settings::new(INTERFACE).string(FORMAT) == "12h")
}

/// Whether the locale writes one in the afternoon without a thirteen, in whatever digits it has.
fn locale_has_twelve() -> Option<bool> {
    let afternoon = glib::DateTime::new(&glib::TimeZone::utc(), 2001, 1, 1, 13, 0, 0.0).ok()?;
    let written = |format: &str| afternoon.format(format).ok().map(|text| text.to_string());
    Some(has_twelve(&written("%X")?, &[written("%H")?, written("%OH")?]))
}

fn has_twelve(time: &str, thirteen: &[String]) -> bool {
    !thirteen.iter().any(|hour| time.contains(hour.as_str()))
}

#[cfg(test)]
mod tests {
    use super::has_twelve;

    #[test]
    fn a_time_without_its_thirteen_is_on_a_twelve_hour_clock() {
        let thirteen = ["13".to_string(), "۱۳".to_string()];
        assert!(has_twelve("01:00:00 PM", &thirteen));
        assert!(!has_twelve("13:00:00", &thirteen));
        assert!(!has_twelve("13.00.00", &thirteen));
        assert!(!has_twelve("۱۳:۰۰:۰۰", &thirteen));
    }
}
