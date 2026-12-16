import { describe, it, expect, beforeEach, vi } from "vitest";
import {
  TELEMETRY_RING_MAX,
  clearMiTelemetry,
  emitMiTelemetry,
  getRecentMiTelemetry,
  getTelemetryEndpoint,
  getTelemetryMode,
  scrubSecrets,
  setTelemetryEndpoint,
  setTelemetryMode,
} from "./miTelemetry";

function makeMemoryStorage(): Storage {
  const map = new Map<string, string>();
  return {
    get length() {
      return map.size;
    },
    clear() {
      map.clear();
    },
    getItem(k: string) {
      return map.has(k) ? map.get(k)! : null;
    },
    key(i: number) {
      return Array.from(map.keys())[i] ?? null;
    },
    removeItem(k: string) {
      map.delete(k);
    },
    setItem(k: string, v: string) {
      map.set(k, String(v));
    },
  };
}

describe("mi_telemetry/1 client (MiNotes)", () => {
  beforeEach(() => {
    vi.stubGlobal("localStorage", makeMemoryStorage());
    clearMiTelemetry();
  });

  it("defaults to off (privacy-first) and respects explicit local mode", () => {
    expect(getTelemetryMode()).toBe("off");
    expect(emitMiTelemetry({ event: "search", latency_ms: 8 })).toBe(false);
    expect(getRecentMiTelemetry()).toHaveLength(0);

    setTelemetryMode("local");
    expect(getTelemetryMode()).toBe("local");
    expect(emitMiTelemetry({ event: "search", latency_ms: 8 })).toBe(true);
    expect(getRecentMiTelemetry()).toHaveLength(1);
  });

  it("scrubs secrets and enforces the 200-item bounded ring buffer", () => {
    setTelemetryMode("local");
    expect(
      emitMiTelemetry({
        event: "undo_override",
        latency_ms: 14.2,
        outcome: "override",
        user_override: "Bearer secret_abc12345 user@example.com",
        rejected: "tok_neverleak999 sk-secret99999",
      }),
    ).toBe(true);

    const first = getRecentMiTelemetry()[0];
    expect(first.schema).toBe("mi_telemetry/1");
    expect(first.app).toBe("minotes");
    const serialized = JSON.stringify(first);
    expect(serialized).not.toContain("secret_abc12345");
    expect(serialized).not.toContain("user@example.com");
    expect(serialized).not.toContain("tok_neverleak999");
    expect(serialized).not.toContain("sk-secret99999");

    for (let i = 0; i < TELEMETRY_RING_MAX + 25; i++) {
      emitMiTelemetry({ event: `ev_${i}`, latency_ms: i });
    }
    const ring = getRecentMiTelemetry();
    expect(ring.length).toBe(TELEMETRY_RING_MAX);
    expect(ring[ring.length - 1].event).toBe(`ev_${TELEMETRY_RING_MAX + 24}`);
  });

  it("validates http(s) endpoints and fails quietly when remote fetch rejects", async () => {
    expect(setTelemetryEndpoint("javascript:alert(1)")).toBe(false);
    expect(getTelemetryEndpoint()).toBe("");
    expect(setTelemetryEndpoint("https://telemetry.example.com/v1/ingest")).toBe(true);
    setTelemetryMode("remote");

    const fetchMock = vi.fn().mockRejectedValue(new Error("offline"));
    vi.stubGlobal("fetch", fetchMock);

    expect(emitMiTelemetry({ event: "sync", latency_ms: 21 })).toBe(true);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(scrubSecrets("tok_abc12345")).not.toContain("tok_abc12345");
    vi.unstubAllGlobals();
  });
});
