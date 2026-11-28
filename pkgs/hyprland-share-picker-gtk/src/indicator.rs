//! Border drawn around a shared screen, region or window while its screencast runs.
//!
//! The portal starts a detached copy of this binary (`--indicator <target>`)
//! before creating the stream, including when a remembered share skips the
//! picker. It watches PipeWire for that stream and exits when its node disappears.
//!
//! Screen recorders such as wf-recorder use the same overlay through
//! `--indicator geometry:<slurp geometry> --watch-pid <pid>`: it follows the
//! process instead of a stream, and the stop badge sends it SIGINT.

use std::{
    collections::{HashMap, HashSet},
    f64::consts::{FRAC_PI_2, PI},
    io::{BufRead, BufReader, Write},
    os::{fd::AsRawFd, unix::process::CommandExt},
    process::{self, Command, Stdio},
    rc::Rc,
    sync::mpsc::{Receiver, Sender, TryRecvError, channel},
    thread,
    time::{Duration, Instant},
};

use gtk4::{Application, DrawingArea, Window, cairo, gdk, gio, glib, prelude::*};
use gtk4_layer_shell::{Edge, KeyboardMode, Layer, LayerShell};

use crate::{
    config::{DEFAULT_HIGHLIGHT_RGBA, load_config, parse_rgba_color},
    css::install_css,
    decoration,
    hyprland::{Client, Monitor, Rect, parse_region_details, query_clients, query_monitors},
};

const INDICATOR_APP_ID: &str = "lol.brkn.HyprlandShareIndicator";
/// How long the share may take to show up as a PipeWire node.
const STREAM_START_TIMEOUT: Duration = Duration::from_secs(20);
/// How long the picker waits for the indicator to snapshot existing streams.
const READY_TIMEOUT: Duration = Duration::from_secs(2);
/// Only the badge follows this; Hyprland draws the window's border itself.
const WINDOW_POLL: Duration = Duration::from_millis(50);
const REGION_POLL: Duration = Duration::from_secs(2);
const PORTAL_BINARY: &str = "xdg-desktop-portal-hyprland";

/// Starts the detached indicator and waits until it has recorded the streams
/// that already exist, so the share's own node cannot slip into that set.
pub fn spawn(target: &str, session_handle: Option<&str>) {
    let Ok(exe) = std::env::current_exe() else {
        return;
    };
    let mut cmd = Command::new(exe);
    cmd.args(["--indicator", target])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        // XDPH reads the picker's stdout and stderr; the indicator must not
        // keep either open.
        .stderr(Stdio::null());
    if let Some(handle) = session_handle {
        cmd.args(["--session-handle", handle]);
    }
    // SAFETY: setsid and close_range are async-signal-safe and touch no
    // Rust state.
    unsafe {
        cmd.pre_exec(|| {
            libc::setsid();
            // XDPH reads the picker's output until every copy of its pipe is
            // closed, and the picker inherits a stray copy above stderr.
            // Without this the indicator keeps it open and the stream only
            // starts once the indicator exits.
            libc::syscall(
                libc::SYS_close_range,
                3u32,
                u32::MAX,
                libc::CLOSE_RANGE_CLOEXEC,
            );
            Ok(())
        });
    }
    let Ok(mut child) = cmd.spawn() else {
        return;
    };
    let Some(stdout) = child.stdout.take() else {
        return;
    };
    let (tx, rx) = channel();
    thread::spawn(move || {
        let mut line = String::new();
        let _ = BufReader::new(stdout).read_line(&mut line);
        let _ = tx.send(());
    });
    let _ = rx.recv_timeout(READY_TIMEOUT);
}

enum Target {
    /// Global rectangle in slurp's default `X,Y WxH` format.
    Rect(Rect),
    Region(String),
    Client(String),
    Screen(String),
}

enum StreamEvent {
    Ready,
    Started,
    Ended,
}

/// Global rectangle to outline, or the entire output when `rect` is absent.
#[derive(Clone, PartialEq)]
struct Outline {
    rect: Option<Rect>,
    outputs: Vec<String>,
}

/// What the badge does when clicked.
#[derive(Clone)]
enum StopAction {
    /// Ask the portal to end the share session at this D-Bus path.
    Portal(String),
    /// Send SIGINT to a recorder so it finalizes its file.
    Signal(i32),
}

