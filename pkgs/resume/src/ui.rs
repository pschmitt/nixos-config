use std::{
    collections::{BTreeMap, HashSet},
    io::{self, stderr},
    sync::{
        Arc,
        atomic::{AtomicU64, AtomicUsize, Ordering},
        mpsc::{self, Receiver, Sender},
    },
    thread,
    time::{Duration, Instant},
};

use anyhow::Result;
use chrono::{Local, TimeZone};
use crossterm::{
    event::{
        self, DisableBracketedPaste, DisableMouseCapture, EnableBracketedPaste, EnableMouseCapture,
        Event, KeyCode, KeyEvent, KeyEventKind, KeyModifiers, MouseButton, MouseEvent,
        MouseEventKind,
    },
    execute,
    terminal::{EnterAlternateScreen, LeaveAlternateScreen, disable_raw_mode, enable_raw_mode},
};
use fuzzy_matcher::{FuzzyMatcher, skim::SkimMatcherV2};
use ratatui::{
    Frame, Terminal,
    backend::CrosstermBackend,
    layout::{Constraint, Layout, Position, Rect},
    style::{Color, Modifier, Style},
    text::{Line, Span},
    widgets::{Block, Clear, List, ListItem, ListState, Paragraph, Wrap},
};
use regex::{Regex, RegexBuilder};
use unicode_width::UnicodeWidthStr;

use crate::{
    Filters,
    sessions::{self, Active, Agents, Claims, Kind, Message, Role, Session},
};

const BASE: Color = Color::Rgb(19, 22, 31);
const PANEL: Color = Color::Rgb(26, 30, 43);
const PICK: Color = Color::Rgb(52, 57, 80);
const TEXT: Color = Color::Rgb(220, 226, 245);
const DIM: Color = Color::Rgb(145, 155, 183);
const BORDER: Color = Color::Rgb(65, 73, 101);
const VIOLET: Color = Color::Rgb(190, 164, 250);
const MINT: Color = Color::Rgb(156, 224, 191);
const GOLD: Color = Color::Rgb(250, 217, 152);

enum Update {
    Session(Arc<Session>),
    Discovered,
    Active(Active),
    Claims(Claims),
    Found(u64, usize, Message),
    Searched(u64),
    Preview(usize, Vec<Message>),
}

struct Search {
    generation: u64,
    query: String,
    rows: Vec<(usize, Arc<Session>)>,
}

fn spawn_workers(
    agents: &Arc<Agents>,
    sender: &Sender<Update>,
    discover: bool,
    generation: Arc<AtomicU64>,
) -> (Sender<Search>, Sender<(usize, Arc<Session>)>) {
    if discover {
        let agents = Arc::clone(agents);
        let updates = sender.clone();
        thread::spawn(move || {
            sessions::discover(&agents, |row| {
                updates.send(Update::Session(Arc::new(row))).is_ok()
            });
            let _ = updates.send(Update::Discovered);
        });
    }
    let configured = Arc::clone(agents);
    let updates = sender.clone();
    thread::spawn(move || {
        let _ = updates.send(Update::Active(sessions::active_sessions(&configured)));
    });
    let updates = sender.clone();
    thread::spawn(move || {
        let _ = updates.send(Update::Claims(sessions::concord_claims()));
    });

    let (search_tx, search_rx) = mpsc::channel::<Search>();
    let updates = sender.clone();
    thread::spawn(move || {
        while let Ok(mut request) = search_rx.recv() {
            for latest in search_rx.try_iter() {
                request = latest;
            }
            let cancelled = || generation.load(Ordering::Relaxed) != request.generation;
            let needle = regex::escape(request.query.trim());
            let Ok(pattern) = RegexBuilder::new(&needle).case_insensitive(true).build() else {
                let _ = updates.send(Update::Searched(request.generation));
                continue;
            };
            let prefilter = request
                .query
                .split_whitespace()
                .filter(|term| term.bytes().all(|b| b.is_ascii_alphanumeric()))
                .max_by_key(|term| term.len())
                .and_then(|term| {
                    regex::bytes::RegexBuilder::new(term)
                        .case_insensitive(true)
                        .build()
                        .ok()
                });
            search_in_order(&request, &pattern, prefilter.as_ref(), &updates, cancelled);
            if !cancelled() && updates.send(Update::Searched(request.generation)).is_err() {
                return;
            }
        }
    });

    let (preview_tx, preview_rx) = mpsc::channel::<(usize, Arc<Session>)>();
    let updates = sender.clone();
    thread::spawn(move || {
        while let Ok(mut request) = preview_rx.recv() {
            for latest in preview_rx.try_iter() {
                request = latest;
            }
            if updates
                .send(Update::Preview(request.0, sessions::preview(&request.1)))
                .is_err()
            {
                return;
            }
        }
    });
    (search_tx, preview_tx)
}

