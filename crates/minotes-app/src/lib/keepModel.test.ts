import { describe, it, expect } from "vitest";
import {
  KEEP_CARD_COLORS,
  buildQuickCaptureBlocks,
  deriveQuickTitle,
  normalizeCardColor,
  parseChecklistBlock,
  sortKeepPages,
  splitChecklistBlocks,
  toggleChecklistContent,
  uncheckChecklistContent,
} from "./keepModel";

describe("keepModel (Google Keep Mode helpers)", () => {
  it("parses, toggles, and unchecks both markdown checkboxes and TODO/DONE tasks", () => {
    expect(parseChecklistBlock("- [ ] Buy milk")).toEqual({
      isChecklist: true,
      checked: false,
      text: "Buy milk",
    });
    expect(parseChecklistBlock("- [x] Pack charger")).toEqual({
      isChecklist: true,
      checked: true,
      text: "Pack charger",
    });
    expect(parseChecklistBlock("DONE Call Alex")).toEqual({
      isChecklist: true,
      checked: true,
      text: "Call Alex",
    });
    expect(parseChecklistBlock("Plain paragraph")).toEqual({
      isChecklist: false,
      checked: false,
      text: "Plain paragraph",
    });

    expect(toggleChecklistContent("- [ ] Buy milk")).toBe("- [x] Buy milk");
    expect(toggleChecklistContent("- [x] Buy milk")).toBe("- [ ] Buy milk");
    expect(toggleChecklistContent("TODO Ship APK")).toBe("DONE Ship APK");
    expect(toggleChecklistContent("DONE Ship APK")).toBe("TODO Ship APK");

    expect(uncheckChecklistContent("- [x] Pack charger")).toBe("- [ ] Pack charger");
    expect(uncheckChecklistContent("DONE Ship APK")).toBe("TODO Ship APK");
  });

  it("splits active, completed, and plain blocks for the Completed(N) drawer", () => {
    const res = splitChecklistBlocks([
      { id: "1", content: "- [ ] Eggs" },
      { id: "2", content: "- [x] Milk" },
      { id: "3", content: "DONE Bread" },
      { id: "4", content: "Grocery store note" },
    ]);
    expect(res.active.map((b) => b.id)).toEqual(["1"]);
    expect(res.completed.map((b) => b.id)).toEqual(["2", "3"]);
    expect(res.plain.map((b) => b.id)).toEqual(["4"]);
  });

  it("derives zero-title quick names and checklist blocks cleanly", () => {
    expect(deriveQuickTitle("- [ ] Weekend Packing\n- [ ] Passport")).toBe("Weekend Packing");
    expect(deriveQuickTitle("   ", new Date(2026, 11, 12, 9, 5))).toBe("Quick Note 2026-12-12 09:05");
    expect(buildQuickCaptureBlocks("Milk\n- [x] Bread\nEggs", "checklist")).toEqual([
      "- [ ] Milk",
      "- [x] Bread",
      "- [ ] Eggs",
    ]);
    expect(buildQuickCaptureBlocks("Line 1\nLine 2", "note")).toEqual(["Line 1", "Line 2"]);
  });

  it("normalizes 6 pastel card colors and separates pinned pages first", () => {
    expect(KEEP_CARD_COLORS).toHaveLength(6);
    expect(normalizeCardColor("sage")).toBe("sage");
    expect(normalizeCardColor("neon-invalid")).toBe("default");

    const { pinned, others } = sortKeepPages(
      [
        { id: "a", updated_at: "2026-12-12T10:00:00Z" },
        { id: "b", updated_at: "2026-12-12T11:00:00Z" },
        { id: "c", updated_at: "2026-12-12T09:00:00Z" },
      ],
      new Set(["c"]),
    );
    expect(pinned.map((p) => p.id)).toEqual(["c"]);
    expect(others.map((p) => p.id)).toEqual(["a", "b"]);
  });
});
