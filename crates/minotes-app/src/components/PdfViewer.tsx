import { useState, useEffect, useRef, useCallback } from "react";
import * as pdfjs from "pdfjs-dist";
import * as api from "../lib/api";
import { addRecentPdf, pdfDisplayName } from "../lib/pdfFiles";
import { coveredAbove } from "../lib/layers";
import {
  type PdfPlacement,
  type PdfStampKind,
  type SavedSignatures,
  buildPdfFromJpegPages,
  clampPlacement,
  computeSha256Hex,
  dataUrlToUint8Array,
  formatSignedFilename,
  loadSavedSignatures,
  saveSavedSignatures,
} from "../lib/pdfSign";
import { getIdVaultAutofill } from "../lib/idVault";
import { showToast } from "../lib/toast";
import PdfSignPad from "./PdfSignPad";

pdfjs.GlobalWorkerOptions.workerSrc = new URL(
  "pdfjs-dist/build/pdf.worker.mjs",
  import.meta.url,
).toString();

interface Props {
  filePath: string;
  onClose: () => void;
  onBlockLink?: (highlightId: string) => void;
}

const COLORS = ["yellow", "red", "green", "blue", "purple"];

const COLOR_MAP: Record<string, string> = {
  yellow: "rgba(255, 235, 59, 0.35)",
  red: "rgba(244, 67, 54, 0.30)",
  green: "rgba(76, 175, 80, 0.30)",
  blue: "rgba(33, 150, 243, 0.30)",
  purple: "rgba(156, 39, 176, 0.30)",
};

