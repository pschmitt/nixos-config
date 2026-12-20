use std::{
    borrow::Cow,
    collections::{BTreeMap, HashMap, HashSet, VecDeque},
    env,
    fs::{self, File},
    io::{BufRead, BufReader, Seek, SeekFrom},
    os::unix::fs::{FileExt as PositionedRead, MetadataExt},
    path::{Path, PathBuf},
    process::Command,
    time::{SystemTime, UNIX_EPOCH},
};

use anyhow::{Context, Result, bail};
use chrono::DateTime;
use fs2::FileExt;
use regex::Regex;
use rusqlite::{Connection, OpenFlags};
use serde::Deserialize;
use serde_json::Value;
use sha2::{Digest, Sha256};
use url::Url;
use uuid::Uuid;

#[derive(Clone, Copy, Debug, Deserialize, Eq, Hash, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    Agy,
    Claude,
    Codex,
    Opencode,
}

impl Kind {
    fn concord(self) -> &'static str {
        match self {
            Self::Agy => "antigravity",
            Self::Claude => "claude-code",
            Self::Codex => "codex",
            Self::Opencode => "opencode",
        }
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Agent {
    pub kind: Kind,
    pub config_dir: PathBuf,
    pub program: PathBuf,
    pub resume_args: Vec<String>,
}

pub type Agents = BTreeMap<String, Agent>;
pub type SessionKey = (String, String);
pub type Active = HashMap<SessionKey, Option<u32>>;
pub type Claims = HashMap<String, Vec<String>>;

pub fn load_agents() -> Result<Agents> {
    let path = env::var_os("RESUME_AGENTS_CONFIG").context("RESUME_AGENTS_CONFIG is not set")?;
    let agents: Agents =
        serde_json::from_reader(File::open(&path).context("open agent configuration")?)
            .context("read agent configuration")?;
    if agents.is_empty() {
        bail!("resume has no configured agents");
    }
    Ok(agents)
}

pub struct Session {
    pub stamp: f64,
    pub key: SessionKey,
    pub kind: Kind,
    pub cwd: PathBuf,
    pub title: String,
    pub source: PathBuf,
    pub concord_id: String,
    pub summary: Option<String>,
    /// Atuin thread id of a conversation recorded on another host.
    pub remote: Option<String>,
}

impl Session {
    fn new(
        stamp: f64,
        agent: &str,
        kind: Kind,
        id: String,
        cwd: PathBuf,
        title: String,
        source: PathBuf,
    ) -> Self {
        let digest = Sha256::digest(id.as_bytes());
        let concord_id = format!(
            "{}:{:02x}{:02x}{:02x}{:02x}",
            kind.concord(),
            digest[0],
            digest[1],
            digest[2],
            digest[3]
        );
        Self {
            stamp,
            key: (agent.into(), id),
            kind,
            cwd,
            title,
            source,
            concord_id,
            summary: None,
            remote: None,
        }
    }

    pub fn folder(&self) -> &str {
        self.cwd
            .file_name()
            .and_then(|name| name.to_str())
            .unwrap_or("/")
    }

    pub fn ids(&self) -> [&str; 2] {
        [&self.key.1, &self.concord_id]
    }

    pub fn label(&self) -> &str {
        if self.title.is_empty() {
            "untitled"
        } else {
            &self.title
        }
    }

    fn transcript(&self) -> Option<PathBuf> {
        match self.kind {
            Kind::Claude | Kind::Codex => return Some(self.source.clone()),
            // Messages live in the database at `source`; preview and search
            // read them from there instead of a transcript file.
            Kind::Opencode => return None,
            Kind::Agy => {}
        }
        let id = Uuid::parse_str(&self.key.1).ok()?;
        let logs = self
            .source
            .parent()?
            .join("brain")
            .join(id.to_string())
            .join(".system_generated/logs");
        ["transcript_full.jsonl", "transcript.jsonl"]
            .into_iter()
            .map(|name| logs.join(name))
            .find(|path| path.is_file())
    }
}

pub fn plain(text: &str) -> String {
    text.chars()
        .filter(|c| !c.is_control() || c.is_whitespace())
        .collect::<String>()
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

fn field<'a>(value: &'a Value, key: &str) -> &'a str {
    value[key].as_str().unwrap_or_default()
}

fn paths(root: &Path, pattern: &str) -> impl Iterator<Item = PathBuf> {
    glob::glob(&format!(
        "{}/{pattern}",
        glob::Pattern::escape(&root.to_string_lossy())
    ))
    .into_iter()
    .flatten()
    .filter_map(Result::ok)
}

fn modified(path: &Path) -> Option<f64> {
    Some(
        path.metadata()
            .ok()?
            .modified()
            .ok()?
            .duration_since(UNIX_EPOCH)
            .ok()?
            .as_secs_f64(),
    )
}

fn json_lines(path: &Path) -> impl Iterator<Item = Value> {
    File::open(path).ok().into_iter().flat_map(|file| {
        BufReader::new(file)
            .lines()
            .map_while(Result::ok)
            .filter_map(|line| serde_json::from_str(&line).ok())
    })
}

fn codex_titles(root: &Path) -> HashMap<String, String> {
    json_lines(&root.join("session_index.jsonl"))
        .filter_map(|row| {
            let id = field(&row, "id");
            let title = field(&row, "thread_name");
            (!id.is_empty() && !title.is_empty()).then(|| (id.into(), title.into()))
        })
        .collect()
}

