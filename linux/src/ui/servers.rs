use crate::config::{REMOTE_CACHE_CAP_MAX_GB, REMOTE_CACHE_CAP_MIN_GB};
use crate::events::AppEvent;
use crate::ui::Ui;
use adw::prelude::*;
use flaccy_library::remote::client::{RemoteError, ServerInfo};
use flaccy_library::remote::servers::Server;
use flaccy_library::remote::service::Remote;
use flaccy_shared::dotted_line::dots_kept;
use flaccy_shared::remote::server_address;
use gtk::glib;
use std::cell::RefCell;
use std::rc::Rc;
use std::sync::Arc;

/// The Preferences page for OpenSubsonic servers: the saved servers with Test,
/// Refresh, Rename and Remove, an Add Server dialog, and the cache cap.
pub fn page(ui: &Rc<Ui>) -> adw::PreferencesPage {
    let page = adw::PreferencesPage::builder()
        .title("Servers")
        .icon_name("flaccy-server-symbolic")
        .build();
    page.add(&crate::ui::flaccy_server::group(ui));
    page.add(&servers_group(ui));
    page.add(&cache_group(ui));
    page.add(&crate::ui::flaccy_server::nudge_group(ui));
    page
}

fn servers_group(ui: &Rc<Ui>) -> adw::PreferencesGroup {
    let group = adw::PreferencesGroup::builder()
        .title("Servers")
        .build();
    let refresh_all = gtk::Button::builder()
        .child(
            &adw::ButtonContent::builder()
                .icon_name("flaccy-refresh-symbolic")
                .label("Refresh")
                .build(),
        )
        .valign(gtk::Align::Center)
        .visible(false)
        .tooltip_text("Pull every server's songs again")
        .build();
    refresh_all.add_css_class("flat");
    {
        let ui = Rc::clone(ui);
        refresh_all.connect_clicked(move |_| ui.core.sync_remote_servers(true));
    }
    let add = gtk::Button::builder()
        .child(
            &adw::ButtonContent::builder()
                .icon_name("flaccy-add-symbolic")
                .label("Add Server…")
                .build(),
        )
        .valign(gtk::Align::Center)
        .build();
    add.add_css_class("suggested-action");
    {
        let ui = Rc::clone(ui);
        add.connect_clicked(move |_| present_add(&ui, &Prefill::default()));
    }
    let header = gtk::Box::new(gtk::Orientation::Horizontal, 6);
    header.append(&refresh_all);
    header.append(&add);
    group.set_header_suffix(Some(&header));

    let listed: Rc<RefCell<Vec<adw::ActionRow>>> = Rc::new(RefCell::new(Vec::new()));
    fill(ui, &group, &refresh_all, &listed);
    {
        let ui = Rc::clone(ui);
        let listed = Rc::clone(&listed);
        let (target, refresh_all) = (group.clone(), refresh_all.clone());
        ui.core.hub.clone().subscribe_widget(&header, move |_, event| {
            if matches!(event, AppEvent::RemoteChanged | AppEvent::LibraryReloaded) {
                fill(&ui, &target, &refresh_all, &listed);
            }
        });
    }
    group
}

/// Rebuilds the server rows from the saved list, with the song counts and
/// whether each server answered last. Refresh shows once there is a server.
fn fill(ui: &Rc<Ui>, group: &adw::PreferencesGroup, refresh_all: &gtk::Button, listed: &RefCell<Vec<adw::ActionRow>>) {
    for old in listed.borrow_mut().drain(..) {
        group.remove(&old);
    }
    let Some(remote) = crate::remote::handle().cloned() else {
        return;
    };
    let counts = ui.core.db.remote_song_counts();
    let servers: Vec<Server> = remote
        .servers()
        .into_iter()
        .filter(|server| !server.flaccy_server)
        .collect();
    refresh_all.set_visible(!servers.is_empty());
    if servers.is_empty() {
        let row = adw::ActionRow::builder()
            .title("No servers yet")
            .subtitle("Add a Subsonic or OpenSubsonic server such as Navidrome. Its songs join your library next to the ones on this computer.")
            .build();
        group.add(&row);
        listed.borrow_mut().push(row);
        return;
    }
    for server in servers {
        let row = server_row(ui, &remote, &server, counts.get(&server.id).copied().unwrap_or(0));
        group.add(&row);
        listed.borrow_mut().push(row);
    }
}