export default function PdfViewer({ filePath, onClose, onBlockLink }: Props) {
  const [pdfDoc, setPdfDoc] = useState<pdfjs.PDFDocumentProxy | null>(null);
  const [pageNum, setPageNum] = useState(1);
  const [numPages, setNumPages] = useState(0);
  const [scale, setScale] = useState(1.2);
  const [highlights, setHighlights] = useState<api.Highlight[]>([]);
  const [selectedColor, setSelectedColor] = useState("yellow");
  const [editingHighlight, setEditingHighlight] = useState<api.Highlight | null>(null);
  const [noteText, setNoteText] = useState("");
  const [contextMenu, setContextMenu] = useState<{ x: number; y: number; highlight: api.Highlight } | null>(null);
  const [pageInput, setPageInput] = useState("");
  const [loadError, setLoadError] = useState<string | null>(null);
  const [signMode, setSignMode] = useState(false);
  const [activeStamp, setActiveStamp] = useState<PdfStampKind>("signature");
  const [customStampText, setCustomStampText] = useState("");
  const [savedSigs, setSavedSigs] = useState<SavedSignatures>(() => loadSavedSignatures());
  const [placements, setPlacements] = useState<PdfPlacement[]>([]);
  const [exportingSigned, setExportingSigned] = useState(false);
  const [lastDigest, setLastDigest] = useState("");
  const [acroFormFields, setAcroFormFields] = useState<Array<{ id: string; type: "text" | "checkbox"; rect: { x: number; y: number; w: number; h: number }; value: string; checked: boolean }>>([]);

  const canvasRef = useRef<HTMLCanvasElement>(null);
  const overlayRef = useRef<HTMLCanvasElement>(null);
  // pdf.js text layer: transparent, positioned text over the page, so text can
  // be selected (and highlighted) like in any PDF reader.
  const textLayerRef = useRef<HTMLDivElement>(null);
  const containerRef = useRef<HTMLDivElement>(null);

  // Load PDF — destroy the previous document (and its worker resources) on
  // file change / unmount.
  useEffect(() => {
    let cancelled = false;
    let loadingTask: pdfjs.PDFDocumentLoadingTask | null = null;
    setLoadError(null);
    setNumPages(0);
    (async () => {
      try {
        // Desktop: bytes over IPC (the webview can't fetch a filesystem path).
        // Browser mode: readPdfFile returns null and filePath is loaded as a URL.
        const data = await api.readPdfFile(filePath);
        if (cancelled) return;
        loadingTask = pdfjs.getDocument(data ? { data } : filePath);
        const doc = await loadingTask.promise;
        if (cancelled) return;
        setPdfDoc(doc);
        setNumPages(doc.numPages);
        setPageNum(1);
        setPageInput("1");
        void addRecentPdf(filePath);
      } catch (err: any) {
        if (cancelled) return;
        console.error("Failed to load PDF:", err);
        setLoadError(typeof err === "string" ? err : err?.message ?? String(err));
      }
    })();
    return () => {
      cancelled = true;
      setPdfDoc(null);
      // Destroys the PDFDocumentProxy too, if loading finished.
      void loadingTask?.destroy();
    };
  }, [filePath]);

  // Load highlights
  const loadHighlights = useCallback(async () => {
    try {
      const hl = await api.getHighlights(filePath);
      setHighlights(hl);
    } catch (err) {
      console.error("Failed to load highlights:", err);
    }
  }, [filePath]);

  useEffect(() => {
    loadHighlights();
  }, [loadHighlights]);

  // Render page. Highlights live on a separate overlay canvas, so they are
  // intentionally NOT a dependency here — changing a highlight only redraws
  // the overlay. In-flight render tasks are cancelled before a new one starts.
  const drawHighlightsRef = useRef<() => void>(() => {});
  useEffect(() => {
    if (!pdfDoc || !canvasRef.current || !overlayRef.current) return;
    let cancelled = false;
    let renderTask: ReturnType<pdfjs.PDFPageProxy["render"]> | null = null;
    let textLayer: pdfjs.TextLayer | null = null;

    const renderPage = async () => {
      const page = await pdfDoc.getPage(pageNum);
      if (cancelled) return;
      const viewport = page.getViewport({ scale });
      const canvas = canvasRef.current;
      const overlay = overlayRef.current;
      if (!canvas || !overlay) return;

      canvas.width = viewport.width;
      canvas.height = viewport.height;
      overlay.width = viewport.width;
      overlay.height = viewport.height;
      // Resizing clears the overlay; repaint highlights right away.
      drawHighlightsRef.current();

      // The text layer sizes itself from --scale-factor (pdf.js CSS contract).
      const textDiv = textLayerRef.current;
      if (textDiv) {
        textDiv.replaceChildren();
        textDiv.style.setProperty("--scale-factor", String(scale));
        textDiv.style.setProperty("--total-scale-factor", String(scale));
        textLayer = new pdfjs.TextLayer({ textContentSource: page.streamTextContent(), container: textDiv, viewport });
      }

      renderTask = page.render({ canvas, viewport });
      await renderTask.promise;
      if (cancelled) return;
      await textLayer?.render();
      if (textDiv && !cancelled) textDiv.dataset.ready = "1";

      // Detect AcroForm fields (fillable PDF forms)
      try {
        const annotations = await page.getAnnotations();
        const formFields: typeof acroFormFields = [];
        for (const ann of annotations) {
          if (ann.fieldType === "Tx" || ann.fieldType === "Btn" || ann.subtype === "Widget") {
            const rect = (ann as any).rect;
            if (rect && Array.isArray(rect) && rect.length === 4) {
              const fieldType = ann.fieldType === "Btn" ? "checkbox" : "text";
              const [vx1, vy1, vx2, vy2] = viewport.convertToViewportRectangle(rect);
              const x = Math.min(vx1, vx2);
              const y = Math.min(vy1, vy2);
              const w = Math.max(12, Math.abs(vx2 - vx1));
              const h = Math.max(12, Math.abs(vy2 - vy1));
              formFields.push({
                id: String((ann as any).id ?? `${pageNum}-${formFields.length}`),
                type: fieldType as "text" | "checkbox",
                rect: { x, y, w, h },
                value: String((ann as any).fieldValue ?? ""),
                checked: (ann as any).fieldValue === "On" || (ann as any).fieldValue === "Yes",
              });
            }
          }
        }
        if (!cancelled) setAcroFormFields(formFields);
      } catch {
        if (!cancelled) setAcroFormFields([]);
      }
    };

    renderPage().catch((err) => {
      if (err?.name !== "RenderingCancelledException" && !cancelled) {
        console.error("Failed to render PDF page:", err);
      }
    });
    return () => {
      cancelled = true;
      renderTask?.cancel();
      textLayer?.cancel();
      if (textLayerRef.current) delete textLayerRef.current.dataset.ready;
    };
  }, [pdfDoc, pageNum, scale]);

  // Draw highlights on overlay canvas
  const drawHighlights = useCallback(() => {
    const overlay = overlayRef.current;
    if (!overlay) return;
    const ctx = overlay.getContext("2d")!;
    ctx.clearRect(0, 0, overlay.width, overlay.height);

    const pageHighlights = highlights.filter((h) => h.page_num === pageNum);
    for (const h of pageHighlights) {
      ctx.fillStyle = COLOR_MAP[h.color] || COLOR_MAP.yellow;
      ctx.fillRect(h.x * scale, h.y * scale, h.width * scale, h.height * scale);
      // Border for selected/editing
      if (editingHighlight?.id === h.id) {
        ctx.strokeStyle = "var(--accent, #89b4fa)";
        ctx.lineWidth = 2;
        ctx.strokeRect(h.x * scale, h.y * scale, h.width * scale, h.height * scale);
      }
    }
  }, [highlights, pageNum, scale, editingHighlight]);

  drawHighlightsRef.current = drawHighlights;
  useEffect(() => {
    drawHighlights();
  }, [drawHighlights]);

  // Handle mouse selection on overlay to create a highlight
  const handleMouseUp = useCallback(async () => {
    const selection = window.getSelection();
    if (!selection || selection.isCollapsed || !overlayRef.current) return;

    const range = selection.getRangeAt(0);
    const rect = range.getBoundingClientRect();
    const overlayRect = overlayRef.current.getBoundingClientRect();

    const x = (rect.left - overlayRect.left) / scale;
    const y = (rect.top - overlayRect.top) / scale;
    const width = rect.width / scale;
    const height = rect.height / scale;

    if (width < 2 || height < 2) return;

    const text = selection.toString().trim();
    selection.removeAllRanges();

    try {
      await api.createHighlight(
        filePath,
        pageNum,
        x,
        y,
        width,
        height,
        selectedColor,
        text || undefined,
        undefined,
      );
      await loadHighlights();
    } catch (err) {
      console.error("Failed to create highlight:", err);
    }
  }, [filePath, pageNum, scale, selectedColor, loadHighlights]);

  // Handle click on overlay to select existing highlight
  const handleOverlayClick = useCallback(
    (e: React.MouseEvent<HTMLElement>) => {
      const overlay = overlayRef.current;
      if (!overlay) return;
      // A click that ended a text selection is not a click on a highlight.
      if (window.getSelection()?.isCollapsed === false) return;
      const rect = overlay.getBoundingClientRect();
      const cx = (e.clientX - rect.left) / scale;
      const cy = (e.clientY - rect.top) / scale;

      const pageHighlights = highlights.filter((h) => h.page_num === pageNum);
      const clicked = pageHighlights.find(
        (h) =>
          cx >= h.x && cx <= h.x + h.width && cy >= h.y && cy <= h.y + h.height,
      );

      if (clicked) {
        setEditingHighlight(clicked);
        setNoteText(clicked.note || "");
      } else {
        setEditingHighlight(null);
        setContextMenu(null);
      }
    },
    [highlights, pageNum, scale],
  );

  // Context menu on right-click
  const handleContextMenu = useCallback(
    (e: React.MouseEvent<HTMLElement>) => {
      e.preventDefault();
      const overlay = overlayRef.current;
      if (!overlay) return;
      const rect = overlay.getBoundingClientRect();
      const cx = (e.clientX - rect.left) / scale;
      const cy = (e.clientY - rect.top) / scale;

      const pageHighlights = highlights.filter((h) => h.page_num === pageNum);
      const clicked = pageHighlights.find(
        (h) =>
          cx >= h.x && cx <= h.x + h.width && cy >= h.y && cy <= h.y + h.height,
      );

      if (clicked) {
        setContextMenu({ x: e.clientX, y: e.clientY, highlight: clicked });
      }
    },
    [highlights, pageNum, scale],
  );

  const handleDeleteHighlight = useCallback(async () => {
    if (!contextMenu) return;
    try {
      await api.deleteHighlight(contextMenu.highlight.id);
      setContextMenu(null);
      if (editingHighlight?.id === contextMenu.highlight.id) {
        setEditingHighlight(null);
      }
      await loadHighlights();
    } catch (err) {
      console.error("Failed to delete highlight:", err);
    }
  }, [contextMenu, editingHighlight, loadHighlights]);

  const handleSaveNote = useCallback(async () => {
    if (!editingHighlight) return;
    try {
      await api.updateHighlightNote(editingHighlight.id, noteText);
      setEditingHighlight(null);
      await loadHighlights();
    } catch (err) {
      console.error("Failed to update note:", err);
    }
  }, [editingHighlight, noteText, loadHighlights]);

  const goToPage = useCallback(
    (n: number) => {
      const p = Math.max(1, Math.min(numPages, n));
      setPageNum(p);
      setPageInput(String(p));
    },
    [numPages],
  );

  const handlePageInputKeyDown = (e: React.KeyboardEvent<HTMLInputElement>) => {
    if (e.key === "Enter") {
      const n = parseInt(pageInput, 10);
      if (!isNaN(n)) goToPage(n);
    }
  };

  // Keyboard shortcuts
  useEffect(() => {
    const handler = (e: KeyboardEvent) => {
      // A dialog, menu or panel over the viewer gets Esc.
      if (e.key === "Escape" && coveredAbove("canvas")) return;
      if (e.key === "Escape") {
        e.preventDefault();
        if (contextMenu) {
          setContextMenu(null);
        } else if (editingHighlight) {
          setEditingHighlight(null);
        } else {
          onClose();
        }
      }
      if (e.key === "ArrowLeft" || e.key === "ArrowUp") {
        goToPage(pageNum - 1);
      }
      if (e.key === "ArrowRight" || e.key === "ArrowDown") {
        goToPage(pageNum + 1);
      }
      if ((e.metaKey || e.ctrlKey) && e.key === "=") {
        e.preventDefault();
        setScale((s) => Math.min(s + 0.2, 4));
      }
      if ((e.metaKey || e.ctrlKey) && e.key === "-") {
        e.preventDefault();
        setScale((s) => Math.max(s - 0.2, 0.4));
      }
    };
    window.addEventListener("keydown", handler);
    return () => window.removeEventListener("keydown", handler);
  }, [pageNum, goToPage, onClose, contextMenu, editingHighlight]);

  const handleSaveSig = (kind: "signature" | "initials", dataUrl: string) => {
    const next: SavedSignatures = {
      ...savedSigs,
      ...(kind === "signature" ? { signatureDataUrl: dataUrl } : { initialsDataUrl: dataUrl }),
    };
    setSavedSigs(next);
    saveSavedSignatures(next);
    setActiveStamp(kind);
    showToast(`Saved ${kind} — click anywhere on the PDF page to place it.`);
  };

  const handleSignOverlayClick = (e: React.MouseEvent<HTMLDivElement>) => {
    if (!signMode) return;
    const rect = e.currentTarget.getBoundingClientRect();
    if (!rect.width || !rect.height) return;
    const cx = (e.clientX - rect.left) / rect.width;
    const cy = (e.clientY - rect.top) / rect.height;
    let text = "";
    let dataUrl = "";
    let wPct = 0.24;
    let hPct = 0.08;
    if (activeStamp === "signature") {
      if (!savedSigs.signatureDataUrl) {
        showToast("Draw and save your signature in the right panel first.");
        return;
      }
      dataUrl = savedSigs.signatureDataUrl;
    } else if (activeStamp === "initials") {
      if (!savedSigs.initialsDataUrl) {
        showToast("Draw and save your initials in the right panel first.");
        return;
      }
      dataUrl = savedSigs.initialsDataUrl;
      wPct = 0.12;
      hPct = 0.06;
    } else if (activeStamp === "date") {
      text = new Date().toISOString().slice(0, 10);
      wPct = 0.16;
      hPct = 0.04;
    } else if (activeStamp === "check") {
      text = "✓";
      wPct = 0.05;
      hPct = 0.04;
    } else {
      text = customStampText.trim() || savedSigs.signerName || "Text";
      wPct = 0.24;
      hPct = 0.045;
    }
    const placed = clampPlacement({
      id: `plc_${Date.now()}_${Math.random().toString(36).slice(2, 6)}`,
      pageNum,
      kind: activeStamp,
      xPct: cx - wPct / 2,
      yPct: cy - hPct / 2,
      wPct,
      hPct,
      text,
      dataUrl,
    });
    setPlacements((prev) => [...prev, placed]);
  };

  const handleFlattenExportSigned = async () => {
    if (!pdfDoc) return;
    setExportingSigned(true);
    try {
      const jpegPages = [];
      for (let p = 1; p <= pdfDoc.numPages; p++) {
        const page = await pdfDoc.getPage(p);
        const vp1 = page.getViewport({ scale: 1 });
        const vp2 = page.getViewport({ scale: 2 });
        const off = document.createElement("canvas");
        off.width = Math.round(vp2.width);
        off.height = Math.round(vp2.height);
        const ctx = off.getContext("2d")!;
        ctx.fillStyle = "#ffffff";
        ctx.fillRect(0, 0, off.width, off.height);
        await page.render({ canvas: off, canvasContext: ctx, viewport: vp2 }).promise;

        for (const plc of placements.filter((x) => x.pageNum === p)) {
          const x = plc.xPct * off.width;
          const y = plc.yPct * off.height;
          const w = plc.wPct * off.width;
          const h = plc.hPct * off.height;
          if (plc.dataUrl) {
            await new Promise<void>((resolve) => {
              const img = new Image();
              img.onload = () => { ctx.drawImage(img, x, y, w, h); resolve(); };
              img.onerror = () => resolve();
              img.src = plc.dataUrl!;
            });
          } else if (plc.text) {
            ctx.fillStyle = "#0f172a";
            ctx.font = `600 ${Math.max(18, Math.round(h * 0.72))}px sans-serif`;
            ctx.fillText(plc.text, x + 4, y + h * 0.76);
          }
        }
        const jpgBytes = dataUrlToUint8Array(off.toDataURL("image/jpeg", 0.92));
        jpegPages.push({
          jpegBytes: jpgBytes,
          widthPx: off.width,
          heightPx: off.height,
          widthPt: vp1.width,
          heightPt: vp1.height,
        });
      }

      const signedAtIso = new Date().toISOString();
      const draftBytes = buildPdfFromJpegPages(jpegPages, {
        title: formatSignedFilename(filePath),
        author: savedSigs.signerName || "MiNotes",
        signedAtIso,
      });
      const digest = await computeSha256Hex(draftBytes);
      const finalPdf = buildPdfFromJpegPages(jpegPages, {
        title: formatSignedFilename(filePath),
        author: savedSigs.signerName || "MiNotes",
        signedAtIso,
        signedDigestSha256: digest,
      });
      const outName = formatSignedFilename(filePath);
      setLastDigest(digest);
      try {
        await api.saveExportFile(outName, Array.from(finalPdf));
      } catch {
        const blob = new Blob([new Uint8Array(finalPdf)], { type: "application/pdf" });
        const url = URL.createObjectURL(blob);
        const a = document.createElement("a");
        a.href = url;
        a.download = outName;
        a.click();
        setTimeout(() => URL.revokeObjectURL(url), 4000);
      }
      showToast(`Exported flattened ${outName} (SHA-256 ${digest.slice(0, 12)}…)`);
    } catch (err) {
      showToast(`Could not export signed PDF: ${err instanceof Error ? err.message : String(err)}`);
    } finally {
      setExportingSigned(false);
    }
  };

  const ready = !!pdfDoc && !loadError;
  const fileName = pdfDisplayName(filePath);

  return (
    <div className="pdf-viewer">
      {/* Toolbar */}
      <div className="pdf-toolbar">
        <span className="pdf-file-name" title={filePath} data-testid="pdf-file-name">{fileName}</span>
        {/* Controls only work on an open document: disabled while loading or on the error card. */}
        <div className="pdf-toolbar-group">
          <button onClick={() => goToPage(pageNum - 1)} disabled={!ready || pageNum <= 1} aria-label="Previous page">
            Prev
          </button>
          <input
            className="pdf-page-input"
            type="text"
            value={pageInput}
            onChange={(e) => setPageInput(e.target.value)}
            onKeyDown={handlePageInputKeyDown}
            disabled={!ready}
            aria-label="Page number"
            onBlur={() => {
              const n = parseInt(pageInput, 10);
              if (!isNaN(n)) goToPage(n);
              else setPageInput(String(pageNum));
            }}
          />
          <span className="pdf-page-count">/ {numPages}</span>
          <button onClick={() => goToPage(pageNum + 1)} disabled={!ready || pageNum >= numPages} aria-label="Next page">
            Next
          </button>
        </div>
        <div className="pdf-toolbar-group">
          <button onClick={() => setScale((s) => Math.max(s - 0.2, 0.4))} disabled={!ready} aria-label="Zoom out">-</button>
          <span className="pdf-zoom-label">{Math.round(scale * 100)}%</span>
          <button onClick={() => setScale((s) => Math.min(s + 0.2, 4))} disabled={!ready} aria-label="Zoom in">+</button>
        </div>
        <div className="pdf-toolbar-group">
          {COLORS.map((c) => (
            <button
              key={c}
              className={`pdf-color-btn ${selectedColor === c ? "active" : ""}`}
              style={{ backgroundColor: COLOR_MAP[c]?.replace(/[\d.]+\)$/, "0.8)") }}
              onClick={() => setSelectedColor(c)}
              disabled={!ready}
              title={`Highlight colour: ${c}`}
            />
          ))}
        </div>
        <div className="pdf-toolbar-group">
          <button
            type="button"
            className={`pdf-sign-toggle${signMode ? " active" : ""}`}
            onClick={() => setSignMode((v) => !v)}
            disabled={!ready}
            data-testid="pdf-sign-toggle"
          >
            {signMode ? "Exit Sign / Fill" : "Sign / Fill"}
          </button>
          {placements.length > 0 && (
            <button
              type="button"
              className="pdf-sign-export-btn"
              disabled={!ready || exportingSigned}
              onClick={() => void handleFlattenExportSigned()}
              data-testid="pdf-sign-export"
            >
              {exportingSigned ? "Flattening…" : `Export Signed (${placements.length})`}
            </button>
          )}
        </div>
        <button className="pdf-close-btn" onClick={onClose}>
          Close
        </button>
      </div>

      <div className="pdf-body">
        {/* Canvas area */}
        <div className="pdf-canvas-container" ref={containerRef}>
          {loadError && (
            <div className="pdf-load-error" role="alert">
              <strong>Couldn't open this PDF</strong>
              <span>{loadError}</span>
              <code>{filePath}</code>
            </div>
          )}
          <div className="pdf-canvas-wrapper" onMouseUp={handleMouseUp} style={loadError ? { display: "none" } : undefined}>
            <canvas ref={canvasRef} className="pdf-canvas" />
            <canvas ref={overlayRef} className="pdf-overlay" />
            <div
              ref={textLayerRef}
              className={`textLayer pdf-text-layer${signMode ? " pdf-sign-mode" : ""}`}
              onClick={signMode ? handleSignOverlayClick : handleOverlayClick}
              onContextMenu={handleContextMenu}
            />
            {placements
              .filter((p) => p.pageNum === pageNum)
              .map((p) => (
                <div
                  key={p.id}
                  className="pdf-placed-stamp"
                  style={{
                    left: `${p.xPct * 100}%`,
                    top: `${p.yPct * 100}%`,
                    width: `${p.wPct * 100}%`,
                    height: `${p.hPct * 100}%`,
                  }}
                >
                  {p.dataUrl ? (
                    <img src={p.dataUrl} alt={p.kind} className="pdf-placed-img" />
                  ) : (
                    <span className="pdf-placed-text">{p.text}</span>
                  )}
                  <button
                    type="button"
                    className="pdf-placed-remove"
                    onClick={(ev) => {
                      ev.stopPropagation();
                      setPlacements((prev) => prev.filter((x) => x.id !== p.id));
                    }}
                    title="Remove stamp"
                  >
                    &times;
                  </button>
                </div>
              ))}
            {acroFormFields.length > 0 && (
              <div className="pdf-acroform-layer" style={{ position: "absolute", inset: 0, pointerEvents: "none" }}>
                {acroFormFields.map((f) => (
                  <div key={f.id} style={{ position: "absolute", left: f.rect.x, top: f.rect.y, width: f.rect.w, height: f.rect.h, pointerEvents: "auto" }}>
                    {f.type === "checkbox" ? (
                      <input
                        type="checkbox"
                        checked={f.checked}
                        onChange={(e) => {
                          const checked = e.target.checked;
                          setAcroFormFields((prev) => prev.map((it) => (it.id === f.id ? { ...it, checked } : it)));
                        }}
                        style={{ width: "100%", height: "100%", margin: 0 }}
                      />
                    ) : (
                      <input
                        type="text"
                        value={f.value}
                        onChange={(e) => {
                          const value = e.target.value;
                          setAcroFormFields((prev) => prev.map((it) => (it.id === f.id ? { ...it, value } : it)));
                        }}
                        style={{ width: "100%", height: "100%", border: "1px solid rgba(0,0,0,0.3)", background: "rgba(255,255,255,0.72)", boxSizing: "border-box", padding: "0 2px" }}
                      />
                    )}
                  </div>
                ))}
              </div>
            )}
          </div>
        </div>

        {/* Sidebar */}
        <div className="pdf-sidebar">
          {signMode && (
            <div className="pdf-sign-panel" data-testid="pdf-sign-panel">
              <h3>Sign &amp; Fill PDF</h3>
              <div className="pdf-sign-signer-row">
                <input
                  type="text"
                  placeholder="Signer full name"
                  value={savedSigs.signerName}
                  onChange={(e) => {
                    const next = { ...savedSigs, signerName: e.target.value };
                    setSavedSigs(next);
                    saveSavedSignatures(next);
                  }}
                />
                <button
                  type="button"
                  className="btn btn-sm"
                  onClick={() => {
                    const af = getIdVaultAutofill();
                    if (!af.fullName && !af.idNumber) {
                      showToast("Add a card in Personal ID Vault first to autofill.");
                      return;
                    }
                    const next = { ...savedSigs, signerName: af.fullName || savedSigs.signerName };
                    setSavedSigs(next);
                    saveSavedSignatures(next);
                    setCustomStampText(af.fullName || af.idNumber);
                    setActiveStamp("text");
                    showToast("Loaded autofill from Personal ID Vault.");
                  }}
                >
                  Autofill ID
                </button>
              </div>
              <div className="pdf-sign-tools">
                {(["signature", "initials", "date", "text", "check"] as PdfStampKind[]).map((k) => (
                  <button
                    key={k}
                    type="button"
                    className={`btn btn-sm${activeStamp === k ? " active" : ""}`}
                    onClick={() => setActiveStamp(k)}
                  >
                    {k === "check" ? "Checkmark" : k[0].toUpperCase() + k.slice(1)}
                  </button>
                ))}
              </div>
              {activeStamp === "text" && (
                <input
                  type="text"
                  className="pdf-sign-text-in"
                  placeholder="Text to stamp when clicking PDF…"
                  value={customStampText}
                  onChange={(e) => setCustomStampText(e.target.value)}
                />
              )}
              <PdfSignPad
                label="Signature"
                initialDataUrl={savedSigs.signatureDataUrl}
                onSave={(d) => handleSaveSig("signature", d)}
              />
              <PdfSignPad
                label="Initials"
                initialDataUrl={savedSigs.initialsDataUrl}
                onSave={(d) => handleSaveSig("initials", d)}
              />
              {lastDigest && (
                <div className="pdf-sign-digest">Audit SHA-256: {lastDigest.slice(0, 20)}…</div>
              )}
            </div>
          )}
          <h3>Highlights ({highlights.length})</h3>
          <div className="pdf-highlight-list">
            {highlights.map((h) => (
              <div
                key={h.id}
                className={`pdf-highlight-item ${editingHighlight?.id === h.id ? "active" : ""}`}
                onClick={() => {
                  goToPage(h.page_num);
                  setEditingHighlight(h);
                  setNoteText(h.note || "");
                }}
              >
                <div className="pdf-highlight-item-header">
                  <span
                    className="pdf-highlight-color-dot"
                    style={{ backgroundColor: COLOR_MAP[h.color]?.replace(/[\d.]+\)$/, "0.9)") }}
                  />
                  <span className="pdf-highlight-page">p.{h.page_num}</span>
                </div>
                {h.text && (
                  <div className="pdf-highlight-text">
                    {h.text.length > 80 ? h.text.slice(0, 80) + "..." : h.text}
                  </div>
                )}
                {h.note && (
                  <div className="pdf-highlight-note">{h.note}</div>
                )}
              </div>
            ))}
            {highlights.length === 0 && (
              <div className="pdf-highlight-empty">
                Select text on the PDF to create highlights
              </div>
            )}
          </div>

          {/* Note editor */}
          {editingHighlight && (
            <div className="pdf-note-editor">
              <h4>Note for highlight</h4>
              <textarea
                value={noteText}
                onChange={(e) => setNoteText(e.target.value)}
                placeholder="Add a note..."
                rows={4}
              />
              <div className="pdf-note-actions">
                <button onClick={handleSaveNote}>Save</button>
                <button onClick={() => setEditingHighlight(null)}>Cancel</button>
                {onBlockLink && (
                  <button
                    onClick={() => {
                      onBlockLink(editingHighlight.id);
                    }}
                  >
                    Link to Block
                  </button>
                )}
              </div>
            </div>
          )}
        </div>
      </div>

      {/* Context menu */}
      {contextMenu && (
        <>
          <div
            className="pdf-context-backdrop"
            onClick={() => setContextMenu(null)}
          />
          <div
            className="pdf-context-menu"
            style={{ left: contextMenu.x, top: contextMenu.y }}
          >
            <button
              onClick={() => {
                setEditingHighlight(contextMenu.highlight);
                setNoteText(contextMenu.highlight.note || "");
                setContextMenu(null);
              }}
            >
              Edit Note
            </button>
            <button onClick={handleDeleteHighlight}>Delete</button>
          </div>
        </>
      )}
    </div>
  );
}
