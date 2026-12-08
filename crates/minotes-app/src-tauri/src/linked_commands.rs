//! Tauri commands and multi-root file watcher for linked (mounted) external
//! folders (`minotes_core::linked`).
//!
//! Lock order everywhere: `mirror::FS_LOCK` → `AppState.db` → `session`.

use std::collections::{BTreeSet, HashMap};
use std::path::{Component, Path, PathBuf};
use std::sync::mpsc::{self, RecvTimeoutError};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use minotes_core::linked::{self, LinkedFolderInfo, LinkedSyncReport};
use minotes_core::mirror::FS_LOCK;
use minotes_core::models::Folder;
use minotes_core::notebook;
use serde::Serialize;
use tauri::{AppHandle, Emitter, Manager, State};
use uuid::Uuid;

use crate::notebooks::{MirrorMsg, MirrorWorker};
use crate::AppState;

/// Quiet period after the last filesystem event in a linked folder before syncing.
const LINKED_DEBOUNCE: Duration = Duration::from_millis(700);
/// Maximum wait while continuous agent edits keep arriving.
const LINKED_MAX_WAIT: Duration = Duration::from_millis(3000);

#[derive(Debug, Clone, Serialize)]
pub struct LinkFolderResult {
    pub folder: Folder,
    pub report: LinkedSyncReport,
}

// ── Multi-root file watcher ──

pub struct LinkedWatch {
    watcher: Mutex<Option<notify::RecommendedWatcher>>,
    roots: Arc<Mutex<HashMap<Uuid, PathBuf>>>,
}

impl LinkedWatch {
    /// Reconcile the set of watched directories with `desired` (`folder_id → disk_path`).
    pub fn set_roots(&self, desired: HashMap<Uuid, PathBuf>) {
        use notify::{RecursiveMode, Watcher};
        let (Ok(mut w), Ok(mut cur)) = (self.watcher.lock(), self.roots.lock()) else {
            return;
        };
        let Some(w) = w.as_mut() else { return };

        // Unwatch removed or changed roots.
        let to_remove: Vec<(Uuid, PathBuf)> = cur
            .iter()
            .filter(|(id, p)| desired.get(id) != Some(*p))
            .map(|(id, p)| (*id, p.clone()))
            .collect();
        for (id, old_path) in to_remove {
            let _ = w.unwatch(&old_path);
            cur.remove(&id);
        }

        // Watch newly added roots that currently exist on disk.
        for (id, path) in desired {
            if cur.contains_key(&id) || !path.is_dir() {
                continue;
            }
            match w.watch(&path, RecursiveMode::Recursive) {
                Ok(()) => {
                    cur.insert(id, path);
                }
                Err(e) => eprintln!("[minotes-linked] cannot watch {}: {e}", path.display()),
            }
        }
    }
}

/// Start the multi-root recursive watcher for linked folders.
pub fn start_linked_watch(app: &AppHandle) -> LinkedWatch {
    use notify::{Config, Watcher};
    let (tx, rx) = mpsc::channel::<notify::Result<notify::Event>>();
    // Never follow symlinks below a linked folder root.
    let watcher = notify::RecommendedWatcher::new(tx, Config::default().with_follow_symlinks(false)).ok();
    let roots: Arc<Mutex<HashMap<Uuid, PathBuf>>> = Arc::new(Mutex::new(HashMap::new()));
    let cur_roots = roots.clone();
    let handle = app.clone();

    std::thread::spawn(move || {
        let mut pending: BTreeSet<Uuid> = BTreeSet::new();
        let mut first: Option<Instant> = None;
        let mut last = Instant::now();
        loop {
            let res = match first {
                Some(f) => {
                    let until = (last + LINKED_DEBOUNCE).min(f + LINKED_MAX_WAIT);
                    match rx.recv_timeout(until.saturating_duration_since(Instant::now())) {
                        Ok(r) => Some(r),
                        Err(RecvTimeoutError::Timeout) => None,
                        Err(RecvTimeoutError::Disconnected) => break,
                    }
                }
                None => match rx.recv() {
                    Ok(r) => Some(r),
                    Err(_) => break,
                },
            };
            match res {
                Some(Ok(event)) => {
                    if matches!(event.kind, notify::EventKind::Access(_)) {
                        continue;
                    }
                    let snapshot: Vec<(Uuid, PathBuf)> = match cur_roots.lock() {
                        Ok(map) => map.iter().map(|(k, v)| (*k, v.clone())).collect(),
                        Err(_) => continue,
                    };
                    for p in &event.paths {
                        for (root_id, root_path) in &snapshot {
                            let Ok(rel) = p.strip_prefix(root_path) else {
                                continue;
                            };
                            if rel.as_os_str().is_empty() || linked::is_ignored(rel) {
                                continue;
                            }
                            pending.insert(*root_id);
                            last = Instant::now();
                            first.get_or_insert(last);
                        }
                    }
                }
                Some(Err(_)) => {}
                None => {
                    first = None;
                    let ids: Vec<Uuid> = std::mem::take(&mut pending).into_iter().collect();
                    if let Some(w) = handle.try_state::<MirrorWorker>() {
                        for id in ids {
                            w.send(MirrorMsg::LinkedSync(Some(id)));
                        }
                    }
                }
            }
        }
    });

    LinkedWatch {
        watcher: Mutex::new(watcher),
        roots,
    }
}