fn search_in_order(
    request: &Search,
    pattern: &Regex,
    prefilter: Option<&regex::bytes::Regex>,
    updates: &Sender<Update>,
    cancelled: impl Fn() -> bool + Sync,
) {
    let workers = thread::available_parallelism()
        .map_or(1, usize::from)
        .min(4);
    let next = AtomicUsize::new(0);
    thread::scope(|scope| {
        let (sender, receiver) = mpsc::sync_channel(workers);
        for _ in 0..workers.min(request.rows.len()) {
            let sender = sender.clone();
            let next = &next;
            let cancelled = &cancelled;
            scope.spawn(move || {
                // Clone the pattern handle so concurrent matches get separate scratch space.
                let pattern = pattern.clone();
                let prefilter = prefilter.cloned();
                while !cancelled() {
                    let position = next.fetch_add(1, Ordering::Relaxed);
                    let Some((_, row)) = request.rows.get(position) else {
                        break;
                    };
                    let hit = sessions::search_body(row, &pattern, prefilter.as_ref(), cancelled);
                    if sender.send((position, hit)).is_err() {
                        break;
                    }
                }
            });
        }
        drop(sender);
        let mut pending = BTreeMap::new();
        let mut position = 0;
        // Files finish at different times. Emit in input order to keep the cursor stable.
        for (finished, hit) in receiver {
            if cancelled() {
                break;
            }
            pending.insert(finished, hit);
            while let Some(hit) = pending.remove(&position) {
                if let Some(hit) = hit
                    && updates
                        .send(Update::Found(
                            request.generation,
                            request.rows[position].0,
                            hit,
                        ))
                        .is_err()
                {
                    return;
                }
                position += 1;
            }
        }
    });
}

#[derive(Default)]
struct Input {
    text: String,
    at: usize,
}

impl Input {
    fn new(text: String) -> Self {
        Self {
            at: text.len(),
            text,
        }
    }

    fn paste(&mut self, text: &str) {
        let text = sessions::plain(text);
        self.text.insert_str(self.at, &text);
        self.at += text.len();
    }

