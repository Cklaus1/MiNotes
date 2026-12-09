import { useSyncExternalStore } from "react";

export type BaseColorScheme = "dark" | "light";

export const THEME_TOKEN_KEYS = [
  "--bg-primary",
  "--bg-secondary",
  "--bg-surface",
  "--text-primary",
  "--text-secondary",
  "--text-muted",
  "--accent",
  "--accent-hover",
  "--border",
  "--success",
  "--warning",
  "--danger",
  "--linked-folder",
] as const;

export type ThemeTokenKey = (typeof THEME_TOKEN_KEYS)[number];
export type ThemeTokens = Record<ThemeTokenKey, string>;

export interface ThemeDefinition {
  id: string;
  name: string;
  base: BaseColorScheme;
  builtin?: boolean;
  tokens: ThemeTokens;
  /** Optional raw CSS rules layered on top of this theme's tokens. */
  extraCss?: string;
}

export const TOKEN_LABELS: Record<ThemeTokenKey, string> = {
  "--bg-primary": "Editor background",
  "--bg-secondary": "Sidebar & panels",
  "--bg-surface": "Surface & controls",
  "--text-primary": "Primary text",
  "--text-secondary": "Secondary text",
  "--text-muted": "Muted text",
  "--accent": "Accent",
  "--accent-hover": "Accent hover",
  "--border": "Borders",
  "--success": "Success",
  "--warning": "Warning",
  "--danger": "Danger",
  "--linked-folder": "Linked folders",
};

const STORAGE_THEME = "minotes-theme";
const STORAGE_CUSTOM = "minotes-custom-themes";
const STORAGE_LAST_DARK = "minotes-last-dark-theme";
const STORAGE_LAST_LIGHT = "minotes-last-light-theme";
const STYLE_ELEMENT_ID = "minotes-active-theme";

/** Window event fired whenever the active theme or custom theme list changes. */
export const THEMES_CHANGED_EVENT = "minotes-themes-changed";

export const BUILTIN_THEMES: readonly ThemeDefinition[] = [
  {
    id: "dark",
    name: "Dark",
    base: "dark",
    builtin: true,
    tokens: {
      "--bg-primary": "#1e1e2e",
      "--bg-secondary": "#181825",
      "--bg-surface": "#313244",
      "--text-primary": "#cdd6f4",
      "--text-secondary": "#a6adc8",
      "--text-muted": "#9399b2",
      "--accent": "#89b4fa",
      "--accent-hover": "#74c7ec",
      "--border": "#45475a",
      "--success": "#a6e3a1",
      "--warning": "#f9e2af",
      "--danger": "#f38ba8",
      "--linked-folder": "#94e2d5",
    },
  },
  {
    id: "light",
    name: "Light",
    base: "light",
    builtin: true,
    tokens: {
      "--bg-primary": "#eff1f5",
      "--bg-secondary": "#e6e9ef",
      "--bg-surface": "#ccd0da",
      "--text-primary": "#4c4f69",
      "--text-secondary": "#545770",
      "--text-muted": "#565970",
      "--accent": "#134bbd",
      "--accent-hover": "#0f45ad",
      "--border": "#bcc0cc",
      "--success": "#256b17",
      "--warning": "#8a5300",
      "--danger": "#b80d32",
      "--linked-folder": "#116973",
    },
  },
  {
    // macOS Finder-inspired light theme: pure white document canvas (#ffffff),
    // cool Finder sidebar (#f0f0f2), selected pill surface (#e0e0e4), crisp
    // dark labels (#1c1c1e), and vivid Finder blue (#1858d6) for accents and
    // sidebar folders. Every foreground token clears WCAG AA (>= 4.5:1) across
    // bg-primary, bg-secondary, and bg-surface.
    id: "light2",
    name: "Light 2 (macOS)",
    base: "light",
    builtin: true,
    tokens: {
      "--bg-primary": "#ffffff",
      "--bg-secondary": "#f0f0f2",
      "--bg-surface": "#e0e0e4",
      "--text-primary": "#1c1c1e",
      "--text-secondary": "#4c4c52",
      "--text-muted": "#57575e",
      "--accent": "#1858d6",
      "--accent-hover": "#1245b0",
      "--border": "#d1d1d6",
      "--success": "#1b6e2e",
      "--warning": "#8f4f00",
      "--danger": "#be1622",
      "--linked-folder": "#1b6e2e",
    },
  },
  {
    // Stock Ubuntu Yaru Light (Ubuntu 24.04–26.04 GTK4/Libadwaita): pure white
    // view canvas (#ffffff), warm light sidebar (#f2f2f2), deep charcoal text
    // (#2d2d2d), and Yaru orange accents (#b33a0f for WCAG AA text; iconic
    // #e95420 on sidebar folder icons).
    id: "ubuntu-light",
    name: "Ubuntu Light (Yaru)",
    base: "light",
    builtin: true,
    tokens: {
      "--bg-primary": "#ffffff",
      "--bg-secondary": "#f2f2f2",
      "--bg-surface": "#e4e4e4",
      "--text-primary": "#2d2d2d",
      "--text-secondary": "#525252",
      "--text-muted": "#5c5c5c",
      "--accent": "#b33a0f",
      "--accent-hover": "#942f0b",
      "--border": "#d4d4d4",
      "--success": "#0e7420",
      "--warning": "#8a5200",
      "--danger": "#ba1b26",
      "--linked-folder": "#0e7420",
    },
  },
  {
    // Stock Ubuntu Yaru Dark (Ubuntu 24.04–26.04 GTK4/Libadwaita): warm jet
    // charcoal surfaces (#242424 / #2c2c2c / #3a3a3a), crisp white text
    // (#f7f7f7), and luminous Ubuntu Yaru orange accents.
    id: "ubuntu-dark",
    name: "Ubuntu Dark (Yaru)",
    base: "dark",
    builtin: true,
    tokens: {
      "--bg-primary": "#242424",
      "--bg-secondary": "#2c2c2c",
      "--bg-surface": "#3a3a3a",
      "--text-primary": "#f7f7f7",
      "--text-secondary": "#d0d0d0",
      "--text-muted": "#b3b3b3",
      "--accent": "#fa8a61",
      "--accent-hover": "#ffa17d",
      "--border": "#444444",
      "--success": "#57c96d",
      "--warning": "#f5b841",
      "--danger": "#ff858c",
      "--linked-folder": "#57c96d",
    },
  },
];

