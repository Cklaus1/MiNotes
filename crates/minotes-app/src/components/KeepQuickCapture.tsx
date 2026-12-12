import { useState, useRef, useEffect } from "react";
import * as api from "../lib/api";
import { attachmentMarkdown, storeFile } from "../lib/attachments";
import { buildQuickCaptureBlocks, deriveQuickTitle, parseKeepLaunchIntent } from "../lib/keepModel";
import { showToast } from "../lib/toast";
import { errorMessage } from "../lib/errors";
import Icon from "./Icon";

interface Props {
  onCreated: (pageId: string) => void;
  /** Opens MiNotes's existing Whiteboard canvas for a fresh 1-click Sketch card. */
  onNewSketch?: (pageId: string) => void;
}

interface SpeechRecognitionLike {
  continuous: boolean;
  interimResults: boolean;
  onresult: ((ev: { results: ArrayLike<{ 0: { transcript: string } }> }) => void) | null;
  onerror: ((ev: { error?: string }) => void) | null;
  onend: (() => void) | null;
  start: () => void;
  stop: () => void;
}

/**
 * Google Keep-style zero-title inline quick-capture bar:
 * 1 click to type a note, start a checklist, snap/pick a photo, dictate a voice
 * note (audio + live transcript), or open a quick whiteboard sketch.
 */
