import { useState, useEffect, useMemo } from "react";
import type { Block, Page } from "../lib/api";
import * as api from "../lib/api";
import { displaySrc } from "../lib/attachments";
import {
  KEEP_CARD_COLORS,
  type KeepCardColor,
  type KeepFilterKind,
  type ReminderPreset,
  computeReminderPreset,
  extractAudioSrc,
  extractHashtags,
  extractImageSrc,
  extractWhiteboardId,
  formatReminderLabel,
  matchesKeepFilter,
  normalizeCardColor,
  parseChecklistBlock,
  sortKeepPages,
  splitChecklistBlocks,
  toggleChecklistContent,
  uncheckChecklistContent,
} from "../lib/keepModel";
import { showToast } from "../lib/toast";
import { errorMessage } from "../lib/errors";
import Icon from "./Icon";

interface Props {
  pages: Page[];
  pinnedIds: Set<string>;
  onPageClick: (id: string) => void;
  onPinToggle: (pageId: string, pinned: boolean) => Promise<void> | void;
  onArchive: (pageId: string) => Promise<void> | void;
  onChanged?: () => void;
}

const MAX_BOARD_CARDS = 48;

const BASE_FILTERS: Array<[KeepFilterKind, string]> = [
  ["all", "All"],
  ["pinned", "Pinned"],
  ["checklists", "Checklists"],
  ["images", "Images"],
  ["voice", "Voice"],
  ["sketches", "Sketches"],
  ["reminders", "Reminders"],
];

function resolveOmniSurfaceBase(): string {
  try {
    const custom = localStorage.getItem("minotes-omnisurface-url");
    if (custom && /^https?:\/\//i.test(custom)) return custom.replace(/\/+$/, "");
  } catch { /* ignore */ }
  return "";
}

async function blobUrlToDataUrl(url: string): Promise<string> {
  const resp = await fetch(url);
  const blob = await resp.blob();
  return new Promise<string>((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result || ""));
    reader.onerror = () => reject(new Error("Could not read image bytes"));
    reader.readAsDataURL(blob);
  });
}

