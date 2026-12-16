import { useState, useEffect, useMemo, useRef } from "react";
import type { Block, Page } from "../lib/api";
import * as api from "../lib/api";
import { attachmentMarkdown, displaySrc, storeFile } from "../lib/attachments";
import { buildAutoTidyPlan, type AutoTidyPlan } from "../lib/keepAutoTidy";
import { parseGoogleKeepTakeout } from "../lib/keepTakeout";
import {
  KEEP_CARD_COLORS,
  KEEP_CARD_THEMES,
  type KeepCardColor,
  type KeepCardTheme,
  type KeepFilterKind,
  type ReminderPreset,
  computeReminderPreset,
  extractAudioSrc,
  extractHashtags,
  extractImageSrc,
  extractUrls,
  extractWhiteboardId,
  formatReminderLabel,
  getChecklistIndent,
  indentChecklistContent,
  matchesKeepFilter,
  normalizeCardColor,
  normalizeCardTheme,
  outdentChecklistContent,
  parseChecklistBlock,
  reorderById,
  sortKeepPages,
  splitChecklistBlocks,
  toggleBlocksCheckboxes,
  toggleChecklistContent,
  uncheckChecklistContent,
} from "../lib/keepModel";
import { showToast } from "../lib/toast";
import { errorMessage } from "../lib/errors";
import { resolveExternalHubUrl } from "../lib/settings";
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
    const cfg = resolveExternalHubUrl();
    if (cfg) return cfg;
  } catch { /* ignore */ }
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
  const [themesByPage, setThemesByPage] = useState<Record<string, KeepCardTheme>>({});
  const [remindersByPage, setRemindersByPage] = useState<Record<string, string>>({});
  const [sharedRoomByPage, setSharedRoomByPage] = useState<Record<string, string>>({});
  const [customOrder, setCustomOrder] = useState<string[]>([]);
  const [selectedIds, setSelectedIds] = useState<Set<string>>(new Set());
  const [batchTag, setBatchTag] = useState("");
  const [openColorCard, setOpenColorCard] = useState<string | null>(null);
  const [openReminderCard, setOpenReminderCard] = useState<string | null>(null);
  const [openShareCard, setOpenShareCard] = useState<string | null>(null);
  const [shareRoomInput, setShareRoomInput] = useState("general");
  const [expandedDone, setExpandedDone] = useState<Record<string, boolean>>({});
  const [activeFilter, setActiveFilter] = useState<KeepFilterKind>("all");
  const [ocrBusyId, setOcrBusyId] = useState<string | null>(null);
  const [tidyPlan, setTidyPlan] = useState<AutoTidyPlan | null>(null);
  const [importingKeep, setImportingKeep] = useState(false);
  const keepImportRef = useRef<HTMLInputElement>(null);
  const [draggingCardId, setDraggingCardId] = useState<string | null>(null);
  const [draggingBlock, setDraggingBlock] = useState<{ pageId: string; blockId: string } | null>(null);
  const swipeRef = useRef<{ id: string; startX: number; startY: number } | null>(null);
  const longPressRef = useRef<number | null>(null);

  useEffect(() => {
    let cancelled = false;
    const ids = visiblePages.map((p) => p.id);
    setCustomOrder((prev) => {
      const existing = prev.filter((id) => ids.includes(id));
      const added = ids.filter((id) => !existing.includes(id));
      return [...existing, ...added];
    });
    if (!ids.length) {
      setBlocksByPage({});
      setColorsByPage({});
      setThemesByPage({});
      setRemindersByPage({});
      setSharedRoomByPage({});
      return;
    }

    api
      .getPropertiesBatch(ids)
      .then((batch) => {
        if (cancelled) return;
        const nextColors: Record<string, KeepCardColor> = {};
        const nextThemes: Record<string, KeepCardTheme> = {};
        const nextReminders: Record<string, string> = {};
        const nextRooms: Record<string, string> = {};
        for (const [pid, props] of Object.entries(batch)) {
          const hitColor = props.find((pr) => pr.key === "card_color");
          if (hitColor?.value) nextColors[pid] = normalizeCardColor(hitColor.value);
          const hitTheme = props.find((pr) => pr.key === "card_theme");
          if (hitTheme?.value) nextThemes[pid] = normalizeCardTheme(hitTheme.value);
          const hitRem = props.find((pr) => pr.key === "reminder_at");
          if (hitRem?.value) nextReminders[pid] = hitRem.value;
          const hitRoom = props.find((pr) => pr.key === "shared_room");
          if (hitRoom?.value) nextRooms[pid] = hitRoom.value;
        }
        setColorsByPage(nextColors);
        setThemesByPage(nextThemes);
        setRemindersByPage(nextReminders);
        setSharedRoomByPage(nextRooms);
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

  const handleIndentBlock = async (pageId: string, block: Block, indent: boolean) => {
    const prevContent = block.content;
    const nextContent = indent
      ? indentChecklistContent(block.content)
      : outdentChecklistContent(block.content);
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
      showToast(`Could not indent item: ${errorMessage(e)}`);
    }
  };

  const handleBlockDrop = async (pageId: string, targetBlockId: string) => {
    if (!draggingBlock || draggingBlock.pageId !== pageId || draggingBlock.blockId === targetBlockId) {
      setDraggingBlock(null);
      return;
    }
    const cur = blocksByPage[pageId] ?? [];
    const reordered = reorderById(cur, draggingBlock.blockId, targetBlockId);
    const newPos = reordered.findIndex((b) => b.id === draggingBlock.blockId);
    const movedId = draggingBlock.blockId;
    setDraggingBlock(null);
    setBlocksByPage((prev) => ({ ...prev, [pageId]: reordered }));
    if (newPos >= 0) {
      try {
        await api.reorderBlock(movedId, undefined, newPos);
        onChanged?.();
      } catch { /* local order kept */ }
    }
  };

  const handleCardDrop = async (targetPageId: string) => {
    if (!draggingCardId || draggingCardId === targetPageId) {
      setDraggingCardId(null);
      return;
    }
    const fromId = draggingCardId;
    setDraggingCardId(null);
    const nextOrder = reorderById(
      customOrder.map((id) => ({ id })),
      fromId,
      targetPageId,
    ).map((x) => x.id);
    setCustomOrder(nextOrder);
    const newIdx = nextOrder.indexOf(fromId);
    if (newIdx >= 0) {
      try {
        if (pinnedIds.has(fromId)) await api.reorderFavorite(fromId, newIdx);
        else await api.reorderPage(fromId, newIdx);
        onChanged?.();
      } catch { /* keep local order */ }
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

  const handleToggleCheckboxes = async (pageId: string) => {
    const cur = blocksByPage[pageId] ?? [];
    if (!cur.length) return;
    const { mode, blocks: nextBlocks } = toggleBlocksCheckboxes(cur);
    setBlocksByPage((prev) => ({ ...prev, [pageId]: nextBlocks }));
    try {
      await Promise.all(
        nextBlocks.map((b, i) =>
          b.content !== cur[i].content ? api.updateBlock(b.id, b.content) : Promise.resolve(),
        ),
      );
      onChanged?.();
      showToast(mode === "checklist" ? "Converted note to checklist" : "Hidden checkboxes");
    } catch (e) {
      setBlocksByPage((prev) => ({ ...prev, [pageId]: cur }));
      showToast(`Could not toggle checkboxes: ${errorMessage(e)}`);
    }
  };

  const handleMakeCopy = async (p: Page) => {
    const cur = blocksByPage[p.id] ?? [];
    try {
      const stamp = new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" });
      let copy: api.Page;
      try {
        copy = await api.createPage(`${p.title} (Copy)`);
      } catch {
        copy = await api.createPage(`${p.title} (Copy ${stamp})`);
      }
      for (const b of cur) {
        await api.createBlock(copy.id, b.content);
      }
      const c = colorsByPage[p.id];
      if (c && c !== "default") await api.setProperty(copy.id, "page", "card_color", c, "text");
      const t = themesByPage[p.id];
      if (t && t !== "none") await api.setProperty(copy.id, "page", "card_theme", t, "text");
      onChanged?.();
      showToast(`Duplicated “${p.title}”`);
    } catch (e) {
      showToast(`Could not duplicate note: ${errorMessage(e)}`);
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

  const handleSetTheme = async (pageId: string, theme: KeepCardTheme) => {
    const prevTheme = themesByPage[pageId] ?? "none";
    setThemesByPage((prev) => ({ ...prev, [pageId]: theme }));
    setOpenColorCard(null);
    try {
      await api.setProperty(pageId, "page", "card_theme", theme, "text");
    } catch (e) {
      setThemesByPage((prev) => ({ ...prev, [pageId]: prevTheme }));
      showToast(`Could not set card theme: ${errorMessage(e)}`);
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
      setRemindersByPage((prev) => {
        const next = { ...prev };
        if (prevRem) next[pageId] = prevRem;
        else delete next[pageId];
        return next;
      });
      showToast(`Could not update reminder: ${errorMessage(e)}`);
    }
  };

  const handleShareRoom = async (p: Page, rawRoom: string) => {
    const room = rawRoom.trim().replace(/^#/, "");
    setOpenShareCard(null);
    setSharedRoomByPage((prev) => {
      const next = { ...prev };
      if (room) next[p.id] = room;
      else delete next[p.id];
      return next;
    });
    try {
      await api.setProperty(p.id, "page", "shared_room", room, "text");
      if (!room) {
        showToast("Removed MiRooms share badge");
        return;
      }
      const base = resolveOmniSurfaceBase();
      if (base) {
        await fetch(`${base}/v1/omnisurface/minotes/share`, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ page_id: p.id, room_slug: room }),
        }).catch(() => {});
      }
      showToast(`Shared “${p.title}” to #${room}`);
    } catch (e) {
      showToast(`Could not share note: ${errorMessage(e)}`);
    }
  };

  const handleGrabImageText = async (pageId: string, imgSrc: string) => {
    const base = resolveOmniSurfaceBase();
    if (!base) {
      showToast("Enable External Hub / OCR in Settings → Plugins to use image OCR.");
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

  // ── Multi-Select Batch Actions ──
  const toggleSelected = (pageId: string) => {
    setSelectedIds((prev) => {
      const next = new Set(prev);
      if (next.has(pageId)) next.delete(pageId);
      else next.add(pageId);
      return next;
    });
  };

  const handleBatchPin = async () => {
    const ids = Array.from(selectedIds);
    for (const id of ids) await onPinToggle(id, true);
    setSelectedIds(new Set());
  };

  const handleBatchColor = async (color: KeepCardColor) => {
    const ids = Array.from(selectedIds);
    await Promise.all(ids.map((id) => handleSetColor(id, color)));
    setSelectedIds(new Set());
  };

  const handleBatchTag = async () => {
    const clean = batchTag.trim().replace(/^#/, "").replace(/[^A-Za-z0-9_-]/g, "");
    if (!clean) return;
    const ids = Array.from(selectedIds);
    for (const id of ids) {
      await api.createBlock(id, `#${clean}`).catch(() => {});
    }
    setBatchTag("");
    setSelectedIds(new Set());
    onChanged?.();
    showToast(`Added #${clean} to ${ids.length} cards`);
  };

  const handleBatchMerge = async () => {
    const ids = Array.from(selectedIds);
    if (ids.length < 2) return;
    const chosenPages = visiblePages.filter((p) => ids.includes(p.id));
    try {
      const stamp = new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
      const merged = await api.createPage(`Merged Notes (${stamp})`);
      for (const p of chosenPages) {
        await api.createBlock(merged.id, `## ${p.title}`);
        for (const b of blocksByPage[p.id] ?? []) {
          await api.createBlock(merged.id, b.content);
        }
      }
      setSelectedIds(new Set());
      onChanged?.();
      showToast(`Merged ${chosenPages.length} cards into “${merged.title}”`);
    } catch (e) {
      showToast(`Could not merge notes: ${errorMessage(e)}`);
    }
  };

  const handleBatchArchive = async () => {
    const ids = Array.from(selectedIds);
    for (const id of ids) await onArchive(id);
    setSelectedIds(new Set());
  };

  const handleOpenAutoTidy = () => {
    const tidyNotes = visiblePages.map((p) => {
      const blocks = blocksByPage[p.id] ?? [];
      return {
        id: p.id,
        title: p.title,
        content: blocks.map((b) => b.content).join("\n"),
        tags: extractHashtags(blocks),
      };
    });
    setTidyPlan(buildAutoTidyPlan(tidyNotes));
  };

  const handleApplyAutoTidy = async () => {
    if (!tidyPlan) return;
    let applied = 0;
    try {
      for (const cand of tidyPlan.checklistCandidates.slice(0, 10)) {
        await handleToggleCheckboxes(cand.note.id);
        applied++;
      }
      for (const cl of tidyPlan.clusters.slice(0, 6)) {
        for (const n of cl.notes) {
          if (!n.tags.includes(cl.topic)) {
            await api.createBlock(n.id, `#${cl.topic}`).catch(() => {});
            applied++;
          }
        }
      }
      setTidyPlan(null);
      onChanged?.();
      showToast(applied ? `Auto-Tidy applied ${applied} cleanups` : "Board is already tidy!");
    } catch (e) {
      showToast(`Auto-Tidy error: ${errorMessage(e)}`);
    }
  };

  const handleImportKeepFile = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    e.target.value = "";
    if (!file) return;
    setImportingKeep(true);
    try {
      const bytes = new Uint8Array(await file.arrayBuffer());
      const res = await parseGoogleKeepTakeout(bytes, file.name);
      let imported = 0;
      for (const n of res.notes.slice(0, 200)) {
        let pg: api.Page;
        try {
          pg = await api.createPage(n.title);
        } catch {
          pg = await api.createPage(`${n.title} (${Date.now().toString().slice(-4)})`);
        }
        for (const line of n.blocks) {
          await api.createBlock(pg.id, line);
        }
        for (const att of n.attachments) {
          try {
            const stored = await storeFile(
              new File([new Uint8Array(att.bytes)], att.name, { type: att.mime }),
            );
            await api.createBlock(pg.id, attachmentMarkdown(stored));
          } catch { /* continue */ }
        }
        if (n.color !== "default") {
          await api.setProperty(pg.id, "page", "card_color", n.color, "text").catch(() => {});
        }
        if (n.pinned) await api.addFavorite(pg.id).catch(() => {});
        if (n.archived) await api.archivePage(pg.id).catch(() => {});
        imported++;
      }
      onChanged?.();
      showToast(`Imported ${imported} Google Keep note(s)${res.skipped ? ` (${res.skipped} trashed skipped)` : ""}`);
    } catch (err) {
      showToast(`Could not import Google Keep file: ${errorMessage(err)}`);
    } finally {
      setImportingKeep(false);
    }
  };

  const allTags = useMemo(() => {
    const set = new Set<string>();
    for (const blocks of Object.values(blocksByPage)) {
      for (const t of extractHashtags(blocks)) set.add(t);
    }
    return Array.from(set).sort().slice(0, 8);
  }, [blocksByPage]);

  const orderedPages = useMemo(() => {
    const idx = new Map(customOrder.map((id, i) => [id, i]));
    return [...visiblePages].sort((a, b) => (idx.get(a.id) ?? 999) - (idx.get(b.id) ?? 999));
  }, [visiblePages, customOrder]);

  const filteredPages = useMemo(() => {
    return orderedPages.filter((p) => {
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
  }, [orderedPages, blocksByPage, pinnedIds, remindersByPage, activeFilter]);

  const { pinned, others } = useMemo(
    () => sortKeepPages(filteredPages, pinnedIds),
    [filteredPages, pinnedIds],
  );

  const renderCard = (p: Page) => {
    const isPinned = pinnedIds.has(p.id);
    const isSelected = selectedIds.has(p.id);
    const color = colorsByPage[p.id] ?? "default";
    const theme = themesByPage[p.id] ?? "none";
    const reminderIso = remindersByPage[p.id] ?? "";
    const sharedRoom = sharedRoomByPage[p.id] ?? "";
    const blocks = blocksByPage[p.id] ?? [];
    const { active, completed, plain } = splitChecklistBlocks(blocks);
    const doneOpen = !!expandedDone[p.id];
    const firstImg = blocks.map((b) => extractImageSrc(b.content)).find(Boolean) ?? null;
    const firstAudio = blocks.map((b) => extractAudioSrc(b.content)).find(Boolean) ?? null;
    const firstSketch = blocks.map((b) => extractWhiteboardId(b.content)).find(Boolean) ?? null;
    const urls = extractUrls(blocks).slice(0, 2);
    const plainLines = plain.filter(
      (b) => !extractImageSrc(b.content) && !extractAudioSrc(b.content) && !extractWhiteboardId(b.content),
    );

    return (
      <article
        key={p.id}
        draggable
        onDragStart={() => setDraggingCardId(p.id)}
        onDragOver={(e) => e.preventDefault()}
        onDrop={(e) => {
          e.preventDefault();
          void handleCardDrop(p.id);
        }}
        onDragEnd={() => setDraggingCardId(null)}
        onTouchStart={(e) => {
          if (e.touches.length !== 1) return;
          const t = e.touches[0];
          swipeRef.current = { id: p.id, startX: t.clientX, startY: t.clientY };
          if (longPressRef.current) window.clearTimeout(longPressRef.current);
          longPressRef.current = window.setTimeout(() => toggleSelected(p.id), 520);
        }}
        onTouchMove={(e) => {
          if (!swipeRef.current || e.touches.length !== 1) return;
          const dx = Math.abs(e.touches[0].clientX - swipeRef.current.startX);
          const dy = Math.abs(e.touches[0].clientY - swipeRef.current.startY);
          if (dx > 12 || dy > 12) {
            if (longPressRef.current) {
              window.clearTimeout(longPressRef.current);
              longPressRef.current = null;
            }
          }
        }}
        onTouchEnd={(e) => {
          if (longPressRef.current) {
            window.clearTimeout(longPressRef.current);
            longPressRef.current = null;
          }
          const st = swipeRef.current;
          swipeRef.current = null;
          if (!st || st.id !== p.id || !e.changedTouches.length) return;
          const dx = Math.abs(e.changedTouches[0].clientX - st.startX);
          const dy = Math.abs(e.changedTouches[0].clientY - st.startY);
          if (dx >= 96 && dx > dy * 1.6) {
            void onArchive(p.id);
          }
        }}
        className={`keep-card keep-card-${color}${theme !== "none" ? ` keep-card-theme-${theme}` : ""}${isSelected ? " selected" : ""}${draggingCardId === p.id ? " dragging" : ""}`}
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
          <input
            type="checkbox"
            className="keep-card-select"
            checked={isSelected}
            onChange={() => toggleSelected(p.id)}
            aria-label={`Select ${p.title}`}
            data-testid={`keep-select-${p.id}`}
          />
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

        {(reminderIso || sharedRoom) && (
          <div className="keep-card-badges">
            {reminderIso && (
              <div className="keep-reminder-badge" data-testid={`keep-reminder-badge-${p.id}`}>
                <Icon name="bell" size={12} />
                <span>{formatReminderLabel(reminderIso)}</span>
              </div>
            )}
            {sharedRoom && (
              <div className="keep-shared-badge" data-testid={`keep-shared-badge-${p.id}`}>
                <Icon name="external" size={12} />
                <span>#{sharedRoom}</span>
              </div>
            )}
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
            const indent = getChecklistIndent(b.content) > 0;
            return (
              <div
                key={b.id}
                draggable
                onDragStart={(e) => {
                  e.stopPropagation();
                  setDraggingBlock({ pageId: p.id, blockId: b.id });
                }}
                onDragOver={(e) => {
                  e.preventDefault();
                  e.stopPropagation();
                }}
                onDrop={(e) => {
                  e.preventDefault();
                  e.stopPropagation();
                  void handleBlockDrop(p.id, b.id);
                }}
                className={`keep-check-row${indent ? " keep-check-indent" : ""}`}
              >
                <input
                  type="checkbox"
                  checked={false}
                  onChange={() => void handleTickBlock(p.id, b)}
                />
                <span className="keep-check-text">{parsed.text}</span>
                <button
                  type="button"
                  className="keep-indent-btn"
                  onClick={() => void handleIndentBlock(p.id, b, !indent)}
                  title={indent ? "Outdent sub-item" : "Indent sub-item"}
                  aria-label={indent ? "Outdent sub-item" : "Indent sub-item"}
                >
                  <Icon name={indent ? "arrow-left" : "arrow-right"} size={12} />
                </button>
              </div>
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
          {urls.map((u) => (
            <a
              key={u.url}
              className="keep-link-strip"
              href={u.url}
              target="_blank"
              rel="noopener noreferrer"
              onClick={(e) => e.stopPropagation()}
            >
              <Icon name="link" size={12} />
              <strong>{u.host}</strong>
              <span>{u.displayPath}</span>
            </a>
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
                setOpenShareCard(null);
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
                setOpenShareCard(null);
                setOpenColorCard((prev) => (prev === p.id ? null : p.id));
              }}
              title="Card color & theme"
              aria-label="Card color and theme"
            >
              <Icon name="sparkles" size={13} />
            </button>
            {openColorCard === p.id && (
              <div className="keep-color-popover keep-palette-box" role="menu" aria-label="Card colors and themes">
                <div className="keep-swatch-row">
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
                <div className="keep-theme-row">
                  {KEEP_CARD_THEMES.map((t) => (
                    <button
                      key={t}
                      type="button"
                      className={`keep-chip${theme === t ? " active" : ""}`}
                      onClick={() => void handleSetTheme(p.id, t)}
                    >
                      {t}
                    </button>
                  ))}
                </div>
              </div>
            )}
          </div>

          <button
            type="button"
            className="btn btn-sm keep-footer-btn"
            onClick={() => void handleToggleCheckboxes(p.id)}
            title="Show or hide checkboxes"
            aria-label="Show or hide checkboxes"
          >
            <Icon name="square-check" size={13} />
          </button>

          <button
            type="button"
            className="btn btn-sm keep-footer-btn"
            onClick={() => void handleMakeCopy(p)}
            title="Make a copy"
            aria-label="Make a copy"
          >
            <Icon name="copy" size={13} />
          </button>

          {resolveOmniSurfaceBase() && (
          <div className="keep-color-wrap">
            <button
              type="button"
              className="btn btn-sm keep-footer-btn"
              onClick={() => {
                setOpenColorCard(null);
                setOpenReminderCard(null);
                setShareRoomInput(sharedRoom || "general");
                setOpenShareCard((prev) => (prev === p.id ? null : p.id));
              }}
              title="Share to Hub"
              aria-label="Share to hub"
            >
              <Icon name="external" size={13} />
            </button>
            {openShareCard === p.id && (
              <div className="keep-reminder-popover" role="menu" aria-label="Share to hub">
                <input
                  type="text"
                  className="keep-reminder-custom"
                  value={shareRoomInput}
                  onChange={(e) => setShareRoomInput(e.target.value)}
                  placeholder="Room slug (e.g. general)"
                  aria-label="Hub room slug"
                />
                <button
                  type="button"
                  className="keep-reminder-opt"
                  onClick={() => void handleShareRoom(p, shareRoomInput || "general")}
                >
                  Share to #{(shareRoomInput || "general").replace(/^#/, "")}
                </button>
                {sharedRoom && (
                  <button
                    type="button"
                    className="keep-reminder-opt keep-reminder-clear"
                    onClick={() => void handleShareRoom(p, "")}
                  >
                    Unshare
                  </button>
                )}
              </div>
            )}
          </div>
          )}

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
        <div className="keep-board-utils">
          <button
            type="button"
            className="btn btn-sm"
            onClick={handleOpenAutoTidy}
            data-testid="keep-autotidy-btn"
          >
            <Icon name="sparkles" size={13} /> Auto-Tidy
          </button>
          <button
            type="button"
            className="btn btn-sm"
            disabled={importingKeep}
            onClick={() => keepImportRef.current?.click()}
            data-testid="keep-import-takeout-btn"
          >
            <Icon name="file-plus" size={13} /> {importingKeep ? "Importing…" : "Import Google Keep (.zip)"}
          </button>
          <input
            ref={keepImportRef}
            type="file"
            accept=".zip,.json"
            style={{ display: "none" }}
            onChange={(e) => void handleImportKeepFile(e)}
            data-testid="keep-import-takeout-input"
          />
        </div>
      </div>

      {tidyPlan && (
        <div className="keep-autotidy-panel" data-testid="keep-autotidy-panel">
          <div className="keep-autotidy-head">
            <strong>Auto-Tidy Preview</strong>
            <div className="keep-autotidy-actions">
              <button type="button" className="btn btn-sm btn-primary" onClick={() => void handleApplyAutoTidy()}>
                Apply Plan
              </button>
              <button type="button" className="btn btn-sm" onClick={() => setTidyPlan(null)}>
                Close
              </button>
            </div>
          </div>
          <div className="keep-autotidy-summary">
            {tidyPlan.duplicates.length} duplicate pair(s) · {tidyPlan.clusters.length} topic cluster(s) · {tidyPlan.checklistCandidates.length} checklist candidate(s)
          </div>
          {tidyPlan.duplicates.slice(0, 4).map((d) => (
            <div key={`${d.a.id}-${d.b.id}`} className="keep-autotidy-row">
              Duplicate: <strong>{d.a.title}</strong> and <strong>{d.b.title}</strong> ({Math.round(d.score * 100)}%)
            </div>
          ))}
          {tidyPlan.clusters.slice(0, 4).map((c) => (
            <div key={c.topic} className="keep-autotidy-row">
              Cluster <strong>#{c.topic}</strong>: {c.notes.length} notes
            </div>
          ))}
          {tidyPlan.checklistCandidates.slice(0, 4).map((c) => (
            <div key={c.note.id} className="keep-autotidy-row">
              Convert to checklist: <strong>{c.note.title}</strong> ({c.lines.length} lines)
            </div>
          ))}
        </div>
      )}

      {selectedIds.size > 0 && (
        <div className="keep-batch-bar" role="toolbar" aria-label="Selected cards" data-testid="keep-batch-bar">
          <strong>{selectedIds.size} selected</strong>
          <button type="button" className="btn btn-sm" onClick={() => void handleBatchPin()}>
            <Icon name="pin" size={13} /> Pin
          </button>
          <div className="keep-swatch-row">
            {KEEP_CARD_COLORS.map((c) => (
              <button
                key={c}
                type="button"
                className={`keep-swatch keep-swatch-${c}`}
                onClick={() => void handleBatchColor(c)}
                title={`Batch color ${c}`}
                aria-label={`Batch color ${c}`}
              />
            ))}
          </div>
          <input
            type="text"
            className="keep-batch-tag-in"
            placeholder="#tag"
            value={batchTag}
            onChange={(e) => setBatchTag(e.target.value)}
            onKeyDown={(e) => { if (e.key === "Enter") void handleBatchTag(); }}
            aria-label="Batch tag name"
          />
          <button type="button" className="btn btn-sm" onClick={() => void handleBatchTag()}>
            Add tag
          </button>
          {selectedIds.size >= 2 && (
            <button type="button" className="btn btn-sm btn-primary" onClick={() => void handleBatchMerge()}>
              Merge ({selectedIds.size})
            </button>
          )}
          <button type="button" className="btn btn-sm" onClick={() => void handleBatchArchive()}>
            <Icon name="archive" size={13} /> Archive
          </button>
          <button type="button" className="btn btn-sm" onClick={() => setSelectedIds(new Set())}>
            Clear
          </button>
        </div>
      )}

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