/// Parses slurp's default output, `X,Y WxH`.
fn parse_geometry(raw: &str) -> Option<Rect> {
    let (pos, size) = raw.trim().split_once(' ')?;
    let (x, y) = pos.split_once(',')?;
    let (w, h) = size.trim().split_once('x')?;
    let rect = Rect {
        x: x.trim().parse().ok()?,
        y: y.trim().parse().ok()?,
        width: w.trim().parse().ok()?,
        height: h.trim().parse().ok()?,
    };
    (rect.width > 0 && rect.height > 0).then_some(rect)
}

pub fn run(raw_target: &str, session_handle: Option<String>, watch_pid: Option<i32>) -> ! {
    let target = if let Some(geometry) = raw_target.strip_prefix("geometry:") {
        match parse_geometry(geometry) {
            Some(rect) => Target::Rect(rect),
            None => process::exit(2),
        }
    } else if raw_target.starts_with("region:") {
        Target::Region(raw_target.to_string())
    } else if let Some(address) = raw_target.strip_prefix("client:") {
        Target::Client(address.to_string())
    } else if let Some(output) = raw_target.strip_prefix("screen:") {
        Target::Screen(output.to_string())
    } else {
        process::exit(2);
    };

    let (stream_rx, stop) = match watch_pid {
        Some(pid) => (spawn_pid_watcher(pid), Some(StopAction::Signal(pid))),
        None => (
            portal_stream_watcher(),
            session_handle.map(StopAction::Portal),
        ),
    };

    // A shared window gets its border from Hyprland, which keeps up with
    // resizes; the overlay only adds the badge. Regions have no window.
    let native_border = match &target {
        Target::Client(address) => {
            let config = load_config();
            let props = decoration::props_for(&config.sharing_color);
            decoration::decorate(address, &props);
            true
        }
        Target::Rect(_) | Target::Region(_) | Target::Screen(_) => false,
    };

    let outline_rx = spawn_outline_watcher(target);

    let app = Application::builder()
        .application_id(INDICATOR_APP_ID)
        .flags(gio::ApplicationFlags::NON_UNIQUE)
        .build();
    let stream_rx = Rc::new(stream_rx);
    let outline_rx = Rc::new(outline_rx);
    app.connect_activate(move |app| {
        build(
            app,
            stream_rx.clone(),
            outline_rx.clone(),
            native_border,
            stop.clone(),
        );
    });
    let status = app.run_with_args::<&str>(&[]);
    decoration::restore();
    eprintln!("hyprland-share-indicator: exiting ({status:?})");
    process::exit(0);
}

struct MonitorBorder {
    window: Window,
    area: DrawingArea,
    geom: gdk::Rectangle,
    rect: Rc<std::cell::Cell<Option<Rect>>>,
    hovered: Rc<std::cell::Cell<bool>>,
    animation: Rc<std::cell::Cell<BadgeAnimation>>,
}

#[derive(Clone, Copy)]
struct BadgeAnimation {
    dot_alpha: f64,
    hover: f64,
    opacity: f64,
}

fn advance_hover(progress: f64, hovered: bool) -> f64 {
    let target = if hovered { 1.0 } else { 0.0 };
    let next = progress + (target - progress) * 0.3;
    if (next - target).abs() < 0.002 {
        target
    } else {
        next
    }
}

fn stop_opacity(elapsed: Duration) -> f64 {
    let progress = (elapsed.as_secs_f64() / 0.2).min(1.0);
    (1.0 - progress).powi(2)
}

/// Opacity of the recording dot, fading in and out once per second.
fn dot_alpha(elapsed: Duration) -> f64 {
    let phase = elapsed.as_secs_f64() * 2.0 * PI;
    0.6 + 0.4 * phase.cos()
}