fn server_row(ui: &Rc<Ui>, remote: &Arc<Remote>, server: &Server, songs: usize) -> adw::ActionRow {
    let reachable = remote.manager().is_reachable(&server.id);
    let status = if reachable { "" } else { " · can't be reached right now" };
    let noun = if songs == 1 { "song" } else { "songs" };
    let row = adw::ActionRow::builder()
        .title(glib::markup_escape_text(&server.name))
        .subtitle(glib::markup_escape_text(&dots_kept(&format!(
            "{} · {songs} {noun}{status}",
            server.address
        ))))
        .build();
    row.add_prefix(&gtk::Image::from_icon_name("flaccy-server-symbolic"));

    let test = gtk::Button::builder()
        .label("Test")
        .tooltip_text("Test the connection")
        .valign(gtk::Align::Center)
        .build();
    test.add_css_class("flat");
    let refresh = icon_button("flaccy-refresh-symbolic", "Pull this server's songs again");
    let rename = icon_button("flaccy-edit-symbolic", "Rename");
    let delete = icon_button("flaccy-trash-symbolic", "Remove");
    delete.add_css_class("destructive-action");
    for button in [&test, &refresh, &rename, &delete] {
        row.add_suffix(button);
    }

    {
        let ui = Rc::clone(ui);
        let server = server.clone();
        let row = row.clone();
        test.connect_clicked(move |button| run_test(&ui, &row, button, &server));
    }
    {
        let ui = Rc::clone(ui);
        refresh.connect_clicked(move |_| ui.core.sync_remote_servers(true));
    }
    {
        let ui = Rc::clone(ui);
        let server = server.clone();
        rename.connect_clicked(move |_| present_rename(&ui, &server));
    }
    {
        let ui = Rc::clone(ui);
        let server = server.clone();
        delete.connect_clicked(move |_| present_remove(&ui, &server, songs));
    }
    row
}

fn icon_button(icon: &str, tooltip: &str) -> gtk::Button {
    let button = gtk::Button::builder()
        .icon_name(icon)
        .tooltip_text(tooltip)
        .valign(gtk::Align::Center)
        .build();
    button.add_css_class("flat");
    button
}

/// Tests a saved server on a worker thread and writes the answer into the
/// row: the server type and version, or the exact failure.
fn run_test(ui: &Rc<Ui>, row: &adw::ActionRow, button: &gtk::Button, server: &Server) {
    button.set_sensitive(false);
    row.set_subtitle("Testing the connection…");
    let (tx, rx) = async_channel::bounded(1);
    let tested = server.clone();
    std::thread::Builder::new()
        .name("flaccy-remote-test".into())
        .spawn(move || {
            let _ = tx.send_blocking(Remote::test(&tested));
        })
        .ok();
    let ui = Rc::clone(ui);
    let row = row.clone();
    let button = button.clone();
    glib::spawn_future_local(async move {
        let Ok(result) = rx.recv().await else { return };
        button.set_sensitive(true);
        match result {
            Ok(info) => {
                crate::logger::info("remote", &format!("test passed: {}", info.summary()));
                row.set_subtitle(&glib::markup_escape_text(&format!(
                    "Connected to {}. {} extensions.",
                    info.summary(),
                    info.extensions.len()
                )));
            }
            Err(error) => {
                crate::logger::warn("remote", &format!("test failed: {error}"));
                row.set_subtitle(&glib::markup_escape_text(&error.message()));
                ui.core.toast(&error.message());
            }
        }
    });
}

/// What the Add Server dialog opens with when a link or another dialog already
/// knows the address.
#[derive(Default)]
pub struct Prefill {
    pub address: String,
    pub name: String,
    pub api_key: String,
}

/// How the Add Server dialog says something: still at it, done, or why not.
#[derive(Clone, Copy)]
enum Tone {
    Working,
    Good,
    Bad,
}

impl Tone {
    const ALL: [Tone; 3] = [Tone::Working, Tone::Good, Tone::Bad];

    fn css_class(self) -> &'static str {
        match self {
            Tone::Working => "dim",
            Tone::Good => "success",
            Tone::Bad => "error",
        }
    }
}

