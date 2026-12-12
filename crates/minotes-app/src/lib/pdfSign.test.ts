import { describe, it, expect } from "vitest";
import {
  buildPdfFromJpegPages,
  clampPlacement,
  computeSha256Hex,
  formatSignedFilename,
} from "./pdfSign";

describe("pdfSign (Zero-dep PDF 1.4 Builder & Signature Helpers)", () => {
  it("builds a valid multi-page PDF 1.4 binary with /DCTDecode, xref, and audit /Info", () => {
    const fakeJpeg = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0xff, 0xd9]);
    const pdf = buildPdfFromJpegPages(
      [
        { jpegBytes: fakeJpeg, widthPx: 600, heightPx: 800, widthPt: 612, heightPt: 792 },
        { jpegBytes: fakeJpeg, widthPx: 600, heightPx: 800, widthPt: 612, heightPt: 792 },
      ],
      {
        title: "NDA Agreement",
        author: "Chris Klaus",
        signedAtIso: "2026-12-12T16:00:00Z",
        signedDigestSha256: "abcdef1234567890",
      },
    );
    const text = new TextDecoder("latin1").decode(pdf);
    expect(text.startsWith("%PDF-1.4\n")).toBe(true);
    expect(text).toContain("/Count 2");
    expect(text).toContain("/Filter /DCTDecode");
    expect(text).toContain("/Title (NDA Agreement)");
    expect(text).toContain("SHA256=abcdef1234567890");
    expect(text).toContain("xref\n0 10\n");
    expect(text.trimEnd().endsWith("%%EOF")).toBe(true);
  });

  it("formats signed PDF filenames and clamps signature placement coordinates", async () => {
    expect(formatSignedFilename("/docs/2026/Lease Agreement.pdf")).toBe("Lease Agreement-signed.pdf");
    expect(formatSignedFilename("contract")).toBe("contract-signed.pdf");

    const clamped = clampPlacement({
      id: "s1",
      pageNum: 1,
      kind: "signature",
      xPct: 0.95,
      yPct: -0.2,
      wPct: 0.3,
      hPct: 0.1,
    });
    expect(clamped.xPct).toBeCloseTo(0.7, 4);
    expect(clamped.yPct).toBe(0);

    const hash = await computeSha256Hex(new TextEncoder().encode("minotes-signed-pdf"));
    expect(hash.length).toBeGreaterThanOrEqual(8);
  });
});