export default function KeepBoardView({
  pages,
  pinnedIds,
  onPageClick,
  onPinToggle,
  onArchive,
  onChanged,
}: Props) {
  const visiblePages = useMemo(() => pages.slice(0, MAX_BOARD_CARDS), [pages]);
  const [blocksByPage, setBlocksByPage] = useState<Record<string, Block[]>>({});
  const [colorsByPage, setColorsByPage] = useState<Record<string, KeepCardColor>>({});
  const [remindersByPage, setRemindersByPage] = useState<Record<string, string>>({});
  const [openColorCard, setOpenColorCard] = useState<string | null>(null);
  const [openReminderCard, setOpenReminderCard] = useState<string | null>(null);
  const [expandedDone, setExpandedDone] = useState<Record<string, boolean>>({});
  const [activeFilter, setActiveFilter] = useState<KeepFilterKind>("all");
  const [ocrBusyId, setOcrBusyId] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    const ids = visiblePages.map((p) => p.id);
    if (!ids.length) {
      setBlocksByPage({});
      setColorsByPage({});
      setRemindersByPage({});
      return;
    }

    api
      .getPropertiesBatch(ids)
      .then((batch) => {
        if (cancelled) return;
        const nextColors: Record<string, KeepCardColor> = {};
        const nextReminders: Record<string, string> = {};
        for (const [pid, props] of Object.entries(batch)) {
          const hitColor = props.find((pr) => pr.key === "card_color");
          if (hitColor?.value) nextColors[pid] = normalizeCardColor(hitColor.value);
          const hitRem = props.find((pr) => pr.key === "reminder_at");
          if (hitRem?.value) nextReminders[pid] = hitRem.value;
        }
        setColorsByPage(nextColors);
        setRemindersByPage(nextReminders);
      })
      .catch(() => {});

    Promise.all(
      visiblePages.map(async (p) => {
        try {
          const tree = await api.getPageTree(p.id);
          return [p.id, tree.blocks.slice(0, 14)] as const;
        } catch {
          return [p.id, [] as Block[]] as const;
        }
      }),
    ).then((entries) => {
      if (cancelled) return;
      setBlocksByPage(Object.fromEntries(entries));
    });

    return () => {
      cancelled = true;
    };
  }, [visiblePages]);

  const handleTickBlock = async (pageId: string, block: Block) => {
    const prevContent = block.content;
    const nextContent = toggleChecklistContent(block.content);
    setBlocksByPage((prev) => ({
      ...prev,
      [pageId]: (prev[pageId] ?? []).map((b) =>
        b.id === block.id ? { ...b, content: nextContent } : b,
      ),
    }));
    try {
      await api.updateBlock(block.id, nextContent);
      onChanged?.();
    } catch (e) {
      setBlocksByPage((prev) => ({
        ...prev,
        [pageId]: (prev[pageId] ?? []).map((b) =>
          b.id === block.id ? { ...b, content: prevContent } : b,
        ),
      }));
      showToast(`Could not update item: ${errorMessage(e)}`);
    }
  };

  const handleUncheckAll = async (pageId: string) => {
    const cur = blocksByPage[pageId] ?? [];
    const { completed } = splitChecklistBlocks(cur);
    if (!completed.length) return;
    const updates = completed.map((b) => ({
      id: b.id,
      next: uncheckChecklistContent(b.content),
    }));
    const byId = new Map(updates.map((u) => [u.id, u.next]));
    setBlocksByPage((prev) => ({
      ...prev,
      [pageId]: (prev[pageId] ?? []).map((b) =>
        byId.has(b.id) ? { ...b, content: byId.get(b.id)! } : b,
      ),
    }));
    try {
      await Promise.all(updates.map((u) => api.updateBlock(u.id, u.next)));
      onChanged?.();
    } catch (e) {
      setBlocksByPage((prev) => ({ ...prev, [pageId]: cur }));
      showToast(`Could not uncheck items: ${errorMessage(e)}`);
    }
  };

  const handleSetColor = async (pageId: string, color: KeepCardColor) => {
    const prevColor = colorsByPage[pageId] ?? "default";
    setColorsByPage((prev) => ({ ...prev, [pageId]: color }));
    setOpenColorCard(null);
    try {
      await api.setProperty(pageId, "page", "card_color", color, "text");
    } catch (e) {
      setColorsByPage((prev) => ({ ...prev, [pageId]: prevColor }));
      showToast(`Could not set card color: ${errorMessage(e)}`);
    }
  };

  const handleSetReminder = async (pageId: string, iso: string) => {
    const prevRem = remindersByPage[pageId] ?? "";
    setRemindersByPage((prev) => {
      const next = { ...prev };
      if (iso) next[pageId] = iso;
      else delete next[pageId];
      return next;
    });
    setOpenReminderCard(null);
    try {
      await api.setProperty(pageId, "page", "reminder_at", iso, "text");
      showToast(iso ? `Reminder set: ${formatReminderLabel(iso)}` : "Reminder cleared");
    } catch (e) {
      setRemindersByPage((prev) => ({ ...prev, [pageId]: prevRem }));
      showToast(`Could not update reminder: ${errorMessage(e)}`);
    }
  };

  const handleGrabImageText = async (pageId: string, imgSrc: string) => {
    const base = resolveOmniSurfaceBase();
    if (!base) {
      showToast("Set localStorage 'minotes-omnisurface-url' to your OmniSurface node for local GPU OCR.");
      return;
    }
    setOcrBusyId(pageId);
    try {
      const dataUrl = imgSrc.startsWith("data:")
        ? imgSrc
        : await blobUrlToDataUrl(displaySrc(imgSrc));
      const resp = await fetch(`${base}/v1/omnisurface/minotes/ocr`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ image_b64: dataUrl }),
      });
      const json = (await resp.json()) as { ok?: boolean; text?: string; error?: string };
      if (!json.ok || !json.text) {
        showToast(json.error || "OCR returned no text.");
        return;
      }
      const blk = await api.createBlock(pageId, `[OCR] ${json.text}`);
      setBlocksByPage((prev) => ({
        ...prev,
        [pageId]: [...(prev[pageId] ?? []), blk],
      }));
      onChanged?.();
      showToast("Extracted image text into note.");
    } catch (e) {
      showToast(`OCR failed: ${errorMessage(e)}`);
    } finally {
      setOcrBusyId(null);
    }
  };

  const handleSendToMel = async (p: Page) => {
    const blocks = blocksByPage[p.id] ?? [];
    const summary = [
      `# ${p.title}`,
      ...blocks.slice(0, 12).map((b) => `- ${b.content}`),
    ].join("\n");
    const base = resolveOmniSurfaceBase();
    if (base) {
      try {
        const resp = await fetch(`${base}/v1/omnisurface/minotes/send-to-mel`, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ page_id: p.id, room_slug: "general" }),
        });
        if (resp.ok) {
          showToast(`Sent “${p.title}” to Mel / MiRooms.`);
          return;
        }
      } catch { /* fall through to clipboard hand-off */ }
    }
    try {
      await navigator.clipboard?.writeText(summary);
      showToast(`Copied “${p.title}” for Mel / MiRooms.`);
    } catch {
      showToast(`Prepared “${p.title}” for Mel.`);
    }
  };

  const allTags = useMemo(() => {
    const set = new Set<string>();
    for (const blocks of Object.values(blocksByPage)) {
      for (const t of extractHashtags(blocks)) set.add(t);
    }
    return Array.from(set).sort().slice(0, 8);
  }, [blocksByPage]);

  const filteredPages = useMemo(() => {
    return visiblePages.filter((p) => {
      const blocks = blocksByPage[p.id] ?? [];
      const { active, completed } = splitChecklistBlocks(blocks);
      const hasImage = blocks.some((b) => !!extractImageSrc(b.content));
      const hasAudio = blocks.some((b) => !!extractAudioSrc(b.content));
      const hasSketch = blocks.some((b) => !!extractWhiteboardId(b.content));
      const tags = extractHashtags(blocks);
      return matchesKeepFilter(activeFilter, {
        pinned: pinnedIds.has(p.id),
        hasChecklist: active.length + completed.length > 0,
        hasImage,
        hasAudio,
        hasSketch,
        hasReminder: !!remindersByPage[p.id],
        tags,
      });
    });
  }, [visiblePages, blocksByPage, pinnedIds, remindersByPage, activeFilter]);

  const { pinned, others } = useMemo(
    () => sortKeepPages(filteredPages, pinnedIds),
    [filteredPages, pinnedIds],
  );

  const renderCard = (p: Page) => {
    const isPinned = pinnedIds.has(p.id);
    const color = colorsByPage[p.id] ?? "default";
    const reminderIso = remindersByPage[p.id] ?? "";
    const blocks = blocksByPage[p.id] ?? [];
    const { active, completed, plain } = splitChecklistBlocks(blocks);
    const doneOpen = !!expandedDone[p.id];
    const firstImg = blocks.map((b) => extractImageSrc(b.content)).find(Boolean) ?? null;
    const firstAudio = blocks.map((b) => extractAudioSrc(b.content)).find(Boolean) ?? null;
    const firstSketch = blocks.map((b) => extractWhiteboardId(b.content)).find(Boolean) ?? null;
    const plainLines = plain.filter(
      (b) => !extractImageSrc(b.content) && !extractAudioSrc(b.content) && !extractWhiteboardId(b.content),
    );

    return (
      <article
        key={p.id}
        className={`keep-card keep-card-${color}`}
        data-testid={`keep-card-${p.id}`}
      >
        {firstImg && (
          <div className="keep-card-media">
            <img
              className="keep-card-img"
              src={displaySrc(firstImg)}
              alt={p.title}
              onClick={() => onPageClick(p.id)}
            />
            <button
              type="button"
              className="btn btn-sm keep-ocr-btn"
              disabled={ocrBusyId === p.id}
              onClick={() => void handleGrabImageText(p.id, firstImg)}
              data-testid={`keep-ocr-${p.id}`}
            >
              {ocrBusyId === p.id ? "Scanning…" : "Grab image text"}
            </button>
          </div>
        )}

        <div className="keep-card-head">
          <button
            type="button"
            className="keep-card-title"
            onClick={() => onPageClick(p.id)}
          >
            {p.title}
          </button>
          <button
            type="button"
            className={`keep-card-pin${isPinned ? " pinned" : ""}`}
            onClick={() => void onPinToggle(p.id, !isPinned)}
            title={isPinned ? "Unpin note" : "Pin note"}
            aria-label={isPinned ? "Unpin note" : "Pin note"}
          >
            <Icon name="pin" size={14} />
          </button>
        </div>

        {reminderIso && (
          <div className="keep-reminder-badge" data-testid={`keep-reminder-badge-${p.id}`}>
            <Icon name="bell" size={12} />
            <span>{formatReminderLabel(reminderIso)}</span>
          </div>
        )}

        {firstAudio && (
          <audio
            className="keep-card-audio"
            controls
            src={displaySrc(firstAudio)}
            preload="metadata"
          />
        )}

        {firstSketch && (
          <button
            type="button"
            className="keep-sketch-pill"
            onClick={() => onPageClick(p.id)}
          >
            <Icon name="draw" size={13} /> Open whiteboard sketch
          </button>
        )}

        <div className="keep-card-body">
          {active.map((b) => {
            const parsed = parseChecklistBlock(b.content);
            return (
              <label key={b.id} className="keep-check-row">
                <input
                  type="checkbox"
                  checked={false}
                  onChange={() => void handleTickBlock(p.id, b)}
                />
                <span>{parsed.text}</span>
              </label>
            );
          })}
          {plainLines.slice(0, active.length ? 3 : 5).map((b) => (
            <div
              key={b.id}
              className="keep-plain-line"
              onClick={() => onPageClick(p.id)}
            >
              {b.content}
            </div>
          ))}
          {completed.length > 0 && (
            <div className="keep-completed-box">
              <div className="keep-completed-head">
                <button
                  type="button"
                  className="keep-completed-toggle"
                  onClick={() =>
                    setExpandedDone((prev) => ({ ...prev, [p.id]: !prev[p.id] }))
                  }
                >
                  Completed ({completed.length})
                </button>
                <button
                  type="button"
                  className="keep-uncheck-all"
                  onClick={() => void handleUncheckAll(p.id)}
                  title="Uncheck all completed items"
                >
                  Uncheck all
                </button>
              </div>
              {doneOpen &&
                completed.map((b) => {
                  const parsed = parseChecklistBlock(b.content);
                  return (
                    <label key={b.id} className="keep-check-row keep-check-done">
                      <input
                        type="checkbox"
                        checked={true}
                        onChange={() => void handleTickBlock(p.id, b)}
                      />
                      <span>{parsed.text}</span>
                    </label>
                  );
                })}
            </div>
          )}
        </div>

        <div className="keep-card-footer">
          <div className="keep-color-wrap">
            <button
              type="button"
              className="btn btn-sm keep-footer-btn"
              onClick={() => {
                setOpenColorCard(null);
                setOpenReminderCard((prev) => (prev === p.id ? null : p.id));
              }}
              title="Set reminder"
              aria-label="Set reminder"
              data-testid={`keep-rem-btn-${p.id}`}
            >
              <Icon name="bell" size={13} />
            </button>
            {openReminderCard === p.id && (
              <div className="keep-reminder-popover" role="menu" aria-label="Reminder presets">
                {(
                  [
                    ["later_today", "Later today (6 PM)"],
                    ["tomorrow_morning", "Tomorrow (8 AM)"],
                    ["next_week", "Next week (Mon 8 AM)"],
                  ] as Array<[ReminderPreset, string]>
                ).map(([preset, label]) => (
                  <button
                    key={preset}
                    type="button"
                    className="keep-reminder-opt"
                    onClick={() => void handleSetReminder(p.id, computeReminderPreset(preset))}
                  >
                    {label}
                  </button>
                ))}
                <input
                  type="datetime-local"
                  className="keep-reminder-custom"
                  value={reminderIso}
                  aria-label="Custom reminder date and time"
                  onChange={(e) => {
                    if (e.target.value) void handleSetReminder(p.id, e.target.value);
                  }}
                />
                {reminderIso && (
                  <button
                    type="button"
                    className="keep-reminder-opt keep-reminder-clear"
                    onClick={() => void handleSetReminder(p.id, "")}
                  >
                    Clear reminder
                  </button>
                )}
              </div>
            )}
          </div>

          <div className="keep-color-wrap">
            <button
              type="button"
              className="btn btn-sm keep-footer-btn"
              onClick={() => {
                setOpenReminderCard(null);
                setOpenColorCard((prev) => (prev === p.id ? null : p.id));
              }}
              title="Card color"
              aria-label="Card color"
            >
              <Icon name="sparkles" size={13} />
            </button>
            {openColorCard === p.id && (
              <div className="keep-color-popover" role="menu" aria-label="Card colors">
                {KEEP_CARD_COLORS.map((c) => (
                  <button
                    key={c}
                    type="button"
                    className={`keep-swatch keep-swatch-${c}${color === c ? " active" : ""}`}
                    onClick={() => void handleSetColor(p.id, c)}
                    title={c}
                    aria-label={`Color ${c}`}
                  />
                ))}
              </div>
            )}
          </div>

          <button
            type="button"
            className="btn btn-sm keep-footer-btn"
            onClick={() => void handleSendToMel(p)}
            title="Send to Mel / MiRooms"
            aria-label="Send to Mel or MiRooms"
          >
            <Icon name="external" size={13} />
          </button>

          <button
            type="button"
            className="btn btn-sm keep-footer-btn"
            onClick={() => void onArchive(p.id)}
            title="Archive note"
            aria-label="Archive note"
          >
            <Icon name="archive" size={13} />
          </button>
        </div>
      </article>
    );
  };

  return (
    <div className="keep-board" data-testid="keep-board-view">
      <div className="keep-filter-chips" role="tablist" aria-label="Filter notes" data-testid="keep-filter-chips">
        {BASE_FILTERS.map(([k, label]) => (
          <button
            key={k}
            type="button"
            role="tab"
            aria-selected={activeFilter === k}
            className={`keep-chip${activeFilter === k ? " active" : ""}`}
            onClick={() => setActiveFilter(k)}
            data-testid={`keep-chip-${k}`}
          >
            {label}
          </button>
        ))}
        {allTags.map((tag) => {
          const k: KeepFilterKind = `tag:${tag}`;
          return (
            <button
              key={k}
              type="button"
              role="tab"
              aria-selected={activeFilter === k}
              className={`keep-chip${activeFilter === k ? " active" : ""}`}
              onClick={() => setActiveFilter(k)}
            >
              #{tag}
            </button>
          );
        })}
      </div>

      {!filteredPages.length ? (
        <div className="keep-board-empty">
          No notes match this filter. Use “Take a note…” above to capture one in 1 click.
        </div>
      ) : (
        <>
          {pinned.length > 0 && (
            <section className="keep-section">
              <div className="keep-section-label">PINNED</div>
              <div className="keep-grid">{pinned.map(renderCard)}</div>
            </section>
          )}
          {others.length > 0 && (
            <section className="keep-section">
              {pinned.length > 0 && <div className="keep-section-label">OTHERS</div>}
              <div className="keep-grid">{others.map(renderCard)}</div>
            </section>
          )}
        </>
      )}
    </div>
  );
}
