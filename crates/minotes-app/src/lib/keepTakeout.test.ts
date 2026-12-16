import { describe, it, expect } from "vitest";
import { mapKeepColor, parseGoogleKeepTakeout } from "./keepTakeout";

/** Builds a minimal valid uncompressed (method=0) ZIP buffer for testing. */
function makeStoredZip(files: Array<{ name: string; data: Uint8Array }>): Uint8Array {
  const enc = new TextEncoder();
  const localParts: Uint8Array[] = [];
  const cdParts: Uint8Array[] = [];
  let offset = 0;

  for (const f of files) {
    const nameBytes = enc.encode(f.name);
    const lh = new Uint8Array(30 + nameBytes.length + f.data.length);
    const lv = new DataView(lh.buffer);
    lv.setUint32(0, 0x04034b50, true);
    lv.setUint16(4, 20, true);
    lv.setUint16(8, 0, true); // stored
    lv.setUint32(18, f.data.length, true);
    lv.setUint32(22, f.data.length, true);
    lv.setUint16(26, nameBytes.length, true);
    lh.set(nameBytes, 30);
    lh.set(f.data, 30 + nameBytes.length);
    localParts.push(lh);

    const cd = new Uint8Array(46 + nameBytes.length);
    const cv = new DataView(cd.buffer);
    cv.setUint32(0, 0x02014b50, true);
    cv.setUint16(4, 20, true);
    cv.setUint16(6, 20, true);
    cv.setUint16(10, 0, true);
    cv.setUint32(20, f.data.length, true);
    cv.setUint32(24, f.data.length, true);
    cv.setUint16(28, nameBytes.length, true);
    cv.setUint32(42, offset, true);
    cd.set(nameBytes, 46);
    cdParts.push(cd);

    offset += lh.length;
  }

  const cdSize = cdParts.reduce((s, p) => s + p.length, 0);
  const eocd = new Uint8Array(22);
  const ev = new DataView(eocd.buffer);
  ev.setUint32(0, 0x06054b50, true);
  ev.setUint16(8, files.length, true);
  ev.setUint16(10, files.length, true);
  ev.setUint32(12, cdSize, true);
  ev.setUint32(16, offset, true);

  const total = offset + cdSize + eocd.length;
  const out = new Uint8Array(total);
  let pos = 0;
  for (const p of [...localParts, ...cdParts, eocd]) {
    out.set(p, pos);
    pos += p.length;
  }
  return out;
}

describe("keepTakeout (Google Keep Takeout .json & .zip importer)", () => {
  it("maps Google Keep colors to MiNotes pastel palette", () => {
    expect(mapKeepColor("YELLOW")).toBe("butter");
    expect(mapKeepColor("GREEN")).toBe("sage");
    expect(mapKeepColor("BLUE")).toBe("sky");
    expect(mapKeepColor("PURPLE")).toBe("lavender");
    expect(mapKeepColor("RED")).toBe("peach");
    expect(mapKeepColor("DEFAULT")).toBe("default");
  });

  it("parses Keep JSON notes with checklists, labels, URLs, pins, and skips trashed notes", async () => {
    const payload = [
      {
        title: "Grocery Run",
        color: "GREEN",
        isPinned: true,
        isArchived: false,
        isTrashed: false,
        listContent: [
          { text: "Milk", isChecked: false },
          { text: "Eggs", isChecked: true },
        ],
        labels: [{ name: "errands" }],
        annotations: [{ url: "https://example.com/list" }],
      },
      {
        title: "Old Trash",
        isTrashed: true,
        textContent: "Delete me",
      },
    ];
    const res = await parseGoogleKeepTakeout(
      new TextEncoder().encode(JSON.stringify(payload)),
      "keep.json",
    );
    expect(res.skipped).toBe(1);
    expect(res.notes).toHaveLength(1);
    expect(res.notes[0].title).toBe("Grocery Run");
    expect(res.notes[0].color).toBe("sage");
    expect(res.notes[0].pinned).toBe(true);
    expect(res.notes[0].blocks).toEqual([
      "- [ ] Milk",
      "- [x] Eggs",
      "https://example.com/list",
      "#errands",
    ]);
  });

  it("extracts Keep notes and image attachments from a Takeout .zip archive", async () => {
    const noteJson = JSON.stringify({
      title: "Receipt",
      color: "YELLOW",
      isPinned: false,
      textContent: "Lunch receipt",
      attachments: [{ filePath: "receipt.png", mimetype: "image/png" }],
    });
    const pngBytes = new Uint8Array([0x89, 0x50, 0x4e, 0x47]);
    const zip = makeStoredZip([
      { name: "Takeout/Keep/Receipt.json", data: new TextEncoder().encode(noteJson) },
      { name: "Takeout/Keep/receipt.png", data: pngBytes },
    ]);
    const res = await parseGoogleKeepTakeout(zip, "takeout.zip");
    expect(res.notes).toHaveLength(1);
    expect(res.notes[0].color).toBe("butter");
    expect(res.notes[0].attachments).toHaveLength(1);
    expect(res.notes[0].attachments[0].name).toBe("receipt.png");
    expect(res.notes[0].attachments[0].bytes[0]).toBe(0x89);
  });
});