const HEX_COLOR_RE = /^#[0-9a-fA-F]{3,8}$/;

function sanitizeColor(value: unknown, fallback: string): string {
  if (typeof value !== "string") return fallback;
  const trimmed = value.trim();
  return HEX_COLOR_RE.test(trimmed) ? trimmed : fallback;
}

function defaultTokensFor(base: BaseColorScheme): ThemeTokens {
  const src = BUILTIN_THEMES.find((t) => t.id === base) ?? BUILTIN_THEMES[0];
  return { ...src.tokens };
}

function normalizeTheme(raw: any): ThemeDefinition | null {
  if (!raw || typeof raw !== "object") return null;
  const id = typeof raw.id === "string" ? raw.id.trim() : "";
  const name = typeof raw.name === "string" ? raw.name.trim() : "";
  if (!id || !name || BUILTIN_THEMES.some((b) => b.id === id)) return null;
  const base: BaseColorScheme = raw.base === "light" ? "light" : "dark";
  const fallback = defaultTokensFor(base);
  const tokens = { ...fallback };
  if (raw.tokens && typeof raw.tokens === "object") {
    for (const key of THEME_TOKEN_KEYS) {
      tokens[key] = sanitizeColor(raw.tokens[key], fallback[key]);
    }
  }
  const extraCss = typeof raw.extraCss === "string" && raw.extraCss.trim() ? raw.extraCss : undefined;
  return { id, name, base, builtin: false, tokens, ...(extraCss ? { extraCss } : {}) };
}

export function listCustomThemes(): ThemeDefinition[] {
  try {
    const raw = localStorage.getItem(STORAGE_CUSTOM);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];
    const seen = new Set<string>();
    const out: ThemeDefinition[] = [];
    for (const item of parsed) {
      const t = normalizeTheme(item);
      if (t && !seen.has(t.id)) {
        seen.add(t.id);
        out.push(t);
      }
    }
    return out;
  } catch {
    return [];
  }
}

