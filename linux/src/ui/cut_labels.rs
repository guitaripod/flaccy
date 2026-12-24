//! A debug look for what does not fit on screen, the Linux side of `tools/layout`: with FLACCY_DEMO_CUT=1 the log names every
//! label that ends in "…", every widget narrower or lower than it can be, every one wider than its window, every row that
//! goes on below its edge and every widget that answers the mouse alone, once each, in every window that is open.

use std::cell::RefCell;
use std::collections::HashSet;

use gtk::glib;
use gtk::prelude::*;

/// Looks through the open windows once a second for as long as the client runs. A finding counts from the second look in a
/// row that has it: words that have just changed are measured anew at once and laid out only with the next frame.
pub fn schedule() {
    let told = RefCell::new(HashSet::new());
    let before = RefCell::new(HashSet::new());
    glib::timeout_add_seconds_local(1, move || {
        let mut found = HashSet::new();
        for window in gtk::Window::list_toplevels() {
            look(&window, window.width(), &mut found);
        }
        for finding in found.intersection(&before.borrow()) {
            if told.borrow_mut().insert(finding.clone()) {
                crate::logger::info("layout", finding);
            }
        }
        before.replace(found);
        glib::ControlFlow::Continue
    });
}

fn look(widget: &gtk::Widget, window: i32, found: &mut HashSet<String>) {
    if !widget.is_mapped() {
        return;
    }
    let layout = cut(widget)
        .or_else(|| squeezed(widget))
        .or_else(|| hanging_out(widget, window))
        .or_else(|| below_the_edge(widget));
    found.extend(layout.into_iter().chain(mouse_only(widget)));
    for child in children(widget) {
        look(&child, window, found);
    }
}

fn children(widget: &gtk::Widget) -> impl Iterator<Item = gtk::Widget> {
    std::iter::successors(widget.first_child(), |child| child.next_sibling())
}

/// Words that end in "…". A story that opens with a few lines goes on behind the Read More under it.
fn cut(widget: &gtk::Widget) -> Option<String> {
    const GOES_ON_BEHIND_A_BUTTON: [&str; 2] = ["artist-about-bio", "discover-story"];
    let label = widget.downcast_ref::<gtk::Label>().filter(|label| label.layout().is_ellipsized())?;
    let is_folded = GOES_ON_BEHIND_A_BUTTON.iter().any(|story| label.has_css_class(story));
    (!is_folded).then(|| format!("cut: {:?} at {} px in {}", label.text(), label.width(), place(widget)))
}

fn has_links(label: &gtk::Label) -> bool {
    label.uses_markup() && label.label().contains("<a href=")
}

/// Something that answers a click and that Tab walks past, since only a mouse can use it: `ui::press` makes such a name, row
/// or card a button. What holds a button or a field of its own is fine, and so is what has one beside it that does the same:
/// the cards of Behind the Song (the line at their foot), the previews of Share Lyrics and of the player (Play and Full
/// Screen) and the picture at the end of a text field (Paste). Words that can be selected answer the keyboard too, and Tab
/// walks through the links in a text one by one.
fn mouse_only(widget: &gtk::Widget) -> Option<String> {
    const HAS_A_BUTTON_BESIDE_IT: [&str; 4] = ["behind-card", "np-comment", "share-preview", "np-video-stage"];
    let plain = [gtk::Box::static_type(), gtk::Label::static_type(), gtk::Picture::static_type(), gtk::Image::static_type()];
    let reached = widget.is_focusable() && !widget.is::<gtk::Box>() && !widget.is::<gtk::Label>()
        || widget.downcast_ref::<gtk::Label>().is_some_and(|label| label.is_selectable() || has_links(label))
        || widget.parent().is_some_and(|parent| parent.is::<gtk::Editable>());
    if !plain.contains(&widget.type_()) && !widget.is::<gtk::DrawingArea>() && !widget.is::<gtk::Overlay>() || reached || holds_focus(widget) {
        return None;
    }
    let controllers = widget.observe_controllers();
    let clicked = (0..controllers.n_items())
        .filter_map(|index| controllers.item(index).and_downcast::<gtk::GestureClick>())
        .any(|click| click.button() <= gtk::gdk::BUTTON_PRIMARY);
    let place = place(widget);
    (clicked && !HAS_A_BUTTON_BESIDE_IT.iter().any(|known| place.contains(known))).then(|| format!("mouse only: {place}"))
}