fn antigravity(agent: &str, db: &Path) -> rusqlite::Result<Vec<Session>> {
    let connection = Connection::open_with_flags(db, OpenFlags::SQLITE_OPEN_READ_ONLY)?;
    let mut statement = connection.prepare("SELECT conversation_id,title,preview,last_modified_time,workspace_uris FROM conversation_summaries")?;
    let rows = statement.query_map([], |row| {
        Ok((
            row.get::<_, String>(0)?,
            row.get::<_, Option<String>>(1)?,
            row.get::<_, Option<String>>(2)?,
            row.get::<_, String>(3)?,
            row.get::<_, String>(4)?,
        ))
    })?;
    Ok(rows
        .filter_map(Result::ok)
        .filter_map(|(id, title, summary, modified, workspace)| {
            let uri = serde_json::from_str::<Vec<String>>(&workspace)
                .ok()?
                .into_iter()
                .next()?;
            let cwd = Url::parse(&uri).ok()?.to_file_path().ok()?;
            let stamp = DateTime::parse_from_rfc3339(&modified)
                .ok()?
                .timestamp_micros() as f64
                / 1_000_000.0;
            if stamp <= 0.0 {
                return None;
            }
            let label = title
                .as_deref()
                .filter(|title| !title.is_empty())
                .or(summary.as_deref())
                .unwrap_or_default();
            let mut session =
                Session::new(stamp, agent, Kind::Agy, id, cwd, plain(label), db.into());
            session.summary = summary;
            Some(session)
        })
        .collect())
}

/// OpenCode's schema: `true` picks the v2 tables (`session_v2`,
/// `session_message`, `session_part`), `false` the legacy ones (`session`,
/// `message`, `part`), `None` when neither exists.
fn opencode_schema(connection: &Connection) -> Option<bool> {
    let has = |table: &str| {
        connection
            .query_row(
                "SELECT EXISTS(SELECT 1 FROM sqlite_master \
                 WHERE type = 'table' AND name = ?1)",
                rusqlite::params![table],
                |row| row.get::<_, i64>(0),
            )
            .unwrap_or(0)
            > 0
    };
    if has("session_v2") {
        Some(true)
    } else if has("session") {
        Some(false)
    } else {
        None
    }
}

fn opencode(agent: &str, db: &Path) -> rusqlite::Result<Vec<Session>> {
    let connection = Connection::open_with_flags(db, OpenFlags::SQLITE_OPEN_READ_ONLY)?;
    let Some(v2) = opencode_schema(&connection) else {
        return Ok(Vec::new());
    };
    let table = if v2 { "session_v2" } else { "session" };
    let rows = {
        let mut statement = connection.prepare(&format!(
            "SELECT id, COALESCE(title, ''), directory, time_updated FROM {table} \
             WHERE parent_id IS NULL AND time_archived IS NULL \
             ORDER BY time_updated DESC"
        ))?;
        let rows = statement.query_map([], |row| {
            Ok((
                row.get::<_, String>(0)?,
                row.get::<_, String>(1)?,
                row.get::<_, String>(2)?,
                row.get::<_, i64>(3)?,
            ))
        })?;
        rows.filter_map(Result::ok).collect::<Vec<_>>()
    };
    let mut sessions = Vec::new();
    for (id, title, cwd, updated) in rows {
        let stamp = updated as f64 / 1000.0;
        if stamp <= 0.0 || cwd.is_empty() {
            continue;
        }
        let title = if title.is_empty() {
            opencode_first_user(&connection, v2, &id).unwrap_or_default()
        } else {
            title
        };
        sessions.push(Session::new(
            stamp,
            agent,
            Kind::Opencode,
            id,
            cwd.into(),
            plain(&title),
            db.into(),
        ));
    }
    Ok(sessions)
}

struct OpencodeRow {
    role: Role,
    id: String,
    data: String,
}

/// User/assistant message rows of one OpenCode session, oldest or newest
/// first (capped: a session can hold thousands of tool-step messages).
fn opencode_rows(
    connection: &Connection,
    v2: bool,
    session_id: &str,
    desc: bool,
    limit: i64,
) -> Vec<OpencodeRow> {
    let direction = if desc { "DESC" } else { "ASC" };
    let sql = if v2 {
        format!(
            "SELECT id, type, data FROM session_message \
             WHERE session_id = ?1 AND type IN ('user', 'assistant') \
             ORDER BY seq {direction} LIMIT ?2"
        )
    } else {
        format!(
            "SELECT id, json_extract(data, '$.role'), data FROM message \
             WHERE session_id = ?1 \
             AND json_extract(data, '$.role') IN ('user', 'assistant') \
             ORDER BY time_created {direction}, id {direction} LIMIT ?2"
        )
    };
    let Ok(mut statement) = connection.prepare(&sql) else {
        return Vec::new();
    };
    let rows = statement.query_map(rusqlite::params![session_id, limit], |row| {
        Ok((
            row.get::<_, String>(0)?,
            row.get::<_, String>(1)?,
            row.get::<_, String>(2)?,
        ))
    });
    let Ok(rows) = rows else {
        return Vec::new();
    };
    rows.filter_map(Result::ok)
        .filter_map(|(id, role, data)| {
            let role = match role.as_str() {
                "user" => Role::User,
                "assistant" => Role::Assistant,
                _ => return None,
            };
            Some(OpencodeRow { role, id, data })
        })
        .collect()
}