export function listThemes(): ThemeDefinition[] {
  return [...BUILTIN_THEMES, ...listCustomThemes()];
}

export function findTheme(id: string | null | undefined): ThemeDefinition | undefined {
  if (!id) return undefined;
  return listThemes().find((t) => t.id === id);
}

function saveCustomThemesList(list: ThemeDefinition[]) {
  try {
    localStorage.setItem(STORAGE_CUSTOM, JSON.stringify(list));
  } catch {
    /* ignore storage failures */
  }
}

function emitThemesChanged() {
  if (typeof window !== "undefined") {
    window.dispatchEvent(new Event(THEMES_CHANGED_EVENT));
  }
}

/** Generate a unique custom theme id from a display name. */
export function makeCustomThemeId(name: string, existingIds: Set<string>): string {
  const slug = name
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "") || "theme";
  let candidate = `custom-${slug}`;
  let n = 2;
  while (existingIds.has(candidate) || BUILTIN_THEMES.some((b) => b.id === candidate)) {
    candidate = `custom-${slug}-${n}`;
    n += 1;
  }
  return candidate;
}

/** Create or update a custom theme. Returns the saved ThemeDefinition. */
export function saveCustomTheme(input: {
  id?: string;
  name: string;
  base: BaseColorScheme;
  tokens: Partial<ThemeTokens>;
  extraCss?: string;
}): ThemeDefinition {
  const name = input.name.trim();
  if (!name) throw new Error("Theme name cannot be empty");
  const current = listCustomThemes();
  const existingIds = new Set(current.map((t) => t.id));
  const id = input.id && !BUILTIN_THEMES.some((b) => b.id === input.id)
    ? input.id
    : makeCustomThemeId(name, existingIds);

  const fallback = defaultTokensFor(input.base);
  const tokens = { ...fallback };
  for (const key of THEME_TOKEN_KEYS) {
    tokens[key] = sanitizeColor(input.tokens[key], fallback[key]);
  }
  const extraCss = input.extraCss?.trim() ? input.extraCss.trim() : undefined;
  const saved: ThemeDefinition = {
    id,
    name,
    base: input.base,
    builtin: false,
    tokens,
    ...(extraCss ? { extraCss } : {}),
  };

  const idx = current.findIndex((t) => t.id === id);
  const next = idx >= 0
    ? current.map((t, i) => (i === idx ? saved : t))
    : [...current, saved];
  saveCustomThemesList(next);

  // If the edited theme is currently active, re-apply it live.
  if (getTheme() === id) {
    applyTheme(saved);
  } else {
    emitThemesChanged();
  }
  return saved;
}

/** Duplicate any built-in or custom theme into a new editable custom theme. */
export function duplicateTheme(sourceId: string, newName?: string): ThemeDefinition {
  const src = findTheme(sourceId) ?? BUILTIN_THEMES[0];
  const allNames = new Set(listThemes().map((t) => t.name.toLowerCase()));
  let name = newName?.trim() || `${src.name} Copy`;
  if (allNames.has(name.toLowerCase())) {
    let n = 2;
    while (allNames.has(`${name} (${n})`.toLowerCase())) n += 1;
    name = `${name} (${n})`;
  }
  return saveCustomTheme({
    name,
    base: src.base,
    tokens: { ...src.tokens },
    extraCss: src.extraCss,
  });
}

export const THEME_FILE_VERSION = 1;
export const MAX_THEME_FILE_BYTES = 256 * 1024;

export interface ThemeExportFile {
  version: number;
  name: string;
  base: BaseColorScheme;
  tokens: ThemeTokens;
  extraCss?: string;
}

export interface ParsedThemeImport {
  name: string;
  base: BaseColorScheme;
  tokens: ThemeTokens;
  extraCss?: string;
}

/** Serialize any built-in or custom theme as a portable `.minotes-theme.json` string. */
export function exportThemeJson(theme: ThemeDefinition): string {
  const payload: ThemeExportFile = {
    version: THEME_FILE_VERSION,
    name: theme.name,
    base: theme.base,
    tokens: { ...theme.tokens },
    ...(theme.extraCss?.trim() ? { extraCss: theme.extraCss.trim() } : {}),
  };
  return JSON.stringify(payload, null, 2) + "\n";
}

