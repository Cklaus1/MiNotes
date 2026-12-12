// Whiteboard pen / arrow width (toolbar Width: S M L). Kept out of Whiteboard.tsx
// (components-only exports). M is 2 px: every stroke and arrow drawn before the
// width could be chosen was 2 px, so old boards look the same.

export type StrokeSize = "S" | "M" | "L";

export const STROKE_SIZES: readonly StrokeSize[] = ["S", "M", "L"];

export const STROKE_WIDTHS: Record<StrokeSize, number> = { S: 1, M: 2, L: 5 };

/** Width of a stored arrow (arrows saved before widths existed have none: 2 px). */
export function arrowWidth(a: { width?: number }): number {
  return typeof a.width === "number" && a.width > 0 ? a.width : STROKE_WIDTHS.M;
}

/** Arrowhead length for a line width: 12 px at the default 2 px, larger for thicker lines. */
export function arrowHeadLength(width: number): number {
  return 8 + 2 * width;
}