/// The Add Server dialog: what the person typed, and what Test and Add do with it.
struct AddForm {
    address: adw::EntryRow,
    name: adw::EntryRow,
    username: adw::EntryRow,
    password: adw::PasswordEntryRow,
    api_key: adw::PasswordEntryRow,
    status: gtk::Label,
    help: gtk::LinkButton,
    test: gtk::Button,
    add: gtk::Button,
}

impl AddForm {
    fn new(prefill: &Prefill) -> Self {
        let address = adw::EntryRow::builder().title("Address").text(&prefill.address).build();
        address.set_input_purpose(gtk::InputPurpose::Url);
        let status = gtk::Label::builder().wrap(true).xalign(0.0).visible(false).selectable(true).build();
        let help = gtk::LinkButton::builder().uri("").halign(gtk::Align::Start).visible(false).build();
        help.add_css_class("flush-link");
        let add = gtk::Button::with_label("Add Server");
        add.add_css_class("suggested-action");
        Self {
            address,
            name: adw::EntryRow::builder().title("Name (optional)").text(&prefill.name).build(),
            username: adw::EntryRow::builder().title("Username").build(),
            password: adw::PasswordEntryRow::builder().title("Password").build(),
            api_key: adw::PasswordEntryRow::builder().title("API key (instead of a password)").text(&prefill.api_key).build(),
            status,
            help,
            test: gtk::Button::with_label("Test"),
            add,
        }
    }

    fn body(&self) -> gtk::Box {
        let group = adw::PreferencesGroup::new();
        for row in [&self.address, &self.name, &self.username] {
            group.add(row);
        }
        group.add(&self.password);
        group.add(&self.api_key);
        let buttons = gtk::Box::builder().spacing(8).halign(gtk::Align::End).build();
        buttons.append(&self.test);
        buttons.append(&self.add);
        let body = gtk::Box::builder()
            .orientation(gtk::Orientation::Vertical)
            .spacing(14)
            .margin_top(12)
            .margin_bottom(18)
            .margin_start(18)
            .margin_end(18)
            .build();
        body.append(&group);
        body.append(&self.status);
        body.append(&self.help);
        body.append(&buttons);
        body
    }

    /// The server the fields describe, named after its host until the person gives it a name.
    fn server(&self) -> Result<Server, String> {
        let typed = self.address.text();
        let host = server_address::normalize(&typed).and_then(|address| server_address::host(&address).map(str::to_string));
        let Some(host) = host else {
            return Err(RemoteError::BadAddress.message());
        };
        let name = self.name.text();
        let name = if name.trim().is_empty() { host.as_str() } else { name.trim() };
        let (username, password, key) = (self.username.text(), self.password.text(), self.api_key.text());
        let has_key = !key.trim().is_empty();
        if !has_key && (username.trim().is_empty() || password.is_empty()) {
            return Err("Type the username and the password, then try again.".into());
        }
        let secret = if has_key { key } else { password };
        Ok(Server::new(name, &typed, &username, &secret, has_key))
    }

    /// Finds the server the fields describe and signs in to it, away from the interface. One that answers goes to `then`
    /// and its address into the field, unless the person has changed that meanwhile; otherwise the dialog says why not.
    /// Closing the dialog drops the form, and with it whatever was to be done with the answer.
    fn connect(self: &Rc<Self>, then: impl FnOnce(&Self, Server, ServerInfo) + 'static) {
        let server = match self.server() {
            Ok(server) => server,
            Err(message) => return self.show(&message, Tone::Bad),
        };
        self.show("Testing the connection…", Tone::Working);
        self.set_busy(true);
        let typed = self.address.text();
        let (tx, rx) = async_channel::bounded(1);
        std::thread::Builder::new()
            .name("flaccy-remote-test".into())
            .spawn(move || {
                let _ = tx.send_blocking(Remote::connect(server));
            })
            .ok();
        let form = Rc::downgrade(self);
        glib::spawn_future_local(async move {
            let Ok(result) = rx.recv().await else { return };
            let Some(form) = form.upgrade() else { return };
            form.set_busy(false);
            match result {
                Ok((server, info)) => {
                    let is_elsewhere = server_address::normalize(&typed).as_ref() != Some(&server.address);
                    if is_elsewhere && form.address.text() == typed {
                        form.address.set_text(&server.address);
                    }
                    then(&form, server, info);
                }
                Err(error) => form.show_failure(&error),
            }
        });
    }

