export interface SuiteDoc {
  id: string;
  title: string;
  body: string;
  ocrText?: string;
  pdfText?: string;
  voiceText?: string;
  source?: string;
  updatedAt?: string;
}

export interface SearchHit { doc: SuiteDoc; score: number; matches: string[] }
export interface VaultAnswer { found: boolean; answer: string; citations: SearchHit[] }
export interface MeetingNote { summary: string; decisions: string[]; actionItems: string[]; markdownBlocks: string[] }
export interface Receipt { vendor: string; amountCents: number; date: string | null; raw: string }
export interface LedgerEntry extends Receipt { id?: string; createdAt?: string; expiresAt?: string | null; note?: string }
export interface LedgerSummary { totalCents: number; count: number; expiringSoon: LedgerEntry[] }
export interface ParsedEmail { subject: string; confirmationCodes: string[]; dates: string[]; dollarAmounts: number[] }
export interface PageRevision { id: string; pageId: string; title: string; blocks: string[]; createdAt: string }
export interface RevisionDiff { added: string[]; removed: string[]; changed: number; identical: boolean }

// ── Pillar 1: Universal Search + Ask My Vault ──
const norm = (s: string) => s.toLowerCase().replace(/\s+/g, " ").trim();
const docHay = (d: SuiteDoc) => `${d.title} ${d.body} ${d.ocrText ?? ""} ${d.pdfText ?? ""} ${d.voiceText ?? ""}`;

export function searchVaultDocs(docs: SuiteDoc[], query: string): SearchHit[] {
  const q = norm(query);
  if (!q) return [];
  const terms = q.split(" ").filter(Boolean);
  const out: SearchHit[] = [];
  for (const doc of docs) {
    const hay = norm(docHay(doc));
    const title = norm(doc.title);
    let score = 0;
    const matches: string[] = [];
    for (const t of terms) {
      if (!hay.includes(t)) continue;
      if (title.includes(t)) score += 6;
      if (norm(doc.body).includes(t)) score += 4;
      if (doc.ocrText && norm(doc.ocrText).includes(t)) score += 3;
      if (doc.pdfText && norm(doc.pdfText).includes(t)) score += 3;
      if (doc.voiceText && norm(doc.voiceText).includes(t)) score += 2;
      score += 1;
      if (!matches.includes(t)) matches.push(t);
    }
    if (score > 0) out.push({ doc, score, matches });
  }
  return out.sort((a, b) => b.score - a.score);
}

export function synthesizeVaultAnswer(question: string, docs: SuiteDoc[]): VaultAnswer {
  const hits = searchVaultDocs(docs, question).slice(0, 5);
  if (hits.length === 0) return { found: false, answer: "No documents mention that yet.", citations: [] };
  const parts = hits.slice(0, 3).map((h, i) => `${i + 1}. “${h.doc.title}”: ${h.doc.body.split(/(?<=[.!?])\s/).find(s => norm(s).includes(norm(question))) ?? h.doc.body.slice(0, 160)}`);
  return { found: true, answer: parts.join(" "), citations: hits };
}

// ── Pillar 2: 1-Click Meeting Mode ──
export function extractMeetingNote(title: string, transcript: string, bullets: string[] = []): MeetingNote {
  const lines = transcript.split("\n").map(l => l.trim()).filter(Boolean);
  const decisions: string[] = [];
  const actionItems: string[] = [];
  for (const line of lines) {
    const lower = line.toLowerCase();
    if (/^(decided|decision):/i.test(line) || lower.includes("we decided") || lower.includes("agreed")) decisions.push(line);
    if (/^(action|todo):/i.test(line) || /^(assign|assigning):/i.test(line)) actionItems.push(line);
  }
  const summaryLines = bullets.length ? bullets : lines.slice(0, 3);
  const markdownBlocks = [
    `# ${title}`,
    "",
    "## Summary",
    ...summaryLines.map(b => `- ${b}`),
    "",
    "## Decisions",
    ...(decisions.length ? decisions.map(d => `- ${d}`) : ["- None recorded"]),
    "",
    "## Action items",
    ...(actionItems.length ? actionItems.map(a => `- [ ] ${a}`) : ["- None recorded"]),
  ];
  return { summary: summaryLines.join(" "), decisions, actionItems, markdownBlocks };
}