    fn key(&mut self, key: KeyEvent) -> bool {
        let previous = self.text[..self.at]
            .char_indices()
            .next_back()
            .map_or(0, |(index, _)| index);
        let next = self.at
            + self.text[self.at..]
                .chars()
                .next()
                .map_or(0, char::len_utf8);
        match key.code {
            KeyCode::Left => self.at = previous,
            KeyCode::Right => self.at = next,
            KeyCode::Home => self.at = 0,
            KeyCode::End => self.at = self.text.len(),
            KeyCode::Backspace if self.at > 0 => {
                self.text.drain(previous..self.at);
                self.at = previous;
                return true;
            }
            KeyCode::Delete if next > self.at => {
                self.text.drain(self.at..next);
                return true;
            }
            KeyCode::Char(c)
                if !key
                    .modifiers
                    .intersects(KeyModifiers::CONTROL | KeyModifiers::ALT)
                    && !c.is_control() =>
            {
                self.text.insert(self.at, c);
                self.at += c.len_utf8();
                return true;
            }
            _ => {}
        }
        false
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Scope {
    Sessions,
    Messages,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Order {
    Best,
    Newest,
}

#[derive(Clone, Copy, PartialEq)]
enum FilterKind {
    Agent,
    Directory,
}

struct Menu {
    kind: FilterKind,
    input: Input,
    cursor: usize,
}

#[derive(Clone, Copy, Default, PartialEq, Eq)]
enum Focus {
    #[default]
    List,
    Preview,
}

#[derive(Default)]
struct Viewports {
    input: Rect,
    list: Rect,
    preview: Rect,
    menu: Rect,
    menu_offset: usize,
    /// The key hints in the bottom lines: a tap does what they say (a phone
    /// has no Ctrl at hand).
    taps: Vec<(Rect, KeyEvent)>,
}

struct Hit {
    index: usize,
    score: i64,
    excerpt: Option<Message>,
}

struct App {
    rows: Vec<Arc<Session>>,
    labels: Vec<String>,
    active: Active,
    claims: Claims,
    filters: Filters,
    scope: Scope,
    order: Order,
    query: Input,
    menu: Option<Menu>,
    hits: Vec<Hit>,
    list: ListState,
    focus: Focus,
    viewports: Viewports,
    last_click: Option<(usize, Instant)>,
    preview_at: Option<usize>,
    preview: Vec<Message>,
    preview_scroll: u16,
    preview_max_scroll: u16,
    preview_page: u16,
    preview_last: Instant,
    page: usize,
    discovering: bool,
    searching: bool,
    search_at: Option<Instant>,
    generation: Arc<AtomicU64>,
    body_pattern: Option<Regex>,
    matcher: SkimMatcherV2,
}

impl App {
    fn new(
        rows: Vec<Arc<Session>>,
        filters: Filters,
        query: String,
        generation: Arc<AtomicU64>,
    ) -> Self {
        let discovering = rows.is_empty();
        let mut app = Self {
            rows,
            labels: Vec::new(),
            active: Active::new(),
            claims: Claims::new(),
            filters,
            scope: Scope::Sessions,
            order: Order::Best,
            query: Input::new(query),
            menu: None,
            hits: Vec::new(),
            list: ListState::default(),
            focus: Focus::List,
            viewports: Viewports::default(),
            last_click: None,
            preview_at: None,
            preview: Vec::new(),
            preview_scroll: 0,
            preview_max_scroll: 0,
            preview_page: 1,
            preview_last: Instant::now(),
            page: 10,
            discovering,
            searching: false,
            search_at: None,
            generation,
            body_pattern: None,
            matcher: SkimMatcherV2::default().ignore_case(),
        };
        app.relabel();
        app.rank();
        app
    }

    fn relabel(&mut self) {
        self.labels = self
            .rows
            .iter()
            .map(|row| search_label(row, &self.claims))
            .collect();
    }

    fn rank(&mut self) {
        let selected = self.selected();
        self.hits = self
            .rows
            .iter()
            .enumerate()
            .filter(|(_, row)| self.filters.matches(row))
            .filter_map(|(index, _)| {
                let score = if self.query.text.is_empty() {
                    0
                } else {
                    let label = &self.labels[index];
                    self.query
                        .text
                        .split_whitespace()
                        .try_fold(0, |sum, term| {
                            self.matcher
                                .fuzzy_match(label, term)
                                .map(|score| sum + score)
                        })?
                };
                Some(Hit {
                    index,
                    score,
                    excerpt: None,
                })
            })
            .collect();
        if self.order == Order::Best && !self.query.text.trim().is_empty() {
            self.hits
                .sort_unstable_by(|a, b| b.score.cmp(&a.score).then(a.index.cmp(&b.index)));
        }
        self.restore_selection(selected);
    }

    fn restore_selection(&mut self, index: Option<usize>) {
        let cursor = index.and_then(|index| self.hits.iter().position(|hit| hit.index == index));
        self.list
            .select(cursor.or((!self.hits.is_empty()).then_some(0)));
    }

    fn selected(&self) -> Option<usize> {
        self.hits.get(self.list.selected()?).map(|hit| hit.index)
    }

    fn move_list(&mut self, amount: isize) {
        if !self.hits.is_empty() {
            let current = self.list.selected().unwrap_or(0);
            self.list.select(Some(
                current
                    .saturating_add_signed(amount)
                    .min(self.hits.len() - 1),
            ));
        }
    }

    fn refresh_query(&mut self) {
        self.list.select(None);
        if self.scope == Scope::Sessions || self.query.text.trim().is_empty() {
            self.generation.fetch_add(1, Ordering::Relaxed);
            self.search_at = None;
            self.searching = false;
            self.rank();
        } else {
            self.queue_search();
        }
    }

    fn queue_search(&mut self) {
        self.generation.fetch_add(1, Ordering::Relaxed);
        self.hits.clear();
        self.list.select(None);
        self.body_pattern = RegexBuilder::new(&regex::escape(self.query.text.trim()))
            .case_insensitive(true)
            .build()
            .ok();
        self.searching = true;
        self.search_at = Some(Instant::now() + Duration::from_millis(65));
    }

    fn change_scope(&mut self) {
        self.scope = if self.scope == Scope::Sessions {
            Scope::Messages
        } else {
            Scope::Sessions
        };
        self.refresh_query();
    }

    fn updates(&mut self, updates: &Receiver<Update>) -> bool {
        let mut dirty = false;
        let mut rank = false;
        for update in updates.try_iter().take(512) {
            dirty = true;
            match update {
                Update::Session(row) => {
                    self.labels.push(search_label(&row, &self.claims));
                    self.rows.push(row);
                    rank = true;
                }
                Update::Discovered => {
                    self.discovering = false;
                    if self.scope == Scope::Messages && !self.query.text.trim().is_empty() {
                        self.queue_search();
                    }
                }
                Update::Active(active) => self.active = active,
                Update::Claims(claims) => {
                    self.claims = claims;
                    self.relabel();
                    rank = true;
                }
                Update::Found(generation, index, excerpt)
                    if generation == self.generation.load(Ordering::Relaxed) =>
                {
                    self.hits.push(Hit {
                        index,
                        score: 0,
                        excerpt: Some(excerpt),
                    });
                    if self.list.selected().is_none() {
                        self.list.select(Some(0));
                    }
                }
                Update::Searched(generation)
                    if generation == self.generation.load(Ordering::Relaxed) =>
                {
                    self.searching = false
                }
                Update::Preview(index, preview) if self.preview_at == Some(index) => {
                    self.preview = preview
                }
                _ => {}
            }
        }
        if rank && (self.scope == Scope::Sessions || self.query.text.trim().is_empty()) {
            self.rank();
        }
        dirty
    }

    fn request_background(
        &mut self,
        searches: &Sender<Search>,
        previews: &Sender<(usize, Arc<Session>)>,
    ) {
        if self.search_at.is_some_and(|until| Instant::now() >= until) {
            self.search_at = None;
            let _ = searches.send(Search {
                generation: self.generation.load(Ordering::Relaxed),
                query: self.query.text.clone(),
                rows: self
                    .rows
                    .iter()
                    .enumerate()
                    .filter(|(_, row)| self.filters.matches(row))
                    .map(|(index, row)| (index, Arc::clone(row)))
                    .collect(),
            });
        }
        let index = self.selected();
        let changed = self.preview_at != index;
        if changed {
            self.preview_at = index;
            self.preview.clear();
            self.preview_scroll = 0;
        }
        if let Some(index) = index
            && (changed
                || (self.active.contains_key(&self.rows[index].key)
                    || self.rows[index].kind == Kind::Agy)
                    && self.preview_last.elapsed() >= Duration::from_secs(1))
        {
            self.preview_last = Instant::now();
            let _ = previews.send((index, Arc::clone(&self.rows[index])));
        }
    }

    fn options(&self, menu: &Menu) -> Vec<String> {
        let mut options: Vec<_> = match menu.kind {
            FilterKind::Agent => self
                .rows
                .iter()
                .map(|row| row.key.0.clone())
                .collect::<HashSet<_>>()
                .into_iter()
                .collect(),
            FilterKind::Directory => self
                .rows
                .iter()
                .map(|row| row.cwd.to_string_lossy().into_owned())
                .collect::<HashSet<_>>()
                .into_iter()
                .collect(),
        };
        options.sort_unstable();
        if !menu.input.text.trim().is_empty() {
            options.retain(|option| self.matcher.fuzzy_match(option, &menu.input.text).is_some());
        }
        options.insert(0, "All".into());
        options
    }

    fn menu_key(&mut self, key: KeyEvent) {
        let Some(mut menu) = self.menu.take() else {
            return;
        };
        match key.code {
            KeyCode::Esc => return,
            KeyCode::Enter => {
                self.apply_filter(&menu);
                return;
            }
            KeyCode::Up => menu.cursor = menu.cursor.saturating_sub(1),
            KeyCode::Down => menu.cursor = (menu.cursor + 1).min(self.options(&menu).len() - 1),
            _ => {
                if menu.input.key(key) {
                    menu.cursor = 0;
                }
            }
        }
        self.menu = Some(menu);
    }

    fn apply_filter(&mut self, menu: &Menu) {
        let mut options = self.options(menu);
        let choice = (menu.cursor > 0 && menu.cursor < options.len())
            .then(|| options.swap_remove(menu.cursor));
        match menu.kind {
            FilterKind::Agent => self.filters.agent = choice,
            FilterKind::Directory => self.filters.cwd = choice,
        }
        self.refresh_query();
    }

    fn scroll_preview(&mut self, amount: i32) {
        self.preview_scroll = (i32::from(self.preview_scroll) + amount)
            .clamp(0, i32::from(self.preview_max_scroll)) as u16;
    }

    fn mouse(&mut self, mouse: MouseEvent) -> Action {
        let point = Position::new(mouse.column, mouse.row);
        let wheel = match mouse.kind {
            MouseEventKind::ScrollUp => -3,
            MouseEventKind::ScrollDown => 3,
            _ => 0,
        };
        if wheel != 0 {
            self.last_click = None;
        }
        if let Some(mut menu) = self.menu.take() {
            if self.viewports.menu.contains(point) {
                let count = self.options(&menu).len();
                if wheel != 0 {
                    menu.cursor = menu
                        .cursor
                        .saturating_add_signed(wheel as isize)
                        .min(count - 1);
                } else if mouse.kind == MouseEventKind::Down(MouseButton::Left) {
                    let index =
                        self.viewports.menu_offset + usize::from(point.y - self.viewports.menu.y);
                    if index < count {
                        menu.cursor = index;
                        self.apply_filter(&menu);
                        return Action::Continue;
                    }
                }
            }
            self.menu = Some(menu);
        } else if self.viewports.preview.contains(point) {
            if wheel != 0 {
                self.scroll_preview(wheel);
            } else if mouse.kind == MouseEventKind::Down(MouseButton::Left) {
                self.focus = Focus::Preview;
                self.last_click = None;
            }
        } else if self.viewports.list.contains(point) {
            if wheel != 0 {
                self.move_list(wheel as isize);
            } else if mouse.kind == MouseEventKind::Down(MouseButton::Left) {
                self.focus = Focus::List;
                let position = self.list.offset() + usize::from(point.y - self.viewports.list.y);
                if let Some(hit) = self.hits.get(position) {
                    // A tap on the session already selected resumes it: a
                    // double tap is hard to hit on a phone.
                    let again = self.list.selected() == Some(position);
                    self.list.select(Some(position));
                    let click = (hit.index, Instant::now());
                    if self.last_click.replace(click).is_some_and(|(index, at)| {
                        index == hit.index && at.elapsed() <= Duration::from_millis(400)
                    }) || again
                    {
                        return Action::Resume(hit.index);
                    }
                } else {
                    self.last_click = None;
                }
            }
        } else if mouse.kind == MouseEventKind::Down(MouseButton::Left) {
            self.last_click = None;
            if self.viewports.input.contains(point) {
                self.focus = Focus::List;
            } else if let Some(&(_, key)) = self
                .viewports
                .taps
                .iter()
                .find(|(area, _)| area.contains(point))
            {
                return self.key(key);
            }
        }
        Action::Continue
    }

    fn key(&mut self, key: KeyEvent) -> Action {
        self.last_click = None;
        if key.modifiers.contains(KeyModifiers::CONTROL) && key.code == KeyCode::Char('c')
            || key.modifiers.contains(KeyModifiers::ALT) && key.code == KeyCode::Char('Q')
        {
            return Action::Quit;
        }
        if self.menu.is_some() {
            self.menu_key(key);
            return Action::Continue;
        }
        if key.modifiers.contains(KeyModifiers::CONTROL) {
            match key.code {
                KeyCode::Char('t') => self.change_scope(),
                KeyCode::Char('s') if self.scope == Scope::Sessions => {
                    self.order = if self.order == Order::Best {
                        Order::Newest
                    } else {
                        Order::Best
                    };
                    self.list.select(None);
                    self.rank();
                }
                KeyCode::Char('g' | 'd') => {
                    let kind = if key.code == KeyCode::Char('g') {
                        FilterKind::Agent
                    } else {
                        FilterKind::Directory
                    };
                    self.menu = Some(Menu {
                        kind,
                        input: Input::default(),
                        cursor: 0,
                    });
                }
                KeyCode::Char('r') => {
                    self.filters = Filters::default();
                    self.query = Input::default();
                    self.refresh_query();
                }
                KeyCode::Char('u') => {
                    self.query = Input::default();
                    self.refresh_query();
                }
                _ => {}
            }
            return Action::Continue;
        }
        if key.modifiers.contains(KeyModifiers::ALT) {
            let page = i32::from(self.preview_page);
            let amount = match key.code {
                KeyCode::Up | KeyCode::Char('k') => -1,
                KeyCode::Down | KeyCode::Char('j') => 1,
                KeyCode::PageUp | KeyCode::Char('u') => -page,
                KeyCode::PageDown | KeyCode::Char('d') => page,
                _ => 0,
            };
            self.scroll_preview(amount);
            return Action::Continue;
        }
        match key.code {
            KeyCode::Esc if self.scope == Scope::Messages => self.change_scope(),
            KeyCode::Esc => return Action::Quit,
            KeyCode::Enter => {
                if let Some(index) = self.selected() {
                    return Action::Resume(index);
                }
            }
            KeyCode::Tab | KeyCode::BackTab if !self.viewports.preview.is_empty() => {
                self.focus = if self.focus == Focus::List {
                    Focus::Preview
                } else {
                    Focus::List
                };
            }
            KeyCode::Up if self.focus == Focus::Preview => self.scroll_preview(-1),
            KeyCode::Down if self.focus == Focus::Preview => self.scroll_preview(1),
            KeyCode::PageUp if self.focus == Focus::Preview => {
                self.scroll_preview(-i32::from(self.preview_page))
            }
            KeyCode::PageDown if self.focus == Focus::Preview => {
                self.scroll_preview(i32::from(self.preview_page))
            }
            KeyCode::Up => self.move_list(-1),
            KeyCode::Down => self.move_list(1),
            KeyCode::PageUp => self.move_list(-(self.page as isize)),
            KeyCode::PageDown => self.move_list(self.page as isize),
            _ => {
                if self.query.key(key) {
                    self.refresh_query();
                }
            }
        }
        Action::Continue
    }

    fn draw(&mut self, frame: &mut Frame) {
        let area = frame.area();
        frame.render_widget(
            Block::default().style(Style::default().bg(BASE).fg(TEXT)),
            area,
        );
        // Short (a phone with its keyboard up): no key bar, the essential
        // keys go on the status line. Tiny: no title, the query on one line.
        let short = area.height < 24;
        let tiny = area.height < 16;
        let [top, query, content, status, keys] = Layout::vertical([
            Constraint::Length(u16::from(!tiny)),
            Constraint::Length(if tiny { 1 } else { 3 }),
            Constraint::Min(3),
            Constraint::Length(1),
            Constraint::Length(u16::from(!short)),
        ])
        .areas(area);
        let scope = if self.scope == Scope::Messages {
            "Messages"
        } else {
            "Sessions"
        };
        let sorting = if self.scope == Scope::Messages || self.order == Order::Newest {
            "Newest first"
        } else {
            "Best match"
        };
        frame.render_widget(
            Paragraph::new(Line::from(vec![
                accent("  Resume", VIOLET),
                dim("  /  "),
                accent(scope, TEXT),
                dim(format!("  ·  {sorting}")),
            ])),
            top,
        );
        let cursor = draw_input(
            frame,
            query,
            &self.query,
            if self.scope == Scope::Messages {
                "Search conversation text"
            } else {
                "Find a session"
            },
            !tiny,
        );
        let (left, right) = if content.width >= 105 {
            let [left, right] =
                Layout::horizontal([Constraint::Percentage(53), Constraint::Percentage(47)])
                    .areas(content);
            (left, right)
        } else if content.height >= 13 {
            let [left, right] =
                Layout::vertical([Constraint::Percentage(55), Constraint::Percentage(45)])
                    .areas(content);
            (left, right)
        } else {
            (content, Rect::default())
        };
        self.viewports = Viewports {
            input: query,
            ..Viewports::default()
        };
        if right.height > 2 && right.width > 2 {
            self.viewports.preview = right;
        } else {
            self.focus = Focus::List;
        }
        self.draw_list(frame, left);
        if !self.viewports.preview.is_empty() {
            self.draw_preview(frame, right);
        }
        let agent = self.filters.agent.as_deref().unwrap_or("All agents");
        let folder = self.filters.cwd.as_deref().unwrap_or("All directories");
        let state = if self.searching {
            "  ·  Searching messages…"
        } else if self.discovering {
            "  ·  Loading sessions…"
        } else {
            ""
        };
        let narrow = area.width < 70;
        let mut line = vec![accent(
            format!("  {} / {}", self.hits.len(), self.rows.len()),
            MINT,
        )];
        if !narrow || self.filters.agent.is_some() || self.filters.cwd.is_some() {
            line.push(dim(format!("  ·  {agent}  ·  {folder}{state}")));
        } else {
            line.push(dim(state.to_string()));
        }
        let other_scope = if self.scope == Scope::Messages {
            "sessions"
        } else {
            "messages"
        };
        let ctrl = |c| KeyEvent::new(KeyCode::Char(c), KeyModifiers::CONTROL);
        let plain = |code| KeyEvent::new(code, KeyModifiers::NONE);
        // Most important first: what does not fit goes from the end.
        let mut shortcuts = vec![("Enter", "resume", plain(KeyCode::Enter))];
        shortcuts.push(("^G", "agent", ctrl('g')));
        shortcuts.push(("^D", "cwd", ctrl('d')));
        shortcuts.push(("^T", other_scope, ctrl('t')));
        if self.scope == Scope::Sessions {
            shortcuts.push(("^S", "sort", ctrl('s')));
        }
        if !self.viewports.preview.is_empty() {
            shortcuts.push(("Tab", "focus", plain(KeyCode::Tab)));
        }
        shortcuts.push(("Pg↑/↓", "page", plain(KeyCode::PageDown)));
        if !self.viewports.preview.is_empty() {
            shortcuts.push((
                "Alt+U/D",
                "preview",
                KeyEvent::new(KeyCode::Char('d'), KeyModifiers::ALT),
            ));
        }
        shortcuts.push(("Esc", "quit", plain(KeyCode::Esc)));
        let (row, mut spans) = if short {
            (status, line)
        } else {
            frame.render_widget(Paragraph::new(Line::from(line)), status);
            (keys, Vec::new())
        };
        let mut x = spans.iter().map(Span::width).sum::<usize>();
        for (key, label, event) in shortcuts {
            let width = 2 + key.width() + 1 + label.width();
            if x + width > usize::from(row.width) {
                break;
            }
            self.viewports.taps.push((
                Rect::new(row.x + x as u16 + 2, row.y, (width - 2) as u16, 1),
                event,
            ));
            spans.push(accent(format!("  {key}"), VIOLET));
            spans.push(dim(format!(" {label}")));
            x += width;
        }
        frame.render_widget(Paragraph::new(Line::from(spans)), row);
        if let Some(menu) = &self.menu {
            let (list, offset) = self.draw_menu(frame, menu, area);
            self.viewports.menu = list;
            self.viewports.menu_offset = offset;
        } else if let Some((x, y)) = cursor {
            frame.set_cursor_position((x, y));
        }
    }

    fn draw_list(&mut self, frame: &mut Frame, area: Rect) {
        let title = if self.scope == Scope::Messages && !self.query.text.trim().is_empty() {
            " Matching messages "
        } else {
            " Conversations "
        };
        let panel = block(
            title,
            if self.focus == Focus::List {
                VIOLET
            } else {
                BORDER
            },
        );
        let inner = panel.inner(area);
        frame.render_widget(panel, area);
        if inner.width < 2 || inner.height < 1 {
            return;
        }
        self.viewports.list = inner;
        self.page = usize::from(inner.height).saturating_sub(1).max(1);
        if self.hits.is_empty() {
            let empty = if self.searching {
                "  Looking for matching messages…"
            } else if self.discovering {
                "  Discovering local sessions…"
            } else {
                "  No matches"
            };
            frame.render_widget(Paragraph::new(dim(empty)), inner);
            return;
        }
        // Format only the visible rows. Result indices and selection remain global.
        let selected = self.list.selected().unwrap_or(0);
        let size = usize::from(inner.height);
        let start = self
            .list
            .offset()
            .min(selected)
            .max(selected.saturating_sub(size.saturating_sub(1)));
        *self.list.offset_mut() = start;
        let items = self.hits.iter().skip(start).take(size).map(|hit| {
            let row = &self.rows[hit.index];
            let (icon, color) = provider(row.kind, &row.key.0);
            let live = if self.active.contains_key(&row.key) {
                "●"
            } else {
                " "
            };
            // Narrow (a phone): the glyph says which agent, the name
            // would take a third of the row.
            let name = if inner.width >= 70 {
                format!(" {}  ", row.key.0)
            } else {
                " ".to_string()
            };
            let mut spans = vec![
                accent(live, MINT),
                dim(format!(" {:>8}  ", sessions::relative_time(row.stamp))),
                accent(icon, color),
                Span::styled(name, Style::default().fg(TEXT)),
            ];
            if inner.width >= 52 {
                spans.push(dim(format!("{}  ", truncate(row.folder(), 16))));
            }
            if let Some(excerpt) = &hit.excerpt {
                spans.push(accent(
                    format!("{}: ", excerpt.role.label(&row.key.0)),
                    MINT,
                ));
                spans.extend(highlight(&excerpt.text, self.body_pattern.as_ref()));
            } else {
                spans.push(Span::styled(row.label(), Style::default().fg(TEXT)));
            }
            ListItem::new(Line::from(spans))
        });
        let mut visible = ListState::default().with_selected(Some(selected - start));
        frame.render_stateful_widget(
            List::new(items)
                .highlight_symbol("▸ ")
                .highlight_style(Style::default().bg(PICK).add_modifier(Modifier::BOLD)),
            inner,
            &mut visible,
        );
    }

    fn draw_preview(&mut self, frame: &mut Frame, area: Rect) {
        let Some(index) = self.selected() else {
            frame.render_widget(block(" Preview ", BORDER), area);
            return;
        };
        let row = &self.rows[index];
        let (icon, color) = provider(row.kind, &row.key.0);
        let panel = block(
            " Conversation ",
            if self.focus == Focus::Preview {
                VIOLET
            } else {
                BORDER
            },
        );
        let inner = panel.inner(area);
        frame.render_widget(panel, area);
        let time = Local
            .timestamp_opt(row.stamp as i64, 0)
            .single()
            .map(|date| date.format("%Y-%m-%d %H:%M").to_string())
            .unwrap_or_default();
        let mut lines = vec![
            Line::from(vec![
                accent(format!(" {icon}  "), color),
                accent(row.label(), TEXT),
            ]),
            Line::from(dim(format!(" {}  ·  {time}", row.cwd.display()))),
            Line::from(dim(format!(" {}", row.concord_id))),
        ];
        if let Some(names) = self.claims.get(&row.concord_id) {
            lines.push(Line::from(accent(format!(" {}", names.join(" · ")), MINT)));
        }
        let mut meta_height = lines.len() as u16 + 1;
        meta_height = meta_height.min(inner.height.saturating_sub(1));
        let [meta, messages] =
            Layout::vertical([Constraint::Length(meta_height), Constraint::Min(1)]).areas(inner);
        frame.render_widget(Paragraph::new(lines), meta);
        let mut body = Vec::new();
        if self.preview.is_empty() {
            body.push(Line::from(dim(" No readable messages")));
        }
        if let Some(excerpt) = self
            .list
            .selected()
            .and_then(|cursor| self.hits.get(cursor))
            .and_then(|hit| hit.excerpt.as_ref())
        {
            body.push(Line::from(accent(" ▎ Match", GOLD)));
            body.push(Line::from(highlight(
                &excerpt.text,
                self.body_pattern.as_ref(),
            )));
            body.push(Line::default());
        }
        let width = usize::from(messages.width.max(1));
        for message in &self.preview {
            let color = if message.role == Role::User {
                MINT
            } else {
                color
            };
            body.push(Line::from(accent(
                format!(" ▎ {}", message.role.label(&row.key.0)),
                color,
            )));
            for line in message.text.lines() {
                body.push(Line::from(Span::styled(line, Style::default().fg(TEXT))));
            }
            body.push(Line::default());
        }
        let height: usize = body
            .iter()
            .map(|line| line.width().max(1).div_ceil(width))
            .sum();
        self.preview_page = messages.height.saturating_sub(1).max(1);
        self.preview_max_scroll = height
            .saturating_sub(usize::from(messages.height))
            .min(u16::MAX as usize) as u16;
        self.preview_scroll = self.preview_scroll.min(self.preview_max_scroll);
        frame.render_widget(
            Paragraph::new(body)
                .style(Style::default().bg(PANEL))
                .wrap(Wrap { trim: false })
                .scroll((self.preview_scroll, 0)),
            messages,
        );
    }

    fn draw_menu(&self, frame: &mut Frame, menu: &Menu, area: Rect) -> (Rect, usize) {
        let width = area.width.min(72);
        let height = area.height.min(18);
        let area = Rect::new(
            (area.width - width) / 2,
            (area.height - height) / 2,
            width,
            height,
        );
        frame.render_widget(Clear, area);
        frame.render_widget(Block::default().style(Style::default().bg(PANEL)), area);
        let [input, list] =
            Layout::vertical([Constraint::Length(3), Constraint::Min(1)]).areas(area);
        let prompt = match menu.kind {
            FilterKind::Agent => "Filter agents",
            FilterKind::Directory => "Filter directories",
        };
        if let Some((x, y)) = draw_input(frame, input, &menu.input, prompt, true) {
            frame.set_cursor_position((x, y));
        }
        let mut state = ListState::default().with_selected(Some(menu.cursor));
        let options = self.options(menu).into_iter().map(|option| {
            if menu.kind != FilterKind::Agent {
                return ListItem::new(option);
            }
            let kind = self
                .rows
                .iter()
                .find(|row| row.key.0 == option)
                .map(|row| row.kind);
            match kind {
                Some(kind) => {
                    let (icon, color) = provider(kind, &option);
                    ListItem::new(Line::from(vec![
                        accent(icon, color),
                        Span::raw(format!(" {option}")),
                    ]))
                }
                None => ListItem::new(Line::from(accent(option, TEXT))),
            }
        });
        frame.render_stateful_widget(
            List::new(options)
                .style(Style::default().bg(PANEL).fg(TEXT))
                .highlight_symbol("  ▸ ")
                .highlight_style(Style::default().bg(PICK)),
            list,
            &mut state,
        );
        (list, state.offset())
    }
}

enum Action {
    Continue,
    Quit,
    Resume(usize),
}

fn search_label(row: &Session, claims: &Claims) -> String {
    let names = claims
        .get(&row.concord_id)
        .map(|names| names.join(" "))
        .unwrap_or_default();
    format!(
        "{} {} {} {} {} {}",
        row.label(),
        row.folder(),
        row.key.0,
        row.key.1,
        row.concord_id,
        names
    )
}

fn provider(kind: Kind, agent: &str) -> (&'static str, Color) {
    match kind {
        // Same violet (xterm 141) as the work account badge in the Claude status line.
        Kind::Claude if agent == "claude-work" => ("\u{ec82}", Color::Rgb(175, 135, 255)),
        // Same blue (xterm 25) as the CPX badge in the Claude status line.
        Kind::Claude if agent == "claude-auto" => ("\u{ec82}", Color::Rgb(0, 95, 175)),
        Kind::Agy => ("󰊭", Color::Rgb(139, 181, 255)),
        Kind::Claude => ("\u{ec82}", Color::Rgb(245, 165, 130)),
        Kind::Codex => ("\u{ec81}", Color::Rgb(72, 205, 185)),
        Kind::Opencode => ("\u{f06a9}", Color::Rgb(226, 232, 240)),
    }
}

fn dim<'a>(text: impl Into<std::borrow::Cow<'a, str>>) -> Span<'a> {
    Span::styled(text, Style::default().fg(DIM))
}

fn accent<'a>(text: impl Into<std::borrow::Cow<'a, str>>, color: Color) -> Span<'a> {
    Span::styled(
        text,
        Style::default().fg(color).add_modifier(Modifier::BOLD),
    )
}

