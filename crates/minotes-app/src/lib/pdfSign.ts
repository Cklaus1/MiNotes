/**
 * Pure zero-dependency PDF 1.4 builder & flattened document signature helpers.
 * - Builds valid multi-page ISO 32000-1 PDFs from JPEG page streams (/DCTDecode)
 *   with exact byte-accurate xref tables and /Info tamper-evident audit metadata.
 * - Stores saved Signature / Initials dataURLs locally and models drag-to-place
 *   overlays (signature, initials, date, text, checkmark) on any PDF page.
 */

export interface PdfJpegPage {
  jpegBytes: Uint8Array;
  widthPx: number;
  heightPx: number;
  widthPt?: number;
  heightPt?: number;
}

export interface PdfAuditMetadata {
  title?: string;
  author?: string;
  subject?: string;
  signedAtIso?: string;
  signedDigestSha256?: string;
}

export type PdfStampKind = "signature" | "initials" | "date" | "text" | "check";

export interface PdfPlacement {
  id: string;
  pageNum: number;
  kind: PdfStampKind;
  /** Normalized 0..1 coordinates relative to rendered page dimensions. */
  xPct: number;
  yPct: number;
  wPct: number;
  hPct: number;
  text?: string;
  dataUrl?: string;
}

export interface SavedSignatures {
  signerName: string;
  signatureDataUrl: string;
  initialsDataUrl: string;
}

const SIG_STORAGE_KEY = "minotes-saved-signatures-v1";

export function loadSavedSignatures(): SavedSignatures {
  try {
    const raw = localStorage.getItem(SIG_STORAGE_KEY);
    if (!raw) return { signerName: "", signatureDataUrl: "", initialsDataUrl: "" };
    const parsed = JSON.parse(raw) as Partial<SavedSignatures>;
    return {
      signerName: String(parsed.signerName ?? ""),
      signatureDataUrl: String(parsed.signatureDataUrl ?? ""),
      initialsDataUrl: String(parsed.initialsDataUrl ?? ""),
    };
  } catch {
    return { signerName: "", signatureDataUrl: "", initialsDataUrl: "" };
  }
}

export function saveSavedSignatures(next: SavedSignatures): void {
  try {
    localStorage.setItem(SIG_STORAGE_KEY, JSON.stringify(next));
  } catch { /* storage unavailable */ }
}

export function formatSignedFilename(originalPath: string): string {
  const base = String(originalPath || "document.pdf")
    .replace(/\\/g, "/")
    .split("/")
    .pop() || "document.pdf";
  const stem = base.replace(/\.pdf$/i, "").replace(/[^A-Za-z0-9._ -]+/g, "_").trim() || "document";
  return `${stem}-signed.pdf`;
}

export function clampPlacement(p: PdfPlacement): PdfPlacement {
  const wPct = Math.max(0.05, Math.min(0.85, p.wPct));
  const hPct = Math.max(0.03, Math.min(0.5, p.hPct));
  const xPct = Math.max(0, Math.min(1 - wPct, p.xPct));
  const yPct = Math.max(0, Math.min(1 - hPct, p.yPct));
  return { ...p, xPct, yPct, wPct, hPct };
}

export async function computeSha256Hex(bytes: Uint8Array): Promise<string> {
  if (typeof crypto !== "undefined" && crypto.subtle) {
    const copy = new Uint8Array(bytes.byteLength);
    copy.set(bytes);
    const digest = await crypto.subtle.digest("SHA-256", copy);
    return Array.from(new Uint8Array(digest))
      .map((b) => b.toString(16).padStart(2, "0"))
      .join("");
  }
  // Deterministic fallback hash when Web Crypto is absent in non-secure context
  let h = 2166136261;
  for (let i = 0; i < bytes.length; i++) {
    h ^= bytes[i];
    h = Math.imul(h, 16777619);
  }
  return (h >>> 0).toString(16).padStart(8, "0");
}

function pdfEscape(str: string): string {
  return String(str || "")
    .replace(/\\/g, "\\\\")
    .replace(/\(/g, "\\(")
    .replace(/\)/g, "\\)")
    .replace(/[^\x20-\x7e]/g, " ");
}

function concatBytes(chunks: Uint8Array[]): Uint8Array {
  const total = chunks.reduce((s, c) => s + c.byteLength, 0);
  const out = new Uint8Array(total);
  let off = 0;
  for (const c of chunks) {
    out.set(c, off);
    off += c.byteLength;
  }
  return out;
}

