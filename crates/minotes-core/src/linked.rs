//! Linked (mounted) external folders.
//!
//! A linked folder maps an existing directory on disk (e.g. a repository's
//! `docs/` directory) to a MiNotes project/folder while keeping every file in
//! its original location on disk in **clean, standard Markdown**:
//!
//! - Zero MiNotes metadata files inside the linked folder (no `.minotes-folder.json`,
//!   no `.minotes-trash/`, no injected `id:`/`title:` frontmatter, no `<!-- id:... -->`
//!   comments). All path ↔ page mappings, content hashes, and original frontmatter
//!   live in MiNotes' SQLite tables (`linked_folders` and `linked_files`).
//! - Linking and reading a folder writes **zero bytes** to disk. Only pages whose
//!   block content actually changed in MiNotes are written back.
//! - UI-only page properties (such as `view:: kanban` or `mindmap-layout::`) are
//!   excluded from the page fingerprint and never trigger disk writes.
//! - External edits (e.g. coding agents or git pulls) are reconciled into SQLite
//!   using a two-pass matcher (exact text first, then similarity + position) so
//!   block IDs — and attached `((block-refs))`, block properties, and flashcards —
//!   survive routine edits without needing inline ID comments.
//! - Symbolic links anywhere below a linked root are never read or written through.
//! - Unlinking a folder removes the link and its indexed pages from MiNotes without
//!   ever touching any file or directory on disk.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs;
use std::path::{Component, Path, PathBuf};

use chrono::Utc;
use serde::Serialize;
use uuid::Uuid;

use crate::db::Database;
use crate::error::{Error, Result};
use crate::import::split::{self, OutBlock, SplitMode};
use crate::models::Folder;
use crate::outside::{self, ConflictCopy, ImportedPage, OutsideReport, PageRef, Rejected, MAX_FILE_BYTES, SYMLINK_REASON};
use crate::repo::export::{self, atomic_write, bytes_hash, content_hash, is_symlink, sanitize_component, symlink_below};
use crate::repo::sync::normalize_content;

/// Actor recorded on database changes made by linked-folder sync.
pub const ACTOR: &str = "linked-folder";

/// Maximum files scanned in one linked folder (safety guard against linking `/`).
pub const MAX_LINKED_FILES: usize = 5_000;

/// Directories always skipped inside linked folders (in addition to all dot-dirs).
const IGNORED_DIRS: &[&str] = &["node_modules", "target", "__pycache__"];

/// Information about one linked folder (for UI and status display).
#[derive(Debug, Clone, Serialize)]
pub struct LinkedFolderInfo {
    pub folder_id: Uuid,
    pub name: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub parent_id: Option<Uuid>,
    pub disk_path: String,
    pub created_at: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_synced: Option<String>,
    pub exists: bool,
    pub page_count: usize,
}

/// Result of syncing one or all linked folders.
#[derive(Debug, Clone, Default, Serialize)]
pub struct LinkedSyncReport {
    pub outside: OutsideReport,
    pub files_written: usize,
    pub files_deleted: usize,
    pub folders_missing: Vec<String>,
}

impl LinkedSyncReport {
    pub fn is_empty(&self) -> bool {
        self.outside.is_empty()
            && self.files_written == 0
            && self.files_deleted == 0
            && self.folders_missing.is_empty()
    }

    pub fn merge(&mut self, other: LinkedSyncReport) {
        self.outside.imported.extend(other.outside.imported);
        self.outside.created.extend(other.outside.created);
        self.outside.conflicts.extend(other.outside.conflicts);
        self.outside.trashed.extend(other.outside.trashed);
        self.outside.kept.extend(other.outside.kept);
        self.outside.restored.extend(other.outside.restored);
        self.outside.rejected.extend(other.outside.rejected);
        self.outside.errors.extend(other.outside.errors);
        self.files_written += other.files_written;
        self.files_deleted += other.files_deleted;
        self.folders_missing.extend(other.folders_missing);
    }
}

#[derive(Debug, Clone)]
struct TrackedFile {
    page_id: Uuid,
    rel_path: String,
    file_hash: String,
    page_fp: String,
    raw_frontmatter: Option<String>,
}

/// True for paths that linked-folder sync never inspects: dot-files/dot-dirs
/// (`.git`, `.DS_Store`, `.minotes-*`), backup `~` files, temp files, and
/// `node_modules` / `target` / `__pycache__`.
pub fn is_ignored(rel: &Path) -> bool {
    for c in rel.components() {
        let Component::Normal(n) = c else { return true };
        let s = n.to_string_lossy();
        if s.starts_with('.') || s.ends_with('~') || IGNORED_DIRS.contains(&s.as_ref()) {
            return true;
        }
    }
    rel.as_os_str().is_empty() || rel.to_string_lossy().ends_with(export::TMP_SUFFIX)
}

fn is_md(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .map(|e| e.eq_ignore_ascii_case("md"))
        .unwrap_or(false)
}

/// Normalize a relative path to POSIX `/` separators for DB storage.
fn rel_to_posix(rel: &Path) -> String {
    rel.components()
        .filter_map(|c| match c {
            Component::Normal(s) => Some(s.to_string_lossy().into_owned()),
            _ => None,
        })
        .collect::<Vec<_>>()
        .join("/")
}

fn posix_to_rel(posix: &str) -> PathBuf {
    let mut p = PathBuf::new();
    for seg in posix.split('/').filter(|s| !s.is_empty()) {
        p.push(seg);
    }
    p
}

// ── Frontmatter & Clean Markdown ──

/// Split optional YAML frontmatter (`---\n...\n---`) from a markdown file,
/// preserving the raw frontmatter text verbatim so round-tripping never reorders
/// or strips comments/keys from existing repo docs.
pub fn extract_frontmatter(text: &str) -> (Option<String>, &str) {
    let body = text.strip_prefix('\u{feff}').unwrap_or(text);
    let first_nl = match body.find('\n') {
        Some(i) => i,
        None => return (None, body),
    };
    if body[..first_nl].trim() != "---" {
        return (None, body);
    }
    let mut pos = first_nl + 1;
    while pos <= body.len() {
        let line_end = body[pos..].find('\n').map(|i| pos + i).unwrap_or(body.len());
        let line = &body[pos..line_end];
        if line.trim() == "---" {
            let after_delim = if line_end < body.len() { line_end + 1 } else { body.len() };
            let raw_fm = body[..after_delim].replace("\r\n", "\n");
            let rest = body[after_delim..].trim_start_matches(['\r', '\n']);
            return (Some(raw_fm), rest);
        }
        if line_end == body.len() {
            break;
        }
        pos = line_end + 1;
    }
    (None, body)
}

/// Parse clean Markdown body (after frontmatter) into MiNotes outliner blocks.
pub fn parse_clean_markdown(body: &str) -> Vec<OutBlock> {
    split::split(body, SplitMode::Outline)
}

fn is_heading(content: &str) -> bool {
    let t = content.trim_start();
    let hashes = t.chars().take_while(|&c| c == '#').count();
    hashes >= 1 && hashes <= 6 && t[hashes..].starts_with(' ')
}

fn starts_with_list_marker(content: &str) -> bool {
    let t = content.trim_start();
    if t.starts_with("- ") || t.starts_with("* ") || t.starts_with("+ ") {
        return true;
    }
    let digits = t.chars().take_while(|c| c.is_ascii_digit()).count();
    digits > 0 && digits <= 9 && (t[digits..].starts_with(". ") || t[digits..].starts_with(") "))
}

/// Render a page's blocks back to clean, standard Markdown without any MiNotes
/// ID comments or synthetic frontmatter. Original `raw_frontmatter` (if any) is
/// preserved verbatim at the top of the file.
pub fn render_clean_markdown(
    db: &Database,
    page_id: &Uuid,
    raw_frontmatter: Option<&str>,
) -> Result<String> {
    let blocks = db.get_page_blocks(page_id)?;

    let mut children: HashMap<Option<Uuid>, Vec<&crate::models::Block>> = HashMap::new();
    for b in &blocks {
        children.entry(b.parent_id).or_default().push(b);
    }
    for kids in children.values_mut() {
        kids.sort_by(|a, b| a.position.partial_cmp(&b.position).unwrap_or(std::cmp::Ordering::Equal));
    }
    let by_id: HashMap<Uuid, &crate::models::Block> = blocks.iter().map(|b| (b.id, b)).collect();

    // (block_id, list_depth): list_depth == 0 means top-level or direct under a heading.
    let mut stack: Vec<(Uuid, usize)> = Vec::new();
    if let Some(roots) = children.get(&None) {
        for r in roots.iter().rev() {
            stack.push((r.id, 0));
        }
    }

    let mut parts: Vec<(bool, String)> = Vec::new(); // (is_list_item, rendered_text)
    let mut emitted = 0usize;
    while let Some((id, list_depth)) = stack.pop() {
        let Some(block) = by_id.get(&id) else { continue };
        let kids = children.get(&Some(id));
        let has_kids = kids.map(|k| !k.is_empty()).unwrap_or(false);
        let content = block.content.trim_end();

        let (is_list, rendered, child_list_depth) = if is_heading(content) {
            (false, content.to_string(), 0usize)
        } else if list_depth == 0 {
            if has_kids {
                let first_prefix = if starts_with_list_marker(content) { "" } else { "- " };
                let rendered = format_block_with_prefix(content, "", first_prefix, "  ");
                (true, rendered, 1usize)
            } else {
                let is_l = starts_with_list_marker(content);
                (is_l, content.to_string(), 0usize)
            }
        } else {
            let indent = "  ".repeat(list_depth);
            let cont_indent = "  ".repeat(list_depth + 1);
            let marker = if starts_with_list_marker(content) { "" } else { "- " };
            let rendered = format_block_with_prefix(content, &indent, marker, &cont_indent);
            (true, rendered, list_depth + 1)
        };

        if !rendered.trim().is_empty() {
            parts.push((is_list, rendered));
        }
        emitted += 1;
        if emitted > 100_000 {
            break;
        }
        if let Some(kids) = kids {
            for child in kids.iter().rev() {
                stack.push((child.id, child_list_depth));
            }
        }
    }

    let mut out = String::new();
    if let Some(fm) = raw_frontmatter {
        let fm = fm.replace("\r\n", "\n");
        out.push_str(fm.trim_end_matches('\n'));
        out.push('\n');
        if !parts.is_empty() {
            out.push('\n');
        }
    }

    for (idx, (is_list, text)) in parts.iter().enumerate() {
        if idx > 0 {
            let prev_is_list = parts[idx - 1].0;
            if prev_is_list && *is_list {
                out.push('\n');
            } else {
                out.push_str("\n\n");
            }
        }
        out.push_str(text);
    }

    if !out.is_empty() && !out.ends_with('\n') {
        out.push('\n');
    }
    Ok(out)
}