    fn set_busy(&self, busy: bool) {
        self.test.set_sensitive(!busy);
        self.add.set_sensitive(!busy);
    }

    fn show(&self, message: &str, tone: Tone) {
        self.status.set_label(message);
        self.status.set_visible(true);
        for other in Tone::ALL {
            self.status.remove_css_class(other.css_class());
        }
        self.status.add_css_class(tone.css_class());
        self.help.set_visible(false);
    }

    fn show_failure(&self, error: &RemoteError) {
        self.show(&error.message(), Tone::Bad);
        if let Some(help) = error.help() {
            self.help.set_uri(&help.url);
            self.help.set_label(help.title);
            self.help.set_visible(true);
        }
    }
}

pub fn present_add(ui: &Rc<Ui>, prefill: &Prefill) {
    open_add(ui, prefill);
}

/// Opens the Add Server dialog for a picture, with `address|username|password` typed in and Test clicked.
pub fn present_add_tested(ui: &Rc<Ui>, spec: &str) {
    let mut given = spec.split('|').map(str::to_string);
    let mut next = || given.next().unwrap_or_default();
    let form = open_add(ui, &Prefill { address: next(), ..Prefill::default() });
    form.username.set_text(&next());
    form.password.set_text(&next());
    form.test.emit_clicked();
}

/// Shows the Add Server dialog. The dialog owns its form and lets it go when it closes; the buttons only borrow it.
fn open_add(ui: &Rc<Ui>, prefill: &Prefill) -> Rc<AddForm> {
    let form = Rc::new(AddForm::new(prefill));
    let toolbar = adw::ToolbarView::new();
    toolbar.add_top_bar(&adw::HeaderBar::new());
    toolbar.set_content(Some(&form.body()));
    let dialog = adw::Dialog::builder().title("Add Server").content_width(460).child(&toolbar).build();

    on_click(&form, &form.test, |form| {
        form.connect(|form, server, info| form.show(&format!("Connected to {} at {}.", info.summary(), server.address), Tone::Good));
    });
    {
        let ui = Rc::clone(ui);
        let dialog = dialog.downgrade();
        on_click(&form, &form.add, move |form| {
            let Some(remote) = crate::remote::handle().cloned() else {
                return form.show("Servers are unavailable because Flaccy's local playback proxy didn't start. Restart Flaccy and try again.", Tone::Bad);
            };
            let (ui, dialog) = (Rc::clone(&ui), dialog.clone());
            form.connect(move |form, server, _| {
                let name = server.name.clone();
                if let Err(message) = remote.add_server(server) {
                    return form.show(&message, Tone::Bad);
                }
                crate::logger::info("remote", &format!("server {name} added"));
                if let Some(dialog) = dialog.upgrade() {
                    dialog.close();
                }
                ui.core.toast(&format!("Added {name}. Pulling its songs…"));
                ui.core.sync_remote_servers(true);
            });
        });
    }
    let owner = RefCell::new(Some(Rc::clone(&form)));
    dialog.connect_closed(move |_| drop(owner.take()));
    dialog.present(Some(&ui.window));
    form
}

fn on_click(form: &Rc<AddForm>, button: &gtk::Button, act: impl Fn(&Rc<AddForm>) + 'static) {
    let form = Rc::downgrade(form);
    button.connect_clicked(move |_| {
        if let Some(form) = form.upgrade() {
            act(&form);
        }
    });
}

fn present_rename(ui: &Rc<Ui>, server: &Server) {
    let entry = gtk::Entry::builder().text(&server.name).activates_default(true).build();
    crate::ui::press::named(&entry, "Server name");
    let dialog = adw::AlertDialog::builder()
        .heading("Rename Server")
        .body("The name shows in the Songs filter and in messages. Its songs stay where they are.")
        .close_response("cancel")
        .default_response("rename")
        .extra_child(&entry)
        .build();
    dialog.add_response("cancel", "Cancel");
    dialog.add_response("rename", "Rename");
    dialog.set_response_appearance("rename", adw::ResponseAppearance::Suggested);
    let ui_for_response = Rc::clone(ui);
    let id = server.id.clone();
    dialog.connect_response(None, move |_, response| {
        if response != "rename" {
            return;
        }
        let name = entry.text().trim().to_string();
        if name.is_empty() {
            ui_for_response.core.toast("A server needs a name. Type one and try again.");
            return;
        }
        if let Some(remote) = crate::remote::handle() {
            match remote.rename_server(&id, &name) {
                Ok(()) => ui_for_response.core.reload_library(),
                Err(message) => ui_for_response.core.toast(&message),
            }
        }
    });
    dialog.present(Some(&ui.window));
}

