//! The window of the floating lyrics. Wayland lets no app keep a window of its
//! own over the others, so this is an X11 one, which every desktop shows and
//! keeps on top, KDE's and GNOME's Wayland sessions included. It lives on a
//! thread of its own and is drawn on the processor, only while something moves.

use super::paint::{rounded, Film, Painter};
use cairo::{Context, Format, ImageSurface};
use flaccy_shared::lyrics::FloatingMoment;
use std::error::Error;
use std::io::{Read, Write};
use std::os::fd::AsRawFd;
use std::os::unix::net::UnixStream;
use std::sync::mpsc::{channel, Receiver, Sender};
use std::time::{Duration, Instant};
use x11rb::connection::{Connection, RequestConnection};
use x11rb::protocol::shape::{ConnectionExt as _, SK, SO};
use x11rb::protocol::xproto::{
    AtomEnum, ButtonIndex, ClientMessageEvent, ClipOrdering, ColormapAlloc, ConfigureNotifyEvent, ConnectionExt as _, CreateGCAux, CreateWindowAux,
    EventMask, ImageFormat, PropMode, VisualClass, WindowClass,
};
use x11rb::protocol::Event;
use x11rb::resource_manager::new_from_default;
use x11rb::rust_connection::RustConnection;
use x11rb::wrapper::ConnectionExt as _;

/// A frame while the words move.
const FRAME: Duration = Duration::from_millis(16);
const DOUBLE_CLICK: u32 = 400;
/// How far the pointer goes before a press is a drag, how wide the edge that
/// resizes is, and how large the buttons are, in unscaled pixels.
const DRAG: f64 = 4.0;
const EDGE: f64 = 9.0;
const BUTTON: f64 = 24.0;
const BUTTON_GAP: f64 = 6.0;
const BUTTON_INSET: f64 = 8.0;
const FIRST_SIZE: (f64, f64) = (460.0, 150.0);
const LEAST_SIZE: (f64, f64) = (220.0, 64.0);
const MARGIN: f64 = 24.0;
const MOVE_BY_POINTER: u32 = 8;

x11rb::atom_manager! {
    Atoms: AtomsCookie {
        _NET_WM_NAME,
        UTF8_STRING,
        _NET_WM_STATE,
        _NET_WM_STATE_ABOVE,
        _NET_WM_STATE_STICKY,
        _NET_WM_STATE_SKIP_TASKBAR,
        _NET_WM_STATE_SKIP_PAGER,
        _NET_WM_STATE_DEMANDS_ATTENTION,
        _NET_WM_USER_TIME,
        _NET_WM_PID,
        _NET_WM_MOVERESIZE,
        _MOTIF_WM_HINTS,
        WM_PROTOCOLS,
        WM_DELETE_WINDOW,
        WM_HINTS,
        WM_NORMAL_HINTS,
        WM_SIZE_HINTS,
    }
}

/// Where the window stands on the desktop, in real pixels.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Place {
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
}

impl Place {
    pub fn encode(self) -> String {
        format!("{},{},{},{}", self.x, self.y, self.width, self.height)
    }

    pub fn decode(text: &str) -> Option<Self> {
        let mut parts = text.split(',').map(str::trim);
        let place = Self {
            x: parts.next()?.parse().ok()?,
            y: parts.next()?.parse().ok()?,
            width: parts.next()?.parse().ok()?,
            height: parts.next()?.parse().ok()?,
        };
        (parts.next().is_none() && (64..=8192).contains(&place.width) && (32..=8192).contains(&place.height)).then_some(place)
    }

    /// Whether enough of it is on a desktop this large to be found again.
    fn is_in_sight(self, width: i32, height: i32) -> bool {
        self.x + self.width as i32 > 60 && self.x < width - 60 && self.y > -10 && self.y < height - 30
    }
}

/// How solid the ground is and whether clicks go through the window.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Manner {
    pub ground: f64,
    pub lets_clicks_through: bool,
}

/// Where the song is, and when it was there.
#[derive(Clone, Copy, Debug)]
pub struct Clock {
    pub position: f64,
    pub at: Instant,
    pub plays: bool,
}

impl Clock {
    fn now(&self) -> f64 {
        self.position + if self.plays { self.at.elapsed().as_secs_f64() } else { 0.0 }
    }
}

enum Order {
    Film(Box<Film>),
    Clock(Clock),
    Manner(Manner),
    Close,
}

/// What a person did in the window.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Deed {
    Close,
    PlayPause,
    Open,
    Moved(Place),
    /// The window could not be made, or the desktop took it away.
    Failed,
}