fn holds_focus(widget: &gtk::Widget) -> bool {
    children(widget).any(|child| child.is_focusable() || holds_focus(&child))
}

/// A window can be made narrower than what is in it, which then hangs out of its end where nobody can reach it. The
/// innermost widget that asks for more than the window is wide is the one to blame, unless it can be scrolled to.
fn hanging_out(widget: &gtk::Widget, window: i32) -> Option<String> {
    let least = |widget: &gtk::Widget| widget.measure(gtk::Orientation::Horizontal, -1).0;
    let needs = least(widget);
    if window <= 0 || needs <= window || children(widget).any(|child| child.is_mapped() && least(&child) > window) {
        return None;
    }
    let scrolls = std::iter::successors(widget.parent(), |inner| inner.parent())
        .filter_map(|around| around.downcast::<gtk::ScrolledWindow>().ok())
        .any(|around| around.hscrollbar_policy() != gtk::PolicyType::Never);
    let widest = |around: &gtk::Widget| children(around).filter(|child| child.is_mapped()).max_by_key(least);
    let trail: String = std::iter::successors(widest(widget), widest)
        .map(|child| format!(", {} for {}", least(&child), name(&child)))
        .collect();
    (!scrolls).then(|| format!("hangs out: needs {needs} px of {window}{trail}, in {}", place(widget)))
}

/// A widget that was handed less room than it can shrink to draws over its neighbours or loses an edge. What scrolls is
/// smaller than what it shows on purpose, and so is what is just sliding in or out. A folded widget with a negative margin
/// has less than no width, which counts as none given.
fn squeezed(widget: &gtk::Widget) -> Option<String> {
    if widget.is::<gtk::Scrollable>() || is_sliding(widget) {
        return None;
    }
    let own = widget.compute_bounds(widget)?;
    let styled = styled_margin(widget);
    let width = own.width().ceil() as i32 + widget.margin_start() + widget.margin_end() + i32::from(styled.left() + styled.right());
    let height = own.height().ceil() as i32 + widget.margin_top() + widget.margin_bottom() + i32::from(styled.top() + styled.bottom());
    let short = |orientation, room: i32, across| {
        let (least, ..) = widget.measure(orientation, i32::max(across, -1));
        (room > 0 && room < least).then_some((room, least))
    };
    if let Some((room, least)) = short(gtk::Orientation::Horizontal, width, -1) {
        return Some(format!("squeezed: {room} px wide, needs {least}, in {}", place(widget)));
    }
    let (room, least) = short(gtk::Orientation::Vertical, height, width)?;
    Some(format!("squeezed: {room} px high, needs {least}, in {}", place(widget)))
}

/// A row that scrolls sideways alone asks for the height its content has when nobody limits its width. Words that wrap at
/// the width they get then go on below the row's edge, where neither the wheel nor a scroll bar reaches them.
fn below_the_edge(widget: &gtk::Widget) -> Option<String> {
    let row = widget
        .downcast_ref::<gtk::ScrolledWindow>()
        .filter(|row| row.vscrollbar_policy() == gtk::PolicyType::Never)?;
    let height = row.vadjustment();
    let hidden = (height.upper() - height.page_size()).round() as i32;
    (hidden > 0).then(|| format!("below the edge: {hidden} px, in {}", place(widget)))
}

fn is_sliding(widget: &gtk::Widget) -> bool {
    std::iter::successors(Some(widget.clone()), |inner| inner.parent())
        .filter_map(|around| around.downcast::<gtk::Revealer>().ok())
        .any(|revealer| revealer.is_child_revealed() != revealer.reveals_child())
}

/// The margin the style sheet gives a widget, which only the old style context tells.
#[allow(deprecated)]
fn styled_margin(widget: &gtk::Widget) -> gtk::Border {
    widget.style_context().margin()
}

/// The widget and the four around it, each by its CSS name and classes.
fn place(widget: &gtk::Widget) -> String {
    std::iter::successors(Some(widget.clone()), |inner| inner.parent())
        .take(5)
        .map(|widget| name(&widget))
        .collect::<Vec<_>>()
        .join(" < ")
}

fn name(widget: &gtk::Widget) -> String {
    let classes: String = widget.css_classes().iter().map(|class| format!(".{class}")).collect();
    format!("{}{classes}", widget.css_name())
}
