/**
 * Pure data helpers for MiNotes Google Keep Mode:
 * - Zero-title quick capture (Note & Checklist modes)
 * - Checklist parsing, toggling, uncheck-all, and active/completed splitting
 * - Pinned-first sticky-card sorting and 6 calm pastel card color tints
 * - Wave 2: attachment extraction (image / audio / whiteboard), hashtags,
 *   reminder presets/labels, and the board filter kinds
 */

export const KEEP_CARD_COLORS = [
  "default",
  "butter",
  "sage",
  "sky",
  "lavender",
  "peach",
] as const;

export type KeepCardColor = (typeof KEEP_CARD_COLORS)[number];

export interface ParsedChecklistBlock {
  isChecklist: boolean;
  checked: boolean;
  text: string;
}

const CHECKBOX_RE = /^\s*[-*+]\s*\[([ xX])\]\s*(.*)$/;
const TASK_KW_RE = /^\s*(TODO|DOING|DONE)\s+(.*)$/;

export function normalizeCardColor(raw?: string | null): KeepCardColor {
  const clean = String(raw ?? "").trim().toLowerCase();
  return (KEEP_CARD_COLORS as readonly string[]).includes(clean)
    ? (clean as KeepCardColor)
    : "default";
}

export function parseChecklistBlock(content: string): ParsedChecklistBlock {
  const s = String(content ?? "");
  const cb = CHECKBOX_RE.exec(s);
  if (cb) {
    return {
      isChecklist: true,
      checked: cb[1].toLowerCase() === "x",
      text: cb[2].trim(),
    };
  }
  const kw = TASK_KW_RE.exec(s);
  if (kw) {
    return {
      isChecklist: true,
      checked: kw[1] === "DONE",
      text: kw[2].trim(),
    };
  }
  return { isChecklist: false, checked: false, text: s.trim() };
}

export function toggleChecklistContent(content: string): string {
  const s = String(content ?? "");
  const lead = /^(\s*)/.exec(s)?.[1] ?? "";
  const cb = CHECKBOX_RE.exec(s);
  if (cb) {
    const nextMark = cb[1].toLowerCase() === "x" ? " " : "x";
    return `${lead}- [${nextMark}] ${cb[2].trim()}`;
  }
  const kw = TASK_KW_RE.exec(s);
  if (kw) {
    const nextKw = kw[1] === "DONE" ? "TODO" : "DONE";
    return `${lead}${nextKw} ${kw[2].trim()}`;
  }
  return `${lead}- [x] ${s.trim()}`;
}

export function uncheckChecklistContent(content: string): string {
  const s = String(content ?? "");
  const cb = CHECKBOX_RE.exec(s);
  if (cb) {
    return `- [ ] ${cb[2].trim()}`;
  }
  const kw = TASK_KW_RE.exec(s);
  if (kw && kw[1] === "DONE") {
    return `TODO ${kw[2].trim()}`;
  }
  return s;
}

export function splitChecklistBlocks<T extends { content: string }>(
  blocks: T[],
): { active: T[]; completed: T[]; plain: T[] } {
  const active: T[] = [];
  const completed: T[] = [];
  const plain: T[] = [];
  for (const b of blocks) {
    const p = parseChecklistBlock(b.content);
    if (!p.isChecklist) plain.push(b);
    else if (p.checked) completed.push(b);
    else active.push(b);
  }
  return { active, completed, plain };
}

