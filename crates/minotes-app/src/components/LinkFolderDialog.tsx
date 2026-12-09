import { useId, useState } from "react";
import Modal from "./Modal";
import * as api from "../lib/api";
import { pickFolder } from "../lib/notebooks";
import { errorMessage } from "../lib/errors";
import { showToast } from "../lib/toast";
import { plural } from "../lib/confirm";

interface Props {
  /** Target Project to nest the linked folder inside (null/undefined = top level). */
  parentId?: string | null;
  parentName?: string | null;
  onClose: () => void;
  onLinked: (result: api.LinkFolderResult) => void;
}

function suggestLabel(rawPath: string): string {
  const segs = rawPath.trim().replace(/[/\\]+$/, "").split(/[/\\]+/).filter(Boolean);
  if (segs.length === 0) return "";
  const last = segs[segs.length - 1];
  const prev = segs.length > 1 ? segs[segs.length - 2] : "";
  if (prev && /^(docs?|documentation|notes|wiki)$/i.test(last)) {
    return `${prev}-${last}`;
  }
  return last;
}

export default function LinkFolderDialog({ parentId, parentName, onClose, onLinked }: Props) {
  const pathId = useId();
  const pathHintId = useId();
  const labelId = useId();
  const labelHintId = useId();
  const errorId = useId();
  const reasonId = useId();

  const [diskPath, setDiskPath] = useState("");
  const [label, setLabel] = useState("");
  const [labelEdited, setLabelEdited] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const trimmedPath = diskPath.trim();
  const blocked = !trimmedPath
    ? "Choose or enter a folder path."
    : !trimmedPath.startsWith("/") && !/^[A-Za-z]:[/\\]/.test(trimmedPath)
      ? "Enter an absolute folder path."
      : null;

  const choose = async () => {
    const picked = await pickFolder("Choose folder to link", trimmedPath || undefined);
    if (!picked) return;
    setDiskPath(picked);
    setError(null);
    if (!labelEdited) {
      setLabel(suggestLabel(picked));
    }
  };

  const handlePathChange = (next: string) => {
    setDiskPath(next);
    setError(null);
    if (!labelEdited) {
      setLabel(suggestLabel(next));
    }
  };

  const submit = async (e?: React.FormEvent) => {
    e?.preventDefault();
    if (blocked || busy) return;
    setBusy(true);
    setError(null);
    try {
      const res = await api.linkFolder(
        trimmedPath,
        parentId ?? undefined,
        label.trim() || undefined,
      );
      const count = res.report.outside.created.length;
      showToast(
        count > 0
          ? `Linked “${res.folder.name}” (${plural(count, "page")})`
          : `Linked “${res.folder.name}”`,
      );
      onLinked(res);
      onClose();
    } catch (err) {
      setError(errorMessage(err));
    } finally {
      setBusy(false);
    }
  };

  const heading = parentName ? `Link folder into “${parentName}”` : "Link folder from disk";

  return (
    <Modal title={heading} onClose={onClose} testId="link-folder-dialog">
      <form onSubmit={submit}>
        <div className="nb-field">
          <label className="nb-label" htmlFor={pathId}>Folder on disk</label>
          <span className="nb-hint" id={pathHintId}>
            Files stay in their original location in clean Markdown and sync two-way with external edits.
          </span>
          <div className="nb-location-row">
            <input
              id={pathId}
              className="search-input"
              style={{ flex: 1 }}
              value={diskPath}
              onChange={e => handlePathChange(e.target.value)}
              placeholder="/path/to/project/docs"
              aria-describedby={error ? `${pathHintId} ${errorId}` : pathHintId}
              aria-invalid={!!error}
              autoFocus
              data-testid="link-folder-path"
            />
            <button
              type="button"
              className="btn btn-sm"
              onClick={choose}
              data-testid="link-folder-choose"
            >
              Choose…
            </button>
          </div>
        </div>

        <div className="nb-field">
          <label className="nb-label" htmlFor={labelId}>Label in MiNotes</label>
          <span className="nb-hint" id={labelHintId}>
            Display name inside MiNotes only — never renames the folder or files on disk.
          </span>
          <input
            id={labelId}
            className="search-input"
            value={label}
            onChange={e => { setLabel(e.target.value); setLabelEdited(true); setError(null); }}
            placeholder="e.g. api-docs"
            aria-describedby={labelHintId}
            data-testid="link-folder-label"
          />
        </div>

        <div className="nb-hint">
          Linking touches zero files on disk. Unlinking later removes the folder from MiNotes without deleting anything on disk.
        </div>

        {error && (
          <div id={errorId} className="nb-field-error" role="alert" data-testid="link-folder-error">
            {error}
          </div>
        )}

        <div className="nb-modal-actions">
          {blocked && (
            <span className="disabled-reason" id={reasonId} aria-live="polite">
              {blocked}
            </span>
          )}
          <button type="button" className="btn btn-sm" onClick={onClose}>
            Cancel
          </button>
          <button
            type="submit"
            className="btn btn-sm btn-primary"
            disabled={!!blocked || busy}
            aria-describedby={blocked ? reasonId : undefined}
            data-testid="link-folder-submit"
          >
            {busy ? "Linking…" : "Link folder"}
          </button>
        </div>
      </form>
    </Modal>
  );
}