fn format_block_with_prefix(content: &str, indent: &str, marker: &str, cont_indent: &str) -> String {
    let mut out = String::new();
    for (i, line) in content.split('\n').enumerate() {
        if i == 0 {
            out.push_str(indent);
            out.push_str(marker);
            out.push_str(line);
        } else {
            out.push('\n');
            if !line.trim().is_empty() {
                out.push_str(cont_indent);
                out.push_str(line);
            }
        }
    }
    out
}

// ── Page Content Fingerprint (excludes UI-only properties) ──

/// Content-only fingerprint of a linked page: depends solely on the block tree
/// `(parent_id, position, content)` in outline order. UI-only changes (switching
/// to Kanban/Mind Map, pinning, collapsing blocks, opening tabs) do NOT change
/// this fingerprint and therefore never trigger a disk write.
pub(crate) fn linked_page_fp(db: &Database, page_id: &Uuid) -> Result<String> {
    let blocks = db.get_page_blocks(page_id)?;
    let mut acc = String::new();
    for b in &blocks {
        acc.push_str(
            &b.parent_id
                .map(|p| p.to_string())
                .unwrap_or_default(),
        );
        acc.push('\x1f');
        acc.push_str(&format!("{:.6}", b.position));
        acc.push('\x1f');
        acc.push_str(&b.content);
        acc.push('\x1e');
    }
    Ok(content_hash(&acc)[..16].to_string())
}

// ── Two-Pass Smart Block Reconciliation ──

fn strip_task_prefix(s: &str) -> &str {
    let t = s.trim();
    for p in [
        "- [ ] ", "- [x] ", "- [X] ", "- [-] ", "- [/] ",
        "TODO ", "DONE ", "DOING ", "NOW ", "LATER ", "WAITING ", "CANCELLED ",
    ] {
        if let Some(rest) = t.strip_prefix(p) {
            return rest.trim();
        }
    }
    t
}

fn char_bigrams(s: &str) -> HashMap<(char, char), usize> {
    let chars: Vec<char> = s.chars().collect();
    let mut m = HashMap::new();
    for w in chars.windows(2) {
        *m.entry((w[0], w[1])).or_insert(0) += 1;
    }
    m
}

fn dice_bigrams(a: &str, b: &str) -> f64 {
    if a == b {
        return 1.0;
    }
    let ba = char_bigrams(a);
    let bb = char_bigrams(b);
    let total_a: usize = ba.values().sum();
    let total_b: usize = bb.values().sum();
    if total_a + total_b == 0 {
        return 0.0;
    }
    let mut overlap = 0usize;
    for (k, &ca) in &ba {
        if let Some(&cb) = bb.get(k) {
            overlap += ca.min(cb);
        }
    }
    (2.0 * overlap as f64) / ((total_a + total_b) as f64)
}

fn word_jaccard(a: &str, b: &str) -> f64 {
    let wa: HashSet<&str> = a.split_whitespace().collect();
    let wb: HashSet<&str> = b.split_whitespace().collect();
    if wa.is_empty() && wb.is_empty() {
        return 1.0;
    }
    let inter = wa.intersection(&wb).count();
    let union = wa.union(&wb).count();
    if union == 0 {
        0.0
    } else {
        inter as f64 / union as f64
    }
}

/// Similarity in `[0.0, 1.0]` between two block contents for preserving block
/// identity across external edits without `<!-- id:... -->` comments.
pub(crate) fn block_similarity(old: &str, new: &str) -> f64 {
    let a = normalize_content(old).to_lowercase();
    let b = normalize_content(new).to_lowercase();
    if a == b {
        return 1.0;
    }
    if a.is_empty() || b.is_empty() {
        return 0.0;
    }
    // Task toggle (e.g. `- [ ] Fix bug` → `- [x] Fix bug`): clearly the same block.
    let sa = strip_task_prefix(&a);
    let sb = strip_task_prefix(&b);
    if !sa.is_empty() && sa == sb {
        return 0.95;
    }
    let dice = dice_bigrams(&a, &b);
    let jacc = word_jaccard(&a, &b);
    0.6 * dice + 0.4 * jacc
}

/// True if `block_id` or any descendant has an incoming block ref (`links.to_block`),
/// flashcard (`cards.block_id`), or PDF highlight (`highlights.block_id`).
fn block_subtree_has_references(db: &Database, root: &Uuid) -> Result<bool> {
    let ids = db.block_subtree_ids(root)?;
    let json = serde_json::to_string(&ids)?;
    let has_ref: bool = db.conn.query_row(
        "SELECT EXISTS(
             SELECT 1 FROM links WHERE to_block IN (SELECT value FROM json_each(?1))
             UNION ALL
             SELECT 1 FROM cards WHERE block_id IN (SELECT value FROM json_each(?1))
             UNION ALL
             SELECT 1 FROM highlights WHERE block_id IN (SELECT value FROM json_each(?1))
         )",
        rusqlite::params![json],
        |r| r.get(0),
    )?;
    Ok(has_ref)
}

#[derive(Debug, Default)]
struct ReconcileCounts {
    created: usize,
    updated: usize,
    removed: usize,
    parked_page_id: Option<Uuid>,
}

/// Reconcile a linked page's DB blocks against clean-Markdown `parsed` blocks:
///
/// 1. **Pass 1 (exact match):** Unchanged blocks keep their exact UUID (preferring
///    nearest relative index when duplicate lines exist).
/// 2. **Pass 2 (fuzzy/positional match):** Remaining unmatched blocks with
///    similarity ≥ 0.45 (or ≥ 0.35 when same heading level / near same index)
///    update the existing block **in place**, preserving its UUID and any
///    incoming `((block-refs))`, block properties, flashcards, or collapse state.
/// 3. **Pass 3 (insert/delete):** Truly new blocks get new UUIDs; truly removed
///    blocks are deleted cleanly — unless referenced by a block ref, flashcard,
///    or PDF highlight, in which case their subtree is parked safely in Trash.
fn reconcile_linked_page_blocks(
    db: &Database,
    page_id: &Uuid,
    page_title: &str,
    parsed: &[OutBlock],
) -> Result<ReconcileCounts> {
    let existing = db.get_page_blocks(page_id)?;
    let existing_by_id: HashMap<Uuid, &crate::models::Block> = existing.iter().map(|b| (b.id, b)).collect();
    let existing_idx: HashMap<Uuid, usize> = existing.iter().enumerate().map(|(i, b)| (b.id, i)).collect();

    let n_new = parsed.len();
    let n_old = existing.len();
    let mut assigned: Vec<Option<Uuid>> = vec![None; n_new];
    let mut claimed: HashSet<Uuid> = HashSet::new();

    // ── Pass 1: Exact normalized content match ──
    let mut exact_pool: HashMap<String, Vec<Uuid>> = HashMap::new();
    for b in &existing {
        exact_pool.entry(normalize_content(&b.content)).or_default().push(b.id);
    }
    for (new_i, pb) in parsed.iter().enumerate() {
        let key = normalize_content(&pb.content);
        if let Some(cands) = exact_pool.get(&key) {
            let best = cands
                .iter()
                .filter(|id| !claimed.contains(id))
                .min_by_key(|id| {
                    let old_i = existing_idx.get(id).copied().unwrap_or(0);
                    old_i.abs_diff(new_i)
                })
                .copied();
            if let Some(id) = best {
                assigned[new_i] = Some(id);
                claimed.insert(id);
            }
        }
    }

    // ── Pass 2: Similarity + position match on leftover blocks ──
    let unmatched_new: Vec<usize> = (0..n_new).filter(|&i| assigned[i].is_none()).collect();
    let unmatched_old: Vec<usize> = (0..n_old)
        .filter(|&i| !claimed.contains(&existing[i].id))
        .collect();

    if !unmatched_new.is_empty() && !unmatched_old.is_empty() {
        let max_len = n_new.max(n_old).max(1) as f64;
        let mut pairs: Vec<(f64, usize, usize)> = Vec::new();
        for &ni in &unmatched_new {
            let new_is_h = is_heading(&parsed[ni].content);
            for &oi in &unmatched_old {
                let old_is_h = is_heading(&existing[oi].content);
                // Don't match a heading to a body paragraph (or vice versa).
                if new_is_h != old_is_h {
                    continue;
                }
                let sim = block_similarity(&existing[oi].content, &parsed[ni].content);
                let pos_dist = (ni as f64 - oi as f64).abs() / max_len;
                let threshold = if pos_dist <= 0.15 { 0.35 } else { 0.45 };
                if sim >= threshold {
                    // Slight proximity tie-breaker so nearby edits win over distant matches.
                    let score = sim + (1.0 - pos_dist) * 0.05;
                    pairs.push((score, ni, oi));
                }
            }
        }
        pairs.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap_or(std::cmp::Ordering::Equal));
        let mut used_new: HashSet<usize> = HashSet::new();
        for (_score, ni, oi) in pairs {
            let old_id = existing[oi].id;
            if used_new.contains(&ni) || claimed.contains(&old_id) {
                continue;
            }
            assigned[ni] = Some(old_id);
            used_new.insert(ni);
            claimed.insert(old_id);
        }
    }

    // ── Compute desired tree (parent_id, position) ──
    let mut stack: Vec<(usize, Uuid)> = Vec::new();
    let mut sibling_counter: HashMap<Option<Uuid>, f64> = HashMap::new();
    let mut desired: Vec<(Uuid, Option<Uuid>, f64, &OutBlock)> = Vec::with_capacity(n_new);
    let mut kept_ids: HashSet<Uuid> = HashSet::new();

    for (i, pb) in parsed.iter().enumerate() {
        while let Some(&(d, _)) = stack.last() {
            if d >= pb.depth {
                stack.pop();
            } else {
                break;
            }
        }
        let parent = stack.last().map(|(_, id)| *id);
        let id = assigned[i].unwrap_or_else(Uuid::now_v7);
        let counter = sibling_counter.entry(parent).or_insert(0.0);
        *counter += 1.0;
        let position = *counter;
        kept_ids.insert(id);
        desired.push((id, parent, position, pb));
        stack.push((pb.depth, id));
    }

    // ── Apply upserts in document order (parents before children) ──
    let mut counts = ReconcileCounts::default();
    let now = Utc::now().to_rfc3339();
    for (id, parent, position, pb) in &desired {
        if let Some(prev) = existing_by_id.get(id) {
            let structural = prev.parent_id != *parent || (prev.position - *position).abs() > f64::EPSILON;
            let content_changed = normalize_content(&prev.content) != normalize_content(&pb.content);
            if structural {
                db.conn.execute(
                    "UPDATE blocks SET parent_id = ?1, position = ?2, updated_at = ?3 WHERE id = ?4",
                    rusqlite::params![parent.map(|p| p.to_string()), position, now, id.to_string()],
                )?;
            }
            if content_changed {
                db.update_block(id, Some(&pb.content), ACTOR)?;
            }
            if structural || content_changed {
                counts.updated += 1;
            }
        } else {
            db.create_block_with_id(*id, page_id, &pb.content, parent.as_ref(), Some(*position), ACTOR)?;
            counts.created += 1;
        }
    }

    // ── Pass 3: Handle removed blocks ──
    let mut referenced_roots: Vec<Uuid> = Vec::new();
    let mut plain_deletes: Vec<Uuid> = Vec::new();
    for b in &existing {
        if kept_ids.contains(&b.id) {
            continue;
        }
        let parent_dropped = b
            .parent_id
            .map(|p| existing_by_id.contains_key(&p) && !kept_ids.contains(&p))
            .unwrap_or(false);
        if parent_dropped {
            continue;
        }
        if block_subtree_has_references(db, &b.id)? {
            referenced_roots.push(b.id);
        } else {
            plain_deletes.push(b.id);
        }
        counts.removed += 1;
    }

    if !referenced_roots.is_empty() {
        let parked = outside::park_blocks_as(db, page_title, "removed outside", &referenced_roots, ACTOR)?;
        counts.parked_page_id = Some(parked);
    }
    for id in plain_deletes {
        if db.get_block(&id)?.map(|b| b.page_id == *page_id).unwrap_or(false) {
            let _ = db.delete_block(&id, ACTOR);
        }
    }

    Ok(counts)
}

