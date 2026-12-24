//! Names, rows and cards that lead somewhere, as real buttons and rows: Tab reaches them, Enter and Space press them, and a
//! screen reader says what they are. A plain box or label with a click gesture gives a mouse the same and everybody else
//! nothing: Tab walks past a box even where it may take the focus.

use adw::prelude::*;

/// A name that leads somewhere, an artist or an album: a button that looks like the label in it and nothing more. It
/// stands where the label would, as wide as the text, and is there only while the label is.
pub fn link(label: &gtk::Label, tooltip: &str) -> gtk::Button {
    let link = pressable(label);
    link.add_css_class("nav-link");
    link.set_halign(gtk::Align::Start);
    link.set_tooltip_text(Some(tooltip));
    label.bind_property("visible", &link, "visible").sync_create().build();
    label
        .bind_property("label", &link, "sensitive")
        .transform_to(|_, text: String| Some(!text.is_empty()))
        .sync_create()
        .build();
    link
}

/// Takes a label's line away while it has no words, so that what stands with it is centred on what is there.
pub fn gone_while_empty(label: &gtk::Label) {
    label
        .bind_property("label", label, "visible")
        .transform_to(|_, text: String| Some(!text.is_empty()))
        .sync_create()
        .build();
}

/// A row of a list, named after what stands in it.
pub fn row(content: &impl IsA<gtk::Widget>) -> gtk::ListBoxRow {
    let row = gtk::ListBoxRow::builder().child(content).build();
    named_by_content(&row);
    row
}

/// A row that only keeps room above or below the others, so that the first and the last of them can stand anywhere on the
/// page: the keyboard stops on none, and a screen reader hears of none.
pub fn room(content: &impl IsA<gtk::Widget>) -> gtk::ListBoxRow {
    gtk::ListBoxRow::builder()
        .child(content)
        .activatable(false)
        .selectable(false)
        .focusable(false)
        .accessible_role(gtk::AccessibleRole::Presentation)
        .build()
}

/// Has the keyboard enter `list` at `row`, what plays now, and not at a first row far above it. That is the one row of the
/// list that can be selected, so walking on from it leaves the mark where it is; the style sheet draws nothing for it.
pub fn enter_at(list: &gtk::ListBox, row: &gtk::ListBoxRow) {
    let before = list.selected_row();
    row.set_selectable(true);
    list.select_row(Some(row));
    if let Some(before) = before.filter(|before| before != row) {
        before.set_selectable(false);
    }
}

/// The row of `list` the keyboard stands on, or on something in it.
pub fn entered_row(list: &gtk::ListBox) -> Option<gtk::ListBoxRow> {
    let focus = gtk::prelude::RootExt::focus(&list.root()?)?;
    std::iter::successors(Some(focus), |inner| inner.parent())
        .find_map(|around| around.downcast::<gtk::ListBoxRow>().ok())
        .filter(|row| row.parent().as_ref() == Some(list.upcast_ref()))
}

/// Names `widget` for a screen reader where nothing on it does, such as a field: the words it shows while it is empty are
/// no name.
pub fn named(widget: &impl IsA<gtk::Widget>, name: &str) {
    let widget = widget.upcast_ref::<gtk::Widget>();
    widget.update_property(&[gtk::accessible::Property::Label(name)]);
}

/// Names `widget` for a screen reader after the labels in it, a song's row by its title, artist and length, and keeps up
/// with what they say. A button does that by itself; a row of a list and a toggle do not. What can be pressed inside has a
/// name of its own and is left out.
pub fn named_by_content(widget: &impl IsA<gtk::Widget>) {
    let widget = widget.upcast_ref::<gtk::Widget>();
    let labels = labels_in(widget);
    let labels: Vec<&gtk::Accessible> = labels.iter().map(|label| label.upcast_ref()).collect();
    widget.update_relation(&[gtk::accessible::Relation::LabelledBy(&labels)]);
}

/// Names a row that unfolds after its title, and keeps up with it. The rows inside it have names of their own.
pub fn named_by_title(row: &adw::ExpanderRow) {
    let name = |row: &adw::ExpanderRow| named(row, &row.title());
    name(row);
    row.connect_title_notify(name);
}

/// Has a row that opens a list say the value it holds, then what stands under its title: a screen reader hears nothing of
/// the choice otherwise.
pub fn say_choice(row: &adw::ComboRow) {
    row.upcast_ref::<gtk::Widget>().reset_relation(gtk::AccessibleRelation::DescribedBy);
    let say = |row: &adw::ComboRow| {
        let choice = row.selected_item().and_downcast::<gtk::StringObject>().map(|choice| choice.string());
        let told: Vec<_> = choice.into_iter().chain(row.subtitle()).filter(|text| !text.is_empty()).collect();
        let row = row.upcast_ref::<gtk::Widget>();
        row.update_property(&[gtk::accessible::Property::Description(&told.join(". "))]);
    };
    say(row);
    row.connect_selected_item_notify(say);
    row.connect_subtitle_notify(say);
}

fn labels_in(widget: &gtk::Widget) -> Vec<gtk::Label> {
    let children = std::iter::successors(widget.first_child(), |child| child.next_sibling());
    children
        .filter(|child| !child.is::<gtk::Button>() && !child.is::<gtk::MenuButton>())
        .flat_map(|child| match child.downcast::<gtk::Label>() {
            Ok(label) => vec![label],
            Err(child) => labels_in(&child),
        })
        .collect()
}

/// Something that is pressed as a whole, a row or a picture, without the look of a button but for the ring the keyboard
/// draws around it.
pub fn pressable(content: &impl IsA<gtk::Widget>) -> gtk::Button {
    let button = button(content);
    button.add_css_class("pressable");
    button
}

/// A card that is pressed as a whole.
pub fn card(content: &impl IsA<gtk::Widget>) -> gtk::Button {
    let button = button(content);
    button.add_css_class("card");
    button
}

/// A click leaves the focus where it was, so Space still plays and pauses after it.
fn button(content: &impl IsA<gtk::Widget>) -> gtk::Button {
    let button = gtk::Button::builder().child(content).focus_on_click(false).build();
    button.set_cursor_from_name(Some("pointer"));
    button
}