/// The readable text of one message: user text sits on the v2 message row,
/// everything else is in the text parts.
fn opencode_text(connection: &Connection, v2: bool, row: &OpencodeRow) -> Option<String> {
    if v2 && row.role == Role::User {
        let value: Value = serde_json::from_str(&row.data).ok()?;
        return value["text"].as_str().map(str::to_owned);
    }
    let sql = if v2 {
        "SELECT data FROM session_part \
         WHERE message_id = ?1 AND type = 'text' ORDER BY ordinal"
    } else {
        "SELECT data FROM part \
         WHERE message_id = ?1 AND json_extract(data, '$.type') = 'text' ORDER BY id"
    };
    let mut statement = connection.prepare(sql).ok()?;
    let parts = statement
        .query_map(rusqlite::params![row.id], |r| r.get::<_, String>(0))
        .ok()?;
    let texts: Vec<String> = parts
        .filter_map(Result::ok)
        .filter_map(|data| serde_json::from_str::<Value>(&data).ok())
        .filter_map(|value| value["text"].as_str().map(str::to_owned))
        .collect();
    (!texts.is_empty()).then(|| texts.join("\n"))
}

fn opencode_messages(
    connection: &Connection,
    v2: bool,
    session_id: &str,
    desc: bool,
    limit: i64,
) -> Vec<Message> {
    opencode_rows(connection, v2, session_id, desc, limit)
        .iter()
        .filter_map(|row| {
            let text = opencode_text(connection, v2, row)?;
            let text = text.trim();
            if text.is_empty() || excluded(text) {
                return None;
            }
            Some(Message {
                role: row.role,
                text: text
                    .chars()
                    .filter(|c| !c.is_control() || matches!(c, '\n' | '\t'))
                    .collect(),
            })
        })
        .collect()
}

fn opencode_first_user(connection: &Connection, v2: bool, session_id: &str) -> Option<String> {
    opencode_messages(connection, v2, session_id, false, 100)
        .into_iter()
        .find(|message| message.role == Role::User)
        .map(|message| message.text)
}

enum Candidate<'a> {
    Transcript {
        stamp: f64,
        name: &'a str,
        kind: Kind,
        path: PathBuf,
    },
    Summary(Session),
}

impl Candidate<'_> {
    fn stamp(&self) -> f64 {
        match self {
            Self::Transcript { stamp, .. } => *stamp,
            Self::Summary(session) => session.stamp,
        }
    }
}

/// Claude Code config dirs (one per account) may share one projects/ tree
/// through a symlink.
fn claude_projects(agent: &Agent) -> PathBuf {
    let dir = agent.config_dir.join("projects");
    fs::canonicalize(&dir).unwrap_or(dir)
}

/// Which account started each Claude session, for accounts that share a
/// projects/ tree: every account logs its own prompts, with the session id,
/// to history.jsonl in its config dir.
fn claude_owners(agents: &Agents) -> HashMap<String, &str> {
    let mut sharing: HashMap<PathBuf, Vec<(&str, &Agent)>> = HashMap::new();
    for (name, agent) in agents {
        if agent.kind == Kind::Claude {
            sharing
                .entry(claude_projects(agent))
                .or_default()
                .push((name, agent));
        }
    }
    let mut owners = HashMap::new();
    for (name, agent) in sharing
        .into_values()
        .filter(|group| group.len() > 1)
        .flatten()
    {
        // sessions/ also covers a running session that has no prompt logged yet.
        let live = paths(&agent.config_dir, "sessions/*.json")
            .filter_map(|path| serde_json::from_reader::<_, Value>(File::open(path).ok()?).ok());
        for row in json_lines(&agent.config_dir.join("history.jsonl")).chain(live) {
            let id = field(&row, "sessionId");
            if !id.is_empty() {
                owners.entry(id.to_owned()).or_insert(name);
            }
        }
    }
    owners
}

pub fn discover(agents: &Agents, mut emit: impl FnMut(Session) -> bool) {
    let mut seen = HashSet::new();
    let mut candidates = Vec::new();
    let mut titles = HashMap::new();
    let owners = claude_owners(agents);
    for (name, agent) in agents {
        if agent.kind == Kind::Claude {
            let projects = claude_projects(agent);
            if !seen.insert((agent.kind, projects.clone())) {
                continue;
            }
            candidates.extend(paths(&projects, "*/*.jsonl").filter_map(|path| {
                let owner = path
                    .file_stem()
                    .and_then(|id| id.to_str())
                    .and_then(|id| owners.get(id).copied());
                Some(Candidate::Transcript {
                    stamp: modified(&path)?,
                    name: owner.unwrap_or(name),
                    kind: agent.kind,
                    path,
                })
            }));
            continue;
        }
        if !seen.insert((agent.kind, agent.config_dir.clone())) {
            continue;
        }
        let pattern = match agent.kind {
            Kind::Codex => {
                titles.insert(name.as_str(), codex_titles(&agent.config_dir));
                "sessions/*/*/*/*.jsonl"
            }
            Kind::Claude => unreachable!("Claude transcripts are found above"),
            Kind::Agy => {
                let db = agent.config_dir.join("conversation_summaries.db");
                if db.is_file() {
                    match antigravity(name, &db) {
                        Ok(rows) => candidates.extend(rows.into_iter().map(Candidate::Summary)),
                        Err(error) => eprintln!("resume: {error}"),
                    }
                }
                continue;
            }
            Kind::Opencode => {
                let db = agent.config_dir.join("opencode.db");
                if db.is_file() {
                    match opencode(name, &db) {
                        Ok(rows) => candidates.extend(rows.into_iter().map(Candidate::Summary)),
                        Err(error) => eprintln!("resume: {error}"),
                    }
                }
                continue;
            }
        };
        candidates.extend(paths(&agent.config_dir, pattern).filter_map(|path| {
            Some(Candidate::Transcript {
                stamp: modified(&path)?,
                name,
                kind: agent.kind,
                path,
            })
        }));
    }
    let local: Vec<String> = candidates
        .iter()
        .filter_map(|candidate| match candidate {
            Candidate::Transcript { path, .. } => path.file_name()?.to_str().map(str::to_owned),
            Candidate::Summary(session) => Some(session.key.1.clone()),
        })
        .collect();
    candidates.extend(
        atuin_threads(agents, &local)
            .into_iter()
            .map(Candidate::Summary),
    );
    candidates.sort_by(|a, b| b.stamp().total_cmp(&a.stamp()));
    for candidate in candidates {
        let session = match candidate {
            Candidate::Summary(session) => Some(session),
            Candidate::Transcript {
                stamp,
                name,
                kind,
                path,
            } => transcript_record(stamp, name, kind, path, titles.get(name)),
        };
        if let Some(session) = session
            && !emit(session)
        {
            break;
        }
    }
}

