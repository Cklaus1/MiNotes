/**
 * Local-first `mi_telemetry/1` RSI telemetry client for MiNotes (Android + Desktop + Web).
 *
 * Enforces the unified 3-mode privacy contract (`off | local | remote`, default `local`):
 * - `off`    -> writes nothing, sends nothing.
 * - `local`  -> appends scrubbed records to a bounded 200-item localStorage ring buffer (zero network calls).
 * - `remote` -> writes locally + best-effort non-blocking POST (<= 1.5s timeout, silent if unreachable).
 */

export type MiTelemetryMode = "off" | "local" | "remote";

export type MiTelemetryOutcome =
  | "ok"
  | "error"
  | "timeout"
  | "override"
  | "dismissed"
  | "accepted"
  | "bounced";

export interface MiTelemetryRecord {
  schema: "mi_telemetry/1";
  ts_utc: string;
  app: "minotes";
  event: string;
  latency_ms: number;
  outcome: MiTelemetryOutcome;
  user_override?: string;
  chosen?: string;
  rejected?: string;
  context?: Record<string, unknown>;
}

export interface MiTelemetryInput {
  event: string;
  latency_ms?: number;
  outcome?: MiTelemetryOutcome;
  user_override?: string;
  chosen?: string;
  rejected?: string;
  context?: Record<string, unknown>;
}

const KEY_MODE = "minotes.telemetry.mode";
const KEY_ENDPOINT = "minotes.telemetry.endpoint";
const KEY_RING = "minotes.telemetry.ring";
export const TELEMETRY_RING_MAX = 200;

function safeStorage(): Storage | null {
  try {
    return typeof localStorage !== "undefined" ? localStorage : null;
  } catch {
    return null;
  }
}

export function getTelemetryMode(): MiTelemetryMode {
  const raw = (safeStorage()?.getItem(KEY_MODE) ?? "local").trim().toLowerCase();
  if (raw === "off" || raw === "0" || raw === "false") return "off";
  if (raw === "remote") return "remote";
  return "local";
}

export function setTelemetryMode(mode: MiTelemetryMode): void {
  const norm: MiTelemetryMode = mode === "off" || mode === "remote" ? mode : "local";
  try {
    safeStorage()?.setItem(KEY_MODE, norm);
  } catch {
    // ignore storage quota / private mode errors
  }
}

export function isValidTelemetryEndpoint(url: string): boolean {
  return /^https?:\/\/[^\s]+$/i.test(url.trim());
}

export function getTelemetryEndpoint(): string {
  const raw = (safeStorage()?.getItem(KEY_ENDPOINT) ?? "").trim();
  return isValidTelemetryEndpoint(raw) ? raw : "";
}

export function setTelemetryEndpoint(url: string): boolean {
  const trimmed = url.trim();
  if (!trimmed) {
    try {
      safeStorage()?.removeItem(KEY_ENDPOINT);
    } catch {
      // ignore
    }
    return true;
  }
  if (!isValidTelemetryEndpoint(trimmed)) return false;
  try {
    safeStorage()?.setItem(KEY_ENDPOINT, trimmed);
    return true;
  } catch {
    return false;
  }
}

export function scrubSecrets(text: string): string {
  let out = String(text ?? "");
  out = out.replace(/Bearer\s+[A-Za-z0-9\-._~+/]+=*/gi, "Bearer [REDACTED]");
  out = out.replace(/sk-[A-Za-z0-9_-]{8,}/g, "sk-[REDACTED]");
  out = out.replace(/tok_[A-Za-z0-9_-]{6,}/g, "tok_[REDACTED]");
  out = out.replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g, "[EMAIL REDACTED]");
  return out;
}

function scrubValue(value: unknown): unknown {
  if (typeof value === "string") return scrubSecrets(value);
  if (Array.isArray(value)) return value.slice(0, 32).map(scrubValue);
  if (value && typeof value === "object") {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value)) out[k] = scrubValue(v);
    return out;
  }
  return value;
}

export function getRecentMiTelemetry(): MiTelemetryRecord[] {
  try {
    const raw = safeStorage()?.getItem(KEY_RING);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? (parsed as MiTelemetryRecord[]) : [];
  } catch {
    return [];
  }
}

export function clearMiTelemetry(): void {
  try {
    safeStorage()?.removeItem(KEY_RING);
  } catch {
    // ignore
  }
}

export function emitMiTelemetry(ev: MiTelemetryInput): boolean {
  try {
    const mode = getTelemetryMode();
    if (mode === "off") return false;
    const evName = String(ev.event ?? "").trim().slice(0, 64);
    if (!evName) return false;
    const lat = Number(ev.latency_ms ?? 0);
    const rec: MiTelemetryRecord = {
      schema: "mi_telemetry/1",
      ts_utc: new Date().toISOString(),
      app: "minotes",
      event: evName,
      latency_ms: Number.isFinite(lat) && lat >= 0 ? Math.round(lat * 100) / 100 : 0,
      outcome: ev.outcome ?? "ok",
    };
    if (ev.user_override !== undefined) rec.user_override = scrubSecrets(ev.user_override);
    if (ev.chosen !== undefined) rec.chosen = scrubSecrets(ev.chosen);
    if (ev.rejected !== undefined) rec.rejected = scrubSecrets(ev.rejected);
    if (ev.context !== undefined) rec.context = scrubValue(ev.context) as Record<string, unknown>;

    const ring = getRecentMiTelemetry();
    ring.push(rec);
    if (ring.length > TELEMETRY_RING_MAX) {
      ring.splice(0, ring.length - TELEMETRY_RING_MAX);
    }
    try {
      safeStorage()?.setItem(KEY_RING, JSON.stringify(ring));
    } catch {
      // fail-open if storage full
    }

    if (mode === "remote") {
      const ep = getTelemetryEndpoint();
      if (ep && typeof fetch === "function") {
        const init: RequestInit = {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(rec),
        };
        if (typeof AbortSignal !== "undefined" && typeof AbortSignal.timeout === "function") {
          init.signal = AbortSignal.timeout(1500);
        }
        void fetch(ep, init).catch(() => {});
      }
    }
    return true;
  } catch {
    return false;
  }
}