// ── File Reading & Scanning ──

fn read_candidate(root: &Path, rel: &Path) -> (String, std::result::Result<String, String>) {
    if let Some(link) = symlink_below(root, rel) {
        let target = fs::read_link(&link).map(|t| t.display().to_string()).unwrap_or_default();
        return (format!("symlink:{}:{target}", link.display()), Err(SYMLINK_REASON.into()));
    }
    let abs = root.join(rel);
    let meta = match fs::symlink_metadata(&abs) {
        Ok(m) => m,
        Err(e) => return (String::new(), Err(format!("cannot read: {e}"))),
    };
    if meta.len() > MAX_FILE_BYTES {
        return (
            format!("size:{}", meta.len()),
            Err(format!("larger than {} MB", MAX_FILE_BYTES / (1024 * 1024))),
        );
    }
    let bytes = match fs::read(&abs) {
        Ok(b) => b,
        Err(e) => return (String::new(), Err(format!("cannot read: {e}"))),
    };
    let hash = bytes_hash(&bytes);
    if bytes.contains(&0) {
        return (hash, Err("binary file".into()));
    }
    let text = match String::from_utf8(bytes) {
        Ok(t) => t,
        Err(_) => return (hash, Err("not UTF-8 text".into())),
    };
    if crate::git_cmd::has_conflict_markers(&text) {
        return (hash, Err("contains merge-conflict markers".into()));
    }
    let body = text.strip_prefix('\u{feff}').unwrap_or(&text);
    let mut lines = body.lines();
    if lines.next().map(|l| l.trim()) == Some("---") && !lines.any(|l| l.trim() == "---") {
        return (hash, Err("frontmatter is not closed with ---".into()));
    }
    (hash, Ok(text))
}

/// Recursively scan `root` for `.md` files without ever following symlinks.
fn scan_markdown_files(root: &Path) -> Result<(Vec<PathBuf>, Vec<Rejected>)> {
    let mut files = Vec::new();
    let mut rejected = Vec::new();
    let mut stack = vec![PathBuf::new()];

    while let Some(rel_dir) = stack.pop() {
        let abs_dir = if rel_dir.as_os_str().is_empty() {
            root.to_path_buf()
        } else {
            root.join(&rel_dir)
        };
        let rd = match fs::read_dir(&abs_dir) {
            Ok(rd) => rd,
            Err(_) => continue,
        };
        let mut entries: Vec<_> = rd.flatten().collect();
        entries.sort_by_key(|e| e.file_name());
        for entry in entries {
            let name = entry.file_name();
            let rel = if rel_dir.as_os_str().is_empty() {
                PathBuf::from(&name)
            } else {
                rel_dir.join(&name)
            };
            if is_ignored(&rel) {
                continue;
            }
            let Ok(meta) = fs::symlink_metadata(entry.path()) else {
                continue;
            };
            if meta.file_type().is_symlink() {
                if is_md(&rel) {
                    rejected.push(Rejected {
                        path: rel_to_posix(&rel),
                        reason: SYMLINK_REASON.into(),
                    });
                }
                continue;
            }
            if meta.is_dir() {
                stack.push(rel);
            } else if meta.is_file() && is_md(&rel) {
                if files.len() >= MAX_LINKED_FILES {
                    return Err(Error::InvalidInput(format!(
                        "Folder contains more than {MAX_LINKED_FILES} markdown files — link a narrower subfolder"
                    )));
                }
                files.push(rel);
            }
        }
    }
    files.sort();
    Ok((files, rejected))
}

// ── Database Helpers ──

impl Database {
    /// Map of every linked root folder `folder_id → disk_path`.
    pub fn linked_folder_map(&self) -> Result<HashMap<Uuid, String>> {
        let mut stmt = self.conn.prepare("SELECT folder_id, disk_path FROM linked_folders")?;
        let rows = stmt.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?;
        let mut out = HashMap::new();
        for r in rows {
            let (id_str, path) = r?;
            if let Ok(id) = Uuid::parse_str(&id_str) {
                out.insert(id, path);
            }
        }
        Ok(out)
    }