/// Conversations atuin synced from other hosts, minus those already on disk.
/// Best effort: no atuin, no daemon or no threads simply yields nothing.
fn atuin_threads(agents: &Agents, local: &[String]) -> Vec<Session> {
    let Ok(output) = Command::new("atuin")
        .args(["threads", "list", "--exclude-subagents", "--style", "json"])
        .stderr(std::process::Stdio::null())
        .output()
    else {
        return Vec::new();
    };
    let Ok(Value::Array(threads)) = serde_json::from_slice::<Value>(&output.stdout) else {
        return Vec::new();
    };
    threads
        .iter()
        .filter_map(|thread| {
            let kind = match field(thread, "harness") {
                "claude-code" => Kind::Claude,
                "codex" => Kind::Codex,
                "antigravity" => Kind::Agy,
                "opencode" => Kind::Opencode,
                _ => return None,
            };
            let id = field(thread, "session_id");
            let atuin_id = field(thread, "atuin_id");
            if id.is_empty() || atuin_id.is_empty() || local.iter().any(|name| name.contains(id)) {
                return None;
            }
            let name = agents
                .iter()
                .find(|(_, agent)| agent.kind == kind)
                .map(|(name, _)| name)?;
            let stamp = DateTime::parse_from_rfc3339(field(thread, "updated_at"))
                .ok()?
                .timestamp() as f64;
            let title = ["title", "preview"]
                .into_iter()
                .map(|key| field(thread, key))
                .find(|value| !value.is_empty())
                .unwrap_or_default();
            let mut session = Session::new(
                stamp,
                name,
                kind,
                id.into(),
                field(thread, "cwd").into(),
                plain(title),
                PathBuf::new(),
            );
            session.remote = Some(atuin_id.into());
            Some(session)
        })
        .collect()
}

fn transcript_record(
    stamp: f64,
    name: &str,
    kind: Kind,
    path: PathBuf,
    titles: Option<&HashMap<String, String>>,
) -> Option<Session> {
    let mut id = path.file_stem()?.to_str()?.to_owned();
    let mut cwd = String::new();
    let mut title = String::new();
    for line in BufReader::new(File::open(&path).ok()?)
        .lines()
        .take(100)
        .map_while(Result::ok)
    {
        if kind == Kind::Codex {
            if !line.contains("\"session_meta\"")
                && !line.contains("\"user_message\"")
                && !line.contains("\"user\"")
            {
                continue;
            }
        } else if !line.contains("\"user\"") && (!cwd.is_empty() || !line.contains("\"cwd\"")) {
            continue;
        }
        let Ok(record) = serde_json::from_str::<Value>(&line) else {
            continue;
        };
        if kind == Kind::Codex {
            let payload = &record["payload"];
            if field(&record, "type") == "session_meta" {
                cwd = field(payload, "cwd").into();
                if let Some(value) = payload["id"].as_str() {
                    id = value.into();
                }
                if let Some(value) = titles.and_then(|titles| titles.get(&id)) {
                    title.clone_from(value);
                }
            }
            match field(payload, "type") {
                "user_message" => title = field(payload, "message").into(),
                "message" if field(payload, "role") == "user" => {
                    let candidate = content(&payload["content"]);
                    if !excluded(&candidate) {
                        title = candidate.into_owned();
                    }
                }
                _ => {}
            }
        } else {
            if let Some(value) = record["cwd"].as_str().filter(|value| !value.is_empty()) {
                cwd = value.into();
            }
            if let Some(value) = record["sessionId"]
                .as_str()
                .filter(|value| !value.is_empty())
            {
                id = value.into();
            }
            if field(&record, "type") == "user"
                && let Some(value) = record["message"]["content"].as_str()
                && !value.starts_with('<')
            {
                title = value.into();
            }
        }
        if !cwd.is_empty() && !title.is_empty() {
            break;
        }
    }
    if let Some(value) = titles.and_then(|titles| titles.get(&id)) {
        title.clone_from(value);
    }
    (!cwd.is_empty()).then(|| Session::new(stamp, name, kind, id, cwd.into(), plain(&title), path))
}

pub fn relative_time(stamp: f64) -> String {
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs_f64();
    let seconds = (now - stamp) as u64;
    for (size, suffix) in [
        (31_536_000, "y"),
        (2_592_000, "mo"),
        (86_400, "d"),
        (3600, "h"),
        (60, "m"),
    ] {
        if seconds >= size {
            return format!("{}{suffix} ago", seconds / size);
        }
    }
    "now".into()
}