fn present_remove(ui: &Rc<Ui>, server: &Server, songs: usize) {
    let dialog = adw::AlertDialog::builder()
        .heading(format!("Remove {}?", server.name))
        .body(format!(
            "Its {songs} songs leave your library and any playlists, and the songs cached or downloaded from it are deleted from this computer. The server itself is not changed."
        ))
        .close_response("cancel")
        .default_response("cancel")
        .build();
    dialog.add_response("cancel", "Cancel");
    dialog.add_response("remove", "Remove Server");
    dialog.set_response_appearance("remove", adw::ResponseAppearance::Destructive);
    let ui_for_response = Rc::clone(ui);
    let id = server.id.clone();
    let name = server.name.clone();
    dialog.connect_response(None, move |_, response| {
        if response != "remove" {
            return;
        }
        let Some(remote) = crate::remote::handle().cloned() else { return };
        let ui = Rc::clone(&ui_for_response);
        let id = id.clone();
        let name = name.clone();
        let (tx, rx) = async_channel::bounded(1);
        std::thread::Builder::new()
            .name("flaccy-remote-remove".into())
            .spawn(move || {
                let _ = tx.send_blocking(remote.remove_server(&id));
            })
            .ok();
        glib::spawn_future_local(async move {
            let Ok(result) = rx.recv().await else { return };
            match result {
                Ok(removed) => {
                    ui.core.player.handle_deleted(&gone_paths(&ui));
                    ui.core.reload_library();
                    ui.core.toast(&format!("Removed {name} and its {removed} songs from the library."));
                }
                Err(message) => ui.core.toast(&message),
            }
        });
    });
    dialog.present(Some(&ui.window));
}

/// The queue's remote songs whose server no longer exists, once the server list
/// has changed: these leave the queue the way a deleted file does.
fn gone_paths(ui: &Rc<Ui>) -> std::collections::HashSet<String> {
    let known: std::collections::HashSet<String> = crate::remote::handle()
        .map(|remote| remote.servers().into_iter().map(|server| server.id).collect())
        .unwrap_or_default();
    ui.core
        .player
        .queue_snapshot()
        .queue
        .into_iter()
        .filter(|track| {
            crate::remote::server_of(&track.rel_path).is_some_and(|server| !known.contains(&server))
        })
        .map(|track| track.rel_path)
        .collect()
}

fn cache_group(ui: &Rc<Ui>) -> adw::PreferencesGroup {
    let group = adw::PreferencesGroup::builder()
        .title("Cache")
        .description("Songs you stream are kept here so they replay without the server. The least recently played go first once the limit is reached. Songs you download stay outside the limit.")
        .build();
    let limit = adw::SpinRow::with_range(
        f64::from(REMOTE_CACHE_CAP_MIN_GB),
        f64::from(REMOTE_CACHE_CAP_MAX_GB),
        1.0,
    );
    limit.set_title("Cache Limit (GB)");
    limit.set_value(f64::from(ui.core.config.borrow().remote_cache_cap_gb));
    let usage = adw::ActionRow::builder().title("In Use").build();
    render_usage(&usage);
    {
        let ui = Rc::clone(ui);
        let usage = usage.clone();
        limit.connect_value_notify(move |row| {
            ui.core.config.borrow_mut().remote_cache_cap_gb = row.value().round() as u32;
            ui.core.save_config();
            let cap = ui.core.config.borrow().remote_cache_cap_bytes();
            if let Some(remote) = crate::remote::handle() {
                remote.set_cap_bytes(cap);
            }
            render_usage(&usage);
        });
    }
    group.add(&download_quality_row(ui));
    group.add(&limit);
    group.add(&usage);
    group
}