export function deriveQuickTitle(text: string, now: Date = new Date()): string {
  const lines = String(text ?? "")
    .split(/\r?\n/)
    .map((ln) => ln.trim())
    .filter(Boolean);
  for (const ln of lines) {
    const cleaned = ln
      .replace(/^[-*+]\s*\[[ xX]\]\s*/, "")
      .replace(/^(?:TODO|DOING|DONE)\s+/, "")
      .replace(/^#{1,6}\s+/, "")
      .trim();
    if (cleaned) {
      return cleaned.slice(0, 64);
    }
  }
  const pad = (n: number) => String(n).padStart(2, "0");
  return `Quick Note ${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())} ${pad(now.getHours())}:${pad(now.getMinutes())}`;
}

export function buildQuickCaptureBlocks(
  text: string,
  mode: "note" | "checklist",
): string[] {
  const lines = String(text ?? "")
    .split(/\r?\n/)
    .map((ln) => ln.trim())
    .filter(Boolean);
  if (mode === "note") return lines;
  return lines.map((ln) => {
    const p = parseChecklistBlock(ln);
    return p.isChecklist ? ln : `- [ ] ${ln}`;
  });
}

export function sortKeepPages<T extends { id: string; updated_at: string }>(
  pages: T[],
  pinnedIds: Set<string>,
): { pinned: T[]; others: T[] } {
  const pinned: T[] = [];
  const others: T[] = [];
  for (const p of pages) {
    if (pinnedIds.has(p.id)) pinned.push(p);
    else others.push(p);
  }
  return { pinned, others };
}

export type ReminderPreset = "later_today" | "tomorrow_morning" | "next_week";

export type KeepFilterKind =
  | "all"
  | "pinned"
  | "checklists"
  | "images"
  | "voice"
  | "sketches"
  | "reminders"
  | `tag:${string}`;

const MD_IMAGE_RE = /!\[[^\]]*\]\(([^)\s]+)\)/;
const MD_AUDIO_RE = /\[[^\]]*\]\((attachment:[0-9a-f]{64}\/[^)\s]*\.(?:webm|wav|mp3|ogg|m4a)|[^)\s]+\.(?:webm|wav|mp3|ogg|m4a))\)/i;
const WHITEBOARD_RE = /\{\{whiteboard:([A-Za-z0-9_-]+)\}\}/;
const HASHTAG_RE = /(?:^|\s)#([A-Za-z0-9][A-Za-z0-9_-]{0,40})/g;

export function extractImageSrc(content: string): string | null {
  const m = MD_IMAGE_RE.exec(String(content ?? ""));
  return m ? m[1] : null;
}

export function extractAudioSrc(content: string): string | null {
  const m = MD_AUDIO_RE.exec(String(content ?? ""));
  return m ? m[1] : null;
}

export function extractWhiteboardId(content: string): string | null {
  const m = WHITEBOARD_RE.exec(String(content ?? ""));
  return m ? m[1] : null;
}

export function extractHashtags(blocks: Array<{ content: string }>): string[] {
  const seen = new Set<string>();
  for (const b of blocks) {
    const s = String(b.content ?? "");
    HASHTAG_RE.lastIndex = 0;
    let m: RegExpExecArray | null;
    while ((m = HASHTAG_RE.exec(s)) !== null) {
      seen.add(m[1].toLowerCase());
    }
  }
  return Array.from(seen).sort();
}

