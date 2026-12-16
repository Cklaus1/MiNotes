import { useState, useEffect } from "react";
import * as api from "../lib/api";
import {
  type LedgerEntry,
  type PageRevision,
  type SuiteDoc,
  type VaultAnswer,
  buildClipperBookmarklet,
  buildDocxFromPage,
  buildStyledPrintHtml,
  extractMeetingNote,
  htmlToCleanMarkdown,
  ledgerToCsv,
  listPageRevisions,
  loadLedger,
  parseEmailInbox,
  parseReceiptText,
  saveLedger,
  savePageRevision,
  summarizeLedger,
  synthesizeVaultAnswer,
} from "../lib/vaultSuite";
import { showToast } from "../lib/toast";
import { errorMessage } from "../lib/errors";
import { resolveExternalHubUrl } from "../lib/settings";
import Icon from "./Icon";

interface Props {
  onClose?: () => void;
  onChanged?: () => void;
}

type SuiteTab = "ask" | "meeting" | "receipts" | "clipper" | "history" | "export";

const TABS: Array<[SuiteTab, string]> = [
  ["ask", "Ask Vault"],
  ["meeting", "Meeting"],
  ["receipts", "Receipts"],
  ["clipper", "Clip / Email"],
  ["history", "History"],
  ["export", "Export"],
];

