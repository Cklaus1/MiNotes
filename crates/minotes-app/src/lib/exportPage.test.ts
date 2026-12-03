import { describe, expect, it } from "vitest";
import type { PageTree } from "./api";
import { exportAsHtml } from "./exportPage";

const tree = (blocks: Array<{ content: string; parent_id?: string }>): PageTree =>
  ({
    page: { id: "p", title: "Gaps" },
    blocks: blocks.map((b, i) => ({ id: `b${i}`, page_id: "p", position: i, ...b })),
  } as unknown as PageTree);

const body = (html: string) => html.slice(html.indexOf("<body>"), html.indexOf("<footer"));

describe("page HTML export: empty lines", () => {
  it("a top-level empty line between thoughts is a gap, one per line", () => {
    const html = body(exportAsHtml(tree([{ content: "one" }, { content: "" }, { content: "two" }, { content: " " }, { content: "" }, { content: "three" }])));
    expect(html.match(/class="gap"/g)?.length).toBe(3);
    expect(html.indexOf("one")).toBeLessThan(html.indexOf('class="gap"'));
  });
  it("no gap before the first line, and none for an empty nested line", () => {
    const html = body(exportAsHtml(tree([{ content: "" }, { content: "one" }, { content: "", parent_id: "b1" }, { content: "two" }])));
    expect(html).not.toContain('class="gap"');
  });
});
