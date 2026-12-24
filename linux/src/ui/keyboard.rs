//! What single keys do in the main window: Space plays and pauses, and the menu key opens the menu of a right click.

use crate::ui::Ui;
use adw::prelude::*;
use gtk::{gdk, glib, graphene};
use std::cell::Cell;
use std::collections::VecDeque;
use std::rc::Rc;

/// Space plays and pauses wherever the keyboard stands, as on the Mac. Two places keep it for themselves: a text field, and
/// a button someone went to with the keyboard, which it presses. A button clicked with the mouse has the focus as well, and
/// pressing that one again would shuffle or skip where a pause was meant.
pub fn attach_space(ui: &Rc<Ui>) {
    let by_keyboard = Rc::new(Cell::new(false));
    let click = gtk::GestureClick::builder()
        .button(0)
        .propagation_phase(gtk::PropagationPhase::Capture)
        .build();
    click.connect_pressed({
        let by_keyboard = Rc::clone(&by_keyboard);
        move |_, _, _, _| by_keyboard.set(false)
    });
    ui.window.add_controller(click);
    for phase in [gtk::PropagationPhase::Capture, gtk::PropagationPhase::Bubble] {
        let keys = gtk::EventControllerKey::new();
        keys.set_propagation_phase(phase);
        let (ui_ref, by_keyboard) = (Rc::clone(ui), Rc::clone(&by_keyboard));
        keys.connect_key_pressed(move |_, key, _, modifiers| {
            if moves_focus(key, modifiers) {
                by_keyboard.set(true);
            }
            let first = phase == gtk::PropagationPhase::Capture;
            if key != gdk::Key::space
                || is_editing(&ui_ref)
                || ui_ref.window.visible_dialog().is_some()
                || first && keeps_space(&ui_ref, by_keyboard.get())
            {
                return glib::Propagation::Proceed;
            }
            ui_ref.core.toggle_play_pause();
            glib::Propagation::Stop
        });
        ui.window.add_controller(keys);
    }
}

/// Down in the search box goes into the page below it, to the first thing found. Left to itself the arrow takes whatever
/// lies nearest under the box, which with a few results is a button of the player, and Enter then skips a song.
pub fn attach_search_down(search: &gtk::SearchEntry, pages: &adw::NavigationView) {
    let keys = gtk::EventControllerKey::new();
    let pages = pages.clone();
    keys.connect_key_pressed(move |_, key, _, _| {
        let down = matches!(key, gdk::Key::Down | gdk::Key::KP_Down);
        let entered = down && pages.visible_page().is_some_and(|page| page.child_focus(gtk::DirectionType::TabForward));
        if entered { glib::Propagation::Stop } else { glib::Propagation::Proceed }
    });
    search.add_controller(keys);
}

/// Whether the keyboard is typing into a text field, where every key belongs
/// to the text rather than to playback or navigation.
pub fn is_editing(ui: &Ui) -> bool {
    focused(ui).is_some_and(|widget| widget.is::<gtk::Text>() || widget.is::<gtk::Entry>())
}

/// The menu key and Shift+F10 open the menu that a right click on the focused row, tile or name opens.
pub fn attach_menu_key(ui: &Rc<Ui>) {
    let keys = gtk::EventControllerKey::new();
    let ui_ref = Rc::clone(ui);
    keys.connect_key_pressed(move |_, key, _, modifiers| {
        let shifted = modifiers.contains(gdk::ModifierType::SHIFT_MASK);
        if key != gdk::Key::Menu && !(key == gdk::Key::F10 && shifted) {
            return glib::Propagation::Proceed;
        }
        match focused(&ui_ref).filter(open_menu) {
            Some(_) => glib::Propagation::Stop,
            None => glib::Propagation::Proceed,
        }
    });
    ui.window.add_controller(keys);
}

fn focused(ui: &Ui) -> Option<gtk::Widget> {
    gtk::prelude::GtkWindowExt::focus(&ui.window)
}

fn moves_focus(key: gdk::Key, modifiers: gdk::ModifierType) -> bool {
    let arrow = matches!(key, gdk::Key::Up | gdk::Key::Down | gdk::Key::Left | gdk::Key::Right)
        && !modifiers.intersects(gdk::ModifierType::CONTROL_MASK | gdk::ModifierType::SHIFT_MASK);
    arrow || matches!(key, gdk::Key::Tab | gdk::Key::ISO_Left_Tab)
}

fn keeps_space(ui: &Ui, by_keyboard: bool) -> bool {
    let Some(widget) = focused(ui) else { return false };
    let pressed_by_space = widget.is::<gtk::Button>()
        || widget.accessible_role() == gtk::AccessibleRole::Button
        || widget.is::<gtk::CheckButton>()
        || widget.is::<gtk::Switch>()
        || widget.is::<gtk::DropDown>()
        || widget.is::<gtk::Expander>();
    by_keyboard && pressed_by_space || widget.ancestor(gtk::Popover::static_type()).is_some()
}

/// Runs the right click of `widget`, of the nearest thing inside it or of the nearest around it, at the widget's middle: a
/// list puts the focus on its row, and the menu belongs to what the row holds or to the whole list.
fn open_menu(widget: &gtk::Widget) -> bool {
    let around = std::iter::successors(widget.parent(), |inner| inner.parent());
    let Some((host, click)) = inside(widget).chain(around).find_map(|host| Some((host.clone(), right_click(&host)?))) else {
        return false;
    };
    let middle = graphene::Point::new(widget.width() as f32 / 2.0, widget.height() as f32 / 2.0);
    let Some(point) = widget.compute_point(&host, &middle) else {
        return false;
    };
    click.emit_by_name::<()>("pressed", &[&1i32, &f64::from(point.x()), &f64::from(point.y())]);
    true
}

/// `widget` and all it holds, nearest first.
fn inside(widget: &gtk::Widget) -> impl Iterator<Item = gtk::Widget> {
    let mut waiting = VecDeque::from([widget.clone()]);
    std::iter::from_fn(move || {
        let next = waiting.pop_front()?;
        waiting.extend(std::iter::successors(next.first_child(), |child| child.next_sibling()));
        Some(next)
    })
}

fn right_click(widget: &gtk::Widget) -> Option<gtk::GestureClick> {
    let controllers = widget.observe_controllers();
    (0..controllers.n_items())
        .filter_map(|index| controllers.item(index).and_downcast::<gtk::GestureClick>())
        .find(|click| click.button() == gdk::BUTTON_SECONDARY)
}