    /// All folder IDs that are linked roots or descendants of a linked root.
    pub fn linked_subtree_folder_ids(&self) -> Result<HashSet<Uuid>> {
        let mut stmt = self.conn.prepare(
            "WITH RECURSIVE linked_tree(id) AS (
                 SELECT folder_id FROM linked_folders
                 UNION
                 SELECT f.id FROM folders f JOIN linked_tree lt ON f.parent_id = lt.id
             )
             SELECT id FROM linked_tree",
        )?;
        let rows = stmt.query_map([], |r| r.get::<_, String>(0))?;
        let mut out = HashSet::new();
        for r in rows {
            if let Ok(id) = Uuid::parse_str(&r?) {
                out.insert(id);
            }
        }
        Ok(out)
    }

    /// All page IDs tracked by `linked_files` or sitting inside any linked folder subtree.
    pub fn linked_page_ids(&self) -> Result<HashSet<Uuid>> {
        let mut stmt = self.conn.prepare(
            "WITH RECURSIVE linked_tree(id) AS (
                 SELECT folder_id FROM linked_folders
                 UNION
                 SELECT f.id FROM folders f JOIN linked_tree lt ON f.parent_id = lt.id
             )
             SELECT page_id FROM linked_files
             UNION
             SELECT id FROM pages WHERE folder_id IN (SELECT id FROM linked_tree)",
        )?;
        let rows = stmt.query_map([], |r| r.get::<_, String>(0))?;
        let mut out = HashSet::new();
        for r in rows {
            if let Ok(id) = Uuid::parse_str(&r?) {
                out.insert(id);
            }
        }
        Ok(out)
    }

    /// List all linked folders with their status and page counts.
    pub fn list_linked_folders(&self) -> Result<Vec<LinkedFolderInfo>> {
        let mut stmt = self.conn.prepare(
            "SELECT lf.folder_id, f.name, f.parent_id, lf.disk_path, lf.created_at, lf.last_synced,
                    (SELECT COUNT(*) FROM linked_files lfi
                     WHERE lfi.linked_root_id = lf.folder_id
                       AND lfi.page_id NOT IN (SELECT page_id FROM trash))
             FROM linked_folders lf
             JOIN folders f ON f.id = lf.folder_id
             ORDER BY f.position, f.name",
        )?;
        let rows = stmt.query_map([], |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, Option<String>>(2)?,
                r.get::<_, String>(3)?,
                r.get::<_, String>(4)?,
                r.get::<_, Option<String>>(5)?,
                r.get::<_, i64>(6)?,
            ))
        })?;
        let mut out = Vec::new();
        for r in rows {
            let (id_str, name, parent_str, disk_path, created_at, last_synced, count) = r?;
            if let Ok(folder_id) = Uuid::parse_str(&id_str) {
                let exists = Path::new(&disk_path).is_dir();
                out.push(LinkedFolderInfo {
                    folder_id,
                    name,
                    parent_id: parent_str.and_then(|s| Uuid::parse_str(&s).ok()),
                    disk_path,
                    created_at,
                    last_synced,
                    exists,
                    page_count: count.max(0) as usize,
                });
            }
        }
        Ok(out)
    }

    /// Full disk path for a page if it belongs to a linked folder.
    pub fn get_linked_file_path(&self, page_id: &Uuid) -> Result<Option<PathBuf>> {
        let row: std::result::Result<(String, String), _> = self.conn.query_row(
            "SELECT lf.disk_path, lfi.rel_path
             FROM linked_files lfi
             JOIN linked_folders lf ON lf.folder_id = lfi.linked_root_id
             WHERE lfi.page_id = ?1",
            rusqlite::params![page_id.to_string()],
            |r| Ok((r.get(0)?, r.get(1)?)),
        );
        match row {
            Ok((root, rel)) => Ok(Some(Path::new(&root).join(posix_to_rel(&rel)))),
            Err(rusqlite::Error::QueryReturnedNoRows) => Ok(None),
            Err(e) => Err(e.into()),
        }
    }

    /// Return the root linked folder ID if `folder_id` is a linked folder or inside one.
    pub fn linked_root_for_folder(&self, folder_id: &Uuid) -> Result<Option<Uuid>> {
        let roots = self.linked_folder_map()?;
        if roots.is_empty() {
            return Ok(None);
        }
        let mut cur = Some(*folder_id);
        for _ in 0..64 {
            let Some(id) = cur else { break };
            if roots.contains_key(&id) {
                return Ok(Some(id));
            }
            let parent: std::result::Result<Option<String>, _> = self.conn.query_row(
                "SELECT parent_id FROM folders WHERE id = ?1",
                rusqlite::params![id.to_string()],
                |r| r.get(0),
            );
            cur = match parent {
                Ok(Some(s)) => Uuid::parse_str(&s).ok(),
                _ => None,
            };
        }
        Ok(None)
    }

    /// Trash a page; if it belongs to a linked folder, also delete its `.md` file
    /// on disk (refusing symlinks) while keeping its `linked_files` record so
    /// restoring from Trash writes the file back to its original path.
    /// Returns `true` if a linked file on disk was removed.
    pub fn trash_linked_page(&self, page_id: &Uuid) -> Result<bool> {
        let linked: Option<(String, String)> = self
            .conn
            .query_row(
                "SELECT lf.disk_path, lfi.rel_path
                 FROM linked_files lfi
                 JOIN linked_folders lf ON lf.folder_id = lfi.linked_root_id
                 WHERE lfi.page_id = ?1",
                rusqlite::params![page_id.to_string()],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .map(Some)
            .or_else(|e| match e {
                rusqlite::Error::QueryReturnedNoRows => Ok(None),
                other => Err(other),
            })?;

        self.trash_page(page_id)?;

        if let Some((root_str, rel_posix)) = linked {
            let root = Path::new(&root_str);
            let rel = posix_to_rel(&rel_posix);
            if symlink_below(root, &rel).is_none() {
                let abs = root.join(&rel);
                if abs.is_file() && !is_symlink(&abs) {
                    let _ = fs::remove_file(&abs);
                    return Ok(true);
                }
            }
        }
        Ok(false)
    }

    /// Restore a page from Trash; if it belongs to a linked folder whose directory
    /// exists on disk, write its clean Markdown file back to its original location.
    /// Returns `true` if a linked file on disk was restored.
    pub fn restore_linked_page(&self, page_id: &Uuid) -> Result<bool> {
        self.restore_page(page_id)?;
        let linked: Option<(String, String, Option<String>)> = self
            .conn
            .query_row(
                "SELECT lf.disk_path, lfi.rel_path, lfi.raw_frontmatter
                 FROM linked_files lfi
                 JOIN linked_folders lf ON lf.folder_id = lfi.linked_root_id
                 WHERE lfi.page_id = ?1",
                rusqlite::params![page_id.to_string()],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .map(Some)
            .or_else(|e| match e {
                rusqlite::Error::QueryReturnedNoRows => Ok(None),
                other => Err(other),
            })?;

        if let Some((root_str, rel_posix, raw_fm)) = linked {
            let root = Path::new(&root_str);
            if root.is_dir() {
                let rel = posix_to_rel(&rel_posix);
                if symlink_below(root, &rel).is_none() {
                    let abs = root.join(&rel);
                    if let Some(parent) = abs.parent() {
                        let _ = fs::create_dir_all(parent);
                    }
                    if symlink_below(root, &rel).is_none() {
                        let md = render_clean_markdown(self, page_id, raw_fm.as_deref())?;
                        atomic_write(&abs, md.as_bytes())
                            .map_err(|e| Error::InvalidInput(format!("Cannot restore {}: {e}", abs.display())))?;
                        let hash = content_hash(&md);
                        let fp = linked_page_fp(self, page_id)?;
                        self.conn.execute(
                            "UPDATE linked_files SET file_hash = ?1, page_fp = ?2 WHERE page_id = ?3",
                            rusqlite::params![hash, fp, page_id.to_string()],
                        )?;
                        return Ok(true);
                    }
                }
            }
        }
        Ok(false)
    }
}

// ── Public Link / Unlink / Sync Operations ──

fn pick_unique_folder_name(db: &Database, parent_id: Option<&Uuid>, preferred: &str, disk_path: &Path) -> Result<String> {
    let siblings: HashSet<String> = db
        .list_folders(parent_id)?
        .into_iter()
        .map(|f| f.name.to_lowercase())
        .collect();

    let trimmed = preferred.trim();
    if !trimmed.is_empty() && !siblings.contains(&trimmed.to_lowercase()) {
        return Ok(trimmed.to_string());
    }

    // If e.g. `docs` is already taken under this project, try `<parent>-docs` (e.g. `api-docs`).
    if trimmed.is_empty() || siblings.contains(&trimmed.to_lowercase()) {
        if let (Some(base), Some(parent_name)) = (
            disk_path.file_name().and_then(|s| s.to_str()),
            disk_path.parent().and_then(|p| p.file_name()).and_then(|s| s.to_str()),
        ) {
            let combined = format!("{parent_name}-{base}");
            if !siblings.contains(&combined.to_lowercase()) {
                return Ok(combined);
            }
        }
    }

    let base = if !trimmed.is_empty() {
        trimmed.to_string()
    } else {
        disk_path
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or("Linked Folder")
            .to_string()
    };
    if !siblings.contains(&base.to_lowercase()) {
        return Ok(base);
    }
    let mut n = 2usize;
    loop {
        let cand = format!("{base} ({n})");
        if !siblings.contains(&cand.to_lowercase()) {
            return Ok(cand);
        }
        n += 1;
    }
}

/// Link an existing directory on disk into MiNotes under `parent_id` (a Project,
/// or `None` for top level). Performs an initial read-only scan of its `.md`
/// files — **writes zero bytes to disk**.
pub fn link_folder(
    db: &Database,
    disk_path: &Path,
    parent_id: Option<&Uuid>,
    display_name: Option<&str>,
    forbidden_dirs: &[PathBuf],
    actor: &str,
) -> Result<(Folder, LinkedSyncReport)> {
    if !disk_path.exists() {
        return Err(Error::InvalidInput(format!(
            "Folder does not exist: {}",
            disk_path.display()
        )));
    }
    if !disk_path.is_dir() {
        return Err(Error::InvalidInput(format!(
            "Path is not a directory: {}",
            disk_path.display()
        )));
    }
    let canon = fs::canonicalize(disk_path)
        .map_err(|e| Error::InvalidInput(format!("Cannot access folder: {e}")))?;

    // Never allow linking inside an already-linked folder, nor linking the parent of one.
    if let Some(pid) = parent_id {
        if db.linked_root_for_folder(pid)?.is_some() {
            return Err(Error::InvalidInput(
                "Cannot link a folder inside another linked folder".into(),
            ));
        }
    }
    for f in forbidden_dirs {
        if let Ok(fc) = fs::canonicalize(f) {
            if canon == fc || canon.starts_with(&fc) || fc.starts_with(&canon) {
                return Err(Error::InvalidInput(
                    "Cannot link MiNotes' own storage or markdown mirror folder".into(),
                ));
            }
        }
    }
    for (_id, existing_path) in db.linked_folder_map()? {
        let existing = fs::canonicalize(&existing_path).unwrap_or_else(|_| PathBuf::from(&existing_path));
        if canon == existing {
            return Err(Error::InvalidInput(format!(
                "This folder is already linked: {}",
                canon.display()
            )));
        }
        if canon.starts_with(&existing) || existing.starts_with(&canon) {
            return Err(Error::InvalidInput(format!(
                "This folder overlaps an already-linked folder ({})",
                existing.display()
            )));
        }
    }

    let preferred = display_name
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(String::from)
        .unwrap_or_else(|| {
            canon
                .file_name()
                .and_then(|s| s.to_str())
                .unwrap_or("Linked Folder")
                .to_string()
        });
    let name = pick_unique_folder_name(db, parent_id, &preferred, &canon)?;

    let folder = db.create_folder(&name, parent_id, None, None, actor)?;
    let now = Utc::now().to_rfc3339();
    db.conn.execute(
        "INSERT INTO linked_folders (folder_id, disk_path, created_at) VALUES (?1, ?2, ?3)",
        rusqlite::params![folder.id.to_string(), canon.display().to_string(), now],
    )?;

    let report = match sync_linked_folder(db, &folder.id) {
        Ok(r) => r,
        Err(e) => {
            // Roll back the folder registration if the initial scan failed (e.g. > MAX_LINKED_FILES).
            let _ = unlink_folder(db, &folder.id, actor);
            return Err(e);
        }
    };

    let hydrated = db
        .get_folder(&folder.id)?
        .unwrap_or(folder);
    Ok((hydrated, report))
}

/// Unlink a linked folder from MiNotes. Removes the linked folder, its subfolders,
/// and all indexed pages inside it from the SQLite database — **NEVER touches any
/// file or directory on disk**.
pub fn unlink_folder(db: &Database, folder_id: &Uuid, actor: &str) -> Result<usize> {
    let root_id = db
        .linked_root_for_folder(folder_id)?
        .ok_or_else(|| Error::InvalidInput("Folder is not a linked folder".into()))?;
    if root_id != *folder_id {
        return Err(Error::InvalidInput(
            "Unlink from the root linked folder rather than a subfolder".into(),
        ));
    }

    let removed_pages = db.tx(|| {
        let subtree = db.folder_subtree_ids(&root_id)?;
        let json = serde_json::to_string(&subtree)?;
        let mut stmt = db.conn.prepare(
            "SELECT id FROM pages WHERE folder_id IN (SELECT value FROM json_each(?1))",
        )?;
        let page_ids: Vec<String> = stmt
            .query_map(rusqlite::params![json], |r| r.get(0))?
            .collect::<std::result::Result<Vec<_>, _>>()?;
        drop(stmt);

        let count = page_ids.len();
        for pid in &page_ids {
            db.conn.execute("DELETE FROM pages WHERE id = ?1", rusqlite::params![pid])?;
        }
        // Deleting the root folder cascades to subfolders, linked_folders, and linked_files.
        let folder = db.get_folder(&root_id)?;
        db.conn.execute("DELETE FROM folders WHERE id = ?1", rusqlite::params![root_id.to_string()])?;
        if let Some(f) = folder {
            db.emit_event("folder.deleted", &f.id, "folder", &f, actor)?;
        }
        Ok(count)
    })?;

    Ok(removed_pages)
}

/// Sync all linked folders in the notebook (both disk → DB and DB → disk).
pub fn sync_all_linked_folders(db: &Database) -> Result<LinkedSyncReport> {
    let roots: Vec<Uuid> = db.linked_folder_map()?.into_keys().collect();
    let mut total = LinkedSyncReport::default();
    for root_id in roots {
        match sync_linked_folder(db, &root_id) {
            Ok(rep) => total.merge(rep),
            Err(e) => total.outside.errors.push(e.to_string()),
        }
    }
    Ok(total)
}

/// Ensure the nested DB folder chain for `rel_dir` under `root_folder_id` exists.
fn ensure_subfolder(db: &Database, root_folder_id: &Uuid, rel_dir: &Path) -> Result<Uuid> {
    let mut cur = *root_folder_id;
    for comp in rel_dir.components() {
        let Component::Normal(seg) = comp else { continue };
        let name = seg.to_string_lossy();
        let existing = db
            .list_folders(Some(&cur))?
            .into_iter()
            .find(|f| f.name == name.as_ref());
        if let Some(f) = existing {
            cur = f.id;
        } else {
            // Check if a trashed/archived folder with this exact (name, parent_id) exists
            // to avoid hitting UNIQUE(name, parent_id).
            let hidden: Option<String> = db
                .conn
                .query_row(
                    "SELECT id FROM folders WHERE name = ?1 AND parent_id = ?2",
                    rusqlite::params![name.as_ref(), cur.to_string()],
                    |r| r.get(0),
                )
                .map(Some)
                .or_else(|e| match e {
                    rusqlite::Error::QueryReturnedNoRows => Ok(None),
                    other => Err(other),
                })?;
            if let Some(hid) = hidden.and_then(|s| Uuid::parse_str(&s).ok()) {
                db.conn.execute("DELETE FROM folder_trash WHERE folder_id = ?1", rusqlite::params![hid.to_string()])?;
                db.conn.execute("DELETE FROM folder_archive WHERE folder_id = ?1", rusqlite::params![hid.to_string()])?;
                cur = hid;
            } else {
                let created = db.create_folder(name.as_ref(), Some(&cur), None, None, ACTOR)?;
                cur = created.id;
            }
        }
    }
    Ok(cur)
}

/// Relative directory path for `folder_id` below `root_folder_id`.
fn subfolder_rel_path(db: &Database, root_folder_id: &Uuid, folder_id: &Uuid) -> Result<PathBuf> {
    if folder_id == root_folder_id {
        return Ok(PathBuf::new());
    }
    let mut segs: Vec<String> = Vec::new();
    let mut cur = Some(*folder_id);
    for _ in 0..64 {
        let Some(id) = cur else { break };
        if id == *root_folder_id {
            break;
        }
        let row: (String, Option<String>) = db.conn.query_row(
            "SELECT name, parent_id FROM folders WHERE id = ?1",
            rusqlite::params![id.to_string()],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        segs.push(row.0);
        cur = row.1.and_then(|s| Uuid::parse_str(&s).ok());
    }
    let mut out = PathBuf::new();
    for s in segs.into_iter().rev() {
        out.push(s);
    }
    Ok(out)
}

fn namespaced_title(root_name: &str, rel_posix: &str) -> String {
    let without_ext = rel_posix
        .strip_suffix(".md")
        .or_else(|| rel_posix.strip_suffix(".MD"))
        .unwrap_or(rel_posix);
    format!("{root_name}/{without_ext}")
}

fn free_page_title(db: &Database, wanted: &str) -> Result<String> {
    if db.get_page_by_title(wanted)?.is_some() {
        db.unique_page_title(wanted)
    } else {
        Ok(wanted.to_string())
    }
}

fn load_tracked_files(db: &Database, root_id: &Uuid) -> Result<Vec<TrackedFile>> {
    let mut stmt = db.conn.prepare(
        "SELECT page_id, rel_path, file_hash, page_fp, raw_frontmatter
         FROM linked_files WHERE linked_root_id = ?1",
    )?;
    let rows = stmt.query_map(rusqlite::params![root_id.to_string()], |r| {
        Ok((
            r.get::<_, String>(0)?,
            r.get::<_, String>(1)?,
            r.get::<_, String>(2)?,
            r.get::<_, String>(3)?,
            r.get::<_, Option<String>>(4)?,
        ))
    })?;
    let mut out = Vec::new();
    for r in rows {
        let (pid, rel_path, file_hash, page_fp, raw_frontmatter) = r?;
        if let Ok(page_id) = Uuid::parse_str(&pid) {
            out.push(TrackedFile {
                page_id,
                rel_path,
                file_hash,
                page_fp,
                raw_frontmatter,
            });
        }
    }
    Ok(out)
}

/// Perform one full two-way sync pass for a single linked folder.
pub fn sync_linked_folder(db: &Database, root_folder_id: &Uuid) -> Result<LinkedSyncReport> {
    let mut report = LinkedSyncReport::default();

    let (root_name, disk_path_str): (String, String) = db
        .conn
        .query_row(
            "SELECT f.name, lf.disk_path
             FROM linked_folders lf
             JOIN folders f ON f.id = lf.folder_id
             WHERE lf.folder_id = ?1",
            rusqlite::params![root_folder_id.to_string()],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .map_err(|_| Error::NotFound(format!("Linked folder {root_folder_id}")))?;

    let root_path = PathBuf::from(&disk_path_str);
    if !root_path.is_dir() {
        report.folders_missing.push(disk_path_str);
        return Ok(report);
    }

    let (disk_files, scan_rejected) = scan_markdown_files(&root_path)?;
    report.outside.rejected.extend(scan_rejected);

    let disk_map: BTreeMap<String, PathBuf> = disk_files
        .into_iter()
        .map(|rel| (rel_to_posix(&rel), rel))
        .collect();

    let tracked = load_tracked_files(db, root_folder_id)?;
    let mut tracked_by_rel: HashMap<String, TrackedFile> = HashMap::new();
    let mut tracked_page_ids: HashSet<Uuid> = HashSet::new();
    for t in tracked {
        tracked_page_ids.insert(t.page_id);
        tracked_by_rel.insert(t.rel_path.clone(), t);
    }

    // Load trashed page ids once.
    let mut trashed_pages: HashSet<Uuid> = HashSet::new();
    {
        let mut stmt = db.conn.prepare("SELECT page_id FROM trash")?;
        for r in stmt.query_map([], |r| r.get::<_, String>(0))? {
            if let Ok(id) = Uuid::parse_str(&r?) {
                trashed_pages.insert(id);
            }
        }
    }

    // ── 1. Handle tracked files whose disk file vanished ──
    let mut missing_on_disk: Vec<TrackedFile> = Vec::new();
    let live_tracked_count = tracked_by_rel
        .values()
        .filter(|t| !trashed_pages.contains(&t.page_id))
        .count();

    for (rel_posix, t) in &tracked_by_rel {
        if !disk_map.contains_key(rel_posix) {
            missing_on_disk.push(t.clone());
        }
    }

    let mut to_trash: Vec<TrackedFile> = Vec::new();
    for t in missing_on_disk {
        if trashed_pages.contains(&t.page_id) {
            continue; // Already trashed by the user in MiNotes.
        }
        let Some(page) = db.get_page(&t.page_id)? else {
            // Page was hard-deleted; clean up orphan tracking row.
            let _ = db.conn.execute("DELETE FROM linked_files WHERE page_id = ?1", rusqlite::params![t.page_id.to_string()]);
            continue;
        };
        let cur_fp = linked_page_fp(db, &t.page_id)?;
        if cur_fp != t.page_fp {
            // Edit in MiNotes beats external deletion: write the page back to disk.
            let rel = posix_to_rel(&t.rel_path);
            if symlink_below(&root_path, &rel).is_none() {
                let abs = root_path.join(&rel);
                if let Some(parent) = abs.parent() {
                    let _ = fs::create_dir_all(parent);
                }
                if symlink_below(&root_path, &rel).is_none() {
                    let md = render_clean_markdown(db, &t.page_id, t.raw_frontmatter.as_deref())?;
                    atomic_write(&abs, md.as_bytes())
                        .map_err(|e| Error::InvalidInput(format!("Cannot write {}: {e}", abs.display())))?;
                    let new_hash = content_hash(&md);
                    db.conn.execute(
                        "UPDATE linked_files SET file_hash = ?1, page_fp = ?2 WHERE page_id = ?3",
                        rusqlite::params![new_hash, cur_fp, t.page_id.to_string()],
                    )?;
                    report.files_written += 1;
                    report.outside.restored.push(PageRef {
                        page_id: page.id,
                        title: page.title,
                        path: t.rel_path,
                    });
                }
            }
        } else {
            to_trash.push(t);
        }
    }

    // Mass-delete guard: if >20 files AND >50% of tracked files disappeared at once
    // (e.g. git branch switch to an empty branch), keep the pages instead of trashing.
    let mass_delete = to_trash.len() > 20 && to_trash.len() * 2 > live_tracked_count;
    for t in to_trash {
        let Some(page) = db.get_page(&t.page_id)? else { continue };
        if mass_delete {
            report.outside.kept.push(PageRef {
                page_id: page.id,
                title: page.title,
                path: t.rel_path,
            });
        } else {
            db.trash_page(&page.id)?;
            report.outside.trashed.push(PageRef {
                page_id: page.id,
                title: page.title,
                path: t.rel_path,
            });
        }
    }

    // ── 2. Reconcile every existing .md file on disk ──
    for (rel_posix, rel_path) in &disk_map {
        if let Some(t) = tracked_by_rel.get(rel_posix) {
            let Some(page) = db.get_page(&t.page_id)? else {
                // Orphan tracking row — re-import as new below? Remove stale row first.
                db.conn.execute("DELETE FROM linked_files WHERE page_id = ?1", rusqlite::params![t.page_id.to_string()])?;
                continue;
            };
            if trashed_pages.contains(&t.page_id) {
                // File reappeared on disk while its old page is in Trash → restore page and reconcile.
                db.restore_page(&t.page_id)?;
                trashed_pages.remove(&t.page_id);
            }

            let (disk_hash, read_res) = read_candidate(&root_path, rel_path);
            let cur_fp = linked_page_fp(db, &t.page_id)?;
            let disk_changed = disk_hash != t.file_hash;
            let db_changed = cur_fp != t.page_fp;

            if !disk_changed && !db_changed {
                continue;
            }

            match read_res {
                Err(reason) => {
                    if disk_changed {
                        report.outside.rejected.push(Rejected {
                            path: rel_posix.clone(),
                            reason,
                        });
                    }
                    continue;
                }
                Ok(text) => {
                    if disk_changed && !db_changed {
                        // Disk changed (e.g. agent edited): reconcile disk → DB.
                        let before = outside::snapshot(db, &page.id)?;
                        let (raw_fm, body) = extract_frontmatter(&text);
                        let parsed = parse_clean_markdown(body);
                        let counts = reconcile_linked_page_blocks(db, &page.id, &page.title, &parsed)?;
                        let new_fp = linked_page_fp(db, &page.id)?;
                        db.conn.execute(
                            "UPDATE linked_files SET file_hash = ?1, page_fp = ?2, raw_frontmatter = ?3 WHERE page_id = ?4",
                            rusqlite::params![disk_hash, new_fp, raw_fm, page.id.to_string()],
                        )?;
                        let after = outside::snapshot(db, &page.id)?;
                        report.outside.imported.push(ImportedPage {
                            page_id: page.id,
                            title: page.title,
                            path: rel_posix.clone(),
                            blocks_created: counts.created,
                            blocks_updated: counts.updated,
                            blocks_removed: counts.removed,
                            removed_page_id: counts.parked_page_id,
                            before,
                            after,
                        });
                    } else if !disk_changed && db_changed {
                        // MiNotes changed: write clean Markdown back to disk.
                        if symlink_below(&root_path, rel_path).is_some() {
                            report.outside.rejected.push(Rejected {
                                path: rel_posix.clone(),
                                reason: SYMLINK_REASON.into(),
                            });
                            continue;
                        }
                        let md = render_clean_markdown(db, &page.id, t.raw_frontmatter.as_deref())?;
                        let abs = root_path.join(rel_path);
                        atomic_write(&abs, md.as_bytes())
                            .map_err(|e| Error::InvalidInput(format!("Cannot write {}: {e}", abs.display())))?;
                        let new_hash = content_hash(&md);
                        db.conn.execute(
                            "UPDATE linked_files SET file_hash = ?1, page_fp = ?2 WHERE page_id = ?3",
                            rusqlite::params![new_hash, cur_fp, page.id.to_string()],
                        )?;
                        report.files_written += 1;
                    } else {
                        // BOTH disk and MiNotes changed: create a conflict copy page,
                        // keep the disk file intact so neither side is clobbered!
                        let copy_wanted = format!("{} (edited outside)", page.title);
                        let copy_title = free_page_title(db, &copy_wanted)?;
                        let copy = db.create_page(&copy_title, None, false, None, ACTOR)?;
                        if let Some(ref fid) = page.folder_id {
                            let _ = db.move_page_to_folder(&copy.id, Some(fid), ACTOR);
                        }
                        let (_raw_fm, body) = extract_frontmatter(&text);
                        let parsed = parse_clean_markdown(body);
                        reconcile_linked_page_blocks(db, &copy.id, &copy.title, &parsed)?;
                        // Record the new disk hash so we don't keep spawning duplicate conflict
                        // copies on subsequent passes until the user resolves it.
                        db.conn.execute(
                            "UPDATE linked_files SET file_hash = ?1 WHERE page_id = ?2",
                            rusqlite::params![disk_hash, page.id.to_string()],
                        )?;
                        report.outside.conflicts.push(ConflictCopy {
                            page_id: Some(page.id),
                            title: page.title,
                            copy_id: copy.id,
                            copy_title: copy.title,
                            path: rel_posix.clone(),
                        });
                    }
                }
            }
        } else {
            // ── New .md file on disk → create page in matching subfolder ──
            let (disk_hash, read_res) = read_candidate(&root_path, rel_path);
            let text = match read_res {
                Ok(t) => t,
                Err(reason) => {
                    report.outside.rejected.push(Rejected {
                        path: rel_posix.clone(),
                        reason,
                    });
                    continue;
                }
            };
            let parent_rel = rel_path.parent().unwrap_or(Path::new(""));
            let folder_id = ensure_subfolder(db, root_folder_id, parent_rel)?;
            let wanted = namespaced_title(&root_name, rel_posix);
            let title = free_page_title(db, &wanted)?;
            let page = db.create_page(&title, None, false, None, ACTOR)?;
            db.move_page_to_folder(&page.id, Some(&folder_id), ACTOR)?;
            let (raw_fm, body) = extract_frontmatter(&text);
            let parsed = parse_clean_markdown(body);
            reconcile_linked_page_blocks(db, &page.id, &page.title, &parsed)?;
            let fp = linked_page_fp(db, &page.id)?;
            db.conn.execute(
                "INSERT INTO linked_files (page_id, linked_root_id, rel_path, file_hash, page_fp, raw_frontmatter)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                rusqlite::params![
                    page.id.to_string(),
                    root_folder_id.to_string(),
                    rel_posix,
                    disk_hash,
                    fp,
                    raw_fm,
                ],
            )?;
            tracked_page_ids.insert(page.id);
            report.outside.created.push(PageRef {
                page_id: page.id,
                title: page.title,
                path: rel_posix.clone(),
            });
        }
    }

    // ── 3. New pages created inside the linked folder from MiNotes → write to disk ──
    let subtree = db.folder_subtree_ids(root_folder_id)?;
    let subtree_json = serde_json::to_string(&subtree)?;
    let mut stmt = db.conn.prepare(
        "SELECT id, title, folder_id FROM pages
         WHERE folder_id IN (SELECT value FROM json_each(?1))
           AND id NOT IN (SELECT page_id FROM trash)
           AND id NOT IN (SELECT page_id FROM archive)
           AND id NOT IN (SELECT page_id FROM linked_files)",
    )?;
    let untracked: Vec<(String, String, Option<String>)> = stmt
        .query_map(rusqlite::params![subtree_json], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?
        .collect::<std::result::Result<Vec<_>, _>>()?;
    drop(stmt);

    for (pid_str, title, fid_str) in untracked {
        // Never write "(edited outside)" conflict copies back as new repo files!
        if title.contains("(edited outside)") {
            continue;
        }
        let Ok(page_id) = Uuid::parse_str(&pid_str) else { continue };
        let folder_id = fid_str
            .and_then(|s| Uuid::parse_str(&s).ok())
            .unwrap_or(*root_folder_id);
        let rel_dir = subfolder_rel_path(db, root_folder_id, &folder_id)?;

        // Strip `<root_name>/` prefix if the user typed it, or take the leaf segment.
        let leaf = title
            .rsplit('/')
            .next()
            .filter(|s| !s.trim().is_empty())
            .unwrap_or(&title);
        let base_stem = sanitize_component(leaf);
        let mut candidate_rel = rel_dir.join(format!("{base_stem}.md"));
        let mut n = 2usize;
        while root_path.join(&candidate_rel).exists()
            || tracked_by_rel.contains_key(&rel_to_posix(&candidate_rel))
        {
            candidate_rel = rel_dir.join(format!("{base_stem} ({n}).md"));
            n += 1;
        }
        if symlink_below(&root_path, &candidate_rel).is_some() {
            continue;
        }
        let abs = root_path.join(&candidate_rel);
        if let Some(parent) = abs.parent() {
            let _ = fs::create_dir_all(parent);
        }
        if symlink_below(&root_path, &candidate_rel).is_some() {
            continue;
        }
        let md = render_clean_markdown(db, &page_id, None)?;
        atomic_write(&abs, md.as_bytes())
            .map_err(|e| Error::InvalidInput(format!("Cannot write {}: {e}", abs.display())))?;
        let hash = content_hash(&md);
        let fp = linked_page_fp(db, &page_id)?;
        let rel_posix = rel_to_posix(&candidate_rel);
        db.conn.execute(
            "INSERT INTO linked_files (page_id, linked_root_id, rel_path, file_hash, page_fp, raw_frontmatter)
             VALUES (?1, ?2, ?3, ?4, ?5, NULL)",
            rusqlite::params![
                page_id.to_string(),
                root_folder_id.to_string(),
                rel_posix,
                hash,
                fp,
            ],
        )?;
        report.files_written += 1;
    }

    // ── 4. Prune empty DB subfolders whose directory no longer exists on disk ──
    prune_removed_subfolders(db, root_folder_id, &root_path)?;

    // Record last_synced timestamp.
    let now = Utc::now().to_rfc3339();
    let _ = db.conn.execute(
        "UPDATE linked_folders SET last_synced = ?1 WHERE folder_id = ?2",
        rusqlite::params![now, root_folder_id.to_string()],
    );

    Ok(report)
}

fn prune_removed_subfolders(db: &Database, root_id: &Uuid, root_path: &Path) -> Result<()> {
    fn visit(db: &Database, root_id: &Uuid, root_path: &Path, folder_id: &Uuid) -> Result<()> {
        let children = db.list_folders(Some(folder_id))?;
        for child in children {
            visit(db, root_id, root_path, &child.id)?;
        }
        if folder_id == root_id {
            return Ok(());
        }
        let rel = subfolder_rel_path(db, root_id, folder_id)?;
        if !root_path.join(&rel).is_dir() {
            let has_children = !db.list_folders(Some(folder_id))?.is_empty();
            let has_pages = !db.get_pages_in_folder(Some(folder_id))?.is_empty();
            if !has_children && !has_pages {
                let _ = db.conn.execute(
                    "DELETE FROM folders WHERE id = ?1",
                    rusqlite::params![folder_id.to_string()],
                );
            }
        }
        Ok(())
    }
    visit(db, root_id, root_path, root_id)
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::TempDir;

    fn test_db() -> Database {
        Database::open_in_memory().unwrap()
    }

    #[test]
    fn clean_markdown_round_trip_preserves_structure_and_frontmatter() {
        let db = test_db();
        let original = "\
---
title: Architecture Guide
sidebar_position: 1
---

# Architecture

MiNotes uses SQLite locally.

## Tasks

- [ ] Add linked folders
- Handle external edits
  - Preserve block IDs

```rust
fn main() {
    println!(\"hi\");
}
```
";
        let (fm, body) = extract_frontmatter(original);
        assert!(fm.is_some());
        let parsed = parse_clean_markdown(body);
        let page = db.create_page("test/arch", None, false, None, "test").unwrap();
        reconcile_linked_page_blocks(&db, &page.id, &page.title, &parsed).unwrap();

        let rendered = render_clean_markdown(&db, &page.id, fm.as_deref()).unwrap();
        assert!(!rendered.contains("<!-- id:"), "must not inject block id comments: {rendered}");
        assert!(rendered.contains("sidebar_position: 1"), "must keep original frontmatter");
        assert!(rendered.contains("# Architecture"));
        assert!(rendered.contains("MiNotes uses SQLite locally."));
        assert!(rendered.contains("- [ ] Add linked folders"));
        assert!(rendered.contains("  - Preserve block IDs"));
        assert!(rendered.contains("```rust\nfn main()"));

        // Re-parsing rendered output produces identical block tree.
        let (fm2, body2) = extract_frontmatter(&rendered);
        assert_eq!(fm, fm2);
        let parsed2 = parse_clean_markdown(body2);
        assert_eq!(parsed, parsed2);
    }

    #[test]
    fn link_folder_touches_zero_bytes_and_handles_duplicate_readmes_across_repos() {
        let db = test_db();
        let tmp = TempDir::new().unwrap();
        let repo_a = tmp.path().join("api").join("docs");
        let repo_b = tmp.path().join("web").join("docs");
        fs::create_dir_all(repo_a.join("guides")).unwrap();
        fs::create_dir_all(&repo_b).unwrap();

        let a_readme = "# API Docs\n\nBackend endpoints.\n";
        let a_guide = "# Auth\n\nUse JWT tokens.\n";
        let b_readme = "# Web Docs\n\nReact frontend.\n";
        fs::write(repo_a.join("README.md"), a_readme).unwrap();
        fs::write(repo_a.join("guides").join("auth.md"), a_guide).unwrap();
        fs::write(repo_b.join("README.md"), b_readme).unwrap();

        let project = db.create_folder("Platform", None, None, None, "user").unwrap();
        let (fa, rep_a) = link_folder(&db, &repo_a, Some(&project.id), Some("api-docs"), &[], "user").unwrap();
        let (fb, rep_b) = link_folder(&db, &repo_b, Some(&project.id), Some("web-docs"), &[], "user").unwrap();

        assert_eq!(rep_a.files_written, 0);
        assert_eq!(rep_b.files_written, 0);
        assert_eq!(rep_a.outside.created.len(), 2);
        assert_eq!(rep_b.outside.created.len(), 1);

        // Disk untouched & no dotfiles created.
        assert_eq!(fs::read_to_string(repo_a.join("README.md")).unwrap(), a_readme);
        assert_eq!(fs::read_to_string(repo_b.join("README.md")).unwrap(), b_readme);
        assert!(!repo_a.join(".minotes-folder.json").exists());
        assert!(!repo_b.join(".minotes-folder.json").exists());

        // Both READMEs exist with unambiguous namespaced titles.
        let p_a = db.get_page_by_title("api-docs/README").unwrap().unwrap();
        let p_b = db.get_page_by_title("web-docs/README").unwrap().unwrap();
        let p_guide = db.get_page_by_title("api-docs/guides/auth").unwrap().unwrap();
        assert_eq!(p_a.folder_id, Some(fa.id));
        assert_eq!(p_b.folder_id, Some(fb.id));
        assert_ne!(p_guide.folder_id, Some(fa.id)); // nested in `guides` subfolder

        // Folder tree carries linked metadata on roots and subfolders.
        let tree = db.get_folder_tree().unwrap();
        assert_eq!(tree.len(), 1);
        assert_eq!(tree[0].children.len(), 2);
        let api_node = tree[0].children.iter().find(|c| c.folder.id == fa.id).unwrap();
        assert!(api_node.folder.linked_path.is_some());
        assert_eq!(api_node.folder.linked_root_id, Some(fa.id));
        assert_eq!(api_node.children.len(), 1);
        assert_eq!(api_node.children[0].folder.name, "guides");
        assert_eq!(api_node.children[0].folder.linked_root_id, Some(fa.id));
    }

    #[test]
    fn agent_external_edit_preserves_block_ids_and_incoming_refs() {
        let db = test_db();
        let tmp = TempDir::new().unwrap();
        let docs = tmp.path().join("docs");
        fs::create_dir_all(&docs).unwrap();
        fs::write(
            docs.join("spec.md"),
            "# Spec\n\n- [ ] Implement OAuth2 login flow\n\nAuth tokens expire after 1 hour.\n",
        )
        .unwrap();

        let (folder, _) = link_folder(&db, &docs, None, Some("spec-docs"), &[], "user").unwrap();
        let page = db.get_page_by_title("spec-docs/spec").unwrap().unwrap();
        let blocks = db.get_page_blocks(&page.id).unwrap();
        let task_block = blocks.iter().find(|b| b.content.contains("OAuth2")).unwrap();
        let para_block = blocks.iter().find(|b| b.content.contains("1 hour")).unwrap();

        // Attach a block property + an incoming ((block-ref)) from another page.
        db.set_property(&task_block.id, "block", "status", "doing", "text", "user").unwrap();
        let other = db.create_page("Notes", None, false, None, "user").unwrap();
        db.create_block(&other.id, &format!("See (({}))", para_block.id), None, None, "user").unwrap();

        // Agent edits the file: checks off task + updates paragraph wording.
        fs::write(
            docs.join("spec.md"),
            "# Spec\n\n- [x] Implement OAuth2 login flow\n\nAuth tokens expire after 2 hours with refresh.\n",
        )
        .unwrap();

        let rep = sync_linked_folder(&db, &folder.id).unwrap();
        assert_eq!(rep.outside.imported.len(), 1);
        assert_eq!(rep.files_written, 0);

        // Both blocks kept their EXACT original UUIDs!
        let updated_task = db.get_block(&task_block.id).unwrap().unwrap();
        assert_eq!(updated_task.content, "- [x] Implement OAuth2 login flow");
        let props = db.get_properties(&task_block.id).unwrap();
        assert_eq!(props.iter().find(|p| p.key == "status").and_then(|p| p.value.as_deref()), Some("doing"));

        let updated_para = db.get_block(&para_block.id).unwrap().unwrap();
        assert_eq!(updated_para.content, "Auth tokens expire after 2 hours with refresh.");
    }

    #[test]
    fn agent_deleting_unreferenced_block_does_not_spam_trash_but_referenced_block_is_parked() {
        let db = test_db();
        let tmp = TempDir::new().unwrap();
        let docs = tmp.path().join("docs");
        fs::create_dir_all(&docs).unwrap();
        fs::write(
            docs.join("notes.md"),
            "# Notes\n\nPlain temporary paragraph.\n\nImportant referenced paragraph.\n",
        )
        .unwrap();

        let (folder, _) = link_folder(&db, &docs, None, Some("notes"), &[], "user").unwrap();
        let page = db.get_page_by_title("notes/notes").unwrap().unwrap();
        let blocks = db.get_page_blocks(&page.id).unwrap();
        let ref_block = blocks.iter().find(|b| b.content.contains("Important referenced")).unwrap();

        // Reference only the second paragraph.
        let other = db.create_page("Index", None, false, None, "user").unwrap();
        db.create_block(&other.id, &format!("Ref (({}))", ref_block.id), None, None, "user").unwrap();

        // Agent removes the unreferenced paragraph first -> Trash stays empty!
        fs::write(docs.join("notes.md"), "# Notes\n\nImportant referenced paragraph.\n").unwrap();
        sync_linked_folder(&db, &folder.id).unwrap();
        assert!(db.list_trash().unwrap().is_empty(), "unreferenced delete should not spam Trash");

        // Now agent removes the referenced paragraph -> parked safely in Trash!
        fs::write(docs.join("notes.md"), "# Notes\n").unwrap();
        sync_linked_folder(&db, &folder.id).unwrap();
        let trash = db.list_trash().unwrap();
        assert_eq!(trash.len(), 1);
        assert!(trash[0].title.contains("removed outside"));
    }

    #[test]
    fn minotes_edit_writes_clean_markdown_and_view_property_touches_zero_bytes() {
        let db = test_db();
        let tmp = TempDir::new().unwrap();
        let docs = tmp.path().join("docs");
        fs::create_dir_all(&docs).unwrap();
        let orig = "---\ntags: [backend]\n---\n\n# Plan\n\nInitial step.\n";
        fs::write(docs.join("plan.md"), orig).unwrap();

        let (folder, _) = link_folder(&db, &docs, None, Some("plan-docs"), &[], "user").unwrap();
        let page = db.get_page_by_title("plan-docs/plan").unwrap().unwrap();

        // Switching to Kanban view (page property) must NOT write to disk!
        db.set_property(&page.id, "page", "view", "kanban", "text", "user").unwrap();
        let rep0 = sync_linked_folder(&db, &folder.id).unwrap();
        assert_eq!(rep0.files_written, 0);
        assert_eq!(fs::read_to_string(docs.join("plan.md")).unwrap(), orig);

        // Editing a block writes clean Markdown back to disk.
        let blocks = db.get_page_blocks(&page.id).unwrap();
        let step = blocks.iter().find(|b| b.content.contains("Initial step")).unwrap();
        db.update_block(&step.id, Some("Updated step from MiNotes."), "user").unwrap();

        let rep1 = sync_linked_folder(&db, &folder.id).unwrap();
        assert_eq!(rep1.files_written, 1);
        let written = fs::read_to_string(docs.join("plan.md")).unwrap();
        assert!(written.starts_with("---\ntags: [backend]\n---"));
        assert!(written.contains("Updated step from MiNotes."));
        assert!(!written.contains("<!-- id:"));
        assert!(!written.contains("view: kanban"));
    }

    #[test]
    fn simultaneous_edit_creates_conflict_copy_without_clobbering_disk() {
        let db = test_db();
        let tmp = TempDir::new().unwrap();
        let docs = tmp.path().join("docs");
        fs::create_dir_all(&docs).unwrap();
        fs::write(docs.join("doc.md"), "# Doc\n\nOriginal.\n").unwrap();

        let (folder, _) = link_folder(&db, &docs, None, Some("d"), &[], "user").unwrap();
        let page = db.get_page_by_title("d/doc").unwrap().unwrap();
        let blocks = db.get_page_blocks(&page.id).unwrap();
        let body = blocks.iter().find(|b| b.content == "Original.").unwrap();

        // Both sides edit before next sync.
        db.update_block(&body.id, Some("MiNotes edit."), "user").unwrap();
        let agent_text = "# Doc\n\nAgent edit on disk.\n";
        fs::write(docs.join("doc.md"), agent_text).unwrap();

        let rep = sync_linked_folder(&db, &folder.id).unwrap();
        assert_eq!(rep.outside.conflicts.len(), 1);
        assert_eq!(fs::read_to_string(docs.join("doc.md")).unwrap(), agent_text);

        let copy = db.get_page(&rep.outside.conflicts[0].copy_id).unwrap().unwrap();
        assert!(copy.title.contains("(edited outside)"));
        let copy_blocks = db.get_page_blocks(&copy.id).unwrap();
        assert!(copy_blocks.iter().any(|b| b.content == "Agent edit on disk."));
    }

    #[test]
    fn trash_and_restore_linked_page_deletes_and_restores_disk_file() {
        let db = test_db();
        let tmp = TempDir::new().unwrap();
        let docs = tmp.path().join("docs");
        fs::create_dir_all(&docs).unwrap();
        let file = docs.join("temp.md");
        fs::write(&file, "# Temp\n\nHello.\n").unwrap();

        let (_folder, _) = link_folder(&db, &docs, None, Some("d"), &[], "user").unwrap();
        let page = db.get_page_by_title("d/temp").unwrap().unwrap();

        assert!(db.trash_linked_page(&page.id).unwrap());
        assert!(!file.exists(), "trashing linked page removes file on disk");

        assert!(db.restore_linked_page(&page.id).unwrap());
        assert!(file.exists(), "restoring from Trash writes file back to disk");
        assert!(fs::read_to_string(&file).unwrap().contains("Hello."));
    }

    #[test]
    fn unlink_folder_never_touches_disk() {
        let db = test_db();
        let tmp = TempDir::new().unwrap();
        let docs = tmp.path().join("docs");
        fs::create_dir_all(&docs).unwrap();
        let file = docs.join("keep.md");
        fs::write(&file, "# Keep Me\n\nSafe on disk.\n").unwrap();

        let (folder, _) = link_folder(&db, &docs, None, Some("d"), &[], "user").unwrap();
        assert!(db.get_page_by_title("d/keep").unwrap().is_some());

        let count = unlink_folder(&db, &folder.id, "user").unwrap();
        assert_eq!(count, 1);
        assert!(db.get_folder(&folder.id).unwrap().is_none());
        assert!(db.get_page_by_title("d/keep").unwrap().is_none());
        assert!(file.exists(), "unlinking must NEVER delete files on disk");
        assert_eq!(fs::read_to_string(&file).unwrap(), "# Keep Me\n\nSafe on disk.\n");
    }

    #[test]
    fn new_page_created_in_minotes_inside_linked_folder_writes_to_disk() {
        let db = test_db();
        let tmp = TempDir::new().unwrap();
        let docs = tmp.path().join("docs");
        fs::create_dir_all(&docs).unwrap();

        let (folder, _) = link_folder(&db, &docs, None, Some("api-docs"), &[], "user").unwrap();
        let p = db.create_page("api-docs/new-guide", None, false, None, "user").unwrap();
        db.move_page_to_folder(&p.id, Some(&folder.id), "user").unwrap();
        db.create_block(&p.id, "# New Guide", None, None, "user").unwrap();

        let rep = sync_linked_folder(&db, &folder.id).unwrap();
        assert_eq!(rep.files_written, 1);
        let written = fs::read_to_string(docs.join("new-guide.md")).unwrap();
        assert_eq!(written, "# New Guide\n");
    }

    #[test]
    fn linked_folders_are_excluded_from_export_plan() {
        let db = test_db();
        let tmp = TempDir::new().unwrap();
        let docs = tmp.path().join("docs");
        fs::create_dir_all(&docs).unwrap();
        fs::write(docs.join("README.md"), "# Linked\n").unwrap();

        let regular_folder = db.create_folder("Regular", None, None, None, "user").unwrap();
        let regular_page = db.create_page("Regular Note", None, false, None, "user").unwrap();
        db.move_page_to_folder(&regular_page.id, Some(&regular_folder.id), "user").unwrap();
        let (linked, _) = link_folder(&db, &docs, Some(&regular_folder.id), Some("docs"), &[], "user").unwrap();
        let linked_page = db.get_page_by_title("docs/README").unwrap().unwrap();

        let plan = db.plan_export_paths().unwrap();
        assert!(plan.folders.iter().any(|(f, _)| f.id == regular_folder.id));
        assert!(!plan.folders.iter().any(|(f, _)| f.id == linked.id));
        assert!(plan.pages.iter().any(|(p, _)| p.id == regular_page.id));
        assert!(!plan.pages.iter().any(|(p, _)| p.id == linked_page.id));
    }

    #[test]
    fn duplicate_and_overlapping_linked_folders_are_rejected() {
        let db = test_db();
        let tmp = TempDir::new().unwrap();
        let parent = tmp.path().join("repo");
        let child = parent.join("docs");
        fs::create_dir_all(&child).unwrap();

        link_folder(&db, &child, None, Some("docs"), &[], "user").unwrap();
        assert!(link_folder(&db, &child, None, Some("docs2"), &[], "user").is_err());
        assert!(link_folder(&db, &parent, None, Some("repo"), &[], "user").is_err());
    }

    #[cfg(unix)]
    #[test]
    fn symlinks_inside_linked_folder_are_never_read() {
        use std::os::unix::fs::symlink;
        let db = test_db();
        let tmp = TempDir::new().unwrap();
        let docs = tmp.path().join("docs");
        fs::create_dir_all(&docs).unwrap();
        let secret = tmp.path().join("secret.md");
        fs::write(&secret, "TOP SECRET\n").unwrap();
        symlink(&secret, docs.join("escape.md")).unwrap();
        fs::write(docs.join("ok.md"), "# Normal\n").unwrap();

        let (_f, rep) = link_folder(&db, &docs, None, Some("d"), &[], "user").unwrap();
        assert_eq!(rep.outside.created.len(), 1);
        assert_eq!(rep.outside.rejected.len(), 1);
        assert_eq!(rep.outside.rejected[0].reason, SYMLINK_REASON);
        assert!(db.get_page_by_title("d/escape").unwrap().is_none());
    }
}