fn build(
    app: &Application,
    stream_rx: Rc<Receiver<StreamEvent>>,
    outline_rx: Rc<Receiver<Outline>>,
    native_border: bool,
    stop: Option<StopAction>,
) {
    let Some(display) = gdk::Display::default() else {
        decoration::restore();
        process::exit(1);
    };
    if !gtk4_layer_shell::is_supported() {
        decoration::restore();
        process::exit(1);
    }
    install_css();
    let config = load_config();
    let (r, g, b, _) = parse_rgba_color(&config.sharing_color, DEFAULT_HIGHLIGHT_RGBA);
    let width = config.highlight_border_size.max(3.0);

    let mut borders: HashMap<String, MonitorBorder> = HashMap::new();
    let monitors = display.monitors();
    for i in 0..monitors.n_items() {
        let Some(mon) = monitors.item(i).and_downcast::<gdk::Monitor>() else {
            continue;
        };
        let Some(connector) = mon.connector() else {
            continue;
        };
        borders.insert(
            connector.to_string(),
            create_border(app, &mon, (r, g, b), width, native_border, stop.clone()),
        );
    }

    // Holds the app alive while no window is visible.
    let hold = app.hold();
    let app = app.clone();
    let started_at = Instant::now();
    let mut streaming = false;
    let mut ended_at = None;
    glib::timeout_add_local(Duration::from_millis(33), move || {
        let _ = &hold;
        loop {
            match stream_rx.try_recv() {
                Ok(StreamEvent::Started) => {
                    eprintln!("hyprland-share-indicator: stream started");
                    streaming = true;
                }
                Ok(StreamEvent::Ready) => {}
                Ok(StreamEvent::Ended) | Err(TryRecvError::Disconnected) => {
                    if ended_at.is_none() {
                        eprintln!("hyprland-share-indicator: stream ended");
                        decoration::restore();
                        ended_at = Some(Instant::now());
                    }
                    break;
                }
                Err(TryRecvError::Empty) => break,
            }
        }
        let opacity = ended_at.map_or(1.0, |ended: Instant| stop_opacity(ended.elapsed()));
        if opacity == 0.0 {
            app.quit();
            return glib::ControlFlow::Break;
        }
        if !streaming && started_at.elapsed() > STREAM_START_TIMEOUT {
            eprintln!("hyprland-share-indicator: no stream appeared");
            app.quit();
            return glib::ControlFlow::Break;
        }
        let dot_alpha = dot_alpha(started_at.elapsed());
        for border in borders.values() {
            border.animation.set(BadgeAnimation {
                dot_alpha,
                hover: advance_hover(border.animation.get().hover, border.hovered.get()),
                opacity,
            });
            if border.rect.get().is_some() {
                border.area.queue_draw();
            }
        }
        if let Some(outline) = outline_rx.try_iter().last() {
            for (connector, border) in &borders {
                let rect = outline
                    .outputs
                    .contains(connector)
                    .then(|| match outline.rect {
                        Some(rect) => relative_rect(rect, border.geom, width),
                        None => Some(screen_rect(border.geom, width)),
                    })
                    .flatten();
                border.rect.set(rect);
                border.window.set_visible(rect.is_some());
                border.area.queue_draw();
            }
        }
        glib::ControlFlow::Continue
    });
}

