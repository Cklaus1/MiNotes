import { useId, useRef, useState, useEffect } from "react";
import Modal from "./Modal";
import Icon from "./Icon";
import { confirmDialog } from "../lib/confirm";
import { showToast } from "../lib/toast";
import { exportFileName, saveExport } from "../lib/exportFile";
import { errorMessage } from "../lib/errors";
import {
  BUILTIN_THEMES,
  MAX_THEME_FILE_BYTES,
  THEME_TOKEN_KEYS,
  TOKEN_LABELS,
  THEMES_CHANGED_EVENT,
  deleteCustomTheme,
  duplicateTheme,
  exportThemeJson,
  getActiveThemeDefinition,
  getTheme,
  importCustomTheme,
  listThemes,
  parseThemeImport,
  saveCustomTheme,
  setTheme,
  type BaseColorScheme,
  type ThemeDefinition,
  type ThemeTokenKey,
  type ThemeTokens,
} from "../lib/theme";
import "./themes.css";

interface Props {
  onClose: () => void;
}

const HEX_RE = /^#[0-9a-fA-F]{6}$/;

export default function ThemeManagerDialog({ onClose }: Props) {
  const [themes, setThemes] = useState<ThemeDefinition[]>(() => listThemes());
  const [activeId, setActiveId] = useState<string>(() => getTheme());
  const [editing, setEditing] = useState<{
    id?: string;
    name: string;
    base: BaseColorScheme;
    tokens: ThemeTokens;
    extraCss: string;
  } | null>(null);
  const [error, setError] = useState<string | null>(null);
  const fileInputRef = useRef<HTMLInputElement>(null);

  const nameId = useId();
  const baseId = useId();
  const cssId = useId();
  const errorId = useId();

  useEffect(() => {
    const sync = () => {
      setThemes(listThemes());
      setActiveId(getTheme());
    };
    window.addEventListener(THEMES_CHANGED_EVENT, sync);
    return () => window.removeEventListener(THEMES_CHANGED_EVENT, sync);
  }, []);

  const builtins = themes.filter((t) => t.builtin);
  const customs = themes.filter((t) => !t.builtin);

  const startNew = (from?: ThemeDefinition) => {
    const src = from ?? getActiveThemeDefinition();
    setEditing({
      name: "",
      base: src.base,
      tokens: { ...src.tokens },
      extraCss: src.extraCss ?? "",
    });
    setError(null);
  };

  const startEdit = (t: ThemeDefinition) => {
    setEditing({
      id: t.id,
      name: t.name,
      base: t.base,
      tokens: { ...t.tokens },
      extraCss: t.extraCss ?? "",
    });
    setError(null);
  };

  const handleDuplicate = (t: ThemeDefinition) => {
    const copy = duplicateTheme(t.id);
    setThemes(listThemes());
    startEdit(copy);
    showToast(`Created custom theme “${copy.name}”`);
  };

  const handleExport = async (t: ThemeDefinition) => {
    const filename = exportFileName(t.name, "minotes-theme.json", "theme");
    await saveExport(filename, exportThemeJson(t), `Theme “${t.name}”`, "application/json");
  };

  const handleImportFile = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    e.target.value = "";
    if (!file) return;
    if (file.size > MAX_THEME_FILE_BYTES) {
      showToast("Couldn't import theme: file is larger than 256 KB.", 6000);
      return;
    }
    try {
      const text = await file.text();
      const parsed = parseThemeImport(text);
      if (parsed.extraCss) {
        const ok = await confirmDialog({
          title: `Import “${parsed.name}” with custom CSS?`,
          message: "This theme file includes custom CSS rules in addition to color tokens. Only import custom CSS from sources you trust.",
          confirmLabel: "Import & apply",
        });
        if (!ok) return;
      }
      const saved = importCustomTheme(parsed);
      setTheme(saved.id);
      setThemes(listThemes());
      setActiveId(saved.id);
      showToast(`Imported and applied theme “${saved.name}”`);
    } catch (err) {
      showToast(`Couldn't import theme: ${errorMessage(err)}`, 7000);
    }
  };

  const handleDelete = async (t: ThemeDefinition) => {
    const ok = await confirmDialog({
      title: `Delete theme “${t.name}”?`,
      message: "This custom theme will be permanently removed. Built-in themes are never affected.",
      confirmLabel: "Delete theme",
      danger: true,
    });
    if (!ok) return;
    deleteCustomTheme(t.id);
    setThemes(listThemes());
    setActiveId(getTheme());
    showToast(`Deleted theme “${t.name}”`);
  };

  const handleSave = (applyAfter: boolean) => {
    if (!editing) return;
    const trimmed = editing.name.trim();
    if (!trimmed) {
      setError("Give this theme a name.");
      return;
    }
    const nameClash = themes.some(
      (t) => t.id !== editing.id && t.name.toLowerCase() === trimmed.toLowerCase(),
    );
    if (nameClash) {
      setError(`A theme named “${trimmed}” already exists.`);
      return;
    }
    try {
      const saved = saveCustomTheme({
        id: editing.id,
        name: trimmed,
        base: editing.base,
        tokens: editing.tokens,
        extraCss: editing.extraCss,
      });
      if (applyAfter) {
        setTheme(saved.id);
      }
      setThemes(listThemes());
      setActiveId(getTheme());
      setEditing(null);
      setError(null);
      showToast(applyAfter ? `Applied theme “${saved.name}”` : `Saved theme “${saved.name}”`);
    } catch (e) {
      setError(String(e));
    }
  };

  const updateToken = (key: ThemeTokenKey, value: string) => {
    if (!editing) return;
    setEditing({
      ...editing,
      tokens: { ...editing.tokens, [key]: value },
    });
  };

  const copyPreset = (presetId: string) => {
    const src = BUILTIN_THEMES.find((b) => b.id === presetId);
    if (!src || !editing) return;
    setEditing({
      ...editing,
      base: src.base,
      tokens: { ...src.tokens },
    });
  };

  const renderCard = (t: ThemeDefinition) => {
    const isActive = t.id === activeId;
    return (
      <div
        key={t.id}
        className={`theme-mgr-card${isActive ? " active" : ""}`}
        data-testid={`theme-card-${t.id}`}
      >
        <div className="theme-mgr-info">
          <span className="theme-mgr-swatches" aria-hidden="true">
            <span className="theme-mgr-swatch" style={{ background: t.tokens["--bg-primary"] }} />
            <span className="theme-mgr-swatch" style={{ background: t.tokens["--bg-secondary"] }} />
            <span className="theme-mgr-swatch" style={{ background: t.tokens["--text-primary"] }} />
            <span className="theme-mgr-swatch" style={{ background: t.tokens["--accent"] }} />
          </span>
          <div className="theme-mgr-meta">
            <div className="theme-mgr-name-row">
              <span className="theme-mgr-name">{t.name}</span>
              <span className="theme-mgr-badge">{t.base === "light" ? "Light" : "Dark"}</span>
              {isActive && (
                <span className="theme-mgr-badge active">
                  <Icon name="check" size={11} /> Active
                </span>
              )}
            </div>
          </div>
        </div>
        <div className="theme-mgr-actions">
          {!isActive && (
            <button
              type="button"
              className="btn btn-sm btn-primary"
              onClick={() => { setTheme(t.id); setActiveId(t.id); }}
              data-testid={`theme-use-${t.id}`}
            >
              Use
            </button>
          )}
          <button
            type="button"
            className="btn btn-sm"
            onClick={() => handleDuplicate(t)}
            title={`Duplicate “${t.name}” into a custom theme`}
          >
            <Icon name="copy" size={13} /> Duplicate
          </button>
          <button
            type="button"
            className="btn btn-sm"
            onClick={() => { void handleExport(t); }}
            title={`Export “${t.name}” as a shareable .minotes-theme.json file`}
            data-testid={`theme-export-${t.id}`}
          >
            <Icon name="external" size={13} /> Export
          </button>
          {!t.builtin && (
            <>
              <button
                type="button"
                className="btn btn-sm"
                onClick={() => startEdit(t)}
                aria-label={`Edit ${t.name}`}
              >
                <Icon name="pencil" size={13} /> Edit
              </button>
              <button
                type="button"
                className="btn btn-sm btn-danger"
                onClick={() => handleDelete(t)}
                aria-label={`Delete ${t.name}`}
              >
                <Icon name="trash" size={13} />
              </button>
            </>
          )}
        </div>
      </div>
    );
  };

  if (editing) {
    return (
      <Modal
        title={editing.id ? `Edit theme “${editing.name || "Untitled"}”` : "New custom theme"}
        onClose={() => { setEditing(null); setError(null); }}
        wide
        testId="theme-editor-dialog"
      >
        <div className="nb-field">
          <label className="nb-label" htmlFor={nameId}>Theme name</label>
          <input
            id={nameId}
            className="search-input"
            value={editing.name}
            onChange={(e) => { setEditing({ ...editing, name: e.target.value }); setError(null); }}
            placeholder="e.g. Warm Paper"
            aria-invalid={!!error}
            aria-describedby={error ? errorId : undefined}
            autoFocus
            data-testid="theme-editor-name"
          />
        </div>

        <div className="nb-field">
          <label className="nb-label" htmlFor={baseId}>Base appearance</label>
          <select
            id={baseId}
            className="settings-select"
            value={editing.base}
            onChange={(e) => setEditing({ ...editing, base: e.target.value as BaseColorScheme })}
            data-testid="theme-editor-base"
          >
            <option value="light">Light (light scrollbars, syntax &amp; canvas)</option>
            <option value="dark">Dark (dark scrollbars, syntax &amp; canvas)</option>
          </select>
        </div>

        <div className="nb-field">
          <span className="nb-label">Start from preset</span>
          <div className="theme-preset-row">
            {BUILTIN_THEMES.map((b) => (
              <button
                key={b.id}
                type="button"
                className="btn btn-sm"
                onClick={() => copyPreset(b.id)}
              >
                {b.name}
              </button>
            ))}
          </div>
        </div>

        <div className="nb-field">
          <span className="nb-label">Colors</span>
          <div className="theme-editor-grid">
            {THEME_TOKEN_KEYS.map((key) => {
              const val = editing.tokens[key];
              const pickerVal = HEX_RE.test(val) ? val : "#888888";
              const fieldId = `token-${key}`;
              return (
                <div key={key} className="theme-token-row">
                  <label className="theme-token-label" htmlFor={fieldId}>
                    {TOKEN_LABELS[key]}
                  </label>
                  <div className="theme-token-controls">
                    <input
                      type="color"
                      className="theme-color-picker"
                      value={pickerVal}
                      aria-label={`${TOKEN_LABELS[key]} color picker`}
                      onChange={(e) => updateToken(key, e.target.value)}
                    />
                    <input
                      id={fieldId}
                      type="text"
                      className="theme-hex-input"
                      value={val}
                      onChange={(e) => updateToken(key, e.target.value)}
                      spellCheck={false}
                    />
                  </div>
                </div>
              );
            })}
          </div>
        </div>

        <div className="nb-field">
          <label className="nb-label" htmlFor={cssId}>Extra CSS (optional)</label>
          <textarea
            id={cssId}
            className="theme-extra-css"
            value={editing.extraCss}
            onChange={(e) => setEditing({ ...editing, extraCss: e.target.value })}
            placeholder=":root { font-family: -apple-system, BlinkMacSystemFont, sans-serif; }"
            spellCheck={false}
          />
        </div>

        {error && (
          <div id={errorId} className="nb-field-error" role="alert">
            {error}
          </div>
        )}

        <div className="nb-modal-actions">
          <button type="button" className="btn btn-sm" onClick={() => { setEditing(null); setError(null); }}>
            Back
          </button>
          <button type="button" className="btn btn-sm" onClick={() => handleSave(false)}>
            Save
          </button>
          <button
            type="button"
            className="btn btn-sm btn-primary"
            onClick={() => handleSave(true)}
            data-testid="theme-editor-save-apply"
          >
            Save &amp; Apply
          </button>
        </div>
      </Modal>
    );
  }

  return (
    <Modal title="Themes" onClose={onClose} wide testId="theme-manager-dialog">
      <div className="theme-mgr-toolbar">
        <span className="theme-mgr-hint">
          App-wide themes apply across every notebook. Built-in themes stay untouched.
        </span>
        <div className="theme-mgr-actions">
          <input
            ref={fileInputRef}
            type="file"
            accept=".json,.minotes-theme.json,application/json"
            onChange={handleImportFile}
            style={{ display: "none" }}
            aria-hidden="true"
            tabIndex={-1}
            data-testid="theme-mgr-import-input"
          />
          <button
            type="button"
            className="btn btn-sm"
            onClick={() => fileInputRef.current?.click()}
            data-testid="theme-mgr-import"
          >
            Import…
          </button>
          <button
            type="button"
            className="btn btn-sm btn-primary"
            onClick={() => startNew()}
            data-testid="theme-mgr-new"
          >
            <Icon name="plus" size={13} /> New custom theme
          </button>
        </div>
      </div>

      <div className="theme-mgr-group-title">Built-in</div>
      <div className="theme-mgr-list">
        {builtins.map(renderCard)}
      </div>

      <div className="theme-mgr-group-title">Custom ({customs.length})</div>
      {customs.length === 0 ? (
        <div className="theme-mgr-hint">
          No custom themes yet — duplicate any built-in theme or click “New custom theme” to make your own.
        </div>
      ) : (
        <div className="theme-mgr-list">
          {customs.map(renderCard)}
        </div>
      )}

      <div className="nb-modal-actions">
        <button type="button" className="btn btn-sm" onClick={onClose}>
          Done
        </button>
      </div>
    </Modal>
  );
}
