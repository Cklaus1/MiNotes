import { useState, useRef } from "react";
import * as api from "../lib/api";
import { buildQuickCaptureBlocks, deriveQuickTitle } from "../lib/keepModel";
import { showToast } from "../lib/toast";
import { errorMessage } from "../lib/errors";
import Icon from "./Icon";

interface Props {
  onCreated: (pageId: string) => void;
}

/**
 * Google Keep-style zero-title inline quick-capture bar:
 * 1 click to type a note or start a checklist (Enter appends checklist items
 * automatically; title is optional and auto-derived from the first line).
 */
export default function KeepQuickCapture({ onCreated }: Props) {
  const [expanded, setExpanded] = useState(false);
  const [mode, setMode] = useState<"note" | "checklist">("note");
  const [title, setTitle] = useState("");
  const [body, setBody] = useState("");
  const [saving, setSaving] = useState(false);
  const bodyRef = useRef<HTMLTextAreaElement>(null);

  const openInMode = (nextMode: "note" | "checklist") => {
    setMode(nextMode);
    setExpanded(true);
    setTimeout(() => bodyRef.current?.focus(), 0);
  };

  const reset = () => {
    setExpanded(false);
    setMode("note");
    setTitle("");
    setBody("");
  };

  const handleSave = async () => {
    const trimmedTitle = title.trim();
    const trimmedBody = body.trim();
    if (!trimmedTitle && !trimmedBody) {
      reset();
      return;
    }
    setSaving(true);
    try {
      const pageTitle = trimmedTitle || deriveQuickTitle(trimmedBody);
      let page = null as api.Page | null;
      try {
        page = await api.createPage(pageTitle);
      } catch {
        // Avoid title-collision friction on fleeting quick notes
        const stamp = new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" });
        page = await api.createPage(`${pageTitle} (${stamp})`);
      }
      const blocks = buildQuickCaptureBlocks(trimmedBody, mode);
      for (const line of blocks) {
        await api.createBlock(page.id, line);
      }
      reset();
      onCreated(page.id);
    } catch (e) {
      showToast(`Could not save note: ${errorMessage(e)}`);
    } finally {
      setSaving(false);
    }
  };

  if (!expanded) {
    return (
      <div className="keep-capture keep-capture-collapsed" data-testid="keep-quick-capture">
        <button
          type="button"
          className="keep-capture-trigger"
          onClick={() => openInMode("note")}
          data-testid="keep-take-note-btn"
        >
          Take a note…
        </button>
        <button
          type="button"
          className="btn btn-sm keep-capture-icon-btn"
          onClick={() => openInMode("checklist")}
          title="New checklist (1 click)"
          aria-label="New checklist"
          data-testid="keep-new-checklist-btn"
        >
          <Icon name="check" size={16} />
          <span>Checklist</span>
        </button>
      </div>
    );
  }

  return (
    <div className="keep-capture keep-capture-expanded" data-testid="keep-quick-capture">
      <input
        className="keep-capture-title"
        type="text"
        placeholder="Title (optional)"
        value={title}
        onChange={(e) => setTitle(e.target.value)}
        aria-label="Note title (optional)"
        data-testid="keep-capture-title"
      />
      <textarea
        ref={bodyRef}
        className="keep-capture-body"
        rows={mode === "checklist" ? 4 : 3}
        placeholder={
          mode === "checklist"
            ? "One checklist item per line (Enter adds next item)…"
            : "Take a note…"
        }
        value={body}
        onChange={(e) => setBody(e.target.value)}
        onKeyDown={(e) => {
          if ((e.ctrlKey || e.metaKey) && e.key === "Enter") {
            e.preventDefault();
            void handleSave();
          } else if (e.key === "Escape") {
            e.preventDefault();
            reset();
          }
        }}
        aria-label="Note content"
        data-testid="keep-capture-body"
      />
      <div className="keep-capture-actions">
        <div className="keep-capture-modes">
          <button
            type="button"
            className={`btn btn-sm${mode === "note" ? " active" : ""}`}
            onClick={() => setMode("note")}
          >
            <Icon name="page" size={14} /> Note
          </button>
          <button
            type="button"
            className={`btn btn-sm${mode === "checklist" ? " active" : ""}`}
            onClick={() => setMode("checklist")}
          >
            <Icon name="check" size={14} /> Checklist
          </button>
        </div>
        <div className="keep-capture-submit">
          <button type="button" className="btn btn-sm" onClick={reset} disabled={saving}>
            Close
          </button>
          <button
            type="button"
            className="btn btn-sm btn-primary"
            onClick={() => void handleSave()}
            disabled={saving}
            data-testid="keep-capture-save"
          >
            {saving ? "Saving…" : "Save"}
          </button>
        </div>
      </div>
    </div>
  );
}