// ── Pillar 3: Smart Receipts & Structured Ledger ──
const LEDGER_KEY = "minotes-vault-suite-ledger.v1";
const EXPIRY_DAYS = 30;

export function parseReceiptText(text: string): Receipt | null {
  const raw = text.trim();
  if (!raw) return null;
  const dateMatch = raw.match(/(\d{4})[-/](\d{1,2})[-/](\d{1,2})|(\d{1,2})[-/](\d{1,2})[-/](\d{2,4})/);
  let date: string | null = null;
  if (dateMatch) {
    const y = dateMatch[1] || (dateMatch[6] && dateMatch[6]!.length === 2 ? `20${dateMatch[6]}` : dateMatch[6]);
    const m = dateMatch[2] || dateMatch[5];
    const d = dateMatch[3] || dateMatch[4];
    date = `${y}-${m!.padStart(2, "0")}-${d!.padStart(2, "0")}`;
  }
  const amountMatch = raw.match(/(?:total|amount|balance due)\D{0,20}[$€£]\s*([\d,]+\.\d{2})|\$([\d,]+\.\d{2})/i);
  const amount = amountMatch ? amountMatch[1] || amountMatch[2] || "" : "";
  const amountCents = Math.round(parseFloat(amount.replace(/,/g, "")) * 100) || 0;
  const firstLine = raw.split("\n").find(l => l.trim()) ?? "";
  const vendor = firstLine.replace(/\d/g, "").replace(/[^a-zA-Z0-9 &.'-]/g, "").trim().slice(0, 60) || "Unknown vendor";
  return { vendor, amountCents, date, raw };
}

export function summarizeLedger(entries: LedgerEntry[], now = new Date()): LedgerSummary {
  const totalCents = entries.reduce((n, e) => n + e.amountCents, 0);
  const soon = new Date(now.getTime() + EXPIRY_DAYS * 86400000);
  const expiringSoon = entries.filter(e => e.expiresAt && new Date(e.expiresAt) <= soon);
  return { totalCents, count: entries.length, expiringSoon };
}

export function ledgerToCsv(entries: LedgerEntry[]): string {
  const esc = (v: string | number | null | undefined) => `"${String(v ?? "").replace(/"/g, '""')}"`;
  const rows = [["vendor", "amountCents", "date", "expiresAt", "note"].join(",")];
  for (const e of entries) rows.push([esc(e.vendor), esc(e.amountCents), esc(e.date), esc(e.expiresAt), esc(e.note)].join(","));
  return rows.join("\n");
}

export function loadLedger(): LedgerEntry[] {
  try {
    const raw = localStorage.getItem(LEDGER_KEY);
    const parsed = raw ? JSON.parse(raw) : [];
    return Array.isArray(parsed) ? parsed : [];
  } catch { return []; }
}

export function saveLedger(entries: LedgerEntry[]): void {
  try { localStorage.setItem(LEDGER_KEY, JSON.stringify(entries)); } catch { /* storage unavailable */ }
}

// ── Pillar 4: Web Clipper & Email Inbox ──
export function htmlToCleanMarkdown(html: string): string {
  let text = html;
  text = text.replace(/<script[\s\S]*?<\/script>/gi, "").replace(/<style[\s\S]*?<\/style>/gi, "").replace(/<!--[\s\S]*?-->/g, "");
  text = text.replace(/<h([1-6])[^>]*>([\s\S]*?)<\/h\1>/gi, (_, n: string, inner: string) => `${"#".repeat(Number(n))} ${inner.replace(/<[^>]+>/g, "").trim()}\n\n`);
  text = text.replace(/<li[^>]*>([\s\S]*?)<\/li>/gi, (_, inner: string) => `- ${inner.replace(/<[^>]+>/g, "").trim()}\n`);
  text = text.replace(/<a[^>]*href="([^"]*)"[^>]*>([\s\S]*?)<\/a>/gi, (_, href: string, inner: string) => `[${inner.replace(/<[^>]+>/g, "").trim()}](${href})`);
  text = text.replace(/<img[^>]*alt="([^"]*)"[^>]*src="([^"]*)"[^>]*>/gi, (_, alt: string, src: string) => `![${alt}](${src})`);
  text = text.replace(/<(p|div|br)[^>]*>/gi, "\n").replace(/<\/(p|div)>/gi, "\n");
  text = text.replace(/<[^>]+>/g, "");
  text = text.replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">");
  return text.replace(/[ \t]+/g, " ").replace(/\n{3,}/g, "\n\n").trim();
}

