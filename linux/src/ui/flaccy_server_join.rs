use crate::events::AppEvent;
use crate::server_sync::copy;
use crate::ui::Ui;
use adw::prelude::*;
use flaccy_library::server_sync::WaitingDevice;
use gtk::glib;
use std::cell::RefCell;
use std::rc::Rc;

const ALLOW: &str = "allow";
const DENY: &str = "deny";
/// Closing the question any other way leaves it unanswered on the server and is not asked again here.
const LATER: &str = "later";

/// The question on screen: which device it is about, and its dialog.
type Shown = Rc<RefCell<Option<(String, glib::WeakRef<adw::AlertDialog>)>>>;

/// Asks the person about each device that wants to join their Flaccy Server, for as long as the window lives.
pub fn ask_when_asked(ui: &Rc<Ui>) {
    let weak = Rc::downgrade(ui);
    let shown: Shown = Rc::default();
    follow(ui, &shown);
    ui.core.hub.clone().subscribe_widget(&ui.window, move |_, event| {
        if let (AppEvent::ServerJoinQuestion, Some(ui)) = (event, weak.upgrade()) {
            follow(&ui, &shown);
        }
    });
}

/// Brings the screen in line with the question that is open now, or with none.
fn follow(ui: &Rc<Ui>, shown: &Shown) {
    let question = ui.core.server_sync.get().and_then(|service| service.join_question());
    let current = shown.borrow().as_ref().map(|(id, _)| id.clone());
    if current == question.as_ref().map(|device| device.id.clone()) {
        return;
    }
    if let Some((_, dialog)) = shown.take() {
        if let Some(dialog) = dialog.upgrade() {
            dialog.force_close();
        }
    }
    if let Some(device) = question {
        ask(ui, shown, &device);
    }
}

fn ask(ui: &Rc<Ui>, shown: &Shown, device: &WaitingDevice) {
    let server = ui.core.server_sync.get().map(|service| service.name()).unwrap_or_default();
    let dialog = adw::AlertDialog::builder()
        .heading(copy::join_title(&device.name))
        .body(copy::join_body(&server, &device.code))
        .close_response(LATER)
        .default_response(ALLOW)
        .build();
    dialog.add_response(DENY, copy::JOIN_DENY);
    dialog.add_response(ALLOW, copy::JOIN_ALLOW);
    dialog.set_response_appearance(ALLOW, adw::ResponseAppearance::Suggested);
    let weak = Rc::downgrade(ui);
    let open = Rc::downgrade(shown);
    let device = device.clone();
    *shown.borrow_mut() = Some((device.id.clone(), dialog.downgrade()));
    dialog.connect_response(None, move |_, response| {
        let is_open = open.upgrade().is_some_and(|open| {
            let is_open = open.borrow().as_ref().is_some_and(|(id, _)| *id == device.id);
            if is_open {
                open.take();
            }
            is_open
        });
        if let (true, Some(ui)) = (is_open, weak.upgrade()) {
            answer(&ui, &device, response);
        }
    });
    dialog.present(Some(&ui.window));
}

fn answer(ui: &Rc<Ui>, device: &WaitingDevice, response: &str) {
    let Some(service) = ui.core.server_sync.get().cloned() else {
        return;
    };
    if response == LATER {
        service.put_join_aside(&device.id);
        return;
    }
    let allow = response == ALLOW;
    let weak = Rc::downgrade(ui);
    let device = device.clone();
    glib::spawn_future_local(async move {
        let answered = service.answer_join(&device.id, allow).await;
        let Some(ui) = weak.upgrade() else { return };
        match answered {
            Ok(()) if allow => ui.core.toast(&copy::join_allowed(&device.name)),
            Ok(()) => {}
            Err(_) => ui.core.toast(copy::JOIN_FAILED),
        }
    });
}