export function computeReminderPreset(
  preset: ReminderPreset,
  now: Date = new Date(),
): string {
  const d = new Date(now.getTime());
  if (preset === "later_today") {
    if (d.getHours() > 17 || (d.getHours() === 17 && d.getMinutes() >= 30)) {
      d.setDate(d.getDate() + 1);
      d.setHours(8, 0, 0, 0);
    } else {
      d.setHours(18, 0, 0, 0);
    }
  } else if (preset === "tomorrow_morning") {
    d.setDate(d.getDate() + 1);
    d.setHours(8, 0, 0, 0);
  } else {
    // Next Monday 08:00
    const daysUntilMon = ((8 - d.getDay()) % 7) || 7;
    d.setDate(d.getDate() + daysUntilMon);
    d.setHours(8, 0, 0, 0);
  }
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

export function formatReminderLabel(iso: string, now: Date = new Date()): string {
  if (!iso) return "";
  const d = new Date(iso);
  if (isNaN(d.getTime())) return iso;
  const sameDay = (a: Date, b: Date) =>
    a.getFullYear() === b.getFullYear() &&
    a.getMonth() === b.getMonth() &&
    a.getDate() === b.getDate();
  const tomorrow = new Date(now.getTime());
  tomorrow.setDate(tomorrow.getDate() + 1);
  const timeStr = d.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
  if (sameDay(d, now)) return `Today ${timeStr}`;
  if (sameDay(d, tomorrow)) return `Tomorrow ${timeStr}`;
  return `${d.toLocaleDateString([], { weekday: "short", month: "short", day: "numeric" })} ${timeStr}`;
}

export interface KeepCardSignals {
  pinned: boolean;
  hasChecklist: boolean;
  hasImage: boolean;
  hasAudio: boolean;
  hasSketch: boolean;
  hasReminder: boolean;
  tags: string[];
}

export function matchesKeepFilter(
  filter: KeepFilterKind,
  signals: KeepCardSignals,
): boolean {
  if (filter === "all") return true;
  if (filter === "pinned") return signals.pinned;
  if (filter === "checklists") return signals.hasChecklist;
  if (filter === "images") return signals.hasImage;
  if (filter === "voice") return signals.hasAudio;
  if (filter === "sketches") return signals.hasSketch;
  if (filter === "reminders") return signals.hasReminder;
  if (filter.startsWith("tag:")) {
    const want = filter.slice(4).toLowerCase();
    return signals.tags.includes(want);
  }
  return true;
}

// ── Wave 3 additions ──────────────────────────────────────────────────────────

export const KEEP_CARD_THEMES = ["none", "groceries", "travel", "food", "notes"] as const;
export type KeepCardTheme = (typeof KEEP_CARD_THEMES)[number];

export function normalizeCardTheme(raw?: string | null): KeepCardTheme {
  const clean = String(raw ?? "").trim().toLowerCase();
  return (KEEP_CARD_THEMES as readonly string[]).includes(clean)
    ? (clean as KeepCardTheme)
    : "none";
}

export function getChecklistIndent(content: string): number {
  const m = /^\s*/.exec(String(content ?? ""));
  return m ? Math.floor(m[0].length / 2) : 0;
}

export function indentChecklistContent(content: string): string {
  const base = String(content ?? "").replace(/^ +/, "");
  return `  ${base}`;
}

export function outdentChecklistContent(content: string): string {
  return String(content ?? "").replace(/^ {1,2}/, "");
}

export function toggleBlocksCheckboxes<T extends { content: string }>(
  blocks: T[],
): { mode: "plain" | "checklist"; blocks: T[] } {
  const hasAny = blocks.some((b) => parseChecklistBlock(b.content).isChecklist);
  const mode: "plain" | "checklist" = hasAny ? "plain" : "checklist";
  return {
    mode,
    blocks: blocks.map((b) => {
      const lead = /^(\s*)/.exec(b.content)?.[1] ?? "";
      if (mode === "plain") {
        const p = parseChecklistBlock(b.content);
        return p.isChecklist ? { ...b, content: `${lead}${p.text}` } : b;
      }
      const trimmed = b.content.trim();
      if (!trimmed || extractImageSrc(trimmed) || extractAudioSrc(trimmed)) return b;
      return { ...b, content: `${lead}- [ ] ${trimmed}` };
    }),
  };
}

export interface ExtractedUrl {
  url: string;
  host: string;
  displayPath: string;
}

const URL_RE = /https?:\/\/[^\s)\]>"']+/g;

export function extractUrls(blocks: Array<{ content: string }>): ExtractedUrl[] {
  const results: ExtractedUrl[] = [];
  const seen = new Set<string>();
  for (const b of blocks) {
    const s = String(b.content ?? "");
    URL_RE.lastIndex = 0;
    let m: RegExpExecArray | null;
    while ((m = URL_RE.exec(s)) !== null) {
      const url = m[0].replace(/[.,;:!?)>*_]$/, "");
      if (seen.has(url)) continue;
      seen.add(url);
      try {
        const u = new URL(url);
        results.push({ url, host: u.hostname, displayPath: u.pathname || "/" });
      } catch {
        results.push({ url, host: url, displayPath: "/" });
      }
    }
  }
  return results;
}

export interface KeepLaunchIntent {
  action: "note" | "checklist" | "voice" | "photo" | "sketch" | null;
  shareTitle: string;
  shareText: string;
  shareUrl: string;
  noteId: string;
}

export function parseKeepLaunchIntent(search: string): KeepLaunchIntent {
  const params = new URLSearchParams(String(search ?? "").replace(/^\?/, ""));
  const rawAction = (params.get("action") ?? "").toLowerCase();
  const validActions = ["note", "checklist", "voice", "photo", "sketch"] as const;
  const action = (validActions as readonly string[]).includes(rawAction)
    ? (rawAction as KeepLaunchIntent["action"])
    : null;
  return {
    action,
    shareTitle: params.get("share_title") ?? "",
    shareText: params.get("share_text") ?? "",
    shareUrl: params.get("share_url") ?? "",
    noteId: params.get("note") ?? params.get("noteId") ?? "",
  };
}

export function reorderById<T extends { id: string }>(
  items: T[],
  fromId: string,
  toId: string,
): T[] {
  const arr = [...items];
  const fromIdx = arr.findIndex((x) => x.id === fromId);
  const toIdx = arr.findIndex((x) => x.id === toId);
  if (fromIdx === -1 || toIdx === -1) return arr;
  const [moved] = arr.splice(fromIdx, 1);
  arr.splice(toIdx, 0, moved);
  return arr;
}
