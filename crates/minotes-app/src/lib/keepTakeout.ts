/**
 * Google Keep Takeout importer — pure TypeScript, zero external dependencies.
 * Supports single/array Keep `.json` files AND full Google Takeout `.zip` archives
 * (stored and deflate-raw entries via Web Streams DecompressionStream).
 */
import type { KeepCardColor } from "./keepModel";

export const KEEP_TAKEOUT_COLOR_MAP: Record<string, KeepCardColor> = {
  YELLOW: "butter",
  GREEN: "sage",
  TEAL: "sage",
  BLUE: "sky",
  CERULEAN: "sky",
  PURPLE: "lavender",
  PINK: "lavender",
  RED: "peach",
  ORANGE: "peach",
  BROWN: "peach",
  GRAY: "peach",
  DEFAULT: "default",
};

export interface TakeoutAttachment {
  name: string;
  mime: string;
  bytes: Uint8Array;
}

export interface TakeoutNote {
  title: string;
  color: KeepCardColor;
  pinned: boolean;
  archived: boolean;
  blocks: string[];
  labels: string[];
  attachments: TakeoutAttachment[];
}

export interface TakeoutResult {
  notes: TakeoutNote[];
  skipped: number;
}

interface RawKeepJson {
  title?: string;
  color?: string;
  isPinned?: boolean;
  isArchived?: boolean;
  isTrashed?: boolean;
  textContent?: string;
  listContent?: Array<{ text?: string; isChecked?: boolean }>;
  labels?: Array<{ name?: string }>;
  annotations?: Array<{ url?: string }>;
  attachments?: Array<{ filePath?: string; mimetype?: string }>;
}

const MAX_UNCOMPRESSED_BYTES = 25 * 1024 * 1024;

export function mapKeepColor(raw?: string | null): KeepCardColor {
  const key = String(raw ?? "DEFAULT").trim().toUpperCase();
  return KEEP_TAKEOUT_COLOR_MAP[key] ?? "default";
}

function normalizeKeepNote(
  raw: RawKeepJson,
  filesByName: Map<string, Uint8Array>,
  fallbackIndex: number,
): TakeoutNote | null {
  if (raw.isTrashed) return null;

  const blocks: string[] = [];
  if (Array.isArray(raw.listContent) && raw.listContent.length > 0) {
    for (const item of raw.listContent) {
      const txt = String(item?.text ?? "").trim();
      if (!txt) continue;
      blocks.push(`${item?.isChecked ? "- [x]" : "- [ ]"} ${txt}`);
    }
  }
  const body = String(raw.textContent ?? "").trim();
  if (body) {
    for (const line of body.split(/\r?\n/)) {
      if (line.trim()) blocks.push(line.trim());
    }
  }
  if (Array.isArray(raw.annotations)) {
    for (const ann of raw.annotations) {
      const u = String(ann?.url ?? "").trim();
      if (/^https?:\/\//i.test(u) && !blocks.some((b) => b.includes(u))) {
        blocks.push(u);
      }
    }
  }
  const labels = (Array.isArray(raw.labels) ? raw.labels : [])
    .map((lb) => String(lb?.name ?? "").trim().replace(/[^A-Za-z0-9_-]+/g, ""))
    .filter(Boolean);
  if (labels.length > 0) {
    blocks.push(labels.map((l) => `#${l}`).join(" "));
  }

  const attachments: TakeoutAttachment[] = [];
  if (Array.isArray(raw.attachments)) {
    for (const att of raw.attachments) {
      const fp = String(att?.filePath ?? "").replace(/\\/g, "/").split("/").pop() ?? "";
      const mime = String(att?.mimetype ?? "image/png").toLowerCase();
      const bytes = fp ? filesByName.get(fp) : undefined;
      if (fp && bytes && (mime.startsWith("image/") || mime.startsWith("audio/"))) {
        attachments.push({ name: fp, mime, bytes });
      }
    }
  }

  const firstText = blocks[0]?.replace(/^- \[[ xX]\] /, "") ?? `Keep Note ${fallbackIndex + 1}`;
  const title = (String(raw.title ?? "").trim() || firstText).slice(0, 110);

  return {
    title,
    color: mapKeepColor(raw.color),
    pinned: !!raw.isPinned,
    archived: !!raw.isArchived,
    blocks,
    labels,
    attachments,
  };
}

async function inflateRaw(compressed: Uint8Array): Promise<Uint8Array> {
  if (typeof DecompressionStream === "undefined") {
    throw new Error("DecompressionStream unavailable for compressed ZIP entry");
  }
  const ds = new DecompressionStream("deflate-raw");
  const writer = ds.writable.getWriter();
  const copy = new Uint8Array(compressed.byteLength);
  copy.set(compressed);
  await writer.write(copy);
  await writer.close();
  const ab = await new Response(ds.readable).arrayBuffer();
  return new Uint8Array(ab);
}

