import { describe, it, expect } from "vitest";
import {
  KEEP_CARD_COLORS,
  KEEP_CARD_THEMES,
  buildQuickCaptureBlocks,
  computeReminderPreset,
  deriveQuickTitle,
  extractAudioSrc,
  extractHashtags,
  extractImageSrc,
  extractUrls,
  extractWhiteboardId,
  formatReminderLabel,
  getChecklistIndent,
  indentChecklistContent,
  matchesKeepFilter,
  normalizeCardColor,
  normalizeCardTheme,
  outdentChecklistContent,
  parseChecklistBlock,
  parseKeepLaunchIntent,
  reorderById,
  sortKeepPages,
  splitChecklistBlocks,
  toggleBlocksCheckboxes,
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

  it("extracts image, audio, whiteboard, and #hashtag signals and evaluates filter chips", () => {
    const hash = "a".repeat(64);
    expect(extractImageSrc(`![receipt](attachment:${hash}/receipt.png)`)).toBe(
      `attachment:${hash}/receipt.png`,
    );
    expect(extractAudioSrc(`[voice](attachment:${hash}/voice.webm)`)).toBe(
      `attachment:${hash}/voice.webm`,
    );
    expect(extractWhiteboardId("{{whiteboard:wb_123}}")).toBe("wb_123");
    expect(
      extractHashtags([
        { content: "Lunch receipt #Work #Expenses" },
        { content: "Follow up #work" },
      ]),
    ).toEqual(["expenses", "work"]);

    const sig = {
      pinned: true,
      hasChecklist: false,
      hasImage: true,
      hasAudio: false,
      hasSketch: true,
      hasReminder: true,
      tags: ["expenses", "work"],
    };
    expect(matchesKeepFilter("all", sig)).toBe(true);
    expect(matchesKeepFilter("images", sig)).toBe(true);
    expect(matchesKeepFilter("checklists", sig)).toBe(false);
    expect(matchesKeepFilter("tag:expenses", sig)).toBe(true);
    expect(matchesKeepFilter("tag:personal", sig)).toBe(false);
  });

  it("computes Keep reminder presets and human labels deterministically", () => {
    const morning = new Date(2026, 11, 12, 10, 15); // Sat Dec 12 2026 10:15
    expect(computeReminderPreset("later_today", morning)).toBe("2026-12-12T18:00");
    expect(computeReminderPreset("tomorrow_morning", morning)).toBe("2026-12-13T08:00");
    expect(computeReminderPreset("next_week", morning)).toBe("2026-12-14T08:00"); // Next Monday

    const evening = new Date(2026, 11, 12, 19, 0);
    expect(computeReminderPreset("later_today", evening)).toBe("2026-12-13T08:00");

    expect(formatReminderLabel("2026-12-12T18:00", morning)).toContain("Today");
    expect(formatReminderLabel("2026-12-13T08:00", morning)).toContain("Tomorrow");
  });

  it("supports Wave 3 themes, sub-checkbox indent, show/hide checkboxes, URL previews, reorder, and launch intents", () => {
    expect(KEEP_CARD_THEMES).toContain("groceries");
    expect(normalizeCardTheme("TRAVEL")).toBe("travel");
    expect(normalizeCardTheme("unknown")).toBe("none");

    const indented = indentChecklistContent("- [ ] Passport");
    expect(getChecklistIndent(indented)).toBe(1);
    expect(toggleChecklistContent(indented)).toBe("  - [x] Passport");
    expect(outdentChecklistContent(indented)).toBe("- [ ] Passport");

    const toChk = toggleBlocksCheckboxes([{ id: "1", content: "Milk" }, { id: "2", content: "Eggs" }]);
    expect(toChk.mode).toBe("checklist");
    expect(toChk.blocks.map((b) => b.content)).toEqual(["- [ ] Milk", "- [ ] Eggs"]);
    const toPlain = toggleBlocksCheckboxes(toChk.blocks);
    expect(toPlain.mode).toBe("plain");
    expect(toPlain.blocks.map((b) => b.content)).toEqual(["Milk", "Eggs"]);

    const urls = extractUrls([{ content: "See https://github.com/Cklaus1/MiNotes for details." }]);
    expect(urls).toHaveLength(1);
    expect(urls[0].host).toBe("github.com");

    const intent = parseKeepLaunchIntent("?action=checklist&share_title=Trip&share_text=Book%20flight&share_url=https://example.com");
    expect(intent).toEqual({
      action: "checklist",
      shareTitle: "Trip",
      shareText: "Book flight",
      shareUrl: "https://example.com",
      noteId: "",
    });
    expect(parseKeepLaunchIntent("?note=abc123").noteId).toBe("abc123");
    expect(parseKeepLaunchIntent("?noteId=xyz789").noteId).toBe("xyz789");

    expect(reorderById([{ id: "a" }, { id: "b" }, { id: "c" }], "c", "a").map((x) => x.id)).toEqual([
      "c",
      "a",
      "b",
    ]);
  });
});