/// The app's end of an open window. Dropping it closes the window.
pub struct Handle {
    orders: Sender<Order>,
    wake: UnixStream,
}

impl Handle {
    pub fn open(film: Film, clock: Clock, manner: Manner, place: Option<Place>, deeds: async_channel::Sender<Deed>) -> std::io::Result<Self> {
        let (orders, inbox) = channel();
        let (wake, sleeper) = UnixStream::pair()?;
        sleeper.set_nonblocking(true)?;
        wake.set_nonblocking(true)?;
        std::thread::Builder::new().name("floating-lyrics".into()).spawn(move || {
            let run = Floating::new(film, clock, manner, place, deeds.clone()).and_then(|window| window.run(&inbox, &sleeper));
            if let Err(error) = run {
                crate::logger::warn("ui", &format!("the floating lyrics have no window: {error}"));
                let _ = deeds.send_blocking(Deed::Failed);
            }
        })?;
        Ok(Self { orders, wake })
    }

    pub fn show(&self, film: Film) {
        self.order(Order::Film(Box::new(film)));
    }

    pub fn set_clock(&self, clock: Clock) {
        self.order(Order::Clock(clock));
    }

    pub fn set_manner(&self, manner: Manner) {
        self.order(Order::Manner(manner));
    }

    fn order(&self, order: Order) {
        if self.orders.send(order).is_ok() {
            let _ = (&self.wake).write(&[1]);
        }
    }
}