fn create_border(
    app: &Application,
    mon: &gdk::Monitor,
    (r, g, b): (f64, f64, f64),
    width: f64,
    native_border: bool,
    stop: Option<StopAction>,
) -> MonitorBorder {
    let window = Window::new();
    window.set_application(Some(app));
    window.init_layer_shell();
    window.set_layer(Layer::Overlay);
    window.set_keyboard_mode(KeyboardMode::None);
    window.set_exclusive_zone(-1);
    window.set_namespace("hyprland-share-indicator");
    for edge in [Edge::Top, Edge::Bottom, Edge::Left, Edge::Right] {
        window.set_anchor(edge, true);
    }
    window.set_monitor(mon);
    window.add_css_class("overlay-highlighter");

    let rect = Rc::new(std::cell::Cell::new(None::<Rect>));
    let hovered = Rc::new(std::cell::Cell::new(false));
    let animation = Rc::new(std::cell::Cell::new(BadgeAnimation {
        dot_alpha: 1.0,
        hover: 0.0,
        opacity: 1.0,
    }));
    let area = DrawingArea::new();
    let rect_draw = rect.clone();
    let animation_draw = animation.clone();
    let clickable = stop.is_some();
    area.set_draw_func(move |area, cr, _w, h| {
        let _ = cr.save();
        cr.set_operator(cairo::Operator::Clear);
        let _ = cr.paint();
        let _ = cr.restore();
        let Some(rect) = rect_draw.get() else {
            return;
        };
        if !native_border {
            // Stroke just outside the target so region streams never see it.
            let half = width / 2.0;
            cr.rectangle(
                rect.x as f64 - half,
                rect.y as f64 - half,
                rect.width as f64 + width,
                rect.height as f64 + width,
            );
            cr.set_source_rgba(r, g, b, 0.95 * animation_draw.get().opacity);
            cr.set_line_width(width);
            let _ = cr.stroke();
        }
        draw_camera_badge(cr, rect, width, h as f64, (r, g, b), animation_draw.get());
        if clickable {
            if let Some(surface) = area.native().and_then(|native| native.surface()) {
                surface.set_input_region(&badge_input_region(rect, width, h as f64));
            }
        }
    });
    if let Some(stop) = stop {
        area.set_cursor_from_name(Some("pointer"));
        area.set_tooltip_text(Some(match stop {
            StopAction::Portal(_) => "Stop sharing",
            StopAction::Signal(_) => "Stop recording",
        }));
        let motion = gtk4::EventControllerMotion::new();
        let enter = hovered.clone();
        motion.connect_enter(move |_, _, _| enter.set(true));
        let leave = hovered.clone();
        motion.connect_leave(move |_| leave.set(false));
        area.add_controller(motion);

        let click = gtk4::GestureClick::new();
        click.set_button(1);
        click.connect_pressed(|gesture, _, _, _| {
            gesture.set_state(gtk4::EventSequenceState::Claimed);
        });
        let rect_click = rect.clone();
        let stopping = Rc::new(std::cell::Cell::new(false));
        click.connect_released(move |gesture, _, x, y| {
            let Some(rect) = rect_click.get() else {
                return;
            };
            let Some(area) = gesture.widget() else {
                return;
            };
            let region = badge_input_region(rect, width, area.height() as f64);
            if region.contains_point(x.floor() as i32, y.floor() as i32) && !stopping.replace(true)
            {
                match &stop {
                    StopAction::Portal(handle) => stop_share(handle.clone(), stopping.clone()),
                    StopAction::Signal(pid) => {
                        // SAFETY: sends a signal; the pid watcher ends the overlay.
                        if unsafe { libc::kill(*pid, libc::SIGINT) } != 0 {
                            stopping.set(false);
                        }
                    }
                }
            }
        });
        area.add_controller(click);
    }
    window.set_child(Some(&area));
    window.connect_map(|w| {
        if let Some(surface) = w.surface() {
            surface.set_input_region(&cairo::Region::create());
        }
    });

    MonitorBorder {
        window,
        area,
        geom: mon.geometry(),
        rect,
        hovered,
        animation,
    }
}

fn stop_share(session_handle: String, stopping: Rc<std::cell::Cell<bool>>) {
    glib::MainContext::default().spawn_local(async move {
        let result = async {
            let bus = gio::bus_get_future(gio::BusType::Session).await?;
            bus.call_future(
                Some("org.freedesktop.impl.portal.desktop.hyprland"),
                &session_handle,
                "org.freedesktop.impl.portal.Session",
                "StopSharing",
                None,
                None,
                gio::DBusCallFlags::NONE,
                3000,
            )
            .await
        }
        .await;
        if result.is_err() {
            eprintln!("hyprland-share-indicator: could not stop sharing");
            stopping.set(false);
        }
    });
}

const BADGE_WIDTH: f64 = 50.0;
const BADGE_HEIGHT: f64 = 24.0;

