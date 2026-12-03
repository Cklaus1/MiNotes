/**
 * A view that owns Ctrl+Z / Ctrl+Shift+Z / Ctrl+Y while it is open. The mind map
 * sets "mindmap": there, undo and redo touch only changes made in the map
 * (`UndoAction.origin`), never an outline edit made before it was opened. The
 * app-wide undo (App) and redo (PageView) shortcuts stand down while a scope is set.
 */
export type UndoScope = "mindmap";

let scope: UndoScope | null = null;

export function setUndoScope(s: UndoScope | null): void {
  scope = s;
}

export function undoScope(): UndoScope | null {
  return scope;
}