/** Parse and strictly validate a `.minotes-theme.json` payload before importing. */
export function parseThemeImport(rawText: string): ParsedThemeImport {
  if (rawText.length > MAX_THEME_FILE_BYTES) {
    throw new Error("Theme file is too large (max 256 KB).");
  }
  let raw: any;
  try {
    raw = JSON.parse(rawText);
  } catch {
    throw new Error("Theme file is not valid JSON.");
  }
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    throw new Error("Theme file must contain a JSON object.");
  }
  if (raw.version !== undefined && raw.version !== THEME_FILE_VERSION) {
    throw new Error(`Unsupported theme file version: ${String(raw.version)}.`);
  }
  const name = typeof raw.name === "string" ? raw.name.trim() : "";
  if (!name) {
    throw new Error("Theme file is missing a theme name.");
  }
  if (name.length > 80) {
    throw new Error("Theme name is too long (max 80 characters).");
  }
  if (raw.base !== "light" && raw.base !== "dark") {
    throw new Error("Theme file must specify base as \"light\" or \"dark\".");
  }
  if (!raw.tokens || typeof raw.tokens !== "object" || Array.isArray(raw.tokens)) {
    throw new Error("Theme file is missing a tokens object.");
  }

  const fallback = defaultTokensFor(raw.base);
  const tokens: ThemeTokens = { ...fallback };
  let validCount = 0;
  for (const key of THEME_TOKEN_KEYS) {
    if (raw.tokens[key] === undefined) continue;
    const val = typeof raw.tokens[key] === "string" ? raw.tokens[key].trim() : "";
    if (!HEX_COLOR_RE.test(val)) {
      throw new Error(`Invalid color value for ${key}: "${String(raw.tokens[key])}". Use hex like #ffffff.`);
    }
    tokens[key] = val;
    validCount += 1;
  }
  if (validCount === 0) {
    throw new Error("Theme file does not contain any valid MiNotes color tokens.");
  }

  let extraCss: string | undefined;
  if (raw.extraCss !== undefined && raw.extraCss !== null) {
    if (typeof raw.extraCss !== "string") {
      throw new Error("extraCss must be a string.");
    }
    if (raw.extraCss.trim()) extraCss = raw.extraCss.trim();
  }

  return { name, base: raw.base, tokens, ...(extraCss ? { extraCss } : {}) };
}

/** Save a validated imported theme, auto-numbering its name if one already exists. */
export function importCustomTheme(parsed: ParsedThemeImport): ThemeDefinition {
  const allNames = new Set(listThemes().map((t) => t.name.toLowerCase()));
  let name = parsed.name;
  if (allNames.has(name.toLowerCase())) {
    let n = 2;
    while (allNames.has(`${parsed.name} (${n})`.toLowerCase())) n += 1;
    name = `${parsed.name} (${n})`;
  }
  return saveCustomTheme({
    name,
    base: parsed.base,
    tokens: parsed.tokens,
    extraCss: parsed.extraCss,
  });
}

/** Delete a custom theme. If it was active, switches to its base built-in theme. */
export function deleteCustomTheme(id: string): boolean {
  if (BUILTIN_THEMES.some((b) => b.id === id)) return false;
  const current = listCustomThemes();
  const target = current.find((t) => t.id === id);
  if (!target) return false;
  const wasActive = getTheme() === id;
  saveCustomThemesList(current.filter((t) => t.id !== id));
  if (wasActive) {
    setTheme(target.base);
  } else {
    emitThemesChanged();
  }
  return true;
}

function buildThemeCss(theme: ThemeDefinition): string {
  // Default built-in dark & light live natively in styles.css with zero override.
  if (theme.id === "dark" || theme.id === "light") return "";
  const stroke = encodeURIComponent(theme.tokens["--bg-primary"]);
  const lines = THEME_TOKEN_KEYS.map((k) => `  ${k}: ${theme.tokens[k]};`);
  lines.push(`  color-scheme: ${theme.base};`);
  lines.push(
    `  --check-mark: url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 12 12'%3E%3Cpath d='M2.5 6.2l2.3 2.3 4.7-5' fill='none' stroke='${stroke}' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'/%3E%3C/svg%3E");`,
  );
  const safeId = theme.id.replace(/[^a-zA-Z0-9_-]/g, "");
  let css = `:root[data-theme-id="${safeId}"] {\n${lines.join("\n")}\n}`;
  if (theme.extraCss) {
    css += `\n${theme.extraCss}`;
  }
  return css;
}