export function buildClipperBookmarklet(targetUrl: string): string {
  const dest = JSON.stringify(targetUrl);
  return `javascript:(function(){var p={url:location.href,title:document.title,markdown:(document.body.innerText||"").slice(0,8000)};fetch(${dest},{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(p)}).catch(function(){});})();`;
}

export function parseEmailInbox(raw: string): ParsedEmail {
  const subject = raw.match(/^subject:\s*(.+)$/im)?.[1]?.trim() ?? "";
  const confirmationCodes = [...raw.matchAll(/(?:code|otp|confirmation|verification)[^\d]{0,10}(\d{4,8})/gi)].map(m => m[1]!);
  const dates = [...new Set([...raw.matchAll(/\d{4}[-/]\d{1,2}[-/]\d{1,2}/g)].map(m => m[0]))];
  const dollarAmounts = [...raw.matchAll(/\$([\d,]+\.\d{2})/g)].map(m => parseFloat(m[1]!.replace(/,/g, "")));
  return { subject, confirmationCodes, dates, dollarAmounts };
}

// ── Pillar 5: Per-Note Version History ──
const HISTORY_MAX = 20;
const historyKey = (pageId: string) => `minotes-vault-suite-history.${pageId}`;

export function savePageRevision(pageId: string, title: string, blocks: string[]): PageRevision {
  const revision: PageRevision = {
    id: `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`,
    pageId, title, blocks, createdAt: new Date().toISOString(),
  };
  try {
    const all = listPageRevisions(pageId);
    const next = [revision, ...all].slice(0, HISTORY_MAX);
    localStorage.setItem(historyKey(pageId), JSON.stringify(next));
  } catch { /* storage unavailable */ }
  return revision;
}

export function listPageRevisions(pageId: string): PageRevision[] {
  try {
    const raw = localStorage.getItem(historyKey(pageId));
    const parsed = raw ? JSON.parse(raw) : [];
    return Array.isArray(parsed) ? parsed : [];
  } catch { return []; }
}

export function summarizeRevisionDiff(prev: PageRevision, next: PageRevision): RevisionDiff {
  const a = new Set(prev.blocks), b = new Set(next.blocks);
  const added = next.blocks.filter(x => !a.has(x));
  const removed = prev.blocks.filter(x => !b.has(x));
  return { added, removed, changed: added.length + removed.length, identical: prev.title === next.title && prev.blocks.join("\u0001") === next.blocks.join("\u0001") };
}

// ── Pillar 6: Clean Styled Export (.docx + Print HTML) ──
export function buildStyledPrintHtml(title: string, blocks: string[]): string {
  const esc = (s: string) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  const body = blocks.map(b => b.startsWith("# ") ? `<h1>${esc(b.slice(2))}</h1>`
    : b.startsWith("- ") ? `<li>${esc(b.slice(2))}</li>`
    : b.trim() ? `<p>${esc(b)}</p>` : "").join("\n");
  return `<!doctype html><html><head><meta charset="utf-8"><title>${esc(title)}</title>
<style>body{font:14px/1.5 Georgia,serif;max-width:42em;margin:2em auto;color:#1c1c1e}h1{font-size:22px}@media print{body{margin:1in}}</style>
</head><body><h1>${esc(title)}</h1>\n${body}</body></html>`;
}

