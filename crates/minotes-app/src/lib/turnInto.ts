/**
 * "Turn into" for selected blocks (block selection bar, block menu): change what
 * kind of item each block is.
 *
 *  - task      `TODO text` (the TODO / DOING / DONE pill; on the kanban and in the
 *              Tasks view). A ticked checkbox becomes DONE.
 *  - checkbox  `- [ ] text` (a plain ☐ checklist item). DONE becomes ticked.
 *  - numbered  the block shows 1. 2. 3. instead of its bullet: the block property
 *              `logseq.order-list-type:: number` (Logseq's own key, so notes
 *              imported from Logseq number the same). Numbers are counted when the
 *              page is drawn, so they follow every move.
 *  - plain     a plain bullet: no task marker, no checkbox, no numbering.
 *
 * Only a block's first line carries the marker (as everywhere else for tasks).
 * Pure functions; PageView applies the result and makes it one undo step.
 */

export type TurnIntoKind = "task" | "checkbox" | "numbered" | "plain";

/** The choices, in block-menu / selection-bar order. */
export const TURN_INTO: ReadonlyArray<{ kind: TurnIntoKind; label: string; hint: string }> = [
  { kind: "task", label: "Task", hint: "TODO / DOING / DONE" },
  { kind: "checkbox", label: "Checkbox", hint: "a box to tick" },
  { kind: "numbered", label: "Numbered", hint: "1. 2. 3." },
  { kind: "plain", label: "Plain bullet", hint: "no marker" },
];

/** Block property that numbers a block (Logseq's key). */
export const LIST_TYPE_KEY = "logseq.order-list-type";
export const LIST_TYPE_NUMBER = "number";

const MARKER_RE = /^(\s*)(TODO|DOING|DONE)(?: |$)/;
const CHECKBOX_RE = /^(\s*)[-*+]\s+\\?\[([ xX]?)\\?\](?:\s+|$)/;

type FirstLine = { kind: "marker"; state: "TODO" | "DOING" | "DONE"; indent: string; text: string }
  | { kind: "checkbox"; checked: boolean; indent: string; text: string }
  | { kind: "none"; indent: string; text: string };

function parseFirst(line: string): FirstLine {
  const m = line.match(MARKER_RE);
  if (m) return { kind: "marker", state: m[2] as "TODO" | "DOING" | "DONE", indent: m[1], text: line.slice(m[0].length) };
  const c = line.match(CHECKBOX_RE);
  if (c) return { kind: "checkbox", checked: c[2] === "x" || c[2] === "X", indent: c[1], text: line.slice(c[0].length) };
  const indent = line.slice(0, line.length - line.trimStart().length);
  return { kind: "none", indent, text: line.slice(indent.length) };
}

function withFirst(content: string, first: string): string {
  const nl = content.indexOf("\n");
  return nl === -1 ? first : first + content.slice(nl);
}

/** `content` turned into `kind` (numbered keeps the text: it is a property). */
export function turnIntoContent(content: string, kind: TurnIntoKind): string {
  if (kind === "numbered") return content;
  const nl = content.indexOf("\n");
  const first = parseFirst(nl === -1 ? content : content.slice(0, nl));
  let line: string;
  if (kind === "task") {
    if (first.kind === "marker") return content;
    const state = first.kind === "checkbox" && first.checked ? "DONE" : "TODO";
    line = `${first.indent}${state} ${first.text}`;
  } else if (kind === "checkbox") {
    if (first.kind === "checkbox") return content;
    const box = first.kind === "marker" && first.state === "DONE" ? "[x]" : "[ ]";
    line = `${first.indent}- ${box} ${first.text}`;
  } else {
    if (first.kind === "none") return content;
    line = first.indent + first.text;
  }
  // Stored markdown never ends a line in a space ("TODO " alone stays a task).
  return withFirst(content, kind === "plain" ? line : line.replace(/\s+$/, kind === "task" ? " " : ""));
}

/** Ctrl+Enter on a selection: the state every selected block moves to, from the first one's. */
export function nextTaskState(content: string): "TODO" | "DOING" | "DONE" | null {
  const first = parseFirst(content.split("\n", 1)[0] ?? "");
  const state = first.kind === "marker" ? first.state : first.kind === "checkbox" ? (first.checked ? "DONE" : "TODO") : null;
  return state === null ? "TODO" : state === "TODO" ? "DOING" : state === "DOING" ? "DONE" : null;
}

/** `content` set to a task state (null: no longer a task, a plain bullet). */
export function withTaskState(content: string, state: "TODO" | "DOING" | "DONE" | null): string {
  if (state === null) return turnIntoContent(content, "plain");
  const nl = content.indexOf("\n");
  const first = parseFirst(nl === -1 ? content : content.slice(0, nl));
  return withFirst(content, `${first.indent}${state} ${first.text}`);
}

/**
 * The number each numbered block shows: blocks are in outline order; a numbered
 * block counts on from the numbered sibling just before it (same parent), and a
 * block that isn't numbered starts the count again.
 */
export function listNumbers(
  blocks: ReadonlyArray<{ id: string; parent_id?: string | null }>,
  numbered: ReadonlySet<string>,
): Map<string, number> {
  const out = new Map<string, number>();
  if (numbered.size === 0) return out;
  const lastBySibling = new Map<string, number>();
  for (const b of blocks) {
    const parent = b.parent_id ?? "";
    if (numbered.has(b.id)) {
      const n = (lastBySibling.get(parent) ?? 0) + 1;
      out.set(b.id, n);
      lastBySibling.set(parent, n);
    } else {
      lastBySibling.set(parent, 0);
    }
  }
  return out;
}