/// Update `LinkedWatch` to match the currently open notebook's linked folders.
pub fn refresh_watch(app: &AppHandle) {
    let Some(watch) = app.try_state::<LinkedWatch>() else { return };
    let Some(state) = app.try_state::<AppState>() else { return };
    if notebook::is_app_storage() {
        watch.set_roots(HashMap::new());
        return;
    }
    let read_only = state
        .session
        .lock()
        .map(|s| s.held_by.is_some())
        .unwrap_or(true);
    if read_only {
        watch.set_roots(HashMap::new());
        return;
    }
    let desired = match state.db_guard() {
        Ok(db) => db
            .linked_folder_map()
            .unwrap_or_default()
            .into_iter()
            .map(|(id, p)| (id, PathBuf::from(p)))
            .collect(),
        Err(_) => HashMap::new(),
    };
    watch.set_roots(desired);
}

/// Run one linked-folder sync pass (called from `MirrorWorker`).
pub fn sync_linked_pass(app: &AppHandle, root_id: Option<Uuid>) {
    if notebook::is_app_storage() {
        return;
    }
    let Some(state) = app.try_state::<AppState>() else { return };
    let _fs = FS_LOCK.lock().unwrap_or_else(|p| p.into_inner());
    let report = {
        let read_only = state
            .session
            .lock()
            .map(|s| s.held_by.is_some())
            .unwrap_or(true);
        if read_only {
            return;
        }
        let Ok(db) = state.db_guard() else { return };
        match root_id {
            Some(id) => linked::sync_linked_folder(&db, &id),
            None => linked::sync_all_linked_folders(&db),
        }
    };
    drop(_fs);

    if let Ok(rep) = report {
        if !rep.outside.is_empty() {
            let _ = app.emit("outside-edits", &rep.outside);
        }
    }
}

fn validate_link_path(raw: &str) -> Result<PathBuf, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.contains('\0') {
        return Err("Folder path is empty or invalid".into());
    }
    let p = Path::new(trimmed);
    if !p.is_absolute() {
        return Err("Folder path must be absolute".into());
    }
    if p.components().any(|c| matches!(c, Component::ParentDir)) {
        return Err("Folder path must not contain '..'".into());
    }
    Ok(p.to_path_buf())
}

fn forbidden_dirs_for(state: &AppState) -> Vec<PathBuf> {
    let mut dirs = vec![notebook::base_dir()];
    if let Ok(s) = state.session.lock() {
        dirs.push(s.notebook.mirror_dir());
        if let Some(root) = s.notebook.root() {
            dirs.push(root.to_path_buf());
        }
    }
    dirs
}

// ── Tauri Commands ──

#[tauri::command(async)]
pub fn link_folder(
    app: AppHandle,
    state: State<'_, AppState>,
    path: String,
    parent_id: Option<String>,
    display_name: Option<String>,
) -> Result<LinkFolderResult, String> {
    crate::platform::require_folders("Linking a folder")?;
    let disk_path = validate_link_path(&path)?;
    let parent_uuid = match parent_id {
        Some(ref s) if !s.trim().is_empty() => {
            Some(Uuid::parse_str(s).map_err(|e| format!("Invalid parent folder id: {e}"))?)
        }
        _ => None,
    };
    let forbidden = forbidden_dirs_for(&state);

    let result = {
        let _fs = FS_LOCK.lock().unwrap_or_else(|p| p.into_inner());
        let db = state.db_guard()?;
        linked::link_folder(
            &db,
            &disk_path,
            parent_uuid.as_ref(),
            display_name.as_deref(),
            &forbidden,
            "user",
        )
        .map_err(|e| e.to_string())?
    };

    refresh_watch(&app);
    Ok(LinkFolderResult {
        folder: result.0,
        report: result.1,
    })
}

