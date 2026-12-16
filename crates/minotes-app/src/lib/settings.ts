/**
 * MiNotes application settings.
 * Stored in localStorage. Provides a config area for power-user features.
 */

export interface AiSettings {
  /** Auto-suggest tags when saving a page (default: on) */
  autoTag: boolean;
  /** Suggest related pages for wikilinking (default: on) */
  linkSuggestions: boolean;
  /** Extract TODOs from note content (default: on) */
  todoExtraction: boolean;
}

export interface MiNotesSettings {
  /** Enable Obsidian-compatible CM6 editor mode (default: off) */
  obsidianEditorEnabled: boolean;
  /** Default editor mode for new blocks when obsidianEditor is enabled */
  defaultEditorMode: "minotes" | "obsidian";
  /** Enable full tree mode with connector lines (default: off) */
  fullTreeMode: boolean;
  /** AI assistant settings */
  ai: AiSettings;
  /** Search (Ctrl+K) also looks in every other notebook (default: off) */
  searchAllNotebooks: boolean;
  /** Images from the web in notes: never load, ask per page (default), always load.
   *  Loading goes through the backend (lib/remoteImages.ts), never the webview. */
  remoteImages: "never" | "ask" | "always";
  /** Encrypted notebooks lock after this many minutes without input; 0 = never
   *  (PRD-encryption §4.4, default 15). Also locks after the computer slept. */
  autoLockMinutes: number;
  /** What "+" / Ctrl+T opens in the new tab (PRD-tabs §3.3; default today's journal). */
  newTabOpens: NewTabDestination;
  /** Privacy-first telemetry: off (default), local (in-app ring buffer), remote. */
  telemetryMode: "off" | "local" | "remote";
  /** Plugin: show the inline quick-capture bar above List view in All Pages (default: off). */
  keepQuickCaptureEnabled: boolean;
  /** Plugin: show the Personal ID Vault button in the sidebar (default: off). */
  idVaultEnabled: boolean;
  /** Plugin: show the Productivity Suite button in the sidebar (default: off). */
  productivitySuiteEnabled: boolean;
  /** Plugin: enable External Hub / OCR & web-clipper integration (default: off). */
  externalHubEnabled: boolean;
  /** Optional external hub / OCR / web-clipper base URL (empty = unconfigured). */
  externalHubUrl: string;
  /** Plugin: expose LoopGate (MiCode / CereWorld) as a 4th AI provider (default: off). */
  loopgatePluginEnabled: boolean;
  /** Whether the user's saved AI provider is currently routed through the LoopGate plugin. */
  loopgateActive: boolean;
  /** Saved LoopGate / CereWorld OpenAI-compatible base URL. */
  loopgateUrl: string;
  /** Saved default model ID for LoopGate / CereWorld. */
  loopgateModel: string;
}

export type NewTabDestination = "journal" | "page" | "pages" | "search";

const STORAGE_KEY = "minotes-settings";

export const DEFAULT_LOOPGATE_URL = "http://127.0.0.1:18308/v1";
export const DEFAULT_LOOPGATE_MODEL = "Qwen3.8-Flash-Next";

const DEFAULTS: MiNotesSettings = {
  obsidianEditorEnabled: false,
  defaultEditorMode: "minotes",
  fullTreeMode: false,
  ai: {
    autoTag: true,
    linkSuggestions: true,
    todoExtraction: true,
  },
  searchAllNotebooks: false,
  remoteImages: "ask",
  autoLockMinutes: 15,
  newTabOpens: "journal",
  telemetryMode: "off",
  keepQuickCaptureEnabled: false,
  idVaultEnabled: false,
  productivitySuiteEnabled: false,
  externalHubEnabled: false,
  externalHubUrl: "",
  loopgatePluginEnabled: false,
  loopgateActive: false,
  loopgateUrl: DEFAULT_LOOPGATE_URL,
  loopgateModel: DEFAULT_LOOPGATE_MODEL,
};

export function getSettings(): MiNotesSettings {
  try {
    const raw = localStorage.getItem(STORAGE_KEY);
    if (!raw) return { ...DEFAULTS };
    return { ...DEFAULTS, ...JSON.parse(raw) };
  } catch {
    return { ...DEFAULTS };
  }
}

/** Returns the normalized http(s) External Hub base URL if the plugin is enabled, else "". */
export function resolveExternalHubUrl(settings: MiNotesSettings = getSettings()): string {
  if (!settings.externalHubEnabled) return "";
  const trimmed = (settings.externalHubUrl ?? "").trim();
  if (!trimmed || !/^https?:\/\//i.test(trimmed)) return "";
  return trimmed.replace(/\/+$/, "");
}

export function updateSettings(partial: Partial<MiNotesSettings>): MiNotesSettings {
  const current = getSettings();
  const updated: MiNotesSettings = { ...current, ...partial };
  if (partial.loopgatePluginEnabled === false) {
    updated.loopgateActive = false;
  }
  localStorage.setItem(STORAGE_KEY, JSON.stringify(updated));
  if (partial.telemetryMode) {
    // Keep the telemetry module's own storage key in sync so getTelemetryMode()
    // (which reads minotes.telemetry.mode) matches the settings UI.
    try { localStorage.setItem("minotes.telemetry.mode", updated.telemetryMode); } catch { /* ignore */ }
  }
  if (typeof window !== "undefined") {
    window.dispatchEvent(new CustomEvent("minotes-settings-changed", { detail: updated }));
  }
  return updated;
}

export function useSettings(): MiNotesSettings {
  // This is a simple getter — for reactive updates, components
  // should listen to the 'minotes-settings-changed' event
  return getSettings();
}
