import { describe, it, expect, beforeEach, vi } from "vitest";
import {
  DEFAULT_LOOPGATE_MODEL,
  DEFAULT_LOOPGATE_URL,
  getSettings,
  resolveExternalHubUrl,
  updateSettings,
} from "./settings";

function makeMemoryStorage(): Storage {
  const map = new Map<string, string>();
  return {
    get length() { return map.size; },
    clear() { map.clear(); },
    getItem(k: string) { return map.has(k) ? map.get(k)! : null; },
    key(i: number) { return Array.from(map.keys())[i] ?? null; },
    removeItem(k: string) { map.delete(k); },
    setItem(k: string, v: string) { map.set(k, String(v)); },
  };
}

describe("MiNotes settings & plugin defaults", () => {
  beforeEach(() => {
    vi.stubGlobal("localStorage", makeMemoryStorage());
  });

  it("keeps all optional plugins and telemetry disabled by default", () => {
    const s = getSettings();
    expect(s.telemetryMode).toBe("off");
    expect(s.loopgatePluginEnabled).toBe(false);
    expect(s.loopgateActive).toBe(false);
    expect(s.loopgateUrl).toBe(DEFAULT_LOOPGATE_URL);
    expect(s.loopgateModel).toBe(DEFAULT_LOOPGATE_MODEL);
    expect(s.keepQuickCaptureEnabled).toBe(false);
    expect(s.idVaultEnabled).toBe(false);
    expect(s.productivitySuiteEnabled).toBe(false);
    expect(s.externalHubEnabled).toBe(false);
    expect(s.externalHubUrl).toBe("");
    expect(resolveExternalHubUrl(s)).toBe("");
  });

  it("clears loopgateActive when disabling the LoopGate plugin", () => {
    updateSettings({ loopgatePluginEnabled: true, loopgateActive: true });
    expect(getSettings().loopgateActive).toBe(true);

    updateSettings({ loopgatePluginEnabled: false });
    expect(getSettings().loopgatePluginEnabled).toBe(false);
    expect(getSettings().loopgateActive).toBe(false);
  });

  it("resolves External Hub URL only when enabled and valid http(s)", () => {
    updateSettings({ externalHubEnabled: false, externalHubUrl: "https://hub.example.com/" });
    expect(resolveExternalHubUrl()).toBe("");

    updateSettings({ externalHubEnabled: true });
    expect(resolveExternalHubUrl()).toBe("https://hub.example.com");

    updateSettings({ externalHubUrl: "javascript:alert(1)" });
    expect(resolveExternalHubUrl()).toBe("");
  });
});