fn block(title: &str, color: Color) -> Block<'_> {
    Block::bordered()
        .title(accent(title, color))
        .border_type(ratatui::widgets::BorderType::Rounded)
        .border_style(Style::default().fg(color))
        .style(Style::default().bg(PANEL).fg(TEXT))
}

fn highlight<'a>(text: &'a str, pattern: Option<&Regex>) -> Vec<Span<'a>> {
    let mut spans = Vec::new();
    let mut at = 0;
    if let Some(pattern) = pattern {
        for hit in pattern.find_iter(text) {
            spans.push(Span::raw(&text[at..hit.start()]));
            spans.push(accent(hit.as_str(), GOLD));
            at = hit.end();
        }
    }
    spans.push(Span::raw(&text[at..]));
    spans
}

fn truncate(text: &str, width: usize) -> String {
    if text.width() <= width {
        return text.into();
    }
    let mut end = 0;
    let mut used = 0;
    for (index, character) in text.char_indices() {
        let size = unicode_width::UnicodeWidthChar::width(character).unwrap_or(0);
        if used + size >= width {
            break;
        }
        used += size;
        end = index + character.len_utf8();
    }
    format!("{}…", &text[..end])
}

fn draw_input(
    frame: &mut Frame,
    area: Rect,
    input: &Input,
    placeholder: &str,
    boxed: bool,
) -> Option<(u16, u16)> {
    let inner = if boxed {
        let panel = block("", VIOLET);
        let inner = panel.inner(area);
        frame.render_widget(panel, area);
        inner
    } else {
        // No room for the box: the panel colour still marks the field.
        frame.render_widget(Block::default().style(Style::default().bg(PANEL)), area);
        area
    };
    if inner.width < 3 || inner.height == 0 {
        return None;
    }
    let room = usize::from(inner.width - 3);
    let mut start = 0;
    let mut width = input.text[..input.at].width();
    for (index, character) in input.text[..input.at].char_indices() {
        if width < room {
            break;
        }
        width =
            width.saturating_sub(unicode_width::UnicodeWidthChar::width(character).unwrap_or(0));
        start = index + character.len_utf8();
    }
    let text = if input.text.is_empty() {
        dim(placeholder)
    } else {
        Span::raw(&input.text[start..])
    };
    frame.render_widget(
        Paragraph::new(Line::from(vec![accent(" › ", MINT), text])),
        inner,
    );
    Some((
        inner.x + 3 + width.min(room.saturating_sub(1)) as u16,
        inner.y,
    ))
}

