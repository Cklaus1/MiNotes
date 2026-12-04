import { describe, expect, it } from "vitest";
import { isCardBlock, isEmptyContent } from "./cardBlocks";

describe("card blocks", () => {
  it("recognises whiteboard and link-preview blocks", () => {
    expect(isCardBlock("{{whiteboard:wb-abc123}}")).toBe(true);
    expect(isCardBlock("{{link-preview:https://example.com/a}}")).toBe(true);
  });

  it("does not treat text that mentions them as a card", () => {
    expect(isCardBlock("see {{whiteboard:wb-abc123}}")).toBe(false);
    expect(isCardBlock("{{whiteboard:wb-abc123}} notes")).toBe(false);
    expect(isCardBlock("")).toBe(false);
  });

  it("only calls a block empty when it has no text at all", () => {
    expect(isEmptyContent("")).toBe(true);
    expect(isEmptyContent("  \n ")).toBe(true);
    expect(isEmptyContent("TODO")).toBe(false);
    expect(isEmptyContent("- [ ]")).toBe(false);
  });
});