/**
 * Assemble a flattened ISO 32000-1 PDF 1.4 binary from one or more JPEG page images.
 * Every signature/stamp baked onto the page canvas becomes permanently flattened.
 */
export function buildPdfFromJpegPages(
  pages: PdfJpegPage[],
  meta: PdfAuditMetadata = {},
): Uint8Array {
  if (!pages.length) {
    throw new Error("At least one PDF page is required");
  }
  const enc = new TextEncoder();
  const chunks: Uint8Array[] = [];
  const offsets: number[] = [0]; // obj 0 free entry
  let cursor = 0;

  const pushBytes = (b: Uint8Array) => {
    chunks.push(b);
    cursor += b.byteLength;
  };
  const pushStr = (s: string) => pushBytes(enc.encode(s));

  pushStr("%PDF-1.4\n%\xff\xff\xff\xff\n");

  // Object numbering:
  // 1: Catalog, 2: Pages, 3: Info
  // For each page i (0..N-1):
  //   imgObj     = 4 + i * 3
  //   contentObj = 5 + i * 3
  //   pageObj    = 6 + i * 3
  const pageObjIds = pages.map((_, i) => 6 + i * 3);

  // Obj 1: Catalog
  offsets[1] = cursor;
  pushStr("1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n");

  // Obj 2: Pages
  offsets[2] = cursor;
  pushStr(
    `2 0 obj\n<< /Type /Pages /Kids [${pageObjIds.map((id) => `${id} 0 R`).join(" ")}] /Count ${pages.length} >>\nendobj\n`,
  );

  // Obj 3: Info (audit metadata)
  offsets[3] = cursor;
  const subjectParts = [
    meta.subject || "Flattened Signed PDF (MiNotes)",
    meta.signedAtIso ? `SignedAt=${meta.signedAtIso}` : "",
    meta.signedDigestSha256 ? `SHA256=${meta.signedDigestSha256}` : "",
  ].filter(Boolean);
  pushStr(
    `3 0 obj\n<< /Title (${pdfEscape(meta.title || "Signed Document")}) /Author (${pdfEscape(meta.author || "MiNotes")}) /Subject (${pdfEscape(subjectParts.join(" | "))}) /Producer (MiNotes PDF Signer) >>\nendobj\n`,
  );

  for (let i = 0; i < pages.length; i++) {
    const pg = pages[i];
    const wPt = Number((pg.widthPt ?? 612).toFixed(2));
    const hPt = Number((pg.heightPt ?? Math.round((wPt * pg.heightPx) / Math.max(1, pg.widthPx))).toFixed(2));
    const imgObj = 4 + i * 3;
    const contentObj = 5 + i * 3;
    const pageObj = 6 + i * 3;

    offsets[imgObj] = cursor;
    pushStr(
      `${imgObj} 0 obj\n<< /Type /XObject /Subtype /Image /Width ${pg.widthPx} /Height ${pg.heightPx} /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ${pg.jpegBytes.byteLength} >>\nstream\n`,
    );
    pushBytes(pg.jpegBytes);
    pushStr("\nendstream\nendobj\n");

    const contentStream = `q\n${wPt} 0 0 ${hPt} 0 0 cm\n/Im0 Do\nQ\n`;
    const contentBytes = enc.encode(contentStream);
    offsets[contentObj] = cursor;
    pushStr(
      `${contentObj} 0 obj\n<< /Length ${contentBytes.byteLength} >>\nstream\n`,
    );
    pushBytes(contentBytes);
    pushStr("endstream\nendobj\n");

    offsets[pageObj] = cursor;
    pushStr(
      `${pageObj} 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${wPt} ${hPt}] /Resources << /XObject << /Im0 ${imgObj} 0 R >> >> /Contents ${contentObj} 0 R >>\nendobj\n`,
    );
  }

  const xrefOffset = cursor;
  const totalObjs = offsets.length;
  pushStr(`xref\n0 ${totalObjs}\n0000000000 65535 f \n`);
  for (let id = 1; id < totalObjs; id++) {
    pushStr(`${String(offsets[id]).padStart(10, "0")} 00000 n \n`);
  }
  pushStr(
    `trailer\n<< /Size ${totalObjs} /Root 1 0 R /Info 3 0 R >>\nstartxref\n${xrefOffset}\n%%EOF\n`,
  );

  return concatBytes(chunks);
}

export function dataUrlToUint8Array(dataUrl: string): Uint8Array {
  const b64 = dataUrl.includes(",") ? dataUrl.split(",", 2)[1] : dataUrl;
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}
