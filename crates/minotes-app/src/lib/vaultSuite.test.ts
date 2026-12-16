import { describe, it, expect } from "vitest";
import { searchVaultDocs, synthesizeVaultAnswer, extractMeetingNote, parseReceiptText, summarizeLedger, ledgerToCsv, loadLedger, saveLedger, htmlToCleanMarkdown, parseEmailInbox, buildClipperBookmarklet, savePageRevision, listPageRevisions, summarizeRevisionDiff, buildStyledPrintHtml, buildDocxFromPage } from "./vaultSuite";
describe("Pillar 1 search + ask", () => {
  const docs = [{ id: "1", title: "Tax notes", body: "W-9 filing deadline", ocrText: "signature", pdfText: "1099 form", voiceText: "" }];
  it("scores title over body", () => expect(searchVaultDocs(docs, "tax")[0]!.score).toBeGreaterThan(searchVaultDocs(docs, "deadline")[0]!.score));
  it("finds OCR/PDF/voice", () => expect(searchVaultDocs(docs, "1099")[0]).toBeTruthy());
  it("answers with citations", () => { const a = synthesizeVaultAnswer("deadline", docs); expect(a.found && a.citations.length > 0); });
});
describe("Pillar 2 meeting", () => {
  const m = extractMeetingNote("Sync", "decided: use git\naction: Alice sends invite\nwe decided to ship Friday", ["Kickoff"]);
  it("extracts decisions/actions", () => { expect(m.decisions.length).toBeGreaterThanOrEqual(2); expect(m.actionItems.length).toBe(1); });
  it("markdown blocks", () => expect(m.markdownBlocks.join("\n")).toContain("## Action items"));
});
describe("Pillar 3 ledger", () => {
  it("parses receipt", () => { const r = parseReceiptText("Acme Store\n2024-03-01\nTotal $12.34"); expect(r?.amountCents).toBe(1234); expect(r?.date).toBe("2024-03-01"); });
  it("summarizes + csv", () => { const e = [{ vendor: "A", amountCents: 100, date: null, raw: "" }, { vendor: "B", amountCents: 250, date: null, raw: "" }]; expect(summarizeLedger(e).totalCents).toBe(350); expect(ledgerToCsv(e)).toContain("A"); });
  it("persists", () => { saveLedger([{ vendor: "X", amountCents: 1, date: null, raw: "" }]); expect(loadLedger()[0]?.vendor).toBe("X"); });
});
describe("Pillar 4 clipper + email", () => {
  it("clean markdown", () => expect(htmlToCleanMarkdown("<h1>Hi</h1><p>Text</p><script>x</script>")).toContain("# Hi"));
  it("bookmarklet", () => {
    const bm = buildClipperBookmarklet("https://a.b/clip");
    expect(bm).toMatch(/^javascript:/);
    expect(bm).toContain("POST");
    expect(bm).toContain("https://a.b/clip");
  });
  it("parses email", () => { const e = parseEmailInbox("Subject: OTP\nYour code is 123456\nDate 2024-01-02\nPaid $9.99"); expect(e.subject).toBe("OTP"); expect(e.confirmationCodes).toContain("123456"); expect(e.dollarAmounts).toContain(9.99); });
});
describe("Pillar 5 history", () => {
  it("ring + diff", () => { const a = savePageRevision("p1", "T", ["x"]); const b = savePageRevision("p1", "T", ["y"]); const list = listPageRevisions("p1"); expect(list.length).toBeGreaterThanOrEqual(1); expect(summarizeRevisionDiff(a, b).changed).toBe(2); });
});
describe("Pillar 6 export", () => {
  it("print html", () => expect(buildStyledPrintHtml("T", ["# H", "- b"])).toContain("<h1>T</h1>"));
  it("docx is a valid ZIP with word/document.xml and valid EOCD", () => {
    const bytes = buildDocxFromPage("Report", ["# Title", "body text"]);
    expect(bytes[0]).toBe(0x50); expect(bytes[1]).toBe(0x4b); expect(bytes[2]).toBe(0x03); expect(bytes[3]).toBe(0x04);
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const eocd = bytes.length - 22;
    expect(view.getUint32(eocd, true)).toBe(0x06054b50);
    expect(view.getUint16(eocd + 8, true)).toBe(4);
    expect(view.getUint16(eocd + 10, true)).toBe(4);
    const text = new TextDecoder().decode(bytes);
    expect(text).toContain("word/document.xml");
    expect(text).toContain("Report");
  });
});