pub fn active_sessions(agents: &Agents) -> Active {
    let mut seen = HashSet::new();
    let mut active = HashMap::new();
    let locks: HashMap<u64, u32> = fs::read_to_string("/proc/locks")
        .unwrap_or_default()
        .lines()
        .filter_map(|line| {
            let fields = line.split_whitespace().collect::<Vec<_>>();
            if *fields.get(1)? != "FLOCK" {
                return None;
            }
            Some((
                fields.get(5)?.rsplit(':').next()?.parse().ok()?,
                fields.get(4)?.parse().ok()?,
            ))
        })
        .collect();
    for (name, agent) in agents {
        if !seen.insert((agent.kind, &agent.config_dir)) {
            continue;
        }
        match agent.kind {
            // OpenCode TUIs run against the shared background service and
            // carry no per-session lock or flag to spot here.
            Kind::Agy | Kind::Opencode => {}
            Kind::Claude => {
                for path in paths(&agent.config_dir, "sessions/*.json") {
                    let Some((id, pid)) = (|| {
                        let row: Value = serde_json::from_reader(File::open(path).ok()?).ok()?;
                        let pid: u32 = row["pid"]
                            .as_u64()
                            .or_else(|| row["pid"].as_str()?.parse().ok())?
                            .try_into()
                            .ok()?;
                        let comm = fs::read_to_string(format!("/proc/{pid}/comm")).ok()?;
                        comm.to_ascii_lowercase().contains("claude").then_some(())?;
                        Some((row["sessionId"].as_str()?.to_owned(), pid))
                    })() else {
                        continue;
                    };
                    if !id.is_empty() {
                        active.insert((name.clone(), id), Some(pid));
                    }
                }
            }
            Kind::Codex => {
                for path in paths(&agent.config_dir, "thread-writer-locks/*.lock") {
                    if let (Ok(lock), Some(id)) = (
                        File::open(&path),
                        path.file_stem().and_then(|id| id.to_str()),
                    ) && let Err(error) = FileExt::try_lock_exclusive(&lock)
                        && error.kind() == std::io::ErrorKind::WouldBlock
                    {
                        let pid = lock
                            .metadata()
                            .ok()
                            .and_then(|meta| locks.get(&meta.ino()).copied());
                        active.insert((name.clone(), id.into()), pid);
                    }
                }
            }
        }
    }
    active
}

pub fn concord_claims() -> Claims {
    let Ok(output) = Command::new("concord").arg("status").output() else {
        return Claims::new();
    };
    if !output.status.success() {
        return Claims::new();
    }
    let mut claims = Claims::new();
    let text = String::from_utf8_lossy(&output.stdout);
    let lines = text
        .lines()
        .skip_while(|line| *line != "Active work")
        .skip(1)
        .take_while(|line| line.is_empty() || line.starts_with(' '));
    for line in lines {
        let mut fields = line.split_whitespace();
        if let (Some(task), Some("active"), Some(_), Some(owner)) =
            (fields.next(), fields.next(), fields.next(), fields.next())
            && let Some((_, names)) = line.split_once("touches: ")
        {
            let names = names.split("  (child of ").next().unwrap_or_default();
            let entry = claims.entry(owner.into()).or_default();
            entry.push(task.into());
            entry.extend(
                names
                    .split(", ")
                    .filter(|name| *name != "-")
                    .map(str::to_owned),
            );
        }
    }
    claims
}

pub fn switch_live(session: &Session, agents: &Agents) -> bool {
    let active = active_sessions(agents);
    let Some(pid) = active.get(&session.key) else {
        return false;
    };
    let pane = pid.and_then(tmux_pane);
    if let Some(pane) = pane
        && env::var("TMUX_PANE").ok().as_deref() != Some(&pane)
        && ["switch-client", "select-window", "select-pane"]
            .into_iter()
            .all(|command| {
                Command::new("tmux")
                    .args([command, "-t", &pane])
                    .status()
                    .is_ok_and(|status| status.success())
            })
    {
        return true;
    }
    eprintln!(
        "resume: session is active, but its tmux pane could not be reached; starting native resume."
    );
    false
}

fn tmux_pane(mut pid: u32) -> Option<String> {
    env::var_os("TMUX")?;
    let output = Command::new("tmux")
        .args(["list-panes", "-a", "-F", "#{pane_id}\t#{pane_tty}"])
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let text = String::from_utf8(output.stdout).ok()?;
    let mut seen = HashSet::new();
    while pid > 1 && seen.insert(pid) {
        if let Ok(tty) = fs::read_link(format!("/proc/{pid}/fd/0")) {
            let names = text
                .lines()
                .filter_map(|line| line.split_once('\t'))
                .filter(|(_, path)| Path::new(path) == tty)
                .map(|(pane, _)| pane)
                .collect::<HashSet<_>>();
            if names.len() == 1 {
                return names.into_iter().next().map(str::to_owned);
            }
        }
        let stat = fs::read_to_string(format!("/proc/{pid}/stat")).ok()?;
        pid = stat
            .rsplit_once(')')?
            .1
            .split_whitespace()
            .nth(1)?
            .parse()
            .ok()?;
    }
    None
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Role {
    User,
    Assistant,
}

impl Role {
    pub fn label(self, agent: &str) -> &str {
        match self {
            Self::User => "You",
            Self::Assistant => agent,
        }
    }
}

pub struct Message {
    pub role: Role,
    pub text: String,
}

fn content(value: &Value) -> Cow<'_, str> {
    match value {
        Value::String(text) => Cow::Borrowed(text),
        Value::Array(parts) => Cow::Owned(
            parts
                .iter()
                .filter_map(|part| {
                    matches!(field(part, "type"), "text" | "input_text" | "output_text")
                        .then(|| part["text"].as_str())
                        .flatten()
                })
                .collect::<Vec<_>>()
                .join("\n"),
        ),
        _ => Cow::Borrowed(""),
    }
}

fn excluded(text: &str) -> bool {
    ["<", "# AGENTS.md", "# Developer", "# system"]
        .iter()
        .any(|prefix| text.starts_with(prefix))
}

