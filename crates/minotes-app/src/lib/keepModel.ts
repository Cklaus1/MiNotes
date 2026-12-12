/**
 * Pure data helpers for MiNotes Google Keep Mode:
 * - Zero-title quick capture (Note & Checklist modes)
 * - Checklist parsing, toggling, uncheck-all, and active/completed splitting
 * - Pinned-first sticky-card sorting and 6 calm pastel card color tints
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
  const cb = CHECKBOX_RE.exec(s);
  if (cb) {
    const nextMark = cb[1].toLowerCase() === "x" ? " " : "x";
    return `- [${nextMark}] ${cb[2].trim()}`;
  }
  const kw = TASK_KW_RE.exec(s);
  if (kw) {
    const nextKw = kw[1] === "DONE" ? "TODO" : "DONE";
    return `${nextKw} ${kw[2].trim()}`;
  }
  return `- [x] ${s.trim()}`;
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
