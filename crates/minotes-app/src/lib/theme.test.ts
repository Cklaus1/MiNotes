import { beforeEach, describe, expect, it, vi } from "vitest";
import {
  BUILTIN_THEMES,
  currentTheme,
  deleteCustomTheme,
  duplicateTheme,
  getTheme,
  initTheme,
  listCustomThemes,
  listThemes,
  onThemeChange,
  saveCustomTheme,
  setTheme,
  toggleTheme,
} from "./theme";

function hexToRgb(hex: string): [number, number, number] {
  const clean = hex.replace("#", "");
  return [
    parseInt(clean.slice(0, 2), 16),
    parseInt(clean.slice(2, 4), 16),
    parseInt(clean.slice(4, 6), 16),
  ];
}

function relativeLuminance(hex: string): number {
  const [r, g, b] = hexToRgb(hex).map((v) => {
    const c = v / 255;
    return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

function contrastRatio(a: string, b: string): number {
  const la = relativeLuminance(a);
  const lb = relativeLuminance(b);
  return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
}

describe("theme registry and custom themes", () => {
  beforeEach(() => {
    localStorage.clear();
    document.documentElement.removeAttribute("data-theme");
    document.documentElement.removeAttribute("data-theme-id");
    document.body.className = "";
    document.getElementById("minotes-active-theme")?.remove();
  });

  it("includes dark, light, and macOS light2 built-in themes with WCAG AA contrast", () => {
    const ids = BUILTIN_THEMES.map((t) => t.id);
    expect(ids).toEqual(["dark", "light", "light2"]);

    const light2 = BUILTIN_THEMES.find((t) => t.id === "light2")!;
    expect(light2.base).toBe("light");
    expect(light2.tokens["--bg-primary"]).toBe("#ffffff");

    // Every foreground token in light2 clears WCAG AA (4.5:1) on all three backgrounds.
    const bgs = [
      light2.tokens["--bg-primary"],
      light2.tokens["--bg-secondary"],
      light2.tokens["--bg-surface"],
    ];
    const fgs = [
      light2.tokens["--text-primary"],
      light2.tokens["--text-secondary"],
      light2.tokens["--text-muted"],
      light2.tokens["--accent"],
      light2.tokens["--success"],
      light2.tokens["--warning"],
      light2.tokens["--danger"],
    ];
    for (const bg of bgs) {
      for (const fg of fgs) {
        expect(contrastRatio(fg, bg), `${fg} on ${bg}`).toBeGreaterThanOrEqual(4.5);
      }
    }
  });

  it("applies light2 with light base scheme and remembers it across Ctrl+Shift+T toggles", () => {
    initTheme();
    expect(getTheme()).toBe("dark");
    expect(currentTheme()).toBe("dark");

    setTheme("light2");
    expect(getTheme()).toBe("light2");
    expect(currentTheme()).toBe("light");
    expect(document.documentElement.getAttribute("data-theme")).toBe("light");
    expect(document.documentElement.getAttribute("data-theme-id")).toBe("light2");
    expect(document.body.classList.contains("theme-light")).toBe(true);
    expect(document.getElementById("minotes-active-theme")?.textContent).toContain("--bg-primary: #ffffff;");

    // Toggle dark -> returns to dark, toggle again -> returns to light2 (not plain light).
    toggleTheme();
    expect(getTheme()).toBe("dark");
    expect(document.getElementById("minotes-active-theme")?.textContent).toBe("");

    toggleTheme();
    expect(getTheme()).toBe("light2");
    expect(currentTheme()).toBe("light");
  });

  it("creates, duplicates, edits live, and deletes custom themes without touching built-ins", () => {
    const cb = vi.fn();
    const unsub = onThemeChange(cb);

    const copy = duplicateTheme("light2", "Warm Paper");
    expect(copy.builtin).toBe(false);
    expect(copy.base).toBe("light");
    expect(listCustomThemes()).toHaveLength(1);
    expect(listThemes().map((t) => t.id)).toContain(copy.id);

    setTheme(copy.id);
    expect(getTheme()).toBe(copy.id);
    expect(document.documentElement.getAttribute("data-theme-id")).toBe(copy.id);

    // Editing the active theme updates the live <style> tag and notifies listeners.
    cb.mockClear();
    const edited = saveCustomTheme({
      id: copy.id,
      name: "Warm Paper",
      base: "light",
      tokens: { ...copy.tokens, "--bg-primary": "#fbf8f1" },
      extraCss: ".sidebar { border-right-width: 1px; }",
    });
    expect(edited.id).toBe(copy.id);
    const css = document.getElementById("minotes-active-theme")?.textContent ?? "";
    expect(css).toContain("--bg-primary: #fbf8f1;");
    expect(css).toContain(".sidebar { border-right-width: 1px; }");
    expect(cb).toHaveBeenCalled();

    // Built-in themes cannot be deleted.
    expect(deleteCustomTheme("light2")).toBe(false);
    expect(deleteCustomTheme("light")).toBe(false);

    // Deleting the active custom theme falls back to its base built-in theme.
    expect(deleteCustomTheme(copy.id)).toBe(true);
    expect(listCustomThemes()).toHaveLength(0);
    expect(getTheme()).toBe("light");

    unsub();
  });
});