impl Drop for Handle {
    fn drop(&mut self) {
        self.order(Order::Close);
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Button {
    Close,
    PlayPause,
    Open,
}

const BUTTONS: [Button; 3] = [Button::Close, Button::PlayPause, Button::Open];

struct Press {
    x: i16,
    y: i16,
    edge: Option<u32>,
}

struct Floating {
    connection: RustConnection,
    atoms: Atoms,
    root: u32,
    window: u32,
    gc: u32,
    scale: f64,
    place: Place,
    film: Film,
    clock: Clock,
    manner: Manner,
    painter: Option<Painter>,
    drawn: Option<FloatingMoment>,
    hovered: bool,
    press: Option<Press>,
    last_click: u32,
    deeds: async_channel::Sender<Deed>,
}

type Outcome<T> = Result<T, Box<dyn Error>>;

impl Floating {
    fn new(film: Film, clock: Clock, manner: Manner, place: Option<Place>, deeds: async_channel::Sender<Deed>) -> Outcome<Self> {
        let (connection, index) = x11rb::connect(None)?;
        let atoms = Atoms::new(&connection)?.reply()?;
        let screen = connection.setup().roots[index].clone();
        let scale = desktop_scale(&connection);
        let (across, down) = (i32::from(screen.width_in_pixels), i32::from(screen.height_in_pixels));
        let place = place.filter(|place| place.is_in_sight(across, down)).unwrap_or_else(|| first_place(&connection, screen.root, (across, down), scale));
        let visual = screen
            .allowed_depths
            .iter()
            .filter(|depth| depth.depth == 32)
            .flat_map(|depth| &depth.visuals)
            .find(|visual| visual.class == VisualClass::TRUE_COLOR)
            .ok_or("the desktop has no see-through windows")?
            .visual_id;
        let (colormap, window, gc) = (connection.generate_id()?, connection.generate_id()?, connection.generate_id()?);
        connection.create_colormap(ColormapAlloc::NONE, colormap, screen.root, visual)?;
        let events = EventMask::EXPOSURE
            | EventMask::STRUCTURE_NOTIFY
            | EventMask::BUTTON_PRESS
            | EventMask::BUTTON_RELEASE
            | EventMask::BUTTON1_MOTION
            | EventMask::ENTER_WINDOW
            | EventMask::LEAVE_WINDOW;
        connection.create_window(
            32,
            window,
            screen.root,
            place.x as i16,
            place.y as i16,
            place.width as u16,
            place.height as u16,
            0,
            WindowClass::INPUT_OUTPUT,
            visual,
            &CreateWindowAux::new().event_mask(events).colormap(colormap).border_pixel(0),
        )?;
        connection.create_gc(gc, window, &CreateGCAux::new())?;
        let made = Self {
            connection,
            atoms,
            root: screen.root,
            window,
            gc,
            scale,
            place,
            film,
            clock,
            manner,
            painter: None,
            drawn: None,
            hovered: false,
            press: None,
            last_click: 0,
            deeds,
        };
        made.introduce()?;
        made.apply_clicks()?;
        made.connection.map_window(window)?;
        made.connection.flush()?;
        Ok(made)
    }

    /// Tells the desktop what kind of window this is: over the others, on every
    /// workspace, in no list of windows, without a frame and never given the
    /// keyboard.
    fn introduce(&self) -> Outcome<()> {
        let (connection, atoms, window) = (&self.connection, &self.atoms, self.window);
        connection.change_property8(PropMode::REPLACE, window, atoms._NET_WM_NAME, atoms.UTF8_STRING, super::TITLE.as_bytes())?;
        connection.change_property8(PropMode::REPLACE, window, AtomEnum::WM_CLASS, AtomEnum::STRING, b"flaccy-floating-lyrics\0cc.midgarcorp.Flaccy\0")?;
        let states = [atoms._NET_WM_STATE_ABOVE, atoms._NET_WM_STATE_STICKY, atoms._NET_WM_STATE_SKIP_TASKBAR, atoms._NET_WM_STATE_SKIP_PAGER];
        connection.change_property32(PropMode::REPLACE, window, atoms._NET_WM_STATE, AtomEnum::ATOM, &states)?;
        connection.change_property32(PropMode::REPLACE, window, atoms.WM_PROTOCOLS, AtomEnum::ATOM, &[atoms.WM_DELETE_WINDOW])?;
        connection.change_property32(PropMode::REPLACE, window, atoms._NET_WM_USER_TIME, AtomEnum::CARDINAL, &[0])?;
        connection.change_property32(PropMode::REPLACE, window, atoms._NET_WM_PID, AtomEnum::CARDINAL, &[std::process::id()])?;
        connection.change_property32(PropMode::REPLACE, window, atoms._MOTIF_WM_HINTS, atoms._MOTIF_WM_HINTS, &[2, 0, 0, 0, 0])?;
        connection.change_property32(PropMode::REPLACE, window, atoms.WM_HINTS, atoms.WM_HINTS, &[1, 0, 0, 0, 0, 0, 0, 0, 0])?;
        let (x, y) = (self.place.x as u32, self.place.y as u32);
        let least = ((LEAST_SIZE.0 * self.scale) as u32, (LEAST_SIZE.1 * self.scale) as u32);
        let placed_by_the_person_with_a_least_size = 1 | 2 | 16;
        let mut hints = [0u32; 18];
        hints[..7].copy_from_slice(&[placed_by_the_person_with_a_least_size, x, y, self.place.width, self.place.height, least.0, least.1]);
        connection.change_property32(PropMode::REPLACE, window, atoms.WM_NORMAL_HINTS, atoms.WM_SIZE_HINTS, &hints)?;
        Ok(())
    }

    fn run(mut self, inbox: &Receiver<Order>, sleeper: &UnixStream) -> Outcome<()> {
        loop {
            while let Ok(order) = inbox.try_recv() {
                match order {
                    Order::Close => return Ok(()),
                    Order::Film(film) => {
                        self.film = *film;
                        self.painter = None;
                    }
                    Order::Clock(clock) => {
                        let pressed = clock.plays != self.clock.plays;
                        self.clock = clock;
                        if pressed && self.hovered {
                            self.drawn = None;
                        }
                    }
                    Order::Manner(manner) => {
                        self.manner = manner;
                        self.painter = None;
                        self.apply_clicks()?;
                    }
                }
            }
            while let Some(event) = self.connection.poll_for_event()? {
                if !self.take(&event)? {
                    return Ok(());
                }
            }
            self.draw()?;
            self.connection.flush()?;
            self.sleep(sleeper)?;
        }
    }

    /// Sleeps until an order, an event or the next thing that is due to move.
    fn sleep(&self, mut sleeper: &UnixStream) -> Outcome<()> {
        let now = self.clock.now();
        let nap = if self.drawn.as_ref().is_some_and(FloatingMoment::moves) && self.clock.plays {
            Some(FRAME)
        } else if self.clock.plays {
            self.film.timeline.next_change(now).map(|at| Duration::from_secs_f64((at - now).clamp(0.002, 60.0)))
        } else {
            None
        };
        let timeout = nap.map_or(-1, |nap| nap.as_millis().clamp(1, 60_000) as i32);
        let mut waits = [self.connection.stream().as_raw_fd(), sleeper.as_raw_fd()].map(|fd| libc::pollfd { fd, events: libc::POLLIN, revents: 0 });
        // SAFETY: `waits` holds two descriptors that outlive the call.
        let woken = unsafe { libc::poll(waits.as_mut_ptr(), waits.len() as libc::nfds_t, timeout) };
        if woken < 0 {
            let error = std::io::Error::last_os_error();
            if error.kind() != std::io::ErrorKind::Interrupted {
                return Err(error.into());
            }
        }
        let mut bytes = [0u8; 64];
        while matches!(sleeper.read(&mut bytes), Ok(count) if count > 0) {}
        Ok(())
    }

    /// `false` once the window is to go.
    fn take(&mut self, event: &Event) -> Outcome<bool> {
        match event {
            Event::Expose(_) => self.drawn = None,
            Event::ConfigureNotify(configured) => self.settle(configured)?,
            Event::MapNotify(_) => self.ask_for_no_attention()?,
            Event::EnterNotify(_) => self.hover(true),
            Event::LeaveNotify(_) => self.hover(false),
            Event::ButtonPress(press) if press.detail == u8::from(ButtonIndex::M1) => {
                self.press = Some(Press { x: press.event_x, y: press.event_y, edge: self.edge_at(press.event_x, press.event_y) });
            }
            Event::MotionNotify(motion) => {
                let gone = self.press.as_ref().map(|press| f64::from((motion.event_x - press.x).abs().max((motion.event_y - press.y).abs())));
                if gone.is_some_and(|gone| gone > DRAG * self.scale) {
                    if let Some(press) = self.press.take() {
                        self.hand_over(press.edge.unwrap_or(MOVE_BY_POINTER), motion.root_x, motion.root_y)?;
                    }
                }
            }
            Event::ButtonRelease(release) if release.detail == u8::from(ButtonIndex::M1) && self.press.take().is_some() => {
                let was_twice = release.time.wrapping_sub(self.last_click) < DOUBLE_CLICK;
                self.last_click = release.time;
                match self.button_at(release.event_x, release.event_y) {
                    Some(Button::Close) => self.tell(Deed::Close),
                    Some(Button::PlayPause) => self.tell(Deed::PlayPause),
                    Some(Button::Open) => self.tell(Deed::Open),
                    None if was_twice => self.tell(Deed::Open),
                    None => {}
                }
            }
            Event::ClientMessage(message) if message.data.as_data32()[0] == self.atoms.WM_DELETE_WINDOW => self.tell(Deed::Close),
            Event::DestroyNotify(_) => {
                self.tell(Deed::Close);
                return Ok(false);
            }
            _ => {}
        }
        Ok(true)
    }

    fn tell(&self, deed: Deed) {
        let _ = self.deeds.try_send(deed);
    }

    fn hover(&mut self, hovered: bool) {
        if self.hovered != hovered {
            self.hovered = hovered;
            self.drawn = None;
        }
    }

    fn settle(&mut self, configured: &ConfigureNotifyEvent) -> Outcome<()> {
        let corner = self.connection.translate_coordinates(self.window, self.root, 0, 0)?.reply()?;
        let place = Place {
            x: i32::from(corner.dst_x),
            y: i32::from(corner.dst_y),
            width: u32::from(configured.width),
            height: u32::from(configured.height),
        };
        if (place.width, place.height) != (self.place.width, self.place.height) {
            self.painter = None;
        }
        if place != self.place {
            self.place = place;
            self.tell(Deed::Moved(place));
        }
        Ok(())
    }

    /// KDE marks a new window that it gives no keyboard as one that wants to be
    /// looked at, which this one never does.
    fn ask_for_no_attention(&self) -> Outcome<()> {
        let (remove, from_an_app) = (0, 1);
        let data = [remove, self.atoms._NET_WM_STATE_DEMANDS_ATTENTION, 0, from_an_app, 0];
        self.ask_the_desktop(self.atoms._NET_WM_STATE, data)
    }

    fn ask_the_desktop(&self, kind: u32, data: [u32; 5]) -> Outcome<()> {
        let message = ClientMessageEvent::new(32, self.window, kind, data);
        self.connection.send_event(false, self.root, EventMask::SUBSTRUCTURE_REDIRECT | EventMask::SUBSTRUCTURE_NOTIFY, message)?;
        Ok(())
    }

    /// Lets the desktop move or resize the window with the pointer that is down
    /// on it.
    fn hand_over(&mut self, direction: u32, x: i16, y: i16) -> Outcome<()> {
        self.connection.ungrab_pointer(x11rb::CURRENT_TIME)?;
        let from_an_app = 1;
        let data = [x as u32, y as u32, direction, u32::from(u8::from(ButtonIndex::M1)), from_an_app];
        self.ask_the_desktop(self.atoms._NET_WM_MOVERESIZE, data)
    }

    /// Which edge or corner a point is on, numbered as the desktop does.
    fn edge_at(&self, x: i16, y: i16) -> Option<u32> {
        edge_at((f64::from(x), f64::from(y)), (f64::from(self.place.width), f64::from(self.place.height)), EDGE * self.scale)
    }

    fn button_at(&self, x: i16, y: i16) -> Option<Button> {
        let step = (BUTTON + BUTTON_GAP) * self.scale;
        let (x, y) = (f64::from(x) - BUTTON_INSET * self.scale, f64::from(y) - BUTTON_INSET * self.scale);
        let size = BUTTON * self.scale;
        if x < 0.0 || !(0.0..size).contains(&y) || x % step > size {
            return None;
        }
        BUTTONS.get((x / step) as usize).copied()
    }

    /// Leaves every click to what is under the window, or takes them again.
    fn apply_clicks(&self) -> Outcome<()> {
        if self.manner.lets_clicks_through {
            self.connection.shape_rectangles(SO::SET, SK::INPUT, ClipOrdering::UNSORTED, self.window, 0, 0, &[])?;
        } else {
            self.connection.shape_mask(SO::SET, SK::INPUT, self.window, 0, 0, x11rb::NONE)?;
        }
        Ok(())
    }

    fn draw(&mut self) -> Outcome<()> {
        let (width, height) = (self.place.width as i32, self.place.height as i32);
        if self.painter.is_none() {
            self.painter = Some(Painter::new(self.film.clone(), width, height, self.manner.ground));
            self.drawn = None;
        }
        let Some(painter) = self.painter.as_mut() else { return Ok(()) };
        let moment = painter.film().timeline.moment(self.clock.now());
        if self.drawn.as_ref() == Some(&moment) {
            return Ok(());
        }
        let mut surface = ImageSurface::create(Format::ARgb32, width, height)?;
        {
            let cr = Context::new(&surface)?;
            painter.paint(&cr, &moment, self.manner.ground);
            if self.hovered && !self.manner.lets_clicks_through {
                draw_buttons(&cr, self.scale, self.clock.plays);
            }
        }
        self.drawn = Some(moment);
        let pixels = surface.data()?;
        self.put(&pixels, width, height)
    }

    /// Hands the picture over in bands no larger than one request may be.
    fn put(&self, pixels: &[u8], width: i32, height: i32) -> Outcome<()> {
        let row = width as usize * 4;
        let rows = ((self.connection.maximum_request_bytes() - 64) / row).clamp(1, height as usize);
        for (band, data) in pixels.chunks(row * rows).enumerate() {
            let (top, down) = (band * rows, data.len() / row);
            self.connection.put_image(ImageFormat::Z_PIXMAP, self.window, self.gc, width as u16, down as u16, 0, top as i16, 0, 32, data)?;
        }
        Ok(())
    }
}

/// How much larger than usual the desktop wants its windows.
fn desktop_scale(connection: &RustConnection) -> f64 {
    let dpi = new_from_default(connection).ok().and_then(|resources| resources.get_value::<f64>("Xft.dpi", "").ok().flatten());
    (dpi.unwrap_or(96.0) / 96.0).clamp(1.0, 4.0)
}

/// The foot of the screen the pointer is on, at the right, clear of a panel.
fn first_place(connection: &RustConnection, root: u32, desktop: (i32, i32), scale: f64) -> Place {
    use x11rb::protocol::randr::ConnectionExt as _;
    let pointer = connection.query_pointer(root).ok().and_then(|cookie| cookie.reply().ok()).map_or((0, 0), |at| (at.root_x, at.root_y));
    let screens = connection.randr_get_monitors(root, true).ok().and_then(|cookie| cookie.reply().ok()).map(|reply| reply.monitors).unwrap_or_default();
    let (left, top, across, down) = screens
        .iter()
        .find(|screen| {
            (screen.x..screen.x.saturating_add_unsigned(screen.width)).contains(&pointer.0)
                && (screen.y..screen.y.saturating_add_unsigned(screen.height)).contains(&pointer.1)
        })
        .map_or((0, 0, desktop.0, desktop.1), |screen| (screen.x.into(), screen.y.into(), screen.width.into(), screen.height.into()));
    let (width, height) = ((FIRST_SIZE.0 * scale) as i32, (FIRST_SIZE.1 * scale) as i32);
    let (margin, panel) = ((MARGIN * scale) as i32, (60.0 * scale) as i32);
    Place {
        x: (left + across - width - margin).max(left),
        y: (top + down - height - margin - panel).max(top),
        width: width as u32,
        height: height as u32,
    }
}

fn edge_at((x, y): (f64, f64), (width, height): (f64, f64), edge: f64) -> Option<u32> {
    let side = |at: f64, length: f64| if at < edge { 0 } else if at >= length - edge { 2 } else { 1 };
    match (side(x, width), side(y, height)) {
        (0, 0) => Some(0),
        (1, 0) => Some(1),
        (2, 0) => Some(2),
        (2, 1) => Some(3),
        (2, 2) => Some(4),
        (1, 2) => Some(5),
        (0, 2) => Some(6),
        (0, 1) => Some(7),
        _ => None,
    }
}

fn draw_buttons(cr: &Context, scale: f64, plays: bool) {
    let _ = cr.save();
    cr.scale(scale, scale);
    for (index, button) in BUTTONS.iter().enumerate() {
        let x = BUTTON_INSET + index as f64 * (BUTTON + BUTTON_GAP);
        rounded(cr, x, BUTTON_INSET, BUTTON, BUTTON, BUTTON / 2.0);
        cr.set_source_rgba(0.0, 0.0, 0.0, 0.7);
        let _ = cr.fill();
        draw_sign(cr, *button, plays, x + BUTTON / 2.0, BUTTON_INSET + BUTTON / 2.0);
    }
    let _ = cr.restore();
}

/// A button's sign around its middle.
fn draw_sign(cr: &Context, button: Button, plays: bool, x: f64, y: f64) {
    cr.set_source_rgb(1.0, 1.0, 1.0);
    cr.set_line_width(2.0);
    cr.set_line_cap(cairo::LineCap::Round);
    cr.new_path();
    match button {
        Button::Close => {
            for lean in [-1.0, 1.0] {
                cr.move_to(x - 3.5, y - 3.5 * lean);
                cr.line_to(x + 3.5, y + 3.5 * lean);
            }
            let _ = cr.stroke();
        }
        Button::PlayPause if plays => {
            for side in [-4.0, 1.0] {
                cr.rectangle(x + side, y - 4.5, 3.0, 9.0);
            }
            let _ = cr.fill();
        }
        Button::PlayPause => {
            cr.move_to(x - 3.0, y - 5.0);
            cr.line_to(x + 5.0, y);
            cr.line_to(x - 3.0, y + 5.0);
            cr.close_path();
            let _ = cr.fill();
        }
        Button::Open => {
            rounded(cr, x - 5.0, y - 4.0, 10.0, 8.0, 1.5);
            cr.set_line_width(1.6);
            let _ = cr.stroke();
            cr.move_to(x - 4.5, y - 1.8);
            cr.line_to(x + 4.5, y - 1.8);
            let _ = cr.stroke();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_place_survives_the_settings_file() {
        let place = Place { x: -1200, y: 40, width: 460, height: 150 };
        assert_eq!(Place::decode(&place.encode()), Some(place));
        for broken in ["", "1,2,3", "1,2,3,4,5", "1,2,900000,150", "a,b,c,d", "0,0,10,10"] {
            assert_eq!(Place::decode(broken), None, "{broken}");
        }
    }

    #[test]
    fn a_window_on_a_screen_that_is_gone_comes_back() {
        let place = Place { x: 4000, y: 100, width: 460, height: 150 };
        assert!(!place.is_in_sight(1920, 1080));
        assert!(place.is_in_sight(5760, 1080));
    }

    #[test]
    fn every_edge_has_its_own_direction() {
        let size = (460.0, 150.0);
        let at = |x, y| edge_at((x, y), size, 9.0);
        assert_eq!(at(230.0, 75.0), None);
        assert_eq!([at(1.0, 1.0), at(230.0, 1.0), at(459.0, 1.0), at(459.0, 75.0)], [Some(0), Some(1), Some(2), Some(3)]);
        assert_eq!([at(459.0, 149.0), at(230.0, 149.0), at(1.0, 149.0), at(1.0, 75.0)], [Some(4), Some(5), Some(6), Some(7)]);
    }

    #[test]
    fn the_clock_stands_while_the_music_does() {
        let then = Instant::now() - Duration::from_secs(5);
        assert_eq!(Clock { position: 30.0, at: then, plays: false }.now(), 30.0);
        assert!(Clock { position: 30.0, at: then, plays: true }.now() >= 35.0);
    }
}