/// Draws a tab with a blinking recording dot and a camera on the outline's
/// top right corner, outside the target like the border itself. It goes
/// below the outline when the top edge sits at the top of the output.
fn draw_camera_badge(
    cr: &cairo::Context,
    rect: Rect,
    border: f64,
    area_height: f64,
    (r, g, b): (f64, f64, f64),
    animation: BadgeAnimation,
) {
    let (x, y) = badge_position(rect, border, area_height);
    let _ = cr.save();
    cr.translate(x + BADGE_WIDTH / 2.0, y + BADGE_HEIGHT / 2.0);
    let scale = 0.8 + 0.2 * animation.opacity;
    cr.scale(scale, scale);
    cr.translate(-x - BADGE_WIDTH / 2.0, -y - BADGE_HEIGHT / 2.0);
    cr.push_group();
    let radius = 6.0;
    cr.new_sub_path();
    cr.arc(
        x + BADGE_WIDTH - radius,
        y + radius,
        radius,
        -FRAC_PI_2,
        0.0,
    );
    cr.arc(
        x + BADGE_WIDTH - radius,
        y + BADGE_HEIGHT - radius,
        radius,
        0.0,
        FRAC_PI_2,
    );
    cr.arc(x + radius, y + BADGE_HEIGHT - radius, radius, FRAC_PI_2, PI);
    cr.arc(x + radius, y + radius, radius, PI, 3.0 * FRAC_PI_2);
    cr.close_path();
    cr.set_source_rgba(r, g, b, 0.95);
    let _ = cr.fill();

    // White backing keeps the red dot visible on any highlight color.
    let (dx, dy) = (x + 13.0, y + BADGE_HEIGHT / 2.0);
    cr.arc(dx, dy, 6.0, 0.0, 2.0 * PI);
    cr.set_source_rgba(1.0, 1.0, 1.0, 1.0);
    let _ = cr.fill();
    cr.arc(dx, dy, 4.5, 0.0, 2.0 * PI);
    cr.set_source_rgba(0.94, 0.27, 0.27, animation.dot_alpha);
    let _ = cr.fill();

    let _ = cr.save();
    cr.translate(x + 33.0, y + 12.0);
    cr.rotate(-0.16 * (PI * animation.hover).sin());
    cr.translate(-x - 33.0, -y - 12.0);
    let alpha = 1.0 - animation.hover;
    let (bx, by, bw, bh) = (x + 23.0, y + 8.0, 20.0, 12.0);
    cr.set_source_rgba(1.0, 1.0, 1.0, alpha);
    cr.rectangle(bx + 6.0, by - 3.0, 8.0, 3.0);
    let _ = cr.fill();
    cr.rectangle(bx, by, bw, bh);
    let _ = cr.fill();
    cr.arc(bx + bw / 2.0, by + bh / 2.0, 4.0, 0.0, 2.0 * PI);
    cr.set_source_rgba(r, g, b, alpha);
    let _ = cr.fill();
    cr.arc(bx + bw / 2.0, by + bh / 2.0, 2.0, 0.0, 2.0 * PI);
    cr.set_source_rgba(1.0, 1.0, 1.0, alpha);
    let _ = cr.fill();
    let _ = cr.restore();

    let half = 4.5 * (0.7 + 0.3 * animation.hover);
    cr.set_line_width(2.3);
    cr.set_line_cap(cairo::LineCap::Round);
    cr.set_source_rgba(1.0, 1.0, 1.0, animation.hover);
    cr.move_to(x + 33.0 - half, y + 12.0 - half);
    cr.line_to(x + 33.0 + half, y + 12.0 + half);
    cr.move_to(x + 33.0 + half, y + 12.0 - half);
    cr.line_to(x + 33.0 - half, y + 12.0 + half);
    let _ = cr.stroke();
    let _ = cr.pop_group_to_source();
    let _ = cr.paint_with_alpha(animation.opacity);
    let _ = cr.restore();
}

fn badge_position(rect: Rect, border: f64, area_height: f64) -> (f64, f64) {
    let x = rect.x as f64 + rect.width as f64 + border / 2.0 - BADGE_WIDTH;
    let above = rect.y as f64 - border / 2.0 - BADGE_HEIGHT;
    let below = rect.y as f64 + rect.height as f64 + border / 2.0;
    let y = if above >= 0.0 || below + BADGE_HEIGHT > area_height {
        above.max(0.0)
    } else {
        below
    };
    (x, y)
}

/// Only the badge accepts input; the shared content underneath stays interactive.
fn badge_input_region(rect: Rect, border: f64, area_height: f64) -> cairo::Region {
    let (x, y) = badge_position(rect, border, area_height);
    cairo::Region::create_rectangle(&cairo::RectangleInt::new(
        x.floor() as i32,
        y.floor() as i32,
        (x + BADGE_WIDTH).ceil() as i32 - x.floor() as i32,
        (y + BADGE_HEIGHT).ceil() as i32 - y.floor() as i32,
    ))
}

/// Output decorations must fit inside its logical bounds, including on scaled outputs.
fn screen_rect(geom: gdk::Rectangle, width: f64) -> Rect {
    let inset = width.ceil() as i32;
    Rect {
        x: inset,
        y: inset,
        width: (geom.width() - 2 * inset).max(0),
        height: (geom.height() - 2 * inset).max(0),
    }
}