function applyTheme(theme: ThemeDefinition) {
  if (typeof document === "undefined") return;
  document.documentElement.setAttribute("data-theme", theme.base);
  document.documentElement.setAttribute("data-theme-id", theme.id);
  document.body.classList.remove("theme-dark", "theme-light");
  document.body.classList.add(`theme-${theme.base}`);

  let styleEl = document.getElementById(STYLE_ELEMENT_ID) as HTMLStyleElement | null;
  const css = buildThemeCss(theme);
  if (css) {
    if (!styleEl) {
      styleEl = document.createElement("style");
      styleEl.id = STYLE_ELEMENT_ID;
      // Insert before any user CSS snippets so snippets can still override custom themes.
      const firstSnippet = document.head.querySelector("style[data-minotes-snippet]");
      if (firstSnippet) {
        document.head.insertBefore(styleEl, firstSnippet);
      } else {
        document.head.appendChild(styleEl);
      }
    }
    styleEl.textContent = css;
  } else if (styleEl) {
    styleEl.textContent = "";
  }
  emitThemesChanged();
}

/** Active theme ID (e.g. "dark", "light", "light2", or a custom theme id). */
export function getTheme(): string {
  try {
    const saved = localStorage.getItem(STORAGE_THEME);
    if (saved && findTheme(saved)) return saved;
  } catch {
    /* ignore */
  }
  return "dark";
}

/** Active ThemeDefinition (always resolves; falls back to Dark). */
export function getActiveThemeDefinition(): ThemeDefinition {
  return findTheme(getTheme()) ?? BUILTIN_THEMES[0];
}

export function setTheme(themeId: string) {
  const def = findTheme(themeId) ?? BUILTIN_THEMES[0];
  try {
    localStorage.setItem(STORAGE_THEME, def.id);
    localStorage.setItem(def.base === "light" ? STORAGE_LAST_LIGHT : STORAGE_LAST_DARK, def.id);
  } catch {
    /* ignore */
  }
  applyTheme(def);
}

/** Toggle between dark and light, remembering the user's last dark/light theme (e.g. light2 <-> dark). */
export function toggleTheme() {
  const cur = getActiveThemeDefinition();
  const targetBase: BaseColorScheme = cur.base === "dark" ? "light" : "dark";
  let nextId: string = targetBase;
  try {
    const remembered = localStorage.getItem(targetBase === "light" ? STORAGE_LAST_LIGHT : STORAGE_LAST_DARK);
    if (remembered) {
      const def = findTheme(remembered);
      if (def && def.base === targetBase) nextId = def.id;
    }
  } catch {
    /* ignore */
  }
  setTheme(nextId);
}

export function initTheme() {
  applyTheme(getActiveThemeDefinition());
}

// ── Following the theme from canvases (graph, whiteboard) ──

/** The base color scheme ("dark" | "light") the document shows right now. */
export function currentTheme(): BaseColorScheme {
  return document.documentElement.getAttribute("data-theme") === "light" ? "light" : "dark";
}

/** Calls `cb` whenever the theme or its tokens change; returns the unsubscribe function. */
export function onThemeChange(cb: () => void): () => void {
  const mo = new MutationObserver(cb);
  mo.observe(document.documentElement, {
    attributes: true,
    attributeFilter: ["data-theme", "data-theme-id"],
  });
  window.addEventListener(THEMES_CHANGED_EVENT, cb);
  return () => {
    mo.disconnect();
    window.removeEventListener(THEMES_CHANGED_EVENT, cb);
  };
}

/** React hook: the current base scheme ("dark" | "light"), re-rendering when the theme changes. */
export function useAppTheme(): BaseColorScheme {
  return useSyncExternalStore(onThemeChange, currentTheme, () => "dark");
}

/** A theme colour (CSS custom property on :root), e.g. themeColor("--accent"). */
export function themeColor(name: string, fallback: string): string {
  const v = getComputedStyle(document.documentElement).getPropertyValue(name).trim();
  return v || fallback;
}