/// Original File, AAC 256 kbps or AAC 128 kbps for the songs downloaded from now on.
fn download_quality_row(ui: &Rc<Ui>) -> adw::ComboRow {
    use flaccy_shared::remote::download_quality::DownloadQuality;
    let model = gtk::StringList::new(&DownloadQuality::ALL.map(download_quality_name));
    let row = adw::ComboRow::builder()
        .title("Download Quality")
        .model(&model)
        .build();
    let current = ui.core.config.borrow().remote_download_quality();
    row.set_selected(DownloadQuality::ALL.iter().position(|quality| *quality == current).unwrap_or(1) as u32);
    row.set_subtitle(download_quality_detail(current));
    show_whole_value(&row);
    crate::ui::press::say_choice(&row);
    {
        let ui = Rc::clone(ui);
        row.connect_selected_notify(move |row| {
            let quality = DownloadQuality::ALL
                .get(row.selected() as usize)
                .copied()
                .unwrap_or(flaccy_shared::remote::download_quality::DEFAULT_QUALITY);
            ui.core.config.borrow_mut().remote_download_quality = quality.stored_name().to_string();
            ui.core.save_config();
            if let Some(remote) = crate::remote::handle() {
                remote.set_download_quality(quality);
            }
            row.set_subtitle(download_quality_detail(quality));
            crate::logger::info("remote", &format!("download quality set to {}", quality.stored_name()));
        });
    }
    row
}

/// Shows a row's chosen value whole. The row's own look cuts it to a few letters in a narrow window, where the sentence
/// under the title takes the room; the list it opens keeps that look and its tick.
fn show_whole_value(row: &adw::ComboRow) {
    let whole = gtk::SignalListItemFactory::new();
    whole.connect_setup(|_, item| {
        if let Some(item) = item.downcast_ref::<gtk::ListItem>() {
            item.set_child(Some(&gtk::Label::new(None)));
        }
    });
    whole.connect_bind(|_, item| {
        let Some(item) = item.downcast_ref::<gtk::ListItem>() else {
            return;
        };
        let value = item.item().and_downcast::<gtk::StringObject>();
        if let (Some(label), Some(value)) = (item.child().and_downcast::<gtk::Label>(), value) {
            label.set_label(&value.string());
        }
    });
    row.set_list_factory(row.factory().as_ref());
    row.set_factory(Some(&whole));
}

pub(crate) fn download_quality_name(quality: flaccy_shared::remote::download_quality::DownloadQuality) -> &'static str {
    use flaccy_shared::remote::download_quality::DownloadQuality;
    match quality {
        DownloadQuality::Original => "Original File",
        DownloadQuality::Aac256 => "AAC 256 kbps",
        DownloadQuality::Aac128 => "AAC 128 kbps",
    }
}

fn download_quality_detail(quality: flaccy_shared::remote::download_quality::DownloadQuality) -> &'static str {
    use flaccy_shared::remote::download_quality::DownloadQuality;
    match quality {
        DownloadQuality::Original => "Exactly as on the server. Applies to songs you download from now on",
        DownloadQuality::Aac256 => "What AirPods receive, about 2 MB a minute. Applies to songs you download from now on",
        DownloadQuality::Aac128 => "About 1 MB a minute. Applies to songs you download from now on",
    }
}

fn render_usage(row: &adw::ActionRow) {
    let (cached, kept) = crate::remote::handle().map(|remote| remote.usage()).unwrap_or((0, 0));
    row.set_subtitle(&format!(
        "{} cached, {} downloaded",
        format_bytes(cached),
        format_bytes(kept)
    ));
}

pub(crate) fn format_bytes(bytes: u64) -> String {
    const MB: f64 = 1024.0 * 1024.0;
    let megabytes = bytes as f64 / MB;
    if megabytes >= 1024.0 {
        format!("{:.1} GB", megabytes / 1024.0)
    } else {
        format!("{megabytes:.0} MB")
    }
}

#[cfg(test)]
mod tests {
    use super::format_bytes;

    #[test]
    fn sizes_read_in_megabytes_until_a_gigabyte() {
        assert_eq!(format_bytes(0), "0 MB");
        assert_eq!(format_bytes(5 * 1024 * 1024), "5 MB");
        assert_eq!(format_bytes(3 * 1024 * 1024 * 1024), "3.0 GB");
    }
}
