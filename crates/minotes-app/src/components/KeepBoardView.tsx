import { useState, useEffect, useMemo } from "react";
import type { Block, Page } from "../lib/api";
import * as api from "../lib/api";
import {
  KEEP_CARD_COLORS,
  type KeepCardColor,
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
  const [openColorCard, setOpenColorCard] = useState<string | null>(null);
  const [expandedDone, setExpandedDone] = useState<Record<string, boolean>>({});

  useEffect(() => {
    let cancelled = false;
    const ids = visiblePages.map((p) => p.id);
    if (!ids.length) {
      setBlocksByPage({});
      setColorsByPage({});
      return;
    }

    api
      .getPropertiesBatch(ids)
      .then((batch) => {
        if (cancelled) return;
        const nextColors: Record<string, KeepCardColor> = {};
        for (const [pid, props] of Object.entries(batch)) {
          const hit = props.find((pr) => pr.key === "card_color");
          if (hit?.value) nextColors[pid] = normalizeCardColor(hit.value);
        }
        setColorsByPage(nextColors);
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
      showToast(`Could not uncheck items: ${errorMessage(e)}`);
    }
  };

  const handleSetColor = async (pageId: string, color: KeepCardColor) => {
    setColorsByPage((prev) => ({ ...prev, [pageId]: color }));
    setOpenColorCard(null);
    try {
      await api.setProperty(pageId, "page", "card_color", color, "text");
    } catch (e) {
      showToast(`Could not set card color: ${errorMessage(e)}`);
    }
  };

  const { pinned, others } = useMemo(
    () => sortKeepPages(visiblePages, pinnedIds),
    [visiblePages, pinnedIds],
  );

  const renderCard = (p: Page) => {
    const isPinned = pinnedIds.has(p.id);
    const color = colorsByPage[p.id] ?? "default";
    const blocks = blocksByPage[p.id] ?? [];
    const { active, completed, plain } = splitChecklistBlocks(blocks);
    const doneOpen = !!expandedDone[p.id];

    return (
      <article
        key={p.id}
        className={`keep-card keep-card-${color}`}
        data-testid={`keep-card-${p.id}`}
      >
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
          {plain.slice(0, active.length ? 3 : 5).map((b) => (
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
              onClick={() =>
                setOpenColorCard((prev) => (prev === p.id ? null : p.id))
              }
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

  if (!visiblePages.length) {
    return (
      <div className="keep-board-empty" data-testid="keep-board-view">
        No notes match. Use “Take a note…” above to capture one in 1 click.
      </div>
    );
  }

  return (
    <div className="keep-board" data-testid="keep-board-view">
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
    </div>
  );
}