/// Converts a global rectangle to monitor-local coordinates when its border
/// touches the monitor at all. The rectangle itself is not clipped, so a
/// border spanning two outputs lines up on both.
fn relative_rect(global: Rect, geom: gdk::Rectangle, width: f64) -> Option<Rect> {
    let pad = width.ceil() as i32 + BADGE_HEIGHT as i32;
    let touches = global.x - pad < geom.x() + geom.width()
        && global.x + global.width + pad > geom.x()
        && global.y - pad < geom.y() + geom.height()
        && global.y + global.height + pad > geom.y();
    touches.then(|| Rect {
        x: global.x - geom.x(),
        y: global.y - geom.y(),
        width: global.width,
        height: global.height,
    })
}

/// Polls Hyprland on a worker thread (IPC blocks on a socket) and reports
/// the outline whenever it changes.
fn spawn_outline_watcher(target: Target) -> Receiver<Outline> {
    let (tx, rx) = channel();
    thread::spawn(move || {
        if let Target::Screen(output) = &target {
            let _ = tx.send(Outline {
                rect: None,
                outputs: vec![output.clone()],
            });
            return;
        }
        let mut last: Option<Outline> = None;
        loop {
            let monitors = query_monitors();
            if !monitors.is_empty() {
                let outline = match &target {
                    Target::Rect(rect) => Some(Outline {
                        rect: Some(*rect),
                        outputs: monitors.iter().map(|m| m.name.clone()).collect(),
                    }),
                    Target::Region(sel) => region_outline(sel, &monitors),
                    Target::Client(address) => {
                        let clients = query_clients();
                        if clients.is_empty() {
                            last.clone()
                        } else {
                            Some(client_outline(address, &clients, &monitors))
                        }
                    }
                    Target::Screen(_) => unreachable!(),
                };
                if let Some(outline) = outline {
                    if last.as_ref() != Some(&outline) {
                        if tx.send(outline.clone()).is_err() {
                            return;
                        }
                        last = Some(outline);
                    }
                }
            }
            thread::sleep(match target {
                Target::Rect(_) | Target::Region(_) | Target::Screen(_) => REGION_POLL,
                Target::Client(_) => WINDOW_POLL,
            });
        }
    });
    rx
}

fn region_outline(selection: &str, monitors: &[Monitor]) -> Option<Outline> {
    let details = parse_region_details(selection, monitors)?;
    Some(Outline {
        rect: Some(Rect {
            x: details.global_x,
            y: details.global_y,
            width: details.width as i32,
            height: details.height as i32,
        }),
        outputs: monitors.iter().map(|m| m.name.clone()).collect(),
    })
}

/// A closed or hidden window yields an outline with no outputs.
fn client_outline(address: &str, clients: &[Client], monitors: &[Monitor]) -> Outline {
    let client = clients
        .iter()
        .find(|c| c.address == address)
        .filter(|c| c.at.len() == 2 && c.size.len() == 2);
    match client {
        Some(c) => Outline {
            rect: Some(Rect {
                x: c.at[0],
                y: c.at[1],
                width: c.size[0],
                height: c.size[1],
            }),
            outputs: monitors
                .iter()
                .filter(|m| c.is_visible_on_monitor(m))
                .map(|m| m.name.clone())
                .collect(),
        },
        None => Outline {
            rect: None,
            outputs: Vec::new(),
        },
    }
}

/// Snapshots the portal's existing streams, then releases the picker that
/// spawned this indicator and drops its pipe for good.
fn portal_stream_watcher() -> Receiver<StreamEvent> {
    let stream_rx = spawn_stream_watcher();
    let ready = matches!(
        stream_rx.recv_timeout(READY_TIMEOUT),
        Ok(StreamEvent::Ready)
    );
    // Release the picker either way.
    let _ = std::io::stdout().write_all(b"ready\n");
    let _ = std::io::stdout().flush();
    if let Ok(null) = std::fs::OpenOptions::new().write(true).open("/dev/null") {
        // SAFETY: replaces fd 1 with /dev/null; nothing else holds it.
        unsafe {
            libc::dup2(null.as_raw_fd(), 1);
        }
    }
    if !ready {
        eprintln!("hyprland-share-indicator: PipeWire snapshot unavailable");
        process::exit(1);
    }
    stream_rx
}