export default function ProductivitySuiteView({ onClose, onChanged }: Props) {
  const [tab, setTab] = useState<SuiteTab>("ask");
  const [pages, setPages] = useState<api.Page[]>([]);
  const [docs, setDocs] = useState<SuiteDoc[]>([]);

  // Pillar 1: Ask Vault
  const [askQuery, setAskQuery] = useState("");
  const [askResult, setAskResult] = useState<VaultAnswer | null>(null);

  // Pillar 2: Meeting Mode
  const [mtgTitle, setMtgTitle] = useState("");
  const [mtgTranscript, setMtgTranscript] = useState("");

  // Pillar 3: Receipts & Ledger
  const [ledger, setLedger] = useState<LedgerEntry[]>(() => loadLedger());
  const [receiptText, setReceiptText] = useState("");
  const [warrantyDate, setWarrantyDate] = useState("");

  // Pillar 4: Clipper & Email
  const [clipHtml, setClipHtml] = useState("");
  const [emailRaw, setEmailRaw] = useState("");
  const [clipPreview, setClipPreview] = useState("");

  // Pillar 5 & 6: History & Export
  const [selectedPageId, setSelectedPageId] = useState("");
  const [revisions, setRevisions] = useState<PageRevision[]>([]);

  useEffect(() => {
    let cancelled = false;
    api
      .listPages(40)
      .then(async (list) => {
        if (cancelled) return;
        setPages(list);
        if (list[0]) setSelectedPageId((cur) => cur || list[0].id);
        const loaded = await Promise.all(
          list.slice(0, 25).map(async (p) => {
            try {
              const tree = await api.getPageTree(p.id);
              const body = tree.blocks.map((b) => b.content).join("\n");
              return { id: p.id, title: p.title, body } as SuiteDoc;
            } catch {
              return { id: p.id, title: p.title, body: "" } as SuiteDoc;
            }
          }),
        );
        if (!cancelled) setDocs(loaded);
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, []);

  useEffect(() => {
    if (selectedPageId) setRevisions(listPageRevisions(selectedPageId));
  }, [selectedPageId]);

  const handleAsk = () => {
    if (!askQuery.trim()) return;
    setAskResult(synthesizeVaultAnswer(askQuery, docs));
  };

  const handleSaveMeeting = async () => {
    if (!mtgTranscript.trim()) return;
    const extracted = extractMeetingNote(mtgTitle.trim() || `Meeting ${new Date().toISOString().slice(0, 10)}`, mtgTranscript);
    try {
      const pg = await api.createPage(mtgTitle.trim() || `Meeting ${new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}`);
      for (const line of extracted.markdownBlocks) {
        if (line.trim()) await api.createBlock(pg.id, line);
      }
      setMtgTitle("");
      setMtgTranscript("");
      onChanged?.();
      showToast(`Saved meeting note with ${extracted.actionItems.length} action item(s)`);
    } catch (e) {
      showToast(`Could not save meeting note: ${errorMessage(e)}`);
    }
  };

  const handleAddReceipt = () => {
    const parsed = parseReceiptText(receiptText);
    if (!parsed) {
      showToast("Paste receipt text (vendor, date, total) first.");
      return;
    }
    const entry: LedgerEntry = {
      ...parsed,
      id: `led_${Date.now()}`,
      createdAt: new Date().toISOString(),
      expiresAt: warrantyDate || null,
    };
    const next = [entry, ...ledger];
    setLedger(next);
    saveLedger(next);
    setReceiptText("");
    setWarrantyDate("");
    showToast(`Added ${entry.vendor} ($${(entry.amountCents / 100).toFixed(2)})`);
  };

  const handleExportCsv = () => {
    const csv = ledgerToCsv(ledger);
    const blob = new Blob([csv], { type: "text/csv;charset=utf-8" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = "minotes-ledger.csv";
    a.click();
    setTimeout(() => URL.revokeObjectURL(url), 3000);
  };

  const handleClipHtml = async () => {
    const md = htmlToCleanMarkdown(clipHtml);
    if (!md) return;
    setClipPreview(md.slice(0, 400));
    try {
      const pg = await api.createPage(`Web Clip ${new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}`);
      for (const ln of md.split("\n").filter((x) => x.trim()).slice(0, 40)) {
        await api.createBlock(pg.id, ln);
      }
      onChanged?.();
      showToast("Saved cleaned web clip to MiNotes");
    } catch (e) {
      showToast(`Could not save web clip: ${errorMessage(e)}`);
    }
  };

  const handleIngestEmail = async () => {
    if (!emailRaw.trim()) return;
    const parsed = parseEmailInbox(emailRaw);
    try {
      const pg = await api.createPage(parsed.subject || `Email ${new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}`);
      if (parsed.confirmationCodes.length) {
        await api.createBlock(pg.id, `Confirmation codes: ${parsed.confirmationCodes.join(", ")}`);
      }
      if (parsed.dollarAmounts.length) {
        await api.createBlock(pg.id, `Amounts: ${parsed.dollarAmounts.map((n) => `$${n.toFixed(2)}`).join(", ")}`);
      }
      await api.createBlock(pg.id, emailRaw.slice(0, 2000));
      setEmailRaw("");
      onChanged?.();
      showToast(`Ingested email (${parsed.confirmationCodes.length} codes, ${parsed.dollarAmounts.length} amounts)`);
    } catch (e) {
      showToast(`Could not ingest email: ${errorMessage(e)}`);
    }
  };

  const handleSnapshotRevision = async () => {
    if (!selectedPageId) return;
    try {
      const tree = await api.getPageTree(selectedPageId);
      savePageRevision(selectedPageId, tree.page.title, tree.blocks.map((b) => b.content));
      setRevisions(listPageRevisions(selectedPageId));
      showToast(`Saved revision snapshot for “${tree.page.title}”`);
    } catch (e) {
      showToast(`Could not snapshot page: ${errorMessage(e)}`);
    }
  };

  const handleExportStyled = async (fmt: "docx" | "html") => {
    if (!selectedPageId) return;
    try {
      const tree = await api.getPageTree(selectedPageId);
      const blocks = tree.blocks.map((b) => b.content);
      const stem = tree.page.title.replace(/[^A-Za-z0-9._ -]+/g, "_").trim() || "document";
      if (fmt === "docx") {
        const bytes = buildDocxFromPage(tree.page.title, blocks);
        try {
          await api.saveExportFile(`${stem}.docx`, Array.from(bytes));
        } catch {
          const url = URL.createObjectURL(new Blob([new Uint8Array(bytes)], { type: "application/vnd.openxmlformats-officedocument.wordprocessingml.document" }));
          const a = document.createElement("a");
          a.href = url;
          a.download = `${stem}.docx`;
          a.click();
          setTimeout(() => URL.revokeObjectURL(url), 3000);
        }
        showToast(`Exported ${stem}.docx`);
      } else {
        const html = buildStyledPrintHtml(tree.page.title, blocks);
        const url = URL.createObjectURL(new Blob([html], { type: "text/html;charset=utf-8" }));
        window.open(url, "_blank");
        setTimeout(() => URL.revokeObjectURL(url), 10000);
      }
    } catch (e) {
      showToast(`Export failed: ${errorMessage(e)}`);
    }
  };

  const ledgerSummary = summarizeLedger(ledger);
  const hubUrl = resolveExternalHubUrl();
  const bookmarklet = hubUrl ? buildClipperBookmarklet(`${hubUrl}/v1/omnisurface/minotes/clip`) : "";

  return (
    <div className="suite-view" data-testid="productivity-suite-view" style={{ padding: 18, overflowY: "auto", height: "100%", display: "flex", flexDirection: "column", gap: 12 }}>
      <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", gap: 8 }}>
        <div style={{ display: "inline-flex", alignItems: "center", gap: 8 }}>
          <Icon name="sparkles" size={18} />
          <h2 style={{ margin: 0, fontSize: 18 }}>MiNotes Productivity Suite</h2>
        </div>
        {onClose && (
          <button type="button" className="btn btn-sm" onClick={onClose} aria-label="Close Suite">
            <Icon name="x" size={14} />
          </button>
        )}
      </div>

      <div style={{ display: "flex", gap: 6, flexWrap: "wrap" }} role="tablist">
        {TABS.map(([k, lbl]) => (
          <button
            key={k}
            type="button"
            role="tab"
            aria-selected={tab === k}
            className={`btn btn-sm${tab === k ? " btn-primary" : ""}`}
            onClick={() => setTab(k)}
          >
            {lbl}
          </button>
        ))}
      </div>

      {tab === "ask" && (
        <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
          <div style={{ display: "flex", gap: 8 }}>
            <input
              type="text"
              style={{ flex: 1, padding: "7px 10px" }}
              placeholder="Ask anything across notes, OCR text, PDFs & voice transcripts…"
              value={askQuery}
              onChange={(e) => setAskQuery(e.target.value)}
              onKeyDown={(e) => { if (e.key === "Enter") handleAsk(); }}
            />
            <button type="button" className="btn btn-sm btn-primary" onClick={handleAsk}>Ask Vault</button>
          </div>
          {askResult && (
            <div style={{ padding: 12, border: "1px solid var(--border)", borderRadius: 10 }}>
              <p style={{ margin: "0 0 8px" }}>{askResult.answer}</p>
              {askResult.citations.map((c) => (
                <div key={c.doc.id} style={{ fontSize: 12, color: "var(--text-muted)" }}>
                  Citation: <strong>{c.doc.title}</strong> (score {c.score})
                </div>
              ))}
            </div>
          )}
        </div>
      )}

      {tab === "meeting" && (
        <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
          <input type="text" placeholder="Meeting title" value={mtgTitle} onChange={(e) => setMtgTitle(e.target.value)} style={{ padding: "7px 10px" }} />
          <textarea rows={5} placeholder="Paste or dictate transcript (lines starting with 'Decided:' / 'Action:' auto-extract)…" value={mtgTranscript} onChange={(e) => setMtgTranscript(e.target.value)} style={{ padding: 10 }} />
          <button type="button" className="btn btn-sm btn-primary" style={{ alignSelf: "flex-start" }} onClick={() => void handleSaveMeeting()}>
            Generate Summary &amp; Action Items
          </button>
        </div>
      )}

      {tab === "receipts" && (
        <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
          <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", gap: 8 }}>
            <strong>Total: ${(ledgerSummary.totalCents / 100).toFixed(2)} ({ledgerSummary.count} entries · {ledgerSummary.expiringSoon.length} warranties expiring soon)</strong>
            <button type="button" className="btn btn-sm" onClick={handleExportCsv}>Export CSV</button>
          </div>
          <textarea rows={3} placeholder="Paste receipt text (e.g. Home Depot / 2026-12-10 / Total $48.50)…" value={receiptText} onChange={(e) => setReceiptText(e.target.value)} style={{ padding: 8 }} />
          <div style={{ display: "flex", gap: 8, alignItems: "center" }}>
            <input type="date" value={warrantyDate} onChange={(e) => setWarrantyDate(e.target.value)} title="Warranty expiry date" />
            <button type="button" className="btn btn-sm btn-primary" onClick={handleAddReceipt}>Parse &amp; Add Row</button>
          </div>
          {ledger.slice(0, 12).map((e, i) => (
            <div key={e.id ?? i} style={{ display: "flex", justifyContent: "space-between", fontSize: 13, padding: "6px 8px", borderBottom: "1px solid var(--border)" }}>
              <span><strong>{e.vendor}</strong> {e.date ? `· ${e.date}` : ""}</span>
              <span>${(e.amountCents / 100).toFixed(2)}</span>
            </div>
          ))}
        </div>
      )}

      {tab === "clipper" && (
        <div style={{ display: "flex", flexDirection: "column", gap: 10 }}>
          {hubUrl ? (
            <div style={{ fontSize: 12, color: "var(--text-muted)" }}>
              Browser Bookmarklet: <a href={bookmarklet}>Clip to MiNotes</a> (drag to bookmarks bar)
            </div>
          ) : (
            <div style={{ fontSize: 12, color: "var(--text-muted)" }}>
              Enable External Hub / OCR in Settings → Plugins to use the web clipper.
            </div>
          )}
          <textarea rows={3} placeholder="Paste raw HTML snippet to convert into clean Markdown note…" value={clipHtml} onChange={(e) => setClipHtml(e.target.value)} style={{ padding: 8 }} />
          <button type="button" className="btn btn-sm btn-primary" style={{ alignSelf: "flex-start" }} onClick={() => void handleClipHtml()}>Clean &amp; Save Web Clip</button>
          {clipPreview && <pre style={{ fontSize: 12, whiteSpace: "pre-wrap" }}>{clipPreview}</pre>}
          <textarea rows={3} placeholder="Paste confirmation email (Subject: ... / Confirmation #...) to ingest…" value={emailRaw} onChange={(e) => setEmailRaw(e.target.value)} style={{ padding: 8 }} />
          <button type="button" className="btn btn-sm btn-primary" style={{ alignSelf: "flex-start" }} onClick={() => void handleIngestEmail()}>Ingest Email</button>
        </div>
      )}

      {(tab === "history" || tab === "export") && (
        <div style={{ display: "flex", flexDirection: "column", gap: 10 }}>
          <select value={selectedPageId} onChange={(e) => setSelectedPageId(e.target.value)} style={{ padding: "7px 10px" }}>
            {pages.map((p) => (
              <option key={p.id} value={p.id}>{p.title}</option>
            ))}
          </select>
          {tab === "history" ? (
            <>
              <button type="button" className="btn btn-sm btn-primary" style={{ alignSelf: "flex-start" }} onClick={() => void handleSnapshotRevision()}>
                Save Revision Snapshot
              </button>
              {revisions.map((r) => (
                <div key={r.id} style={{ fontSize: 12.5, padding: "6px 8px", borderBottom: "1px solid var(--border)" }}>
                  <strong>{r.title}</strong> · {r.blocks.length} blocks · {new Date(r.createdAt).toLocaleString()}
                </div>
              ))}
            </>
          ) : (
            <div style={{ display: "flex", gap: 8 }}>
              <button type="button" className="btn btn-sm btn-primary" onClick={() => void handleExportStyled("docx")}>Export .docx (Word)</button>
              <button type="button" className="btn btn-sm" onClick={() => void handleExportStyled("html")}>Open Print View (HTML)</button>
            </div>
          )}
        </div>
      )}
    </div>
  );
}