export default function KeepQuickCapture({ onCreated, onNewSketch }: Props) {
  const [expanded, setExpanded] = useState(false);
  const [mode, setMode] = useState<"note" | "checklist">("note");
  const [title, setTitle] = useState("");
  const [body, setBody] = useState("");
  const [saving, setSaving] = useState(false);
  const [recording, setRecording] = useState(false);
  const bodyRef = useRef<HTMLTextAreaElement>(null);
  const photoInputRef = useRef<HTMLInputElement>(null);
  const speechRef = useRef<SpeechRecognitionLike | null>(null);
  const recorderRef = useRef<MediaRecorder | null>(null);
  const audioChunksRef = useRef<Blob[]>([]);

  useEffect(() => {
    const intent = parseKeepLaunchIntent(typeof window !== "undefined" ? window.location.search : "");
    if (intent.shareTitle || intent.shareText || intent.shareUrl) {
      setExpanded(true);
      if (intent.shareTitle) setTitle(intent.shareTitle);
      const combined = [intent.shareText, intent.shareUrl].filter(Boolean).join("\n");
      if (combined) setBody(combined);
    }
    if (intent.action === "checklist") {
      setMode("checklist");
      setExpanded(true);
    } else if (intent.action === "note") {
      setMode("note");
      setExpanded(true);
    }
  }, []);

  useEffect(() => {
    return () => {
      try { speechRef.current?.stop(); } catch { /* ignore */ }
      try {
        if (recorderRef.current && recorderRef.current.state !== "inactive") {
          recorderRef.current.stop();
        }
        recorderRef.current?.stream.getTracks().forEach((t) => t.stop());
      } catch { /* ignore */ }
    };
  }, []);

  const createUniquePage = async (baseTitle: string): Promise<api.Page> => {
    try {
      return await api.createPage(baseTitle);
    } catch {
      const stamp = new Date().toLocaleTimeString([], {
        hour: "2-digit",
        minute: "2-digit",
        second: "2-digit",
      });
      return await api.createPage(`${baseTitle} (${stamp})`);
    }
  };

  const openInMode = (nextMode: "note" | "checklist") => {
    setMode(nextMode);
    setExpanded(true);
    requestAnimationFrame(() => bodyRef.current?.focus());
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
      const page = await createUniquePage(pageTitle);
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

  const handlePhotoPicked = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    e.target.value = "";
    if (!file) return;
    setSaving(true);
    try {
      const att = await storeFile(file);
      const baseName = (file.name || "Photo").replace(/\.[^.]+$/, "");
      const pageTitle = title.trim() || `${baseName} ${new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}`;
      const page = await createUniquePage(pageTitle);
      await api.createBlock(page.id, attachmentMarkdown(att));
      if (body.trim()) {
        await api.createBlock(page.id, body.trim());
      }
      reset();
      onCreated(page.id);
      showToast(`Saved photo card “${page.title}”`);
    } catch (err) {
      showToast(`Could not save photo: ${errorMessage(err)}`);
    } finally {
      setSaving(false);
    }
  };

  const handleQuickSketch = async () => {
    setSaving(true);
    try {
      const stamp = new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
      const page = await createUniquePage(title.trim() || `Sketch ${stamp}`);
      reset();
      onCreated(page.id);
      if (onNewSketch) {
        onNewSketch(page.id);
      } else {
        showToast(`Created sketch page “${page.title}”`);
      }
    } catch (err) {
      showToast(`Could not create sketch: ${errorMessage(err)}`);
    } finally {
      setSaving(false);
    }
  };

  const stopVoiceAndSave = async () => {
    try { speechRef.current?.stop(); } catch { /* ignore */ }
    speechRef.current = null;
    const rec = recorderRef.current;
    recorderRef.current = null;
    setRecording(false);

    let audioFile: File | null = null;
    if (rec && rec.state !== "inactive") {
      await new Promise<void>((resolve) => {
        rec.onstop = () => resolve();
        try { rec.stop(); } catch { resolve(); }
      });
      rec.stream.getTracks().forEach((t) => t.stop());
      if (audioChunksRef.current.length) {
        const blob = new Blob(audioChunksRef.current, { type: rec.mimeType || "audio/webm" });
        audioFile = new File([blob], `voice-${Date.now()}.webm`, { type: blob.type || "audio/webm" });
      }
    }
    audioChunksRef.current = [];

    const transcript = body.trim();
    if (!transcript && !audioFile) return;

    setSaving(true);
    try {
      const pageTitle = title.trim() || deriveQuickTitle(transcript || "Voice Note");
      const page = await createUniquePage(pageTitle);
      if (audioFile) {
        const att = await storeFile(audioFile);
        await api.createBlock(page.id, attachmentMarkdown(att));
      }
      if (transcript) {
        await api.createBlock(page.id, transcript);
      }
      reset();
      onCreated(page.id);
      showToast(`Saved voice note “${page.title}”`);
    } catch (err) {
      showToast(`Could not save voice note: ${errorMessage(err)}`);
    } finally {
      setSaving(false);
    }
  };

  const startVoiceNote = async () => {
    if (recording) {
      await stopVoiceAndSave();
      return;
    }
    setExpanded(true);
    setMode("note");
    audioChunksRef.current = [];

    const w = window as unknown as {
      SpeechRecognition?: new () => SpeechRecognitionLike;
      webkitSpeechRecognition?: new () => SpeechRecognitionLike;
    };
    const SR = w.SpeechRecognition || w.webkitSpeechRecognition;
    let startedAny = false;

    if (SR) {
      const sr = new SR();
      sr.continuous = true;
      sr.interimResults = true;
      sr.onresult = (ev) => {
        let out = "";
        for (let i = 0; i < ev.results.length; i++) {
          out += `${ev.results[i][0].transcript} `;
        }
        setBody(out.trim());
      };
      sr.onerror = () => {
        speechRef.current = null;
      };
      speechRef.current = sr;
      try {
        sr.start();
        startedAny = true;
      } catch {
        speechRef.current = null;
      }
    }

    if (typeof navigator !== "undefined" && navigator.mediaDevices?.getUserMedia && typeof MediaRecorder !== "undefined") {
      try {
        const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
        const rec = new MediaRecorder(stream);
        rec.ondataavailable = (ev) => {
          if (ev.data.size > 0) audioChunksRef.current.push(ev.data);
        };
        rec.start();
        recorderRef.current = rec;
        startedAny = true;
      } catch {
        // Microphone permission denied or unavailable; speech text still works if present.
      }
    }

    if (startedAny) {
      setRecording(true);
    } else {
      showToast("Voice capture unavailable on this browser — type your note directly.");
      requestAnimationFrame(() => bodyRef.current?.focus());
    }
  };

  const hiddenPhotoInput = (
    <input
      ref={photoInputRef}
      type="file"
      accept="image/*"
      capture="environment"
      style={{ display: "none" }}
      onChange={(e) => void handlePhotoPicked(e)}
      data-testid="keep-photo-input"
    />
  );

  if (!expanded) {
    return (
      <div className="keep-capture keep-capture-collapsed" data-testid="keep-quick-capture">
        {hiddenPhotoInput}
        <button
          type="button"
          className="keep-capture-trigger"
          onClick={() => openInMode("note")}
          data-testid="keep-take-note-btn"
        >
          Take a note…
        </button>
        <div className="keep-capture-tools">
          <button
            type="button"
            className="btn btn-sm keep-capture-icon-btn"
            onClick={() => openInMode("checklist")}
            title="New checklist (1 click)"
            aria-label="New checklist"
            data-testid="keep-new-checklist-btn"
          >
            <Icon name="square-check" size={16} />
            <span>Checklist</span>
          </button>
          <button
            type="button"
            className="btn btn-sm keep-capture-icon-btn"
            onClick={() => photoInputRef.current?.click()}
            title="Add photo / camera card (1 click)"
            aria-label="Add photo"
            disabled={saving}
            data-testid="keep-photo-btn"
          >
            <Icon name="camera" size={16} />
          </button>
          <button
            type="button"
            className="btn btn-sm keep-capture-icon-btn"
            onClick={() => void startVoiceNote()}
            title="Voice note with auto-transcript (1 click)"
            aria-label="Voice note"
            disabled={saving}
            data-testid="keep-voice-btn"
          >
            <Icon name="mic" size={16} />
          </button>
          <button
            type="button"
            className="btn btn-sm keep-capture-icon-btn"
            onClick={() => void handleQuickSketch()}
            title="Quick sketch / whiteboard (1 click)"
            aria-label="Quick sketch"
            disabled={saving}
            data-testid="keep-sketch-btn"
          >
            <Icon name="draw" size={16} />
          </button>
        </div>
      </div>
    );
  }

  return (
    <div className="keep-capture keep-capture-expanded" data-testid="keep-quick-capture">
      {hiddenPhotoInput}
      {recording && (
        <div className="keep-voice-bar" data-testid="keep-voice-bar">
          <Icon name="mic" size={14} />
          <span>Listening… speak freely, then tap Stop &amp; Save.</span>
          <button
            type="button"
            className="btn btn-sm btn-primary"
            onClick={() => void stopVoiceAndSave()}
            data-testid="keep-voice-stop-btn"
          >
            Stop &amp; Save
          </button>
        </div>
      )}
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
            : "Take a note… (add #tags to auto-filter)"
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
            <Icon name="square-check" size={14} /> Checklist
          </button>
          <button
            type="button"
            className="btn btn-sm"
            onClick={() => photoInputRef.current?.click()}
            title="Attach photo"
            aria-label="Attach photo"
            data-testid="keep-photo-btn"
          >
            <Icon name="camera" size={14} />
          </button>
          <button
            type="button"
            className={`btn btn-sm${recording ? " active" : ""}`}
            onClick={() => void startVoiceNote()}
            title={recording ? "Stop voice note" : "Start voice note"}
            aria-label="Voice note"
            data-testid="keep-voice-btn"
          >
            <Icon name="mic" size={14} />
          </button>
          <button
            type="button"
            className="btn btn-sm"
            onClick={() => void handleQuickSketch()}
            title="Quick sketch"
            aria-label="Quick sketch"
            data-testid="keep-sketch-btn"
          >
            <Icon name="draw" size={14} />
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