fn extract(kind: Kind, record: &Value) -> Option<Message> {
    let (role, value) = match kind {
        Kind::Claude => (field(record, "type"), &record["message"]["content"]),
        Kind::Codex => {
            let item = &record["payload"];
            if field(record, "type") != "response_item" || field(item, "type") != "message" {
                return None;
            }
            (field(item, "role"), &item["content"])
        }
        Kind::Agy => {
            let role = match field(record, "type") {
                "USER_INPUT" if field(record, "source") != "SYSTEM_SDK" => "user",
                "PLANNER_RESPONSE" => "assistant",
                _ => return None,
            };
            (role, &record["content"])
        }
        // OpenCode messages come from its database, not a transcript file.
        Kind::Opencode => return None,
    };
    let role = match role {
        "user" => Role::User,
        "assistant" => Role::Assistant,
        _ => return None,
    };
    let raw = content(value);
    let mut text = raw.trim();
    if kind == Kind::Agy && role == Role::User && text.starts_with("<USER_REQUEST") {
        text = text
            .split_once('>')?
            .1
            .split_once("</USER_REQUEST>")?
            .0
            .trim();
    }
    if text.is_empty() || (kind != Kind::Agy && excluded(text)) {
        return None;
    }
    Some(Message {
        role,
        text: text
            .chars()
            .filter(|c| !c.is_control() || matches!(c, '\n' | '\t'))
            .collect(),
    })
}

fn opencode_preview(session: &Session) -> Vec<Message> {
    let Ok(connection) =
        Connection::open_with_flags(&session.source, OpenFlags::SQLITE_OPEN_READ_ONLY)
    else {
        return Vec::new();
    };
    let Some(v2) = opencode_schema(&connection) else {
        return Vec::new();
    };
    let mut messages = opencode_messages(&connection, v2, &session.key.1, false, 200);
    for message in &mut messages {
        let start = message
            .text
            .char_indices()
            .rev()
            .nth(2_999)
            .map_or(0, |(start, _)| start);
        message.text.drain(..start);
    }
    let latest_user = messages
        .iter()
        .rev()
        .find(|message| message.role == Role::User)
        .map(|message| message.text.clone());
    let skip = messages.len().saturating_sub(5);
    let mut tail: Vec<Message> = messages.into_iter().skip(skip).collect();
    if let Some(text) = latest_user
        && !tail
            .iter()
            .any(|message| message.role == Role::User && message.text == text)
    {
        tail.insert(
            0,
            Message {
                role: Role::User,
                text,
            },
        );
    }
    tail
}

fn excerpt(role: Role, text: &str, pattern: &Regex) -> Option<Message> {
    let found = pattern.find(text)?;
    let start = text[..found.start()]
        .char_indices()
        .rev()
        .nth(49)
        .map_or(0, |(start, _)| start);
    let end = text[found.end()..]
        .char_indices()
        .nth(89)
        .map_or(text.len(), |(end, _)| found.end() + end);
    let prefix = if start == 0 { "" } else { "…" };
    let suffix = if end == text.len() { "" } else { "…" };
    Some(Message {
        role,
        text: format!("{prefix}{}{suffix}", &text[start..end]),
    })
}

pub fn preview(session: &Session) -> Vec<Message> {
    if session.kind == Kind::Opencode {
        return opencode_preview(session);
    }
    const TAIL: u64 = 4 * 1024 * 1024;
    let items = (|| {
        let mut file = File::open(session.transcript()?).ok()?;
        let size = file.metadata().ok()?.len();
        file.seek(SeekFrom::Start(size.saturating_sub(TAIL))).ok()?;
        let mut reader = BufReader::new(file);
        if size > TAIL {
            reader.read_until(b'\n', &mut Vec::new()).ok()?;
        }
        let mut tail = VecDeque::with_capacity(5);
        let mut latest_user = None;
        reader.split(b'\n').map_while(Result::ok).for_each(|line| {
            let Some(mut message) = serde_json::from_slice(&line)
                .ok()
                .and_then(|value| extract(session.kind, &value))
            else {
                return;
            };
            let start = message
                .text
                .char_indices()
                .rev()
                .nth(2_999)
                .map_or(0, |(start, _)| start);
            message.text.drain(..start);
            if message.role == Role::User {
                latest_user = Some(message.text.clone());
            }
            if tail.len() == 5 {
                tail.pop_front();
            }
            tail.push_back(message);
        });
        if let Some(text) = latest_user
            && !tail
                .iter()
                .any(|message| message.role == Role::User && message.text == text)
        {
            tail.push_front(Message {
                role: Role::User,
                text,
            });
        }
        Some(tail.into_iter().collect::<Vec<_>>())
    })()
    .unwrap_or_default();
    if items.is_empty()
        && let Some(text) = &session.summary
    {
        return vec![Message {
            role: Role::Assistant,
            text: text.clone(),
        }];
    }
    items
}

pub fn search_body(
    session: &Session,
    pattern: &Regex,
    prefilter: Option<&regex::bytes::Regex>,
    cancelled: impl Fn() -> bool,
) -> Option<Message> {
    if session.kind == Kind::Opencode {
        let connection =
            Connection::open_with_flags(&session.source, OpenFlags::SQLITE_OPEN_READ_ONLY).ok()?;
        let v2 = opencode_schema(&connection)?;
        for row in opencode_rows(&connection, v2, &session.key.1, true, 5000) {
            if cancelled() {
                return None;
            }
            let Some(text) = opencode_text(&connection, v2, &row) else {
                continue;
            };
            if excluded(text.trim()) {
                continue;
            }
            if let Some(hit) = excerpt(row.role, &plain(&text), pattern) {
                return Some(hit);
            }
        }
        return None;
    }
    let file = File::open(session.transcript()?).ok()?;
    find_from_end(&file, cancelled, |raw| {
        if !may_contain_message(raw, session.kind)
            || prefilter.is_some_and(|pattern| {
                !pattern.is_match(raw) && memchr::memmem::find(raw, b"\\u").is_none()
            })
        {
            return None;
        }
        let message = extract(session.kind, &serde_json::from_slice(raw).ok()?)?;
        excerpt(message.role, &plain(&message.text), pattern)
    })
}

