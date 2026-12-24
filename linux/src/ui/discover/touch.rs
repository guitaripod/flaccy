//! How the pointer, a finger and the keys reach something of Discover's that
//! draws itself: a press opens it, a second button, a long press or the Menu
//! key opens its menu.

use gtk::prelude::*;
use gtk::{gdk, glib};
use std::rc::Rc;

/// What a widget does when it is reached.
pub struct Touch<W> {
    pub press: Box<dyn Fn(&W)>,
    /// Opens the menu where the pointer is, or nowhere in particular for the
    /// keys.
    pub menu: Box<dyn Fn(&W, Option<(f64, f64)>)>,
    pub pressed: Box<dyn Fn(&W, bool)>,
    pub hovered: Box<dyn Fn(&W, bool)>,
}

pub fn listen<W: IsA<gtk::Widget>>(widget: &W, touch: Touch<W>) {
    let touch = Rc::new(touch);
    listen_for_presses(widget, &touch);
    listen_for_menus(widget, &touch);
    listen_for_the_pointer(widget, &touch);
    listen_for_keys(widget, &touch);
}

fn listen_for_presses<W: IsA<gtk::Widget>>(widget: &W, touch: &Rc<Touch<W>>) {
    let click = gtk::GestureClick::new();
    let on = widget.downgrade();
    click.connect_pressed({
        let (touch, on) = (Rc::clone(touch), on.clone());
        move |_, _, _, _| {
            if let Some(widget) = on.upgrade() {
                (touch.pressed)(&widget, true);
            }
        }
    });
    click.connect_released({
        let (touch, on) = (Rc::clone(touch), on.clone());
        move |click, _, x, y| {
            let Some(widget) = on.upgrade() else { return };
            (touch.pressed)(&widget, false);
            if widget.contains(x, y) {
                click.set_state(gtk::EventSequenceState::Claimed);
                (touch.press)(&widget);
            }
        }
    });
    let touch = Rc::clone(touch);
    click.connect_stopped(move |_| {
        if let Some(widget) = on.upgrade() {
            (touch.pressed)(&widget, false);
        }
    });
    widget.add_controller(click);
}

fn listen_for_menus<W: IsA<gtk::Widget>>(widget: &W, touch: &Rc<Touch<W>>) {
    let second = gtk::GestureClick::builder().button(gdk::BUTTON_SECONDARY).build();
    let on = widget.downgrade();
    second.connect_pressed({
        let (touch, on) = (Rc::clone(touch), on.clone());
        move |click, _, x, y| {
            click.set_state(gtk::EventSequenceState::Claimed);
            if let Some(widget) = on.upgrade() {
                (touch.menu)(&widget, Some((x, y)));
            }
        }
    });
    widget.add_controller(second);
    let long = gtk::GestureLongPress::builder().touch_only(true).build();
    let touch = Rc::clone(touch);
    long.connect_pressed(move |press, x, y| {
        press.set_state(gtk::EventSequenceState::Claimed);
        if let Some(widget) = on.upgrade() {
            (touch.pressed)(&widget, false);
            (touch.menu)(&widget, Some((x, y)));
        }
    });
    widget.add_controller(long);
}

fn listen_for_the_pointer<W: IsA<gtk::Widget>>(widget: &W, touch: &Rc<Touch<W>>) {
    let motion = gtk::EventControllerMotion::new();
    let on = widget.downgrade();
    motion.connect_enter({
        let (touch, on) = (Rc::clone(touch), on.clone());
        move |_, _, _| {
            if let Some(widget) = on.upgrade() {
                (touch.hovered)(&widget, true);
            }
        }
    });
    let touch = Rc::clone(touch);
    motion.connect_leave(move |_| {
        if let Some(widget) = on.upgrade() {
            (touch.hovered)(&widget, false);
        }
    });
    widget.add_controller(motion);
}

fn listen_for_keys<W: IsA<gtk::Widget>>(widget: &W, touch: &Rc<Touch<W>>) {
    let keys = gtk::EventControllerKey::new();
    let (touch, on) = (Rc::clone(touch), widget.downgrade());
    keys.connect_key_pressed(move |_, key, _, modifiers| {
        let Some(widget) = on.upgrade().filter(|widget| widget.is_focus()) else { return glib::Propagation::Proceed };
        match key {
            gdk::Key::Return | gdk::Key::KP_Enter | gdk::Key::space => (touch.press)(&widget),
            gdk::Key::Menu => (touch.menu)(&widget, None),
            gdk::Key::F10 if modifiers.contains(gdk::ModifierType::SHIFT_MASK) => (touch.menu)(&widget, None),
            _ => return glib::Propagation::Proceed,
        }
        glib::Propagation::Stop
    });
    widget.add_controller(keys);
}
