import { describe, expect, it } from "vitest";
import { arrowHeadLength, arrowWidth, STROKE_WIDTHS } from "./whiteboardStroke";
import { boardToSvg } from "./whiteboardSvg";

describe("whiteboard stroke width", () => {
  it("keeps M at the old fixed 2 px and orders S < M < L", () => {
    expect(STROKE_WIDTHS.M).toBe(2);
    expect(STROKE_WIDTHS.S).toBeLessThan(STROKE_WIDTHS.M);
    expect(STROKE_WIDTHS.L).toBeGreaterThan(STROKE_WIDTHS.M);
  });

  it("treats an arrow saved without a width as 2 px", () => {
    expect(arrowWidth({})).toBe(2);
    expect(arrowWidth({ width: 5 })).toBe(5);
    expect(arrowHeadLength(2)).toBe(12);
  });

  it("exports stroke and arrow widths to SVG", () => {
    const style = { background: "#000", ink: (c: string) => c, callout: () => ({ bg: "", text: "", border: "" }) };
    const svg = boardToSvg({
      lines: [{ points: [{ x: 0, y: 0 }, { x: 10, y: 10 }], color: "#fff", width: 5 }],
      arrows: [{ x1: 0, y1: 0, x2: 50, y2: 0, color: "#fff", width: 1 }, { x1: 0, y1: 20, x2: 50, y2: 20, color: "#fff" }],
    }, style);
    expect(svg).toContain('stroke-width="5"');
    expect(svg).toContain('stroke-width="1"');
    expect(svg).toContain('stroke-width="2"');
  });
});
