import { useState, useEffect, useRef, useCallback } from "react";
import * as api from "../lib/api";
import type { FolderTree } from "../lib/api";
import { showToast, showUndoToast } from "../lib/toast";
import { confirmDialog } from "../lib/confirm";
import { useEscapeToClose } from "../lib/escapeStack";
import { folderNameConflict } from "../lib/folderNames";
import { prettyPath, useCapabilities } from "../lib/notebooks";
import { errorMessage } from "../lib/errors";
import Icon from "./Icon";

interface Props {
  folderId: string;
  onClose: () => void;
  onRefresh: () => void;
  /** Close this panel and open Settings at Security. */
  onOpenSecurity?: () => void;
}

const FOLDER_ICONS = ["\uD83D\uDCC1", "\uD83D\uDCC2", "\uD83D\uDCBC", "\uD83C\uDFE0", "\u2B50", "\uD83D\uDE80", "\uD83D\uDCA1", "\uD83C\uDFAF", "\uD83D\uDCD6", "\uD83D\uDD12"];
const FOLDER_COLORS = ["#cdd6f4", "#89b4fa", "#a6e3a1", "#f9e2af", "#fab387", "#f38ba8", "#cba6f7", "#94e2d5"];

export default function FolderSettingsPanel({ folderId, onClose, onRefresh, onOpenSecurity }: Props) {
  const [folder, setFolder] = useState<FolderTree | null>(null);
  const [name, setName] = useState("");
  const [pageCount, setPageCount] = useState(0);
  const [closing, setClosing] = useState(false);
  const [nameError, setNameError] = useState<string | null>(null);
  const [syncing, setSyncing] = useState(false);
  const caps = useCapabilities();
  const panelRef = useRef<HTMLDivElement>(null);
  const nameRef = useRef("");
  const folderRef = useRef<FolderTree | null>(null);

  const softClose = useCallback(async () => {
    // Save any pending name change before closing
    const trimmed = nameRef.current.trim();
    const currentFolder = folderRef.current;
    if (currentFolder && trimmed && trimmed !== currentFolder.name &&
        !(await folderNameConflict(trimmed, currentFolder.parent_id ?? null, folderId))) {
      await api.renameFolder(folderId, trimmed).catch(() => {});
    }
    // Always refresh sidebar on close (icon/color/name might have changed)
    onRefresh();
    window.dispatchEvent(new Event("minotes-sidebar-refresh"));
    setClosing(true);
    setTimeout(onClose, 200);
  }, [onClose, folderId, onRefresh]);

  // Close when clicking outside the panel (on canvas/main content)
  useEffect(() => {
    const handler = (e: MouseEvent) => {
      if (panelRef.current && !panelRef.current.contains(e.target as Node)) {
        // Don't close if clicking inside sidebar or another portal (context menu)
        const target = e.target as HTMLElement;
        if (target.closest(".sidebar") || target.closest(".sidebar-context-menu")) return;
        softClose();
      }
    };
    // Delay slightly to avoid the opening click
    const timer = setTimeout(() => window.addEventListener("mousedown", handler), 50);
    return () => {
      clearTimeout(timer);
      window.removeEventListener("mousedown", handler);
    };
  }, [softClose]);

  useEffect(() => {
    // Load folder details
    api.getFolderTree().then(tree => {
      const find = (folders: any[]): any => {
        for (const f of folders) {
          if (f.id === folderId) return f;
          const child = find(f.children ?? []);
          if (child) return child;
        }
        return null;
      };
      const found = find(tree.folders ?? []);
      if (found) {
        setFolder(found);
        setName(found.name);
        setPageCount(found.pages?.length ?? 0);
      }
    }).catch(() => {});
  }, [folderId]);

  useEscapeToClose(!closing, softClose);

  // Keep refs in sync for softClose to read
  nameRef.current = name;
  folderRef.current = folder;

  if (!folder) return null;

  const handleRename = async () => {
    if (closing) return; // softClose handles save
    const trimmed = name.trim();
    if (!trimmed) { setName(folder.name); setNameError(null); return; }
    if (trimmed !== folder.name) {
      const conflict = await folderNameConflict(trimmed, folder.parent_id ?? null, folderId);
      if (conflict) { setNameError(conflict); return; }
      setNameError(null);
      try {
        await api.renameFolder(folderId, trimmed);
      } catch (e) {
        setNameError(`Couldn't rename: ${typeof e === "string" ? e : (e as Error)?.message ?? e}`);
        return;
      }
      setFolder({ ...folder, name: trimmed });
      folderRef.current = { ...folder, name: trimmed };
      refreshSidebar();
    }
  };

  const refreshSidebar = () => {
    window.dispatchEvent(new Event("minotes-sidebar-refresh"));
  };

  const handleIconChange = async (newIcon: string) => {
    const updated = { ...folder, icon: newIcon };
    setFolder(updated);
    folderRef.current = updated;
    await api.updateFolderAppearance(folderId, newIcon, folder.color ?? undefined);
    refreshSidebar();
  };

  const handleTrash = async () => {
    const count = await api.trashFolder(folderId);
    onClose();
    refreshSidebar();
    showUndoToast(`"${folder.name}" deleted (${count} pages)`, async () => {
      await api.restoreFromTrash(folderId, "folder");
      refreshSidebar();
    });
  };

  const isLinkedRoot = !!folder.linked_root_id && folder.linked_root_id === folder.id;
  const isLinkedSubfolder = !!folder.linked_root_id && folder.linked_root_id !== folder.id;

  const handleUnlink = async () => {
    const ok = await confirmDialog({
      title: `Unlink “${folder.name}”?`,
      message: `Removes this linked folder and its indexed pages from MiNotes. Your files at ${folder.linked_path ?? "its disk location"} will NOT be modified or deleted.`,
      confirmLabel: "Unlink folder",
      danger: true,
    });
    if (!ok) return;
    try {
      await api.unlinkFolder(folderId);
      onClose();
      refreshSidebar();
      showToast(`Unlinked “${folder.name}” — files on disk were left untouched`);
    } catch (e) {
      showToast(`Couldn't unlink: ${errorMessage(e)}`);
    }
  };

  const handleResync = async () => {
    if (syncing) return;
    setSyncing(true);
    try {
      const rep = await api.syncLinkedFolder(folderId);
      refreshSidebar();
      const changed = rep.outside.imported.length + rep.outside.created.length + rep.files_written;
      showToast(changed > 0 ? `Synced “${folder.name}” (${changed} updated)` : `“${folder.name}” is up to date`);
    } catch (e) {
      showToast(`Sync failed: ${errorMessage(e)}`);
    } finally {
      setSyncing(false);
    }
  };

  return (
    <div ref={panelRef} className={`folder-settings-panel ${closing ? "folder-settings-closing" : ""}`}>
      <div className="folder-settings-header">
        <span className="folder-settings-title">Project Settings</span>
        <button className="settings-close-btn" onClick={softClose} title="Close (Esc)" aria-label="Close project settings">&times;</button>
      </div>

      <div className="folder-settings-body">
        {/* Name */}
        <div className="folder-settings-section">
          <input
            className="folder-settings-name-input"
            value={name}
            disabled={isLinkedSubfolder}
            title={isLinkedSubfolder ? "Subfolder names match the directory on disk" : isLinkedRoot ? "Display label in MiNotes (never renames disk folder)" : undefined}
            onChange={e => { setName(e.target.value); setNameError(null); }}
            onBlur={handleRename}
            onKeyDown={e => { if (e.key === "Enter") handleRename(); }}
            aria-label={isLinkedRoot ? "Linked folder label" : "Project name"}
            aria-invalid={!!nameError}
            aria-describedby={nameError ? "folder-name-error" : undefined}
          />
          {nameError && (
            <div id="folder-name-error" className="inline-field-error" role="alert">{nameError}</div>
          )}
        </div>

        {folder.linked_path && (
          <>
            <div className="folder-settings-sep" />
            <div className="folder-settings-section" data-testid="folder-settings-linked">
              <div className="folder-settings-section-title">
                <Icon name="link" size={13} /> Linked Folder
              </div>
              <div className="folder-settings-row folder-settings-row-stack">
                <code className="folder-settings-linked-path" title={folder.linked_path}>
                  {prettyPath(folder.linked_path)}
                </code>
                <span className="folder-settings-value-muted">
                  {folder.linked_missing
                    ? "Folder not found on disk right now (moved or unmounted drive?)."
                    : "Synced two-way in place · Clean Markdown · Excluded from notebook mirror."}
                </span>
                <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
                  <button
                    className="btn btn-sm"
                    onClick={handleResync}
                    disabled={syncing}
                    data-testid="folder-settings-resync"
                  >
                    <Icon name="refresh" size={13} /> {syncing ? "Syncing…" : "Resync now"}
                  </button>
                  {caps.reveal_folder && !folder.linked_missing && (
                    <button
                      className="btn btn-sm"
                      onClick={() => api.openLinkedFolder(folderId).catch(e => showToast(errorMessage(e)))}
                      data-testid="folder-settings-open-disk"
                    >
                      <Icon name="folderOpen" size={13} /> Open folder
                    </button>
                  )}
                </div>
              </div>
            </div>
          </>
        )}

        <div className="folder-settings-sep" />

        {/* Appearance */}
        <div className="folder-settings-section">
          <div className="folder-settings-section-title">Appearance</div>
          <div className="folder-settings-row">
            <span className="folder-settings-label">Icon</span>
            <div className="folder-settings-icon-grid">
              {FOLDER_ICONS.map(icon => (
                <button
                  key={icon}
                  className={`folder-settings-icon-btn ${folder.icon === icon ? "active" : ""}`}
                  onClick={() => handleIconChange(icon)}
                >
                  {icon}
                </button>
              ))}
            </div>
          </div>
          <div className="folder-settings-row">
            <span className="folder-settings-label">Color</span>
            <div className="folder-settings-color-grid">
              {FOLDER_COLORS.map(color => (
                <button
                  key={color}
                  className={`folder-settings-color-btn ${folder.color === color ? "active" : ""}`}
                  style={{ background: color }}
                  onClick={async () => {
                    const updated = { ...folder, color };
                    setFolder(updated);
                    folderRef.current = updated;
                    await api.updateFolderAppearance(folderId, folder.icon ?? undefined, color);
                    refreshSidebar();
                  }}
                />
              ))}
            </div>
          </div>
        </div>

        <div className="folder-settings-sep" />

        {/* Security: encryption is per notebook (PRD-encryption), not per project */}
        <div className="folder-settings-section">
          <div className="folder-settings-section-title">Security</div>
          <div className="folder-settings-row folder-settings-row-stack">
            <span className="folder-settings-value-muted" data-testid="folder-encryption-note">
              Encryption protects a whole notebook, not single projects. To keep these pages
              private, encrypt this notebook or move them to an encrypted one.
            </span>
            {onOpenSecurity && (
              <button className="btn btn-sm" data-testid="folder-open-security" onClick={onOpenSecurity}>
                Notebook security…
              </button>
            )}
          </div>
        </div>

        <div className="folder-settings-sep" />

        {/* Info */}
        <div className="folder-settings-section">
          <div className="folder-settings-section-title">Info</div>
          <div className="folder-settings-info">{pageCount} pages</div>
        </div>

        <div className="folder-settings-sep" />

        {/* Danger Zone */}
        <div className="folder-settings-section">
          <div className="folder-settings-section-title danger">Danger Zone</div>
          {isLinkedRoot ? (
            <div className="folder-settings-row folder-settings-row-stack">
              <span className="folder-settings-value-muted">
                Unlinking removes this folder from MiNotes and leaves all files on disk untouched.
              </span>
              <div>
                <button className="btn btn-sm btn-danger" onClick={handleUnlink} data-testid="folder-settings-unlink">
                  Unlink folder…
                </button>
              </div>
            </div>
          ) : isLinkedSubfolder ? (
            <span className="folder-settings-value-muted">
              This subfolder is mirrored from a linked folder on disk. Unlink from the root linked folder to disconnect it.
            </span>
          ) : (
            <div style={{ display: "flex", gap: 8 }}>
              <button className="btn btn-sm" onClick={async () => {
                const count = await api.archiveFolder(folderId);
                refreshSidebar();
                softClose();
                showUndoToast(`"${name}" archived (${count} pages)`, async () => {
                  await api.unarchiveFolder(folderId);
                  refreshSidebar();
                });
              }}>
                Archive
              </button>
              <button className="btn btn-sm btn-danger" onClick={handleTrash}>
                Delete
              </button>
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