/// Reports the process as a running stream until it exits.
fn spawn_pid_watcher(pid: i32) -> Receiver<StreamEvent> {
    let (tx, rx) = channel();
    let _ = tx.send(StreamEvent::Started);
    thread::spawn(move || {
        // SAFETY: pidfd_open only takes a pid and flags.
        let pidfd = unsafe { libc::syscall(libc::SYS_pidfd_open, pid, 0) } as i32;
        if pidfd >= 0 {
            let mut pfd = libc::pollfd {
                fd: pidfd,
                events: libc::POLLIN,
                revents: 0,
            };
            loop {
                // SAFETY: waits on the pidfd opened above.
                let ready = unsafe { libc::poll(&mut pfd, 1, -1) };
                if ready >= 0
                    || std::io::Error::last_os_error().kind() != std::io::ErrorKind::Interrupted
                {
                    break;
                }
            }
            // SAFETY: closes the pidfd opened above.
            unsafe { libc::close(pidfd) };
        } else {
            // SAFETY: signal 0 only checks that the process exists.
            while unsafe { libc::kill(pid, 0) } == 0 {
                thread::sleep(Duration::from_millis(200));
            }
        }
        let _ = tx.send(StreamEvent::Ended);
    });
    rx
}

/// Follows `pw-dump --monitor`: the first batch is the full graph, later
/// batches carry changed objects, and `{"id": N, "info": null}` marks a
/// removal. Event driven, so it costs nothing while the graph is idle.
fn spawn_stream_watcher() -> Receiver<StreamEvent> {
    let (tx, rx) = channel();
    thread::spawn(move || {
        watch_streams(&tx);
        let _ = tx.send(StreamEvent::Ended);
    });
    rx
}