#[tauri::command]
pub fn unlink_folder(
    app: AppHandle,
    state: State<'_, AppState>,
    folder_id: String,
) -> Result<usize, String> {
    let uuid = Uuid::parse_str(&folder_id).map_err(|e| e.to_string())?;
    let removed = {
        let _fs = FS_LOCK.lock().unwrap_or_else(|p| p.into_inner());
        let db = state.db_guard()?;
        linked::unlink_folder(&db, &uuid, "user").map_err(|e| e.to_string())?
    };
    refresh_watch(&app);
    Ok(removed)
}

#[tauri::command]
pub fn list_linked_folders(state: State<'_, AppState>) -> Result<Vec<LinkedFolderInfo>, String> {
    let db = state.db_guard()?;
    db.list_linked_folders().map_err(|e| e.to_string())
}

#[tauri::command]
pub fn get_linked_file_path(
    state: State<'_, AppState>,
    page_id: String,
) -> Result<Option<String>, String> {
    let uuid = Uuid::parse_str(&page_id).map_err(|e| e.to_string())?;
    let db = state.db_guard()?;
    db.get_linked_file_path(&uuid)
        .map(|opt| opt.map(|p| p.display().to_string()))
        .map_err(|e| e.to_string())
}

#[tauri::command(async)]
pub fn sync_linked_folder(
    app: AppHandle,
    state: State<'_, AppState>,
    folder_id: Option<String>,
) -> Result<LinkedSyncReport, String> {
    crate::platform::require_folders("Syncing a linked folder")?;
    let root_uuid = match folder_id {
        Some(ref s) if !s.trim().is_empty() => {
            Some(Uuid::parse_str(s).map_err(|e| e.to_string())?)
        }
        _ => None,
    };
    let report = {
        let _fs = FS_LOCK.lock().unwrap_or_else(|p| p.into_inner());
        let db = state.db_guard()?;
        match root_uuid {
            Some(id) => {
                // Allow passing either a linked root or a subfolder inside it.
                let resolved = db
                    .linked_root_for_folder(&id)
                    .map_err(|e| e.to_string())?
                    .ok_or_else(|| "Folder is not a linked folder".to_string())?;
                linked::sync_linked_folder(&db, &resolved).map_err(|e| e.to_string())?
            }
            None => linked::sync_all_linked_folders(&db).map_err(|e| e.to_string())?,
        }
    };
    if !report.outside.is_empty() {
        let _ = app.emit("outside-edits", &report.outside);
    }
    refresh_watch(&app);
    Ok(report)
}

#[tauri::command]
pub fn open_linked_folder(state: State<'_, AppState>, folder_id: String) -> Result<(), String> {
    crate::platform::require_folders("Opening a linked folder")?;
    let uuid = Uuid::parse_str(&folder_id).map_err(|e| e.to_string())?;
    let path = {
        let db = state.db_guard()?;
        db.get_folder(&uuid)
            .map_err(|e| e.to_string())?
            .and_then(|f| f.linked_path)
            .ok_or_else(|| "Folder is not a linked folder".to_string())?
    };
    let p = PathBuf::from(&path);
    if !p.is_dir() {
        return Err(format!("Linked folder not found on disk: {path}"));
    }
    tauri_plugin_opener::open_path(&p, None::<&str>).map_err(|e| e.to_string())
}

#[tauri::command]
pub fn reveal_linked_file(state: State<'_, AppState>, page_id: String) -> Result<(), String> {
    crate::platform::require_folders("Revealing a linked file")?;
    let uuid = Uuid::parse_str(&page_id).map_err(|e| e.to_string())?;
    let path = {
        let db = state.db_guard()?;
        db.get_linked_file_path(&uuid)
            .map_err(|e| e.to_string())?
            .ok_or_else(|| "Page is not in a linked folder".to_string())?
    };
    if !path.exists() {
        return Err(format!("Linked file not found on disk: {}", path.display()));
    }
    tauri_plugin_opener::reveal_item_in_dir(&path).map_err(|e| e.to_string())
}