// Minimal ZIP writer (stored, no compression) for a real .docx.
function crc32(bytes: Uint8Array): number {
  let c = 0xffffffff;
  for (let i = 0; i < bytes.length; i++) {
    c ^= bytes[i]!;
    for (let k = 0; k < 8; k++) c = (c >>> 1) ^ (0xedb88320 & -(c & 1));
  }
  return (c ^ 0xffffffff) >>> 0;
}

function storedZip(files: Array<{ name: string; data: Uint8Array }>): Uint8Array {
  const enc = new TextEncoder();
  const chunks: Uint8Array[] = [];
  const central: Uint8Array[] = [];
  let offset = 0;
  for (const f of files) {
    const name = enc.encode(f.name);
    const crc = crc32(f.data);
    const local = new Uint8Array(30 + name.length);
    const lv = new DataView(local.buffer);
    lv.setUint32(0, 0x04034b50, true);
    lv.setUint16(4, 20, true);
    lv.setUint16(6, 0, true);
    lv.setUint16(8, 0, true);
    lv.setUint32(14, crc, true);
    lv.setUint32(18, f.data.length, true);
    lv.setUint32(22, f.data.length, true);
    lv.setUint16(26, name.length, true);
    lv.setUint16(28, 0, true);
    local.set(name, 30);
    chunks.push(local, f.data);
    const cen = new Uint8Array(46 + name.length);
    const cv = new DataView(cen.buffer);
    cv.setUint32(0, 0x02014b50, true);
    cv.setUint16(4, 20, true);
    cv.setUint16(6, 20, true);
    cv.setUint16(8, 0, true);
    cv.setUint16(10, 0, true);
    cv.setUint32(16, crc, true);
    cv.setUint32(20, f.data.length, true);
    cv.setUint32(24, f.data.length, true);
    cv.setUint16(28, name.length, true);
    cv.setUint16(30, 0, true);
    cv.setUint16(32, 0, true);
    cv.setUint32(42, offset, true);
    cen.set(name, 46);
    central.push(cen);
    offset += local.length + f.data.length;
  }
  const centralSize = central.reduce((n, c) => n + c.length, 0);
  const total = offset + centralSize + 22;
  const end = new Uint8Array(22);
  const ev = new DataView(end.buffer);
  ev.setUint32(0, 0x06054b50, true);
  ev.setUint16(4, 0, true);
  ev.setUint16(6, 0, true);
  ev.setUint16(8, files.length, true);
  ev.setUint16(10, files.length, true);
  ev.setUint32(12, centralSize, true);
  ev.setUint32(16, offset, true);
  ev.setUint16(20, 0, true);
  const parts: Uint8Array[] = [];
  for (const c of chunks) parts.push(c);
  for (const c of central) parts.push(c);
  parts.push(end);
  const out = new Uint8Array(total);
  let p = 0;
  for (const part of parts) { out.set(part, p); p += part.length; }
  return out;
}

export function buildDocxFromPage(title: string, blocks: string[]): Uint8Array {
  const xmlEsc = (s: string) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
  const paras = [`<w:p><w:pPr><w:pStyle w:val="Title"/></w:pPr><w:r><w:t>${xmlEsc(title)}</w:t></w:r></w:p>`];
  for (const b of blocks) {
    if (!b.trim()) continue;
    const style = b.startsWith("# ") ? "Heading1" : b.startsWith("- ") ? "ListParagraph" : "";
    const text = b.startsWith("# ") ? b.slice(2) : b.startsWith("- ") ? b.slice(2) : b;
    paras.push(`<w:p>${style ? `<w:pPr><w:pStyle w:val="${style}"/></w:pPr>` : ""}<w:r><w:t xml:space="preserve">${xmlEsc(text)}</w:t></w:r></w:p>`);
  }
  const document = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>${paras.join("")}</w:body></w:document>`;
  const contentTypes = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>`;
  const rels = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>`;
  const docRels = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"/>`;
  const enc = new TextEncoder();
  return storedZip([
    { name: "[Content_Types].xml", data: enc.encode(contentTypes) },
    { name: "_rels/.rels", data: enc.encode(rels) },
    { name: "word/_rels/document.xml.rels", data: enc.encode(docRels) },
    { name: "word/document.xml", data: enc.encode(document) },
  ]);
}