fn watch_streams(tx: &Sender<StreamEvent>) {
    let mut cmd = Command::new("pw-dump");
    cmd.args(["--monitor", "--no-colors"])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    // SAFETY: prctl is async-signal-safe; pw-dump must not outlive us.
    unsafe {
        cmd.pre_exec(|| {
            libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGTERM);
            Ok(())
        });
    }
    let Ok(mut child) = cmd.spawn() else {
        return;
    };
    let Some(stdout) = child.stdout.take() else {
        return;
    };

    let mut portal_clients: HashSet<u64> = HashSet::new();
    // Node ID -> owning client ID.
    let mut nodes: HashMap<u64, u64> = HashMap::new();
    let mut baseline: Option<HashSet<u64>> = None;
    let mut claimed: Option<u64> = None;

    let batches = serde_json::Deserializer::from_reader(BufReader::new(stdout))
        .into_iter::<Vec<serde_json::Value>>();
    for batch in batches {
        let Ok(batch) = batch else {
            break;
        };
        for object in &batch {
            let Some(id) = object.get("id").and_then(|v| v.as_u64()) else {
                continue;
            };
            let info = object.get("info").filter(|v| !v.is_null());
            let Some(info) = info else {
                if claimed == Some(id) {
                    let _ = child.kill();
                    return;
                }
                portal_clients.remove(&id);
                nodes.remove(&id);
                continue;
            };
            let props = info.get("props");
            match object.get("type").and_then(|v| v.as_str()) {
                Some("PipeWire:Interface:Client") => {
                    if let Some(binary) = props
                        .and_then(|p| p.get("application.process.binary"))
                        .and_then(|v| v.as_str())
                    {
                        if binary.contains(PORTAL_BINARY) {
                            portal_clients.insert(id);
                        } else {
                            portal_clients.remove(&id);
                        }
                    }
                }
                Some("PipeWire:Interface:Node") => {
                    if let Some(client) = props
                        .and_then(|p| p.get("client.id"))
                        .and_then(|v| v.as_u64())
                    {
                        nodes.insert(id, client);
                    }
                }
                _ => {}
            }
        }

        let portal_nodes = nodes
            .iter()
            .filter(|(_, client)| portal_clients.contains(client))
            .map(|(node, _)| *node);
        match &baseline {
            None => {
                baseline = Some(portal_nodes.collect());
                if tx.send(StreamEvent::Ready).is_err() {
                    break;
                }
            }
            Some(existing) if claimed.is_none() => {
                let mut fresh: Vec<u64> = portal_nodes.filter(|n| !existing.contains(n)).collect();
                fresh.sort_unstable();
                if let Some(node) = fresh.first() {
                    claimed = Some(*node);
                    if tx.send(StreamEvent::Started).is_err() {
                        break;
                    }
                }
            }
            Some(_) => {}
        }
    }
    let _ = child.kill();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_slurp_geometry() {
        assert_eq!(
            parse_geometry("2048,120 640x480\n"),
            Some(Rect {
                x: 2048,
                y: 120,
                width: 640,
                height: 480,
            })
        );
        assert_eq!(
            parse_geometry("-10,5 3x4").map(|r| (r.x, r.y)),
            Some((-10, 5))
        );
        assert_eq!(parse_geometry("1,2 0x4"), None);
        assert_eq!(parse_geometry("garbage"), None);
    }

    #[test]
    fn stop_fades_out_and_finishes_after_two_hundred_milliseconds() {
        assert_eq!(stop_opacity(Duration::ZERO), 1.0);
        assert_eq!(stop_opacity(Duration::from_millis(100)), 0.25);
        assert_eq!(stop_opacity(Duration::from_millis(200)), 0.0);
        assert_eq!(stop_opacity(Duration::from_secs(1)), 0.0);
    }

    #[test]
    fn hover_eases_in_and_out_without_overshooting() {
        let mut progress = 0.0;
        for _ in 0..32 {
            let next = advance_hover(progress, true);
            assert!(next >= progress && next <= 1.0);
            progress = next;
        }
        assert_eq!(progress, 1.0);
        for _ in 0..32 {
            let next = advance_hover(progress, false);
            assert!(next <= progress && next >= 0.0);
            progress = next;
        }
        assert_eq!(progress, 0.0);
    }

    #[test]
    fn only_the_badge_accepts_pointer_input() {
        let rect = Rect {
            x: 100,
            y: 100,
            width: 640,
            height: 480,
        };
        let region = badge_input_region(rect, 4.0, 1080.0);
        assert_eq!(region.num_rectangles(), 1);
        assert!(region.contains_point(692, 74));
        assert!(region.contains_point(741, 97));
        assert!(region.contains_point(700, 85));
        assert!(!region.contains_point(400, 300));
        assert!(!region.contains_point(691, 85));
        assert!(!region.contains_point(742, 85));
        assert!(!region.contains_point(700, 73));
        assert!(!region.contains_point(700, 98));
    }

    #[test]
    fn screen_badge_hitbox_stays_inside_the_output() {
        let rect = screen_rect(gdk::Rectangle::new(1920, 0, 1280, 720), 4.0);
        let (x, y) = badge_position(rect, 4.0, 720.0);
        assert!(x >= 0.0 && y >= 0.0);
        assert!(x + BADGE_WIDTH <= 1280.0);
        assert!(y + BADGE_HEIGHT <= 720.0);
        let region = badge_input_region(rect, 4.0, 720.0);
        assert!(region.contains_point(x as i32, y as i32));
        assert!(!region.contains_point(1280, y as i32));
    }

    #[test]
    fn hover_morph_changes_the_rendered_camera_into_a_cross() {
        let render = |hover| {
            let mut surface = cairo::ImageSurface::create(cairo::Format::ARgb32, 128, 200).unwrap();
            let cr = cairo::Context::new(&surface).unwrap();
            draw_camera_badge(
                &cr,
                Rect {
                    x: 10,
                    y: 50,
                    width: 100,
                    height: 100,
                },
                4.0,
                200.0,
                (0.94, 0.27, 0.27),
                BadgeAnimation {
                    dot_alpha: 1.0,
                    hover,
                    opacity: 1.0,
                },
            );
            drop(cr);
            surface.data().unwrap().to_vec()
        };
        let camera = render(0.0);
        let transition = render(0.5);
        let cross = render(1.0);
        assert_ne!(camera, transition);
        assert_ne!(transition, cross);
        assert_ne!(camera, cross);
    }

    #[test]
    fn screen_border_fits_inside_logical_output() {
        assert_eq!(
            screen_rect(gdk::Rectangle::new(1920, -200, 1280, 720), 4.0),
            Rect {
                x: 4,
                y: 4,
                width: 1272,
                height: 712,
            }
        );
    }
}