/** Minimal central-directory ZIP reader supporting stored (0) and deflate (8). */
async function unzipEntries(zipBytes: Uint8Array): Promise<Map<string, Uint8Array>> {
  const view = new DataView(zipBytes.buffer, zipBytes.byteOffset, zipBytes.byteLength);
  // Locate End of Central Directory (0x06054b50) scanning backward from tail
  let eocdOffset = -1;
  const minOffset = Math.max(0, zipBytes.byteLength - 65557);
  for (let i = zipBytes.byteLength - 22; i >= minOffset; i--) {
    if (view.getUint32(i, true) === 0x06054b50) {
      eocdOffset = i;
      break;
    }
  }
  if (eocdOffset < 0) throw new Error("Invalid ZIP archive (missing EOCD)");

  const totalEntries = view.getUint16(eocdOffset + 10, true);
  const cdOffset = view.getUint32(eocdOffset + 16, true);
  const entries = new Map<string, Uint8Array>();
  const decoder = new TextDecoder();
  let ptr = cdOffset;
  let totalSize = 0;

  for (let i = 0; i < totalEntries && ptr + 46 <= zipBytes.byteLength; i++) {
    if (view.getUint32(ptr, true) !== 0x02014b50) break;
    const method = view.getUint16(ptr + 10, true);
    const compSize = view.getUint32(ptr + 20, true);
    const uncompSize = view.getUint32(ptr + 24, true);
    const nameLen = view.getUint16(ptr + 28, true);
    const extraLen = view.getUint16(ptr + 30, true);
    const commentLen = view.getUint16(ptr + 32, true);
    const localOffset = view.getUint32(ptr + 42, true);
    const rawName = decoder.decode(zipBytes.subarray(ptr + 46, ptr + 46 + nameLen));
    ptr += 46 + nameLen + extraLen + commentLen;

    const norm = rawName.replace(/\\/g, "/");
    if (!norm || norm.endsWith("/") || norm.startsWith("/") || norm.split("/").includes("..")) {
      continue;
    }
    totalSize += uncompSize;
    if (totalSize > MAX_UNCOMPRESSED_BYTES) {
      throw new Error("ZIP archive exceeds 25 MB safety cap");
    }
    if (localOffset + 30 > zipBytes.byteLength || view.getUint32(localOffset, true) !== 0x04034b50) {
      continue;
    }
    const lhNameLen = view.getUint16(localOffset + 26, true);
    const lhExtraLen = view.getUint16(localOffset + 28, true);
    const dataStart = localOffset + 30 + lhNameLen + lhExtraLen;
    const slice = zipBytes.subarray(dataStart, dataStart + compSize);
    const baseName = norm.split("/").pop() ?? norm;
    if (method === 0) {
      entries.set(baseName, new Uint8Array(slice));
    } else if (method === 8) {
      entries.set(baseName, await inflateRaw(slice));
    }
  }
  return entries;
}

export async function parseGoogleKeepTakeout(
  bytes: Uint8Array,
  filename = "takeout.zip",
): Promise<TakeoutResult> {
  const isZip = filename.toLowerCase().endsWith(".zip") || (bytes.length >= 2 && bytes[0] === 0x50 && bytes[1] === 0x4b);
  const decoder = new TextDecoder();
  const rawNotes: RawKeepJson[] = [];
  const filesByName = new Map<string, Uint8Array>();

  if (isZip) {
    const entries = await unzipEntries(bytes);
    for (const [name, content] of entries.entries()) {
      if (name.toLowerCase().endsWith(".json")) {
        try {
          const parsed = JSON.parse(decoder.decode(content)) as RawKeepJson | RawKeepJson[];
          if (Array.isArray(parsed)) rawNotes.push(...parsed);
          else if (parsed && typeof parsed === "object") rawNotes.push(parsed);
        } catch {
          // Skip non-Keep metadata JSON files inside Takeout zip
        }
      } else {
        filesByName.set(name, content);
      }
    }
  } else {
    const parsed = JSON.parse(decoder.decode(bytes)) as RawKeepJson | RawKeepJson[];
    if (Array.isArray(parsed)) rawNotes.push(...parsed);
    else if (parsed && typeof parsed === "object") rawNotes.push(parsed);
  }

  const notes: TakeoutNote[] = [];
  let skipped = 0;
  for (let i = 0; i < rawNotes.length; i++) {
    const norm = normalizeKeepNote(rawNotes[i], filesByName, i);
    if (norm) notes.push(norm);
    else skipped++;
  }
  return { notes, skipped };
}