struct Screen;

impl Screen {
    fn open() -> io::Result<Self> {
        enable_raw_mode()?;
        let screen = Self;
        execute!(
            stderr(),
            EnterAlternateScreen,
            EnableBracketedPaste,
            EnableMouseCapture
        )?;
        Ok(screen)
    }

    fn restore() {
        let _ = execute!(
            stderr(),
            DisableMouseCapture,
            DisableBracketedPaste,
            LeaveAlternateScreen,
            crossterm::cursor::Show
        );
        let _ = disable_raw_mode();
    }
}

impl Drop for Screen {
    fn drop(&mut self) {
        Self::restore();
    }
}

pub fn pick(
    agents: &Arc<Agents>,
    filters: Filters,
    rows: Vec<Arc<Session>>,
    query: String,
) -> Result<Option<Arc<Session>>> {
    let screen = Screen::open()?;
    let mut terminal = Terminal::new(CrosstermBackend::new(stderr()))?;
    let (sender, receiver) = mpsc::channel();
    let generation = Arc::new(AtomicU64::new(0));
    let mut app = App::new(rows, filters, query, Arc::clone(&generation));
    let (searches, previews) = spawn_workers(agents, &sender, app.discovering, generation);
    drop(sender);
    let mut dirty = true;
    let result = loop {
        dirty |= app.updates(&receiver);
        app.request_background(&searches, &previews);
        if dirty {
            terminal.draw(|frame| app.draw(frame))?;
        }
        dirty = false;
        if !event::poll(Duration::from_millis(16))? {
            continue;
        }
        let action = match event::read()? {
            Event::Key(key) if key.kind != KeyEventKind::Release => app.key(key),
            Event::Mouse(mouse)
                if matches!(
                    mouse.kind,
                    MouseEventKind::Down(MouseButton::Left)
                        | MouseEventKind::ScrollUp
                        | MouseEventKind::ScrollDown
                ) =>
            {
                app.mouse(mouse)
            }
            Event::Paste(paste) => {
                if let Some(menu) = &mut app.menu {
                    menu.input.paste(&paste);
                    menu.cursor = 0;
                } else {
                    app.query.paste(&paste);
                    app.refresh_query();
                }
                Action::Continue
            }
            Event::Resize(..) => Action::Continue,
            _ => continue,
        };
        dirty = true;
        match action {
            Action::Continue => {}
            Action::Quit => break None,
            Action::Resume(index) => break Some(Arc::clone(&app.rows[index])),
        }
    };
    drop(terminal);
    drop(screen);
    Ok(result)
}