fn may_contain_message(raw: &[u8], kind: Kind) -> bool {
    let contains = |needle: &[u8]| memchr::memmem::find(raw, needle).is_some();
    match kind {
        Kind::Codex => contains(b"\"message\"") && contains(b"\"response_item\""),
        Kind::Claude => contains(b"\"user\"") || contains(b"\"assistant\""),
        Kind::Agy => contains(b"\"USER_INPUT\"") || contains(b"\"PLANNER_RESPONSE\""),
        Kind::Opencode => false,
    }
}

// Most chats have large tool logs. Walk backwards to stop at the latest
// matching message without parsing earlier lines or buffering the whole file.
fn find_from_end<T>(
    file: &File,
    cancelled: impl Fn() -> bool,
    mut visit: impl FnMut(&[u8]) -> Option<T>,
) -> Option<T> {
    let mut offset = file.metadata().ok()?.len();
    let mut buffer = [0; 128 * 1024];
    let mut partial = Vec::new();
    while offset > 0 && !cancelled() {
        let length = offset.min(buffer.len() as u64) as usize;
        offset -= length as u64;
        let chunk = &mut buffer[..length];
        file.read_exact_at(chunk, offset).ok()?;
        let mut end = length;
        for boundary in memchr::memrchr_iter(b'\n', chunk) {
            if cancelled() {
                return None;
            }
            let suffix = &chunk[boundary + 1..end];
            let found = if partial.is_empty() {
                visit(suffix)
            } else {
                partial.extend(suffix.iter().rev().copied());
                partial.reverse();
                let found = visit(&partial);
                partial.clear();
                found
            };
            if found.is_some() {
                return found;
            }
            end = boundary;
        }
        partial.extend(chunk[..end].iter().rev().copied());
    }
    if cancelled() {
        return None;
    }
    partial.reverse();
    visit(&partial)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    #[test]
    fn shared_claude_projects_are_listed_once_under_their_account() {
        let root = env::temp_dir().join(format!("resume-shared-{}", std::process::id()));
        let shared = root.join("claude/projects/-work");
        fs::create_dir_all(&shared).unwrap();
        fs::create_dir_all(root.join("claude-work")).unwrap();
        std::os::unix::fs::symlink(
            root.join("claude/projects"),
            root.join("claude-work/projects"),
        )
        .unwrap();
        for id in ["personal", "work", "unknown"] {
            fs::write(
                shared.join(format!("{id}.jsonl")),
                format!(
                    r#"{{"type":"user","cwd":"/work","sessionId":"{id}","message":{{"content":"hi"}}}}"#
                ),
            )
            .unwrap();
        }
        fs::write(
            root.join("claude/history.jsonl"),
            r#"{"sessionId":"personal"}"#,
        )
        .unwrap();
        fs::write(
            root.join("claude-work/history.jsonl"),
            r#"{"sessionId":"work"}"#,
        )
        .unwrap();
        let agent = |dir: &str| Agent {
            kind: Kind::Claude,
            config_dir: root.join(dir),
            program: PathBuf::from("claude"),
            resume_args: vec!["--resume".into()],
        };
        let agents = Agents::from([
            ("claude".into(), agent("claude")),
            ("claude-work".into(), agent("claude-work")),
        ]);

        let mut found = Vec::new();
        discover(&agents, |session| {
            found.push(session.key);
            true
        });
        found.sort();
        fs::remove_dir_all(&root).unwrap();

        let key = |agent: &str, id: &str| (agent.to_owned(), id.to_owned());
        assert_eq!(
            found,
            [
                key("claude", "personal"),
                key("claude", "unknown"),
                key("claude-work", "work"),
            ]
        );
    }

    #[test]
    fn reads_newest_match_across_buffer_boundaries() {
        let path = env::temp_dir().join(format!("resume-transcript-{}", std::process::id()));
        let mut file = fs::OpenOptions::new()
            .read(true)
            .write(true)
            .create_new(true)
            .open(&path)
            .unwrap();
        fs::remove_file(path).unwrap();
        let newer = "x".repeat(140_000) + " newer match";
        write!(file, "older match\n{newer}\nlast line without newline").unwrap();

        let found = find_from_end(
            &file,
            || false,
            |line| {
                let line = std::str::from_utf8(line).ok()?;
                line.contains("match").then(|| line.to_owned())
            },
        );
        assert_eq!(found.as_deref(), Some(newer.as_str()));
        assert_eq!(find_from_end(&file, || true, |_| Some(())), None);
    }

    #[test]
    fn discovers_opencode_sessions_from_the_v2_database() {
        let root = env::temp_dir().join(format!("resume-opencode-v2-{}", std::process::id()));
        let data = root.join("data");
        let work = root.join("work");
        fs::create_dir_all(&data).unwrap();
        fs::create_dir_all(&work).unwrap();
        let connection = Connection::open(data.join("opencode.db")).unwrap();
        connection
            .execute_batch(
                "CREATE TABLE session_v2 (id TEXT PRIMARY KEY, parent_id TEXT, \
                 directory TEXT NOT NULL, title TEXT, time_updated INTEGER NOT NULL, \
                 time_archived INTEGER); \
                 CREATE TABLE session_message (id TEXT PRIMARY KEY, session_id TEXT NOT NULL, \
                 type TEXT NOT NULL, seq INTEGER NOT NULL, data TEXT NOT NULL); \
                 CREATE TABLE session_part (message_id TEXT NOT NULL, session_id TEXT NOT NULL, \
                 ordinal INTEGER NOT NULL, type TEXT NOT NULL, data TEXT NOT NULL);",
            )
            .unwrap();
        let insert_session =
            |id: &str, parent: Option<&str>, title: Option<&str>, archived: bool| {
                connection
                    .execute(
                        "INSERT INTO session_v2 VALUES (?1, ?2, ?3, ?4, 1700000000000, ?5)",
                        rusqlite::params![
                            id,
                            parent,
                            work.to_str().unwrap(),
                            title,
                            archived.then_some(1700000001000_i64)
                        ],
                    )
                    .unwrap();
            };
        insert_session("ses_alpha", None, Some("Alpha work"), false);
        insert_session("ses_child", Some("ses_alpha"), Some("Child"), false);
        insert_session("ses_old", None, Some("Archived"), true);
        insert_session("ses_beta", None, None, false);
        let insert_message = |id: &str, session: &str, kind: &str, seq: i64, data: &str| {
            connection
                .execute(
                    "INSERT INTO session_message VALUES (?1, ?2, ?3, ?4, ?5)",
                    rusqlite::params![id, session, kind, seq, data],
                )
                .unwrap();
        };
        insert_message(
            "msg1",
            "ses_alpha",
            "user",
            1,
            r#"{"text":"first question"}"#,
        );
        insert_message("msg2", "ses_alpha", "assistant", 2, "{}");
        insert_message(
            "msg3",
            "ses_alpha",
            "user",
            3,
            r#"{"text":"a needle appears"}"#,
        );
        insert_message("msg4", "ses_beta", "user", 1, r#"{"text":"beta opens"}"#);
        for (ordinal, text) in [(0, "part one"), (1, "part two")] {
            connection
                .execute(
                    "INSERT INTO session_part VALUES ('msg2', 'ses_alpha', ?1, 'text', ?2)",
                    rusqlite::params![ordinal, format!(r#"{{"type":"text","text":"{text}"}}"#)],
                )
                .unwrap();
        }
        drop(connection);

        let agents = Agents::from([(
            "opencode".into(),
            Agent {
                kind: Kind::Opencode,
                config_dir: data,
                program: PathBuf::from("opencode"),
                resume_args: vec!["--session".into()],
            },
        )]);
        let mut found = Vec::new();
        discover(&agents, |session| {
            if session.remote.is_none() {
                found.push(session);
            }
            true
        });
        let mut got: Vec<_> = found
            .iter()
            .map(|session| (session.key.1.clone(), session.label().to_owned()))
            .collect();
        got.sort();
        assert_eq!(
            got,
            [
                ("ses_alpha".to_owned(), "Alpha work".to_owned()),
                ("ses_beta".to_owned(), "beta opens".to_owned()),
            ]
        );

        let alpha = found.iter().find(|s| s.key.1 == "ses_alpha").unwrap();
        let texts: Vec<_> = preview(alpha).iter().map(|m| m.text.clone()).collect();
        assert_eq!(
            texts,
            ["first question", "part one\npart two", "a needle appears"]
        );
        let pattern = Regex::new("needle").unwrap();
        let hit = search_body(alpha, &pattern, None, || false).unwrap();
        assert!(hit.text.contains("needle"));
        fs::remove_dir_all(&root).unwrap();
    }

    #[test]
    fn discovers_opencode_sessions_from_a_legacy_database() {
        let root = env::temp_dir().join(format!("resume-opencode-legacy-{}", std::process::id()));
        let data = root.join("data");
        let work = root.join("work");
        fs::create_dir_all(&data).unwrap();
        fs::create_dir_all(&work).unwrap();
        let connection = Connection::open(data.join("opencode.db")).unwrap();
        connection
            .execute_batch(
                "CREATE TABLE session (id TEXT PRIMARY KEY, parent_id TEXT, \
                 directory TEXT NOT NULL, title TEXT NOT NULL, \
                 time_updated INTEGER NOT NULL, time_archived INTEGER); \
                 CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT NOT NULL, \
                 time_created INTEGER NOT NULL, data TEXT NOT NULL); \
                 CREATE TABLE part (id TEXT PRIMARY KEY, message_id TEXT NOT NULL, \
                 session_id TEXT NOT NULL, data TEXT NOT NULL);",
            )
            .unwrap();
        connection
            .execute(
                "INSERT INTO session VALUES ('ses_legacy', NULL, ?1, 'Legacy work', \
                 1700000000000, NULL)",
                rusqlite::params![work.to_str().unwrap()],
            )
            .unwrap();
        connection
            .execute(
                "INSERT INTO message VALUES ('msg_u', 'ses_legacy', 1700000000000, \
                 '{\"role\":\"user\"}')",
                [],
            )
            .unwrap();
        connection
            .execute(
                "INSERT INTO part VALUES ('part_1', 'msg_u', 'ses_legacy', \
                 '{\"type\":\"text\",\"text\":\"legacy prompt\"}')",
                [],
            )
            .unwrap();
        drop(connection);

        let agents = Agents::from([(
            "opencode".into(),
            Agent {
                kind: Kind::Opencode,
                config_dir: data,
                program: PathBuf::from("opencode"),
                resume_args: vec!["--session".into()],
            },
        )]);
        let mut found = Vec::new();
        discover(&agents, |session| {
            if session.remote.is_none() {
                found.push(session);
            }
            true
        });
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].label(), "Legacy work");
        let texts: Vec<_> = preview(&found[0]).iter().map(|m| m.text.clone()).collect();
        assert_eq!(texts, ["legacy prompt"]);
        fs::remove_dir_all(&root).unwrap();
    }
}
