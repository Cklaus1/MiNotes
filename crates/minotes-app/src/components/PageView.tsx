import { useState, useRef, useCallback, useEffect, useLayoutEffect, useMemo } from "react";
import { flushSync } from "react-dom";
import type { Block, PageTree, Property } from "../lib/api";
import * as api from "../lib/api";
import { setPendingReveal, takePendingReveal } from "../lib/pendingReveal";
import { getSettings } from "../lib/settings";
import { localDateKey } from "../lib/dates";
import BlockItem from "./BlockItem";
import type { BlockItemHandle, DropPosition, FocusPosition } from "./BlockItem";
import { applyDrop, dropPlacement, effectiveDrop, indentPlacement, outdentPlacement, outlineOrder, positionsAfter } from "../lib/blockTree";
import { mergeMarkdown } from "../editor/mergeBlocks";
import type { PastedBlock } from "../editor/pasteMarkdown";
import { noteBlockContent, refreshShownBlockRefs } from "../lib/blockRefs";
import { caretAfterMarkdown } from "../editor/staticRender";
import { fillTemplate, saveUserTemplate, templateFromBlocks, templateNameTaken, refreshUserTemplates } from "../lib/templates";
import BacklinksPanel from "./BacklinksPanel";
import UnlinkedRefsPanel from "./UnlinkedRefsPanel";
import LinkPreview from "./LinkPreview";
import { undoStack, type UndoMove } from "../lib/undoStack";
import { executeRedo, executeUndo, placeBlock } from "../lib/undoManager";
import { undoScope } from "../lib/undoScope";
import { isTabKey } from "../editor/useBlockEditor";
import { registerTestApi } from "../lib/testApi";
import TableOfContents from "./TableOfContents";
import { downloadHtml, printPage } from "../lib/exportPage";
import { extractTags } from "../lib/tagExtractor";
import { showToast, showUndoToast } from "../lib/toast";
import { confirmDialog, plural, promptDialog } from "../lib/confirm";
import { errorMessage } from "../lib/errors";
import { suggestLinks, type LinkSuggestion } from "../lib/linkSuggestions";
import { prefetchBlockProperties } from "../lib/blockProperties";
import { estimateHeight, prefixHeights, windowPlan, windowRange, windowThreshold } from "../lib/blockWindow";
import { registerFlush } from "../lib/pendingEdits";
import { getSettingsCached } from "../lib/cachedSettings";
import RemoteImageBar from "./RemoteImageBar";
import { hasOpenLayer } from "../lib/layers";
import { isCardBlock, isEmptyContent } from "../lib/cardBlocks";
import { LIST_TYPE_KEY, LIST_TYPE_NUMBER, TURN_INTO, listNumbers, nextTaskState, turnIntoContent, withTaskState, type TurnIntoKind } from "../lib/turnInto";
import Icon from "./Icon";
import PropertyEditor from "./PropertyEditor";
import { isInternalProperty } from "../lib/propertyKeys";

/**
 * Big pages render progressively: the first INITIAL_RENDER blocks at once, the
 * rest in slices sized to take ~SLICE_BUDGET_MS each, so the page paints and
 * reacts to input right away instead of freezing until every block exists.
 */
const INITIAL_RENDER = 80;
const SLICE_BUDGET_MS = 40;

/**
 * Blocks created by Enter exist locally (with a temporary id) before the backend
 * has created them, so the new block can take focus within the same keystroke.
 */
let tempIdCounter = 0;
const TEMP_PREFIX = "tmp-";
const newTempId = () => `${TEMP_PREFIX}${Date.now().toString(36)}-${++tempIdCounter}`;
const isTempId = (id: string) => id.startsWith(TEMP_PREFIX);

const propError = (e: unknown) => String((e as any)?.message ?? e);

interface Props {
  pageTree: PageTree;
  onUpdateBlock: (id: string, content: string) => void;
  onDeleteBlock: (id: string) => void;
  onPageLinkClick: (title: string) => void;
  onShiftClick?: (title: string) => void;
  onJournalNav?: (date: string) => void;
  onRefreshPage: () => void;
  onOpenWhiteboard?: (whiteboardId: string) => void;
  onRenamePage?: (newTitle: string) => void;
}

const NO_PROPS: Property[] = [];

export default function PageView({
  pageTree, onUpdateBlock, onDeleteBlock, onPageLinkClick, onShiftClick, onJournalNav, onRefreshPage, onOpenWhiteboard, onRenamePage,
}: Props) {
  const { page } = pageTree;
  // Local blocks state for optimistic updates (prevents full re-render on Enter)
  const [localBlocks, setLocalBlocks] = useState(pageTree.blocks);
  const blocks = localBlocks;

  // Progressive rendering (see INITIAL_RENDER): how many visible blocks exist in
  // the DOM. Resets to INITIAL_RENDER on every page change.
  const [renderState, setRenderState] = useState({ pageId: pageTree.page.id, limit: INITIAL_RENDER });
  const renderLimit = renderState.pageId === pageTree.page.id ? renderState.limit : INITIAL_RENDER;
  const renderLimitRef = useRef(renderLimit);
  renderLimitRef.current = renderLimit;
  const sliceRef = useRef({ size: 150, startedAt: 0 });
  // Windowing of big pages (see "Windowing" below): the rendered block range.
  const [win, setWin] = useState({ pageId: pageTree.page.id, start: 0, end: INITIAL_RENDER });
  const winStart = win.pageId === page.id ? win.start : 0;
  const winEnd = win.pageId === page.id ? win.end : INITIAL_RENDER;
  const winRef = useRef({ start: winStart, end: winEnd });
  winRef.current = { start: winStart, end: winEnd };
  const pageIdRef = useRef(page.id);
  pageIdRef.current = page.id;
  /** Measured height of every block that has been on screen (by id). */
  const heightsRef = useRef(new Map<string, number>());
  const scrollerRef = useRef<HTMLDivElement>(null);
  const listRef = useRef<HTMLDivElement>(null);
  const [dragPinId, setDragPinId] = useState<string | null>(null);
  // The block just made by Enter: rendered at once even past the window's edge
  // (it takes the focus in the same keystroke).
  const [enterPinId, setEnterPinId] = useState<string | null>(null);

  // Optimistic edits not yet confirmed by a fetched tree. A refresh (e.g. the delayed
  // [[link]] refresh, or a sync import) may carry a tree read BEFORE these edits
  // landed; reconciling against these maps keeps it from clobbering them.
  const pendingEditsRef = useRef<Map<string, { content: string; at: number }>>(new Map());
  const pendingCreatesRef = useRef<Map<string, number>>(new Map());
  const pendingDeletesRef = useRef<Map<string, number>>(new Map());
  const PENDING_TTL_MS = 5000;
  const markEdited = (id: string, content: string) => {
    pendingEditsRef.current.set(id, { content, at: Date.now() });
  };
  const reconciledPageIdRef = useRef(pageTree.page.id);

  // Temporary (optimistic) block id -> real id, and real id -> the temp id it was
  // rendered under (the React key stays the temp id so the editor isn't remounted
  // and doesn't lose focus or keystrokes when the real id arrives).
  const idMapRef = useRef<Map<string, string>>(new Map());
  const renderKeyRef = useRef<Map<string, string>>(new Map());
  const rid = (id: string) => idMapRef.current.get(id) ?? id;
  // Structural backend writes run strictly in order, so a write that names a block
  // created by an earlier Enter runs after that create and can resolve its real id.
  const opQueueRef = useRef<Promise<unknown>>(Promise.resolve());
  const enqueue = <T,>(fn: () => Promise<T>): Promise<T> => {
    const p = opQueueRef.current.then(fn, fn);
    opQueueRef.current = p.catch(() => {});
    return p;
  };
  // Save barrier (notebook switch): queued creates/moves must reach THIS notebook.
  useEffect(() => registerFlush(() => opQueueRef.current), []);
  // Undo/redo rewrote these blocks on the backend: drop their optimistic
  // bookkeeping so the refreshed tree (e.g. a restored, recently merged-away
  // block) isn't masked for PENDING_TTL_MS.
  useEffect(() => {
    const handler = (e: Event) => {
      for (const id of (e as CustomEvent<{ ids: string[] }>).detail?.ids ?? []) {
        pendingEditsRef.current.delete(id);
        pendingDeletesRef.current.delete(id);
        pendingCreatesRef.current.delete(id);
      }
    };
    window.addEventListener("minotes-undo-applied", handler);
    return () => window.removeEventListener("minotes-undo-applied", handler);
  }, []);

  // Sync from props when page changes or blocks update from parent.
  // Same page: reconcile by id instead of wholesale replacement.
  useEffect(() => {
    if (reconciledPageIdRef.current !== pageTree.page.id) {
      reconciledPageIdRef.current = pageTree.page.id;
      pendingEditsRef.current.clear();
      pendingCreatesRef.current.clear();
      pendingDeletesRef.current.clear();
      setLocalBlocks(pageTree.blocks);
      return;
    }
    const now = Date.now();
    const fresh = (at: number) => now - at < PENDING_TTL_MS;
    setLocalBlocks(prev => {
      const prevById = new Map(prev.map(b => [b.id, b]));
      const activeId = activeBlockIdRef.current;
      const incomingIds = new Set(pageTree.blocks.map(b => b.id));
      const merged: Block[] = [];
      for (const inc of pageTree.blocks) {
        const delAt = pendingDeletesRef.current.get(inc.id);
        if (delAt !== undefined && fresh(delAt)) continue; // deleted locally; stale tree
        pendingDeletesRef.current.delete(inc.id);
        const local = prevById.get(inc.id);
        let content = inc.content;
        const pending = pendingEditsRef.current.get(inc.id);
        if (pending) {
          if (pending.content === inc.content || !fresh(pending.at)) {
            pendingEditsRef.current.delete(inc.id); // confirmed (or expired)
          } else {
            content = pending.content;
          }
        }
        // The focused editor holds unsaved typing: don't push content under it.
        if (local && inc.id === activeId && content !== local.content &&
            blockRefs.current.get(inc.id)?.isDirty()) {
          content = local.content;
        }
        merged.push(local && local.content === content && local.parent_id === inc.parent_id &&
          local.position === inc.position && local.collapsed === inc.collapsed
          ? local : { ...inc, content });
      }
      // Blocks we just created that this (possibly stale) tree doesn't know yet.
      prev.forEach((b, i) => {
        if (incomingIds.has(b.id)) { pendingCreatesRef.current.delete(b.id); return; }
        const createdAt = pendingCreatesRef.current.get(b.id);
        if (createdAt === undefined || !fresh(createdAt)) return;
        const before = prev.slice(0, i).reverse().find(p => merged.some(m => m.id === p.id));
        const at = before ? merged.findIndex(m => m.id === before.id) + 1 : 0;
        merged.splice(at, 0, b);
      });
      return merged;
    });
  }, [pageTree]);
  // A (re)loaded tree may come with blocks changed elsewhere (another page, the
  // CLI, sync): re-read what the ((refs)) and embeds on screen show.
  useEffect(() => { refreshShownBlockRefs(); }, [pageTree]);
  const [loadedProps, setPageProps] = useState<Property[]>([]);
  // Which page `loadedProps` belong to: until the new page's load, the previous
  // page's properties must not show (their row then vanished and the page jumped up).
  const [propsPageId, setPropsPageId] = useState<string | null>(null);
  const pageProps = propsPageId === page.id ? loadedProps : NO_PROPS;
  const [zoomedBlockId, setZoomedBlockId] = useState<string | null>(null);
  const [showProps, setShowProps] = useState(false);
  const [addingProp, setAddingProp] = useState(false);
  const [aliases, setAliases] = useState<string[]>([]);
  const [addingAlias, setAddingAlias] = useState(false);
  const [newAlias, setNewAlias] = useState("");
  // Bug #19: focus targets a block *id*, not an array index. Indices into the raw
  // `blocks` array and into the rendered `filteredVisibleBlocks` list diverge (hidden
  // H1 title, collapsed subtrees), so an index set by one handler focused the wrong
  // element. A block id is unambiguous across both spaces.
  const [focusBlockId, setFocusBlockId] = useState<string | null>(null);

  // AI feature toggles (Settings → AI). Re-read whenever settings change.
  const [aiSettings, setAiSettings] = useState(() => getSettings().ai);
  useEffect(() => {
    const handler = () => setAiSettings(getSettings().ai);
    window.addEventListener("minotes-settings-changed", handler);
    return () => window.removeEventListener("minotes-settings-changed", handler);
  }, []);
  const autoTagEnabled = aiSettings?.autoTag !== false;
  const linkSuggestionsEnabled = aiSettings?.linkSuggestions !== false;

  // AI: Tag suggestions
  const [suggestedTags, setSuggestedTags] = useState<string[]>([]);
  const [dismissedTags, setDismissedTags] = useState<Set<string>>(new Set());
  useEffect(() => {
    if (!autoTagEnabled) { setSuggestedTags([]); return; }
    const { tags } = extractTags(blocks);
    // Bug #33: keep dismissed tags dismissed across edits — only filter them out,
    // never reset the dismissed set on every keystroke.
    setSuggestedTags(tags.filter((t) => !dismissedTags.has(t)));
  }, [blocks, dismissedTags, autoTagEnabled]);
  // Reset dismissals only when navigating to a different page.
  useEffect(() => {
    setDismissedTags(new Set());
  }, [page.id]);

  // AI: Link suggestions
  const [suggestedLinks, setSuggestedLinks] = useState<LinkSuggestion[]>([]);
  const [dismissedLinks, setDismissedLinks] = useState<Set<string>>(new Set());
  // Only the page's text matters here — keyed on a content string (not the blocks
  // array identity, which changes on every optimistic edit) and debounced.
  const pageText = useMemo(() => blocks.map((b) => b.content).join(" "), [blocks]);
  // Clear stale suggestions immediately on navigation / when disabled, and forget
  // the previous page's dismissals so they don't hide this page's suggestions.
  useEffect(() => { setSuggestedLinks([]); }, [page.id, linkSuggestionsEnabled]);
  useEffect(() => { setDismissedLinks(prev => (prev.size ? new Set() : prev)); }, [page.id]);
  useEffect(() => {
    if (!linkSuggestionsEnabled) return;
    // Relevance rules live in lib/linkSuggestions.ts: a page is suggested only when
    // its title is mentioned here or it shares distinctive keywords — never just
    // because it exists.
    let cancelled = false;
    // Candidates come from every page (api.linkCandidates), not the first 100.
    const timer = setTimeout(() => api.linkCandidates(pageText, page.id).then((candidates: api.Page[]) => {
      if (cancelled) return;
      setSuggestedLinks(suggestLinks(pageText, page.id, candidates, dismissedLinks));
    }).catch(() => {}), 250);
    return () => { cancelled = true; clearTimeout(timer); };
  }, [pageText, page.id, dismissedLinks, linkSuggestionsEnabled]);
  const [activeBlockId, setActiveBlockIdState] = useState<string | null>(null);
  const activeBlockIdRef = useRef<string | null>(null);
  const activeBlockTimer = useRef<ReturnType<typeof setTimeout> | null>(null);

  // Debounced active block update — prevents re-render from stealing editor focus on click
  const setActiveBlockId = useCallback((id: string | null) => {
    activeBlockIdRef.current = id;
    if (activeBlockTimer.current) clearTimeout(activeBlockTimer.current);
    activeBlockTimer.current = setTimeout(() => {
      setActiveBlockIdState(id);
    }, 50);
  }, []);
  const [linkPreview, setLinkPreview] = useState<{ pageName: string; x: number; y: number } | null>(null);
  const [selectedBlockIds, setSelectedBlockIds] = useState<Set<string>>(new Set());
  const selectedRef = useRef(selectedBlockIds);
  selectedRef.current = selectedBlockIds;
  const [selectionAnchor, setSelectionAnchor] = useState<number | null>(null);
  // Bug #19: refs keyed by block id (not array index) so focus-by-id is reliable.
  const blockRefs = useRef<Map<string, BlockItemHandle | null>>(new Map());
  const creatingBlockRef = useRef(false);

  
  // Every block's properties in one call, before the blocks' own effects ask
  // (layout effects run before passive ones): see lib/blockProperties.ts.
  useLayoutEffect(() => {
    prefetchBlockProperties(pageTree.blocks.map(b => b.id));
  }, [page.id]);

  // Load page properties
  useEffect(() => {
    let cancelled = false;
    api.getProperties(page.id).then(props => {
      if (cancelled) return;
      setPageProps(props);
      setPropsPageId(page.id);
    }).catch(() => {});
    return () => { cancelled = true; };
  }, [page.id]);

  // A half-typed new page property doesn't follow us to another page.
  useEffect(() => { setAddingProp(false); }, [page.id]);

  // Load aliases
  useEffect(() => {
    let cancelled = false;
    api.getAliases(page.id).then(a => {
      if (cancelled) return;
      setAliases(a);
    }).catch(() => {});
    return () => { cancelled = true; };
  }, [page.id]);

  // Auto-create empty block on empty pages (debounced to avoid race with programmatic block creation)
  const localBlocksRef = useRef(localBlocks);
  localBlocksRef.current = localBlocks;
  useEffect(() => {
    if (blocks.length === 0) {
      const timer = setTimeout(async () => {
        // Re-check — blocks might have been added in the meantime
        if (localBlocksRef.current.length === 0 && !creatingBlockRef.current) {
          creatingBlockRef.current = true;
          try {
            // For virtual journal pages, ensure the page exists first
            if (page.is_journal) {
              try {
                await api.createPage(page.title);
              } catch {
                // Page already exists — that's fine
              }
            }
            await api.createBlock(page.id, "");
            onRefreshPage();
          } catch {
            // Block creation failed — page might not exist
            // Try creating via journal API which handles this
            if (page.is_journal && page.journal_date) {
              try {
                await api.getJournal(page.journal_date);
                onRefreshPage();
              } catch {}
            }
          } finally {
            creatingBlockRef.current = false;
          }
        }
      }, 300);
      return () => clearTimeout(timer);
    }
  }, [page.id, blocks.length]);

  // Auto-focus on page open (UX-004). A brand-new page has no blocks yet (its first
  // block is created a moment later): focus that block as soon as it appears.
  const prevPageIdRef = useRef<string | null>(null);
  const awaitingFirstBlockRef = useRef<string | null>(null);
  useEffect(() => {
    const nothingFocused = () => {
      const a = document.activeElement;
      return !a || a === document.body || a === document.documentElement;
    };
    if (page.id !== prevPageIdRef.current) {
      prevPageIdRef.current = page.id;
      awaitingFirstBlockRef.current = null;
      // On the render where the page changes, localBlocks still hold the PREVIOUS
      // page's blocks (they're swapped in by the sync effect): use the new tree.
      const fresh = pageTree.blocks;
      const revealId = takePendingReveal(fresh.map(b => b.id));
      if (revealId) {
        setTimeout(() => revealBlockRef.current(revealId), 30);
        return;
      }
      // The first block is hidden when it's an H1 repeating the page title (see
      // filteredVisibleBlocks): focus the first block that is actually rendered.
      const hiddenTitle = (b: Block | undefined) => !!b && !b.parent_id &&
        b.content.trim().startsWith("# ") && b.content.trim().slice(2).trim() === page.title;
      const shown = hiddenTitle(fresh[0]) ? fresh.slice(1) : fresh;
      if (shown.length > 0 && focusBlockId === null) {
        const target = page.is_journal ? shown[shown.length - 1] : shown[0];
        if (target) setFocusBlockId(target.id);
      } else if (fresh.length === 0) {
        awaitingFirstBlockRef.current = page.id;
      }
    } else if (awaitingFirstBlockRef.current === page.id && blocks.length > 0) {
      awaitingFirstBlockRef.current = null;
      // Don't steal focus from something the user moved to meanwhile.
      if (nothingFocused()) setFocusBlockId(blocks[0].id);
    }
  }, [page.id, blocks.length]);

  // Execute focus when focusBlockId changes (optionally at a remembered caret).
  const focusCaretRef = useRef<{ id: string; pos: FocusPosition } | null>(null);
  const focusWaitRef = useRef<{ id: string; since: number } | null>(null);
  useEffect(() => {
    if (focusBlockId !== null) {
      // A block just created on the backend (a template, a paste) that the page
      // hasn't loaded yet: wait for the refreshed tree (this effect re-runs on
      // every blocks change), at most a few seconds.
      const id = rid(focusBlockId);
      if (!blocks.some(b => b.id === id || b.id === focusBlockId)) {
        if (focusWaitRef.current?.id !== focusBlockId) focusWaitRef.current = { id: focusBlockId, since: Date.now() };
        if (Date.now() - focusWaitRef.current.since < 5000) {
          const t = setTimeout(() => onRefreshPageRef.current(), 400);
          return () => clearTimeout(t);
        }
      }
      focusWaitRef.current = null;
      // Not rendered yet (progressive rendering of a big page): render everything first.
      if (!blockRefs.current.has(rid(focusBlockId)) && ensureRendered(focusBlockId)) return;
      // Small delay to ensure refs are mounted after render
      const timer = setTimeout(() => {
        const caret = focusCaretRef.current?.id === focusBlockId ? focusCaretRef.current.pos : "end";
        focusCaretRef.current = null;
        blockRefs.current.get(rid(focusBlockId))?.focus(caret);
        setFocusBlockId(null);
      }, 30);
      return () => clearTimeout(timer);
    }
  }, [focusBlockId, blocks, renderLimit, winStart, winEnd]);
  const focusBlockAt = (id: string, pos: FocusPosition) => {
    focusCaretRef.current = { id, pos };
    setFocusBlockId(id);
  };

  // The block whose editor last had focus (its ProseMirror state keeps the caret).
  const lastEditorBlockIdRef = useRef<string | null>(null);
  // Escape that closed an overlay holding focus (search palette, a panel...) drops
  // focus to <body>: put it back in the editor, at the caret it had.
  useEffect(() => {
    const handler = (e: KeyboardEvent) => {
      if (e.key !== "Escape") return;
      const t = e.target as HTMLElement | null;
      if (!t || t === document.body || t.closest?.(".ProseMirror")) return;
      setTimeout(() => {
        if (document.contains(t)) return; // the focused thing wasn't closed
        const a = document.activeElement;
        if (a && a !== document.body && a !== document.documentElement) return;
        const id = lastEditorBlockIdRef.current;
        if (id && localBlocksRef.current.some(b => b.id === id)) blockRefs.current.get(id)?.focus("keep");
      }, 60);
    };
    window.addEventListener("keydown", handler);
    return () => window.removeEventListener("keydown", handler);
  }, []);

  // Link preview on hover (300ms delay) or instant on Ctrl+hover
  useEffect(() => {
    let hoverTimer: ReturnType<typeof setTimeout> | null = null;
    let currentLink: HTMLElement | null = null;

    const handler = (e: MouseEvent) => {
      const target = e.target as HTMLElement;
      const wikiLink = target.closest('.wiki-link') as HTMLElement | null;

      if (wikiLink) {
        if (wikiLink === currentLink) return; // Same link, skip
        currentLink = wikiLink;
        const pageName = wikiLink.getAttribute('data-page-name') || wikiLink.textContent;
        if (!pageName) return;

        if (e.ctrlKey || e.metaKey) {
          // Instant preview on Ctrl+hover
          if (hoverTimer) clearTimeout(hoverTimer);
          setLinkPreview({ pageName, x: e.clientX + 10, y: e.clientY + 10 });
        } else {
          // Delayed preview on plain hover
          if (hoverTimer) clearTimeout(hoverTimer);
          const x = e.clientX + 10, y = e.clientY + 10;
          hoverTimer = setTimeout(() => {
            setLinkPreview({ pageName, x, y });
          }, 300);
        }
      } else {
        currentLink = null;
        if (hoverTimer) { clearTimeout(hoverTimer); hoverTimer = null; }
        setLinkPreview(null);
      }
    };
    document.addEventListener('mousemove', handler);
    return () => {
      document.removeEventListener('mousemove', handler);
      if (hoverTimer) clearTimeout(hoverTimer);
    };
  }, []);

  const handleAddAlias = async () => {
    const a = newAlias.trim();
    if (!a) return;
    try {
      await api.addAlias(page.id, a);
      setAliases(prev => [...prev, a]);
      setNewAlias("");
      setAddingAlias(false);
    } catch {}
  };

  const handleRemoveAlias = async (alias: string) => {
    try {
      await api.removeAlias(alias);
      setAliases(prev => prev.filter(a => a !== alias));
    } catch {}
  };

  const formatDate = (iso: string) => {
    try {
      return new Date(iso).toLocaleDateString(undefined, {
        year: "numeric", month: "short", day: "numeric",
        hour: "2-digit", minute: "2-digit",
      });
    } catch {
      return iso;
    }
  };

  const formatJournalTitle = (dateStr: string) => {
    try {
      // dateStr is "YYYY-MM-DD" — parse as local date (not UTC)
      const [y, m, d] = dateStr.split("-").map(Number);
      const date = new Date(y, m - 1, d);
      return date.toLocaleDateString(undefined, {
        weekday: "long", year: "numeric", month: "long", day: "numeric",
      });
    } catch {
      return dateStr;
    }
  };

  // Journal date navigation helpers
  const getJournalDate = () => page.journal_date ?? null;

  const shiftDate = (days: number) => {
    const d = getJournalDate();
    if (!d || !onJournalNav) return;
    const date = new Date(d + "T00:00:00");
    date.setDate(date.getDate() + days);
    // Parsed as local midnight, so it must be formatted as local too —
    // toISOString() here shifted the day for anyone west of UTC.
    onJournalNav(localDateKey(date));
  };


  // A content save from a block editor. Local state first; a block whose create is
  // still in flight saves once it exists (in order, through the op queue).
  const handleBlockUpdate = (id: string, content: string) => {
    markEdited(id, content);
    noteBlockContent(rid(id), content); // ((refs)) to this block follow the edit
    setLocalBlocks(prev => prev.map(b => b.id === id ? { ...b, content } : b));
    if (isTempId(id) && !idMapRef.current.has(id)) {
      enqueue(async () => { await onUpdateBlockRef.current(rid(id), content); });
    } else {
      onUpdateBlock(rid(id), content);
    }
    flashSave();
  };
  const onUpdateBlockRef = useRef(onUpdateBlock);
  onUpdateBlockRef.current = onUpdateBlock;

  // UX-001: Seamless block creation — optimistic. The new block is inserted locally
  // and focused synchronously, inside the Enter keystroke, so whatever is typed next
  // lands in it at any typing speed; the backend create runs in the op queue and
  // its real id replaces the temporary one when it returns.
  const canEnter = useCallback(() => true, []);
  const handleEnter = (blockId: string, contentAfterCursor: string, savedContent?: string, boundarySpace?: boolean, opts?: { sibling?: boolean }) => {
    if (savedContent !== undefined) markEdited(blockId, savedContent);
    const current = localBlocksRef.current;
    const idx = current.findIndex(b => b.id === blockId);
    if (idx === -1) return;
    const currentBlock = current[idx];

    // Bug #18: if the block being split has (visible) children, the new block becomes
    // its FIRST CHILD so the subtree stays attached. Otherwise it's a sibling at the
    // same indent level, after the block's whole subtree. (Standard outliner split.)
    const childPositions = current.filter(b => b.parent_id === blockId).map(b => b.position);
    const asChild = !opts?.sibling && childPositions.length > 0 && !collapsedBlocksRef.current.has(blockId);
    const parentId = asChild ? blockId : (currentBlock.parent_id ?? undefined);
    let position: number;
    if (asChild) {
      const minChildPos = Math.min(...childPositions);
      position = minChildPos > 0 ? minChildPos / 2 : minChildPos - 1;
    } else {
      position = positionsAfter(current, currentBlock, 1)?.[0] ?? currentBlock.position + 1;
    }

    const tempId = newTempId();
    // Backspace at the start of the new block undoes this split exactly.
    lastSplitRef.current = { first: blockId, second: tempId, space: !!boundarySpace };
    const now = new Date().toISOString();
    const temp: Block = {
      id: tempId, page_id: page.id, parent_id: parentId, position, content: contentAfterCursor,
      format: currentBlock.format, collapsed: false, created_at: now, updated_at: now,
    };
    pendingCreatesRef.current.set(tempId, Date.now());
    flushSync(() => {
      setLocalBlocks(prev => {
        const i = prev.findIndex(b => b.id === blockId);
        if (i === -1) return prev;
        const copy = [...prev];
        if (savedContent !== undefined) copy[i] = { ...copy[i], content: savedContent };
        let at = i + 1;
        if (!asChild) {
          // Skip the current block's subtree (outline order: descendants follow it).
          const inSubtree = new Set([blockId]);
          while (at < copy.length && copy[at].parent_id && inSubtree.has(copy[at].parent_id!)) {
            inSubtree.add(copy[at].id);
            at++;
          }
        }
        copy.splice(at, 0, temp);
        return copy;
      });
      // Progressive rendering: one more block, one more rendered (the new block
      // must exist now to take focus, even at the edge of the rendered range).
      setRenderState(st => ({ pageId: page.id, limit: (st.pageId === page.id ? st.limit : INITIAL_RENDER) + 1 }));
      if (windowedRef.current) setEnterPinId(tempId);
    });
    // Same keystroke: the next key event already goes to the new block.
    blockRefs.current.get(tempId)?.focus("start");

    enqueue(async () => {
      const realParent = parentId ? rid(parentId) : undefined;
      let created: api.Block;
      try {
        created = await api.createBlock(page.id, contentAfterCursor, realParent);
        created = asChild
          ? await api.moveBlock(created.id, realParent!, position)
          : await api.reorderBlock(created.id, realParent, position);
      } catch (e) {
        console.error("createBlock failed during Enter, restoring text:", e);
        // Glue whatever the new block holds now back onto the split block so the
        // user's keystrokes aren't silently dropped.
        const typed = blockRefs.current.get(tempId)?.getMarkdown() ?? contentAfterCursor;
        const base = blockRefs.current.get(blockId)?.getMarkdown() ?? savedContent ?? currentBlock.content;
        const restored = base + (typed ? "\n" + typed : "");
        pendingCreatesRef.current.delete(tempId);
        markEdited(blockId, restored);
        setLocalBlocks(prev => prev.filter(b => b.id !== tempId).map(b => b.id === blockId ? { ...b, content: restored } : b));
        try { await api.updateBlock(rid(blockId), restored); } catch {}
        showToast("Could not create new block — your keystrokes were restored. Check connection.");
        return;
      }
      resolveTempId(tempId, created.id);
      undoStack.push({ type: 'create', blockId: created.id, pageId: page.id, newContent: contentAfterCursor, timestamp: Date.now() });
      // Enter in a numbered block: the next item is numbered too (a list grows).
      if (!asChild && !opts?.sibling && numberedRef.current.has(rid(blockId))) {
        const newId = created.id;
        setNumberedIds(prev => new Set(prev).add(newId));
        try { await api.setProperty(newId, "block", LIST_TYPE_KEY, LIST_TYPE_NUMBER); } catch { /* shown as a bullet */ }
      }
    });
  };

  /** The last Enter split (blocks may still carry temp ids): its merge restores a trimmed space. */
  const lastSplitRef = useRef<{ first: string; second: string; space: boolean } | null>(null);

  /** The backend created `tempId` as `realId`: swap ids everywhere, keep local state. */
  const resolveTempId = (tempId: string, realId: string) => {
    idMapRef.current.set(tempId, realId);
    renderKeyRef.current.set(realId, tempId);
    pendingCreatesRef.current.delete(tempId);
    pendingCreatesRef.current.set(realId, Date.now());
    const pe = pendingEditsRef.current.get(tempId);
    if (pe) { pendingEditsRef.current.delete(tempId); pendingEditsRef.current.set(realId, pe); }
    if (activeBlockIdRef.current === tempId) activeBlockIdRef.current = realId;
    if (lastEditorBlockIdRef.current === tempId) lastEditorBlockIdRef.current = realId;
    setLocalBlocks(prev => prev
      // A refresh that raced the create may already carry the real block: the
      // local (temp) copy holds the user's latest typing and wins.
      .filter(b => b.id !== realId || !prev.some(p => p.id === tempId))
      .map(b => {
        if (b.id === tempId) return { ...b, id: realId };
        if (b.parent_id === tempId) return { ...b, parent_id: realId };
        return b;
      }));
  };

  /** A new empty block right after `blockId` and its subtree, at its level, with the caret in it. */
  const insertBlockAfter = (blockId: string) => {
    handleEnter(blockId, "", undefined, undefined, { sibling: true });
    // Not a split: Backspace in the new block must not try to undo one.
    lastSplitRef.current = null;
  };
  const insertBlockAfterRef = useRef(insertBlockAfter);
  insertBlockAfterRef.current = insertBlockAfter;

  /** Select just this block (out of any editor), as Escape does: Delete / Backspace remove it. */
  const selectBlockOnly = (blockId: string) => {
    const active = document.activeElement as HTMLElement | null;
    if (active?.closest?.(".ProseMirror, .cm-editor")) active.blur();
    const idx = visibleRef.current.findIndex(b => b.id === blockId);
    setSelectedBlockIds(new Set([blockId]));
    setSelectionAnchor(idx >= 0 ? idx : null);
  };

  /** Put the caret in a block, or select it when it is a card (it has no editor). */
  const focusOrSelect = (block: Block, pos: FocusPosition) => {
    if (isCardBlock(block.content)) selectBlockOnly(block.id);
    else focusBlockAt(block.id, pos);
  };

  /**
   * Remove an empty block that has no children (Delete in it, Backspace in an empty
   * first block, or after a card). Optimistic like the merge; one undo entry.
   */
  const removeEmptyBlock = (blockId: string) => {
    const current = localBlocksRef.current;
    pendingDeletesRef.current.set(blockId, Date.now());
    setLocalBlocks(prev => prev.filter(b => b.id !== blockId));
    enqueue(async () => {
      try {
        const mapped = current.map(b => ({ ...b, id: rid(b.id), parent_id: b.parent_id ? rid(b.parent_id) : b.parent_id }));
        const restore = (await api.snapshotSubtrees([rid(blockId)], mapped)).filter(r => r.id === rid(blockId));
        await api.deleteBlock(rid(blockId));
        if (restore.length > 0) {
          undoStack.push({ type: 'delete', blockId: rid(blockId), pageId: page.id, restore, timestamp: Date.now() });
        }
      } catch (e) {
        console.error("removing an empty block failed:", e);
        showToast("Could not delete the block — check connection.");
        onRefreshPage();
      }
    });
  };

  // Delete in an empty block (no text at all): remove it, caret to the next block
  // (or the previous one at the end of the page). The page's only block stays, and
  // a block with children is left alone (deleting it would take them too).
  const handleDeleteEmpty = (blockId: string): boolean => {
    const current = localBlocksRef.current;
    const idx = current.findIndex(b => b.id === blockId);
    if (idx === -1 || current.length < 2) return false;
    if (current.some(b => b.parent_id === blockId)) return false;
    const next = current[idx + 1] ?? null;
    const prev = current[idx - 1] ?? null;
    removeEmptyBlock(blockId);
    if (next) focusOrSelect(next, "start");
    else if (prev) focusOrSelect(prev, "end");
    return true;
  };

  // Back from a whiteboard (App: "minotes-board-closed"): select its block, so Enter
  // starts a new block after it and Delete removes it. A new board's block is
  // added when the board is first saved, so it may arrive a moment later.
  const wantedBoardRef = useRef<{ wbId: string; closedAt: number } | null>(null);
  const selectWantedBoard = () => {
    const want = wantedBoardRef.current;
    if (!want) return;
    const age = Date.now() - want.closedAt;
    if (age > 5000) { wantedBoardRef.current = null; return; }
    const block = localBlocksRef.current.find(b => b.content.trim() === `{{whiteboard:${want.wbId}}}`);
    if (!block) return;
    wantedBoardRef.current = null;
    // Just after the close, the caret the Escape put back (60 ms, above) gives way;
    // a block that arrives later never takes the keyboard from someone typing.
    if (age > 1500 && document.activeElement?.closest?.(".ProseMirror, .cm-editor, input, textarea")) return;
    selectBlockOnly(block.id);
    document.querySelector(`[data-block-id="${CSS.escape(block.id)}"]`)?.scrollIntoView({ block: "nearest" });
  };
  const selectWantedBoardRef = useRef(selectWantedBoard);
  selectWantedBoardRef.current = selectWantedBoard;
  useEffect(() => {
    const onClosed = (e: Event) => {
      const wbId = (e as CustomEvent<string>).detail;
      if (!wbId) return;
      wantedBoardRef.current = { wbId, closedAt: Date.now() };
      setTimeout(() => selectWantedBoardRef.current(), 120);
    };
    window.addEventListener("minotes-board-closed", onClosed);
    return () => window.removeEventListener("minotes-board-closed", onClosed);
  }, []);
  useEffect(() => {
    if (wantedBoardRef.current) setTimeout(() => selectWantedBoardRef.current(), 120);
  }, [localBlocks]);

  // A click in the space below the last block: put the caret in an empty last
  // block, or start a new top-level block at the end of the page - the way to keep
  // writing after a whiteboard or link-preview card, which can't take a caret.
  const appendBlockAtEnd = () => {
    setSelectedBlockIds(new Set());
    setSelectionAnchor(null);
    const current = localBlocksRef.current;
    const tops = current.filter(b => !b.parent_id);
    const lastTop = tops[tops.length - 1];
    if (!lastTop) return;
    const last = current[current.length - 1];
    if (last.id === lastTop.id && isEmptyContent(last.content)) {
      focusBlockAt(last.id, "end");
      return;
    }
    insertBlockAfter(lastTop.id);
  };

  const handleBackspaceAtStart = async (blockId: string, content: string) => {
    // Bug #20: use the freshest local block state, not the stale `blocks` closure,
    // so merging into the previous block doesn't overwrite its latest edit.
    const current = localBlocksRef.current;
    const idx = current.findIndex(b => b.id === blockId);
    if (idx < 0) return;
    const hasChildren = current.some(b => b.parent_id === blockId);
    if (idx === 0) {
      // Nothing to merge into. An empty first block (with blocks after it) goes,
      // and the caret moves to the next block.
      if (isEmptyContent(content) && !hasChildren && current.length > 1) {
        removeEmptyBlock(blockId);
        focusOrSelect(current[1], "start");
      }
      return;
    }
    // Document-style indent: at the start of a NESTED block Backspace outdents it
    // (the editor checks this first; this covers a block shown without an editor).
    if (current[idx].parent_id) { handleOutdent(blockId); return; }
    const prevBlock = current[idx - 1];
    // A whiteboard / link-preview card can't absorb text (it would stop being a
    // card). An empty block after it is removed and the card selected (Backspace
    // again deletes the card); a block with text stays as it is.
    if (isCardBlock(prevBlock.content)) {
      if (isEmptyContent(content) && !hasChildren) {
        lastSplitRef.current = null;
        removeEmptyBlock(blockId);
        selectBlockOnly(prevBlock.id);
      }
      return;
    }
    const merged = current[idx];
    // Capture now: block objects can be shared with the backend layer (the mock
    // returns its stored objects) and get mutated by the updateBlock below.
    const prevOldContent = prevBlock.content;
    // One line, like before the split (no "\n"); the caret goes to the join.
    const split = lastSplitRef.current;
    const undoesSplit = !!split && rid(split.first) === rid(prevBlock.id) && rid(split.second) === rid(blockId);
    const mergedContent = mergeMarkdown(prevOldContent, content, { space: undoesSplit && split!.space });
    lastSplitRef.current = null;
    const joinCaret = caretAfterMarkdown(prevOldContent);
    // deleteBlock cascades, so the merged block's children must be re-homed onto
    // the absorbing block first or they'd be deleted with it. Keep their visual
    // order: if prevBlock is the merged block's parent, slot them where the merged
    // block was (before its later siblings); otherwise append them after
    // prevBlock's existing (possibly collapsed) children.
    const children = current.filter(b => b.parent_id === blockId).sort((a, b) => a.position - b.position);
    let movedChildren: { id: string; fromParentId: string; fromPosition: number; toParentId: string; toPosition: number }[] = [];
    if (children.length) {
      const n = children.length;
      let target: (i: number) => number;
      if (merged.parent_id === prevBlock.id) {
        const later = current
          .filter(b => b.parent_id === prevBlock.id && b.id !== blockId && b.position > merged.position)
          .map(b => b.position);
        const lo = merged.position;
        const hi = later.length ? Math.min(...later) : undefined;
        target = i => hi === undefined ? lo + i + 1 : lo + ((hi - lo) * (i + 1)) / (n + 1);
      } else {
        const existing = current.filter(b => b.parent_id === prevBlock.id).map(b => b.position);
        const lo = existing.length ? Math.max(...existing) : 0;
        target = i => lo + i + 1;
      }
      movedChildren = children.map((c, i) => ({
        id: c.id, fromParentId: blockId, fromPosition: c.position, toParentId: prevBlock.id, toPosition: target(i),
      }));
    }
    // Snapshot ONLY the merged block (its children survive, re-homed) before it
    // goes, so undo can bring it back with its original id. Taken inside the op
    // queue (after any pending create resolved), with temp ids mapped to real ones.
    const snapshotOf = () => {
      const mapped = current.map(b => ({ ...b, id: rid(b.id), parent_id: b.parent_id ? rid(b.parent_id) : b.parent_id }));
      return api.snapshotSubtrees([rid(blockId)], mapped).then(rs => rs.filter(r => r.id === rid(blockId)));
    };
    // Optimistically merge + remove locally so a full page refresh isn't needed
    // (the refresh would discard other in-progress optimistic edits).
    markEdited(prevBlock.id, mergedContent);
    pendingDeletesRef.current.set(blockId, Date.now());
    const moves = new Map(movedChildren.map(m => [m.id, m]));
    setLocalBlocks(prev => outlineOrder(prev
      .map(b => {
        if (b.id === prevBlock.id) return { ...b, content: mergedContent };
        const m = moves.get(b.id);
        return m ? { ...b, parent_id: m.toParentId, position: m.toPosition } : b;
      })
      .filter(b => b.id !== blockId)));
    focusBlockAt(prevBlock.id, joinCaret);
    await enqueue(async () => {
      try {
        // The editor text (`content`) may be newer than the last saved block content.
        const restore = (await snapshotOf()).map(r => (r.id === rid(blockId) ? { ...r, content } : r));
        const realMoves = movedChildren.map(m => ({ ...m, id: rid(m.id), fromParentId: rid(m.fromParentId), toParentId: rid(m.toParentId) }));
        await api.updateBlock(rid(prevBlock.id), mergedContent);
        for (const m of realMoves) await api.moveBlock(m.id, m.toParentId, m.toPosition);
        await api.deleteBlock(rid(blockId));
        undoStack.push({ type: 'merge', blockId: rid(prevBlock.id), pageId: page.id, oldContent: prevOldContent, newContent: mergedContent, restore, movedChildren: realMoves, timestamp: Date.now() });
      } catch (e) {
        console.error("Backspace merge failed:", e);
        showToast("Could not merge blocks — check connection.");
        onRefreshPage();
      }
    });
  };

  // BlockItem is memoized without comparing callbacks, so handlers must read live
  // state through refs, never the render closure.
  const handleArrowUp = (blockId: string) => {
    const list = visibleRef.current;
    const idx = list.findIndex(b => b.id === blockId);
    if (idx > 0) setFocusBlockId(list[idx - 1].id);
  };

  const handleArrowDown = (blockId: string) => {
    const list = visibleRef.current;
    const idx = list.findIndex(b => b.id === blockId);
    if (idx >= 0 && idx < list.length - 1) setFocusBlockId(list[idx + 1].id);
  };

  // UX-012: Smart paste — split multi-line paste into multiple blocks
  const handlePasteMultiline = async (blockId: string, lines: string[]) => {
    const current = localBlocksRef.current;
    const block = current.find(b => b.id === blockId);
    if (!block) return;
    // Inherit parent_id from the block being pasted into, so pasted lines
    // stay at the same indent level rather than being flattened to root.
    const parentId = block.parent_id ?? undefined;
    // Place the lines right after the current block, in order (not at page end).
    const positions = positionsAfter(current, block, lines.length);
    const lastId = await enqueue(async () => {
      const realParent = parentId ? rid(parentId) : undefined;
      let last: string | null = null;
      for (let i = 0; i < lines.length; i++) {
        let created = await api.createBlock(page.id, lines[i], realParent);
        if (positions) created = await api.reorderBlock(created.id, realParent, positions[i]);
        last = created.id;
      }
      return last;
    });
    onRefreshPage();
    if (lastId) setFocusBlockId(lastId);
  };

  // C-6: pasted markdown with structure becomes a block tree after the block it
  // was pasted into. Into an empty block, the first pasted block takes its place
  // (content + children). Created in order through the op queue, then refreshed.
  const handlePasteBlocks = async (blockId: string, items: PastedBlock[], intoEmpty: boolean) => {
    const current = localBlocksRef.current;
    const block = current.find(b => b.id === blockId);
    if (!block || items.length === 0) return;
    const parentId = block.parent_id ?? undefined;
    const [first, ...rest] = intoEmpty ? items : [null, ...items];
    if (first) handleBlockUpdate(blockId, first.content);
    const siblings = intoEmpty ? rest : items;
    const positions = positionsAfter(current, block, siblings.length);
    // A template's {{cursor}}: that block gets the caret, at that offset.
    let caret: { id: string; pos: number } | null = null;
    const caretAt = (id: string, n: PastedBlock) => {
      if (n.cursor === undefined || caret) return;
      const before = n.content.slice(0, n.cursor);
      // Markdown drops a trailing space: step over it when text follows.
      const space = /\s$/.test(before) && n.content.slice(n.cursor).trim() ? 1 : 0;
      caret = { id, pos: caretAfterMarkdown(before) + space };
    };
    const createTree = async (nodes: PastedBlock[], parent: string): Promise<void> => {
      for (const n of nodes) {
        const created = await api.createBlock(page.id, n.content, parent);
        caretAt(created.id, n);
        if (n.children.length) await createTree(n.children, created.id);
      }
    };
    let lastId: string | null = null;
    try {
      lastId = await enqueue(async () => {
        const realParent = parentId ? rid(parentId) : undefined;
        if (first) caretAt(blockId, first);
        if (first?.children.length) await createTree(first.children, rid(blockId));
        let last: string | null = first ? rid(blockId) : null;
        for (let i = 0; i < siblings.length; i++) {
          let created = await api.createBlock(page.id, siblings[i]!.content, realParent);
          if (positions) created = await api.reorderBlock(created.id, realParent, positions[i]);
          caretAt(created.id, siblings[i]!);
          if (siblings[i]!.children.length) await createTree(siblings[i]!.children, created.id);
          last = created.id;
        }
        return last;
      });
    } catch (e) {
      console.error("structured paste failed:", e);
      showToast(`Paste incomplete: ${errorMessage(e)}`);
    }
    onRefreshPage();
    const target = caret as { id: string; pos: number } | null;
    if (target) focusBlockAt(target.id, target.pos);
    else if (lastId) setFocusBlockId(lastId);
  };

  // A template from the / menu: placeholders filled for this page, then the same
  // path as a structured paste (nesting, order, caret at {{cursor}}).
  const handleInsertTemplate = (blockId: string, text: string, intoEmpty: boolean) => {
    const tree = fillTemplate(text, { title: page.title });
    if (!tree.length) return;
    void handlePasteBlocks(blockId, tree, intoEmpty);
  };

  /** Save a page's blocks (or one block's subtree) as a user template. */
  const saveAsTemplate = async (rootId: string | null) => {
    const all = localBlocksRef.current;
    let picked = all;
    if (rootId) {
      const ids = new Set([rootId]);
      picked = all.filter((b) => {
        if (b.id === rootId) return true;
        if (b.parent_id && ids.has(b.parent_id)) { ids.add(b.id); return true; }
        return false;
      });
    }
    const byId = new Map(all.map(x => [x.id, x]));
    const depthOf = (b: Block) => { let d = 0; let p = b.parent_id; while (p && d < 1000) { d++; p = byId.get(p)?.parent_id; } return d; };
    const text = templateFromBlocks(picked.map((b) => ({ content: b.content, depth: depthOf(b) })));
    if (!text.trim()) { showToast("Nothing to save: the blocks are empty"); return; }
    await refreshUserTemplates();
    const first = picked[0]?.content.replace(/^#+\s*/, "").split("\n")[0].slice(0, 40).trim();
    const name = await promptDialog({
      title: "Save as template",
      message: rootId ? "This block and its children become a template. Insert it with / in any block." : `The blocks of “${page.title}” become a template. Insert it with / in any block.`,
      label: "Template name",
      defaultValue: rootId ? first || "My template" : page.title,
      confirmLabel: "Save template",
    });
    if (!name) return;
    if (templateNameTaken(name)) {
      const ok = await confirmDialog({ title: "Replace the template?", message: `A template named “${name}” already exists. Replace it with these blocks?`, confirmLabel: "Replace" });
      if (!ok) return;
    }
    try {
      await saveUserTemplate(name, text, rootId ? undefined : `From “${page.title}”`);
      showToast(`Template “${name}” saved — type /${name.split(/\s+/)[0].toLowerCase()} to use it`);
    } catch (e) {
      showToast(`Template not saved: ${errorMessage(e)}`);
    }
  };
  const insertTemplateRef = useRef(handleInsertTemplate);
  insertTemplateRef.current = handleInsertTemplate;
  const handleInsertTemplateLive = useCallback((id: string, text: string, intoEmpty: boolean) => insertTemplateRef.current(id, text, intoEmpty), []);
  const saveAsTemplateRef = useRef(saveAsTemplate);
  saveAsTemplateRef.current = saveAsTemplate;
  const handleSaveBlockTemplateLive = useCallback((id: string) => { void saveAsTemplateRef.current(id); }, []);

  // UX-002 + document-style indent ("option B"): Tab / Shift+Tab, the block menu,
  // Enter on an empty nested block and Backspace at the start of a nested block
  // all move a block here. Applied locally first (and the editor refocused at the
  // same caret in the same keystroke — a moved DOM node loses focus), then
  // persisted through the op queue as ONE undo step (Ctrl+Z restores the depth).
  const moveBlockLocally = (blockId: string, parentId: string | undefined, position: number, refocus = true) => {
    const caret = refocus ? blockRefs.current.get(blockId)?.getCaret() ?? null : null;
    flushSync(() => {
      setLocalBlocks(prev => outlineOrder(prev.map(b => b.id === blockId ? { ...b, parent_id: parentId, position } : b)));
    });
    if (refocus) blockRefs.current.get(blockId)?.focus(caret ?? "end");
  };

  /** Indent ("in") / outdent ("out") one block locally: the move to persist, or null when it can't move. */
  const shiftBlock = (blockId: string, dir: "in" | "out", refocus = true): UndoMove | null => {
    const current = localBlocksRef.current;
    const block = current.find(b => b.id === blockId);
    const plan = block ? (dir === "in" ? indentPlacement(current, blockId) : outdentPlacement(current, blockId)) : null;
    if (!block || !plan) return null;
    // Indenting under a folded block unfolds it, so the moved block stays in view.
    if (dir === "in" && plan.parentId && collapsedBlocksRef.current.has(plan.parentId)) toggleCollapse(plan.parentId);
    moveBlockLocally(blockId, plan.parentId, plan.position, refocus);
    return { id: blockId, fromParentId: block.parent_id ?? null, fromPosition: block.position, toParentId: plan.parentId ?? null, toPosition: plan.position };
  };

  /** Persist local moves (temp ids resolved in the queue) as one undo entry. */
  const persistMoves = (moves: UndoMove[]) => {
    if (!moves.length) return;
    enqueue(async () => {
      const real = moves.map(m => ({
        ...m, id: rid(m.id),
        fromParentId: m.fromParentId && rid(m.fromParentId), toParentId: m.toParentId && rid(m.toParentId),
      }));
      for (const m of real) await placeBlock(m.id, m.toParentId, m.toPosition);
      undoStack.push({ type: 'move', blockId: real[0].id, pageId: page.id, moves: real, timestamp: Date.now() });
    })
      .then(() => onRefreshPage())
      .catch((e) => { console.error("indent/outdent failed:", e); showToast("Could not move the block"); onRefreshPage(); });
  };

  // Live handles for the selection keyboard handler (an effect closure).
  const shiftBlockRef = useRef(shiftBlock);
  shiftBlockRef.current = shiftBlock;
  const persistMovesRef = useRef(persistMoves);
  persistMovesRef.current = persistMoves;

  const handleIndent = (blockId: string): boolean => {
    const m = shiftBlock(blockId, "in");
    if (m) persistMoves([m]);
    return !!m;
  };

  /**
   * One level out, directly after the former parent. Also Enter on an empty block
   * and Backspace at the start: a top-level block returns false (Enter then does
   * nothing, Backspace merges).
   */
  const handleOutdent = (blockId: string): boolean => {
    const m = shiftBlock(blockId, "out");
    if (m) persistMoves([m]);
    return !!m;
  };

  /**
   * Ctrl+Z in the editor right after it moved its block: undo that move (the top
   * undo entry, once the queue has persisted it). False when the top entry is
   * something else — the editor's own undo runs then.
   */
  const handleUndoMove = (blockId: string): Promise<boolean> => enqueue(async () => {
    const top = undoStack.peekUndo();
    if (top?.type !== 'move' || !top.moves?.length || top.blockId !== rid(blockId)) return false;
    undoStack.popUndo();
    const local = (id: string) => localBlocksRef.current.find(b => rid(b.id) === id)?.id ?? id;
    for (const m of [...top.moves].reverse()) {
      moveBlockLocally(local(m.id), m.fromParentId ? local(m.fromParentId) : undefined, m.fromPosition);
      await placeBlock(m.id, m.fromParentId, m.fromPosition);
    }
    return true;
  })
    .then((done) => { if (done) onRefreshPage(); return done; })
    .catch((e) => { console.error("undo move failed:", e); showToast("Could not undo the move"); onRefreshPage(); return true; });

  // Escape in a block: leave editing, keep the block selected so the keyboard can
  // carry on (arrows move the selection, Enter edits, Backspace deletes).
  const handleEscape = (blockId: string) => {
    blockRefs.current.get(blockId)?.blur();
    const idx = visibleRef.current.findIndex(b => b.id === blockId);
    setSelectedBlockIds(new Set([blockId]));
    setSelectionAnchor(idx >= 0 ? idx : null);
  };

  // UX-015: Block duplicate
  const handleDuplicate = async (blockId: string) => {
    const block = blocks.find(b => b.id === blockId);
    if (!block) return;
    await api.createBlock(page.id, block.content, block.parent_id ?? undefined);
    onRefreshPage();
  };

  // Track collapsed blocks locally, persisted to localStorage per page
  const [collapsedBlocks, setCollapsedBlocks] = useState<Set<string>>(() => {
    try {
      const stored = localStorage.getItem("minotes-collapsed-" + page.id);
      if (stored) return new Set(JSON.parse(stored) as string[]);
    } catch {}
    return new Set();
  });

  const collapsedBlocksRef = useRef(collapsedBlocks);
  collapsedBlocksRef.current = collapsedBlocks;

  // Re-read from localStorage when the page changes, and whenever another view
  // (the mind map shares this entry) or another window changes it.
  useEffect(() => {
    const key = "minotes-collapsed-" + page.id;
    const read = () => {
      try {
        const stored = localStorage.getItem(key);
        const next = new Set(stored ? JSON.parse(stored) as string[] : []);
        setCollapsedBlocks(prev => (prev.size === next.size && [...next].every(id => prev.has(id)) ? prev : next));
      } catch {
        setCollapsedBlocks(new Set());
      }
    };
    read();
    const onChanged = (e: Event) => {
      const pid = (e as CustomEvent<{ pageId?: string }>).detail?.pageId;
      if (!pid || pid === page.id) read();
    };
    const onStorage = (e: StorageEvent) => { if (e.key === null || e.key === key) read(); };
    window.addEventListener("minotes-collapse-changed", onChanged);
    window.addEventListener("storage", onStorage);
    return () => {
      window.removeEventListener("minotes-collapse-changed", onChanged);
      window.removeEventListener("storage", onStorage);
    };
  }, [page.id]);

  /** Write the page's folded set (shared with the mind map through localStorage). */
  const writeCollapsed = (next: Set<string>) => {
    try { localStorage.setItem("minotes-collapsed-" + page.id, JSON.stringify([...next])); } catch {}
    collapsedBlocksRef.current = next;
    setCollapsedBlocks(next);
  };
  /** The stored folded set: the mind map may have changed it since we read it. */
  const readCollapsed = (): Set<string> => {
    let prev = collapsedBlocksRef.current;
    try {
      const stored = localStorage.getItem("minotes-collapsed-" + page.id);
      if (stored) prev = new Set(JSON.parse(stored) as string[]);
    } catch {}
    return new Set(prev);
  };
  // Computed outside the state updater — updaters must be pure (StrictMode runs them twice).
  const toggleCollapse = (blockId: string) => {
    const next = readCollapsed();
    if (next.has(blockId)) next.delete(blockId); else next.add(blockId);
    writeCollapsed(next);
  };
  /** Fold (true) or unfold (false) one block. Only blocks with children fold. */
  const setCollapsed = (blockId: string, want: boolean) => {
    const next = readCollapsed();
    if (want && !localBlocksRef.current.some(b => b.parent_id === blockId)) return;
    if (want === next.has(blockId)) return;
    if (want) next.add(blockId); else next.delete(blockId);
    writeCollapsed(next);
  };
  /** Fold / unfold every block with children (page header, block menu). */
  const setAllCollapsed = (want: boolean) => {
    const parents = new Set(localBlocksRef.current.map(b => b.parent_id).filter((x): x is string => !!x));
    writeCollapsed(want ? parents : new Set());
  };
  const setCollapsedRef = useRef(setCollapsed);
  setCollapsedRef.current = setCollapsed;
  const setCollapsedLive = useCallback((id: string, want: boolean) => setCollapsedRef.current(id, want), []);
  const setAllCollapsedRef = useRef(setAllCollapsed);
  setAllCollapsedRef.current = setAllCollapsed;
  const setAllCollapsedLive = useCallback((want: boolean) => setAllCollapsedRef.current(want), []);
  const toggleCollapseRef = useRef(toggleCollapse);
  toggleCollapseRef.current = toggleCollapse;
  const toggleCollapseLive = useCallback((id: string) => toggleCollapseRef.current(id), []);

  // Drag-to-reorder blocks (C-13). The dragged block keeps its subtree, and the
  // list is rebuilt in outline order: positions are per parent, so the old plain
  // position sort rendered the outline scrambled until a reload.
  const handleDragReorder = async (draggedBlockId: string, targetBlockId: string, dropped: DropPosition) => {
    const current = localBlocksRef.current;
    const where = effectiveDrop(current, targetBlockId, dropped, collapsedBlocksRef.current);
    const target = current.find(b => b.id === targetBlockId);
    if (!target || !current.some(b => b.id === draggedBlockId)) return;
    const next = applyDrop(current, draggedBlockId, targetBlockId, where);
    if (!next) return; // onto itself / into its own subtree
    const plan = dropPlacement(current, draggedBlockId, target, where);
    if (where === "child" && collapsedBlocksRef.current.has(target.id)) setCollapsed(target.id, false);
    flushSync(() => setLocalBlocks(next));
    try {
      await enqueue(async () => {
        const parent = plan.parentId ? rid(plan.parentId) : undefined;
        for (const [id, pos] of plan.renumber) await api.reorderBlock(rid(id), parent, pos);
        await api.reorderBlock(rid(draggedBlockId), parent, plan.position);
      });
    } catch (e) {
      console.error("reorder_block failed:", e);
      showToast("Could not move the block");
    }
    onRefreshPage(); // the stored order wins
  };

  // Build block tree structure for computing depth and children info
  const blockTreeInfo = useMemo(() => {
    const childrenMap = new Map<string, string[]>();
    const depthMap = new Map<string, number>();
    const parentMap = new Map<string, string | null>();

    // Build children map and parent map
    for (const block of blocks) {
      const parentKey = block.parent_id ?? "__root__";
      if (!childrenMap.has(parentKey)) childrenMap.set(parentKey, []);
      childrenMap.get(parentKey)!.push(block.id);
      parentMap.set(block.id, block.parent_id ?? null);
    }

    // Compute depths
    const computeDepth = (blockId: string, depth: number) => {
      depthMap.set(blockId, depth);
      const children = childrenMap.get(blockId) ?? [];
      for (const childId of children) {
        computeDepth(childId, depth + 1);
      }
    };
    const roots = childrenMap.get("__root__") ?? [];
    for (const rootId of roots) {
      computeDepth(rootId, 0);
    }

    const descendants = new Map<string, number>();
    const countDescendants = (id: string): number => {
      const known = descendants.get(id);
      if (known !== undefined) return known;
      descendants.set(id, 0); // cycle guard
      let n = 0;
      for (const c of childrenMap.get(id) ?? []) n += 1 + countDescendants(c);
      descendants.set(id, n);
      return n;
    };

    return {
      getDepth: (id: string) => depthMap.get(id) ?? 0,
      /** Every block below this one (what folding it hides). */
      descendantCount: countDescendants,
      hasChildren: (id: string) => (childrenMap.get(id) ?? []).length > 0,
      isLastSibling: (id: string) => {
        const pid = parentMap.get(id);
        const parentKey = pid ?? "__root__";
        const siblings = childrenMap.get(parentKey) ?? [];
        return siblings[siblings.length - 1] === id;
      },
      getAncestorIds: (id: string): string[] => {
        const ancestors: string[] = [];
        let pid = parentMap.get(id) ?? null;
        while (pid) {
          ancestors.push(pid);
          pid = parentMap.get(pid) ?? null;
        }
        return ancestors;
      },
      isHiddenByCollapse: (id: string) => {
        // Walk up the parent chain; if any ancestor is collapsed, this block is hidden
        let pid = parentMap.get(id) ?? null;
        while (pid) {
          if (collapsedBlocks.has(pid)) return true;
          pid = parentMap.get(pid) ?? null;
        }
        return false;
      },
    };
    // collapsedBlocks is read by isHiddenByCollapse — without it here, collapsing
    // never hid children (stale memo).
  }, [blocks, collapsedBlocks]);

  // One stable ref callback per block: a new inline callback on every render made
  // React detach/re-attach every block's ref AND defeated BlockItem's memo (a
  // changed ref re-renders the component), so any PageView render re-rendered
  // every block of the page.
  const refCallbacksRef = useRef<Map<string, (el: BlockItemHandle | null) => void>>(new Map());
  const refFor = (id: string) => {
    let cb = refCallbacksRef.current.get(id);
    if (!cb) {
      cb = (el) => { if (el) blockRefs.current.set(id, el); else if (blockRefs.current.get(id)) blockRefs.current.delete(id); };
      refCallbacksRef.current.set(id, cb);
    }
    return cb;
  };

  // Prune refs for blocks that no longer exist (the ref callback adds new ones).
  useEffect(() => {
    const ids = new Set(blocks.map(b => b.id));
    for (const key of Array.from(blockRefs.current.keys())) {
      if (!ids.has(key)) blockRefs.current.delete(key);
    }
    for (const key of Array.from(refCallbacksRef.current.keys())) {
      if (!ids.has(key)) refCallbacksRef.current.delete(key);
    }
  }, [blocks]);

  // Reset zoom when page changes
  useEffect(() => {
    setZoomedBlockId(null);
  }, [page.id]);

  // UX-005: Handle page link clicks with shift support
  const handlePageLinkClick = useCallback((title: string, shiftKey?: boolean) => {
    if (shiftKey && onShiftClick) {
      onShiftClick(title);
    } else {
      onPageLinkClick(title);
    }
  }, [onPageLinkClick, onShiftClick]);

  // UX-006: Block zoom helpers
  const getDescendants = useCallback((allBlocks: typeof blocks, rootId: string) => {
    const rootBlock = allBlocks.find(b => b.id === rootId);
    if (!rootBlock) return allBlocks;

    const result = [rootBlock];
    const collectChildren = (parentId: string) => {
      const children = allBlocks.filter(b => b.parent_id === parentId);
      for (const child of children) {
        result.push(child);
        collectChildren(child.id);
      }
    };
    collectChildren(rootId);
    return result;
  }, []);

  const getBreadcrumbs = useCallback((allBlocks: typeof blocks, blockId: string) => {
    const crumbs: typeof blocks = [];
    let current = allBlocks.find(b => b.id === blockId);
    while (current) {
      crumbs.unshift(current);
      if (!current.parent_id) break;
      current = allBlocks.find(b => b.id === current!.parent_id);
    }
    return crumbs;
  }, []);

  // Zoom in/out keeps the keyboard where it was: the block that had focus (or the
  // block we just zoomed out of) gets it back.
  const zoomTo = (id: string | null, focusId?: string | null) => {
    const target = focusId ?? zoomedBlockId;
    const caret = target ? blockRefs.current.get(target)?.getCaret() ?? null : null;
    setZoomedBlockId(id);
    if (target) focusBlockAt(target, caret ?? "end");
  };

  // Memoized: PageView re-renders for many reasons (save indicator, active block,
  // selection) that don't change which blocks are visible.
  const filteredVisibleBlocks = useMemo(() => {
    const visibleBlocks = zoomedBlockId
      ? getDescendants(blocks, zoomedBlockId)
      : blocks;
    // Filter visible blocks (exclude collapsed children + duplicate H1 title)
    return visibleBlocks.filter((b, idx) => {
      if (blockTreeInfo.isHiddenByCollapse(b.id)) return false;
      // Hide first block if it's an H1 matching the page title (redundant with header)
      if (idx === 0 && !b.parent_id) {
        const trimmed = b.content.trim();
        if (trimmed.startsWith("# ") && trimmed.slice(2).trim() === page.title) return false;
      }
      return true;
    });
  }, [blocks, zoomedBlockId, blockTreeInfo, page.title]);
  const visibleRef = useRef(filteredVisibleBlocks);
  visibleRef.current = filteredVisibleBlocks;

  // Progressive rendering: after each commit, schedule the next slice until every
  // visible block is in the DOM; slice size adapts to keep each one ~SLICE_BUDGET_MS.
  const visibleCount = filteredVisibleBlocks.length;
  // Above the threshold the list is windowed instead (lib/blockWindow.ts).
  const threshold = useMemo(() => windowThreshold(), []);
  const windowed = visibleCount > threshold;
  const windowedRef = useRef(windowed);
  windowedRef.current = windowed;
  useLayoutEffect(() => {
    const sl = sliceRef.current;
    if (sl.startedAt) {
      const took = performance.now() - sl.startedAt;
      sl.startedAt = 0;
      if (took > 0) sl.size = Math.max(25, Math.min(1000, Math.round(sl.size * SLICE_BUDGET_MS / took)));
    }
  }, [renderLimit]);
  useEffect(() => {
    if (renderLimit >= visibleCount || windowed) return;
    const pageId = page.id;
    const t = setTimeout(() => {
      sliceRef.current.startedAt = performance.now();
      setRenderState(prev => ({
        pageId,
        limit: (prev.pageId === pageId ? prev.limit : INITIAL_RENDER) + sliceRef.current.size,
      }));
    }, 0);
    return () => clearTimeout(t);
  }, [renderLimit, visibleCount, page.id, windowed]);
  /** Make sure the block is rendered (big pages render progressively, or windowed). True if it wasn't. */
  const ensureRendered = (id: string): boolean => {
    const idx = visibleRef.current.findIndex(b => b.id === id || b.id === rid(id));
    if (windowedRef.current) {
      if (idx < 0 || blockRefs.current.has(rid(id)) || blockRefs.current.has(id)) return false;
      const { start, end } = winRef.current;
      if (idx >= start && idx < end) return false;
      // Jump the window to the block; scrolling to it (focus / reveal) follows.
      setWin({ pageId: page.id, start: Math.max(0, Math.floor((idx - 20) / 20) * 20), end: Math.min(visibleRef.current.length, idx + 40) });
      return true;
    }
    if (idx < renderLimitRef.current) return false;
    const pageId = page.id;
    setRenderState({ pageId, limit: idx + INITIAL_RENDER });
    return true;
  };
  /** ensureRendered, committed now (test API calls that need the block at once). */
  const ensureRenderedNow = (id: string) => { flushSync(() => { ensureRendered(id); }); };

  // ── Windowing (lib/blockWindow.ts): a page with more than windowThreshold()
  // visible blocks renders only the blocks near the viewport (plus the block
  // being edited and the one being dragged); spacers keep the scroll height. ──

  const updateWindow = useCallback(() => {
    if (!windowedRef.current) return;
    const sc = scrollerRef.current, list = listRef.current;
    if (!sc || !list) return;
    const listTop = list.getBoundingClientRect().top - sc.getBoundingClientRect().top + sc.scrollTop;
    const y0 = sc.scrollTop - listTop;
    const ids = visibleRef.current.map(b => b.id);
    const prefix = prefixHeights(ids, heightsRef.current, estimateHeight(heightsRef.current));
    const [s, e] = windowRange(prefix, y0, y0 + sc.clientHeight);
    const cur = winRef.current;
    if (s !== cur.start || e !== cur.end) setWin({ pageId: pageIdRef.current, start: s, end: e });
  }, []);

  useEffect(() => {
    if (!windowed) return;
    const sc = scrollerRef.current;
    if (!sc) return;
    let raf = 0;
    const schedule = () => { if (!raf) raf = requestAnimationFrame(() => { raf = 0; updateWindow(); }); };
    sc.addEventListener("scroll", schedule, { passive: true });
    window.addEventListener("resize", schedule);
    updateWindow();
    return () => {
      sc.removeEventListener("scroll", schedule);
      window.removeEventListener("resize", schedule);
      if (raf) cancelAnimationFrame(raf);
    };
  }, [windowed, page.id, updateWindow, visibleCount]);

  // The dragged block stays rendered while the window moves under the pointer.
  useEffect(() => {
    const list = listRef.current;
    if (!list || !windowed) return;
    const start = (e: DragEvent) => {
      const id = (e.target as HTMLElement | null)?.closest?.("[data-block-id]")?.getAttribute("data-block-id");
      if (id) setDragPinId(id);
    };
    const end = () => setDragPinId(null);
    list.addEventListener("dragstart", start);
    list.addEventListener("dragend", end);
    list.addEventListener("drop", end);
    return () => {
      list.removeEventListener("dragstart", start);
      list.removeEventListener("dragend", end);
      list.removeEventListener("drop", end);
    };
  }, [windowed]);

  // Active path: set via DOM to avoid re-rendering blocks (which steals focus in WebKitGTK)
  useEffect(() => {
    document.querySelectorAll('[data-active-path="true"]').forEach(el => el.removeAttribute('data-active-path'));
    if (activeBlockId) {
      const ids = [activeBlockId, ...blockTreeInfo.getAncestorIds(activeBlockId)];
      ids.forEach(id => {
        const el = document.querySelector(`[data-block-id="${id}"]`);
        if (el) el.setAttribute('data-active-path', 'true');
      });
    }
  }, [activeBlockId, blockTreeInfo]);

  // Register block-level test API
  useEffect(() => {
    /** Block N's handle, rendering it first on a windowed page. */
    const handleAt = (blockIndex: number): BlockItemHandle | null => {
      const block = filteredVisibleBlocks[blockIndex];
      if (!block) return null;
      if (!blockRefs.current.get(block.id) && windowedRef.current) ensureRenderedNow(block.id);
      return blockRefs.current.get(block.id) ?? null;
    };
    registerTestApi({
      typeInBlock: (blockIndex: number, text: string) => {
        if (windowedRef.current) {
          // Windowed: DOM order is not block order; find the block by id.
          const block = filteredVisibleBlocks[blockIndex];
          const ref = handleAt(blockIndex);
          if (!block || !ref?.ensureEditor()) return false;
          const ed = document.querySelector(`[data-block-id="${CSS.escape(block.id)}"] .ProseMirror`) as HTMLElement | null;
          if (!ed) return false;
          ed.focus();
          document.execCommand('insertText', false, text);
          return true;
        }
        let el = document.querySelectorAll('.ProseMirror')[blockIndex];
        if (!el) return false;
        // A block that isn't being edited renders statically: mount its editor first.
        if (el.classList.contains('block-static')) {
          const id = el.closest('[data-block-id]')?.getAttribute('data-block-id');
          if (!id || !blockRefs.current.get(id)?.ensureEditor()) return false;
          el = document.querySelectorAll('.ProseMirror')[blockIndex];
          if (!el) return false;
        }
        (el as HTMLElement).focus();
        document.execCommand('insertText', false, text);
        return true;
      },
      setBlockContent: (blockIndex: number, markdown: string) => {
        const block = filteredVisibleBlocks[blockIndex];
        if (!block) return false;
        onUpdateBlock(block.id, markdown);
        noteBlockContent(block.id, markdown); // as handleBlockUpdate (an editor save) does
        setLocalBlocks(prev => prev.map(b => b.id === block.id ? { ...b, content: markdown } : b));
        return true;
      },
      getBlockContent: (blockIndex: number) => {
        const block = filteredVisibleBlocks[blockIndex];
        return block?.content ?? null;
      },
      getBlocks: () => filteredVisibleBlocks.map((b, i) => ({ index: i, content: b.content })),
      pressEnterInBlock: (blockIndex: number) => {
        const block = filteredVisibleBlocks[blockIndex];
        const ref = handleAt(blockIndex);
        if (!ref) return false;
        ref.focus();
        // Queried after focus(): a static block's editor was only just mounted.
        const el = document.querySelector(`[data-block-id="${CSS.escape(block.id)}"] .ProseMirror`);
        if (el) el.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true }));
        return true;
      },
      // A keydown into block N's editor — ProseMirror runs its key handlers for it,
      // i.e. the same code path as the real key (Tab, Escape, Enter...).
      pressKeyInBlock: (blockIndex: number, key: string, mods: { shift?: boolean; ctrl?: boolean; alt?: boolean; focus?: boolean } = {}) => {
        const block = filteredVisibleBlocks[blockIndex];
        const ref = handleAt(blockIndex);
        if (!ref) return false;
        let el = document.querySelector(`[data-block-id="${CSS.escape(block.id)}"] .ProseMirror`);
        if (!el) return false;
        if (mods.focus !== false && !el.contains(document.activeElement)) ref.focus();
        else ref.ensureEditor();
        // Re-query: a static block's editor may have just been mounted in its place.
        el = document.querySelector(`[data-block-id="${CSS.escape(block.id)}"] .ProseMirror`);
        if (!el) return false;
        el.dispatchEvent(new KeyboardEvent('keydown', {
          key, code: key.length === 1 ? `Key${key.toUpperCase()}` : key, bubbles: true, cancelable: true,
          shiftKey: !!mods.shift, ctrlKey: !!mods.ctrl, altKey: !!mods.alt,
        }));
        return true;
      },
      // Visible blocks with their nesting (depth) and parent's visible index.
      getBlockTree: () => filteredVisibleBlocks.map((b, i) => ({
        index: i, content: b.content, depth: blockTreeInfo.getDepth(b.id),
        parentIndex: b.parent_id ? filteredVisibleBlocks.findIndex(p => p.id === b.parent_id) : -1,
        id: b.id, position: b.position,
      })),
      // Index of the visible block whose editor has focus (-1: none).
      // Caret (editor doc position) in block N while it has focus, else null.
      getCaretInBlock: (blockIndex: number) => {
        const block = filteredVisibleBlocks[blockIndex];
        return block ? blockRefs.current.get(block.id)?.getCaret() ?? null : null;
      },
      getFocusedBlockIndex: () => {
        const id = (document.activeElement as HTMLElement | null)?.closest?.('.ProseMirror')
          ?.closest('[data-block-id]')?.getAttribute('data-block-id');
        return id ? filteredVisibleBlocks.findIndex(b => b.id === id) : -1;
      },
      getSelectedIndices: () => filteredVisibleBlocks.map((b, i) => (selectedBlockIds.has(b.id) ? i : -1)).filter(i => i >= 0),
      // Follow a ((block ref)) — the click handler of a block ref / transclusion.
      openBlockRef: (blockId: string) => { handleBlockRefClick(blockId); return true; },
      focusBlock: (blockIndex: number) => {
        const ref = handleAt(blockIndex);
        if (ref) { ref.focus(); return true; }
        return false;
      },
      /** Windowing: how many blocks are in the DOM, and whether the page is windowed. */
      getRenderedBlockCount: () => document.querySelectorAll('.block-list > .block[data-block-id]').length,
      isWindowed: () => windowedRef.current,
      getBlockCount: () => filteredVisibleBlocks.length,
      // The following drive the SAME code paths as the keyboard handlers
      // (ProseMirror ignores synthetic CDP key events).
      splitBlockAt: (blockIndex: number, offset: number) => {
        const ref = handleAt(blockIndex);
        return ref ? ref.splitAt(offset) : false;
      },
      mergeWithPrevious: (blockIndex: number) => {
        const ref = handleAt(blockIndex);
        return ref ? ref.mergeWithPrevious() : false;
      },
      toggleTodoInBlock: (blockIndex: number) => {
        const ref = handleAt(blockIndex);
        if (!ref) return false;
        ref.toggleTodo();
        return true;
      },
      getLiveBlockContent: (blockIndex: number) => {
        const block = filteredVisibleBlocks[blockIndex];
        const ref = block ? blockRefs.current.get(block.id) : null;
        return ref ? ref.getMarkdown() : null;
      },
      toggleCollapseBlock: (blockIndex: number) => {
        const block = filteredVisibleBlocks[blockIndex];
        if (!block) return false;
        toggleCollapse(block.id);
        return true;
      },
      selectBlocks: (fromIndex: number, toIndex: number) => {
        const ids = filteredVisibleBlocks.slice(fromIndex, toIndex + 1).map(b => b.id);
        setSelectedBlockIds(new Set(ids));
        setSelectionAnchor(fromIndex);
        return ids.length;
      },
      getSelectedCount: () => selectedBlockIds.size,
      // Table structure command at the cursor in block N (toolbar / context-menu path).
      tableAction: (blockIndex: number, action: string) => {
        const ref = handleAt(blockIndex);
        return ref ? ref.tableAction(action as any) : false;
      },
      // Make / remove block N's flashcard (context-menu path).
      setFlashcard: (blockIndex: number, on: boolean) => {
        const ref = handleAt(blockIndex);
        return ref ? ref.setFlashcard(on) : Promise.resolve(false);
      },
      toggleCheckbox: (blockIndex: number, itemIndex: number = 0) => {
        // Get the block and modify its content to toggle the checkbox
        const block = filteredVisibleBlocks[blockIndex];
        if (!block) return false;
        // Parse the markdown — find the nth [ ] or [x] and toggle it
        let content = block.content;
        let count = 0;
        const toggled = content.replace(/- \[([ x])\]/g, (match, state) => {
          if (count === itemIndex) {
            count++;
            return state === 'x' ? '- [ ]' : '- [x]';
          }
          count++;
          return match;
        });
        if (toggled !== content) {
          onUpdateBlock(block.id, toggled);
          setLocalBlocks(prev => prev.map(b => b.id === block.id ? { ...b, content: toggled } : b));
          return true;
        }
        return false;
      },
    });
  }, [filteredVisibleBlocks, selectedBlockIds]);

  // UX-006: Zoom keyboard shortcuts
  useEffect(() => {
    const handler = (e: KeyboardEvent) => {
      // Escape outside any editor/input with nothing selected leaves the zoom.
      if (e.key === "Escape" && zoomedBlockId && !e.defaultPrevented && selectedCountRef.current === 0 && !hasOpenLayer()) {
        const t = e.target as HTMLElement | null;
        if (!t || t === document.body || !t.closest?.("input, textarea, [contenteditable='true'], .ProseMirror, [role='dialog']")) {
          e.preventDefault();
          zoomTo(null);
        }
        return;
      }
      if (!e.altKey) return;
      if (e.key === "ArrowRight") {
        const activeEl = document.activeElement?.closest(".block");
        if (activeEl) {
          const blockId = activeEl.getAttribute("data-block-id");
          if (blockId) {
            e.preventDefault();
            zoomTo(blockId, blockId);
          }
        }
      } else if (e.key === "ArrowLeft") {
        e.preventDefault();
        if (zoomedBlockId) {
          const current = blocks.find(b => b.id === zoomedBlockId);
          const activeId = document.activeElement?.closest(".block")?.getAttribute("data-block-id") ?? null;
          zoomTo(current?.parent_id ?? null, activeId ?? zoomedBlockId);
        }
      }
    };
    window.addEventListener("keydown", handler);
    return () => window.removeEventListener("keydown", handler);
  }, [zoomedBlockId, blocks]);

  // UX-013: Multi-block selection — shift-click handler
  const handleShiftClick = useCallback((blockId: string) => {
    const clickedIdx = filteredVisibleBlocks.findIndex(b => b.id === blockId);
    if (clickedIdx === -1) return;
    // Selection mode: move focus out of the editor so Backspace/Delete/Ctrl+C act on
    // the selected blocks (keys inside an editor are left to the editor).
    const active = document.activeElement as HTMLElement | null;
    if (active?.closest?.(".ProseMirror, .cm-editor")) active.blur();
    const anchor = selectionAnchor ?? clickedIdx;
    const start = Math.min(anchor, clickedIdx);
    const end = Math.max(anchor, clickedIdx);
    const ids = new Set(filteredVisibleBlocks.slice(start, end + 1).map(b => b.id));
    setSelectedBlockIds(ids);
    setSelectionAnchor(anchor);
  }, [filteredVisibleBlocks, selectionAnchor]);

  // BlockItem keeps the first callbacks it was given (memo ignores them): these
  // stable wrappers always call the current handler.
  const shiftClickRef = useRef(handleShiftClick);
  shiftClickRef.current = handleShiftClick;
  const handleShiftClickLive = useCallback((id: string) => shiftClickRef.current(id), []);
  const dragReorderRef = useRef(handleDragReorder);
  dragReorderRef.current = handleDragReorder;
  const handleDragReorderLive = useCallback(
    (dragged: string, target: string, pos: DropPosition) => dragReorderRef.current(dragged, target, pos), []);

  // UX-013: Block ref click handler — navigate to the block's page
  // Read through a ref: BlockItem (memoized) keeps the first callback it got.
  const handleBlockRefClick = useCallback((blockId: string) => {
    if (localBlocksRef.current.some(b => b.id === blockId)) {
      revealBlockRef.current(blockId);
      return;
    }
    // Another page: look the block up by id (search can't find a block by its id),
    // open its page, and reveal it once that page has rendered.
    api.getBlock(blockId).then(async (b) => {
      if (!b) { showToast("The referenced block no longer exists"); return; }
      // get_block carries page_title (BlockWithPage); fall back to a tree lookup.
      const title = (b as any).page_title ?? (await api.getPageTree(b.page_id)).page.title;
      setPendingReveal(blockId);
      onPageLinkClickRef.current(title);
    }).catch((e) => {
      console.error("block ref navigation failed:", e);
      showToast("Could not open the referenced block");
    });
  }, []);

  // Scroll to a block on this page, expand/unzoom so it's visible, highlight it
  // briefly and put the caret in it.
  const revealBlock = (blockId: string) => {
    const all = localBlocksRef.current;
    const byId = new Map(all.map(b => [b.id, b]));
    const ancestors: string[] = [];
    let pid = byId.get(blockId)?.parent_id ?? null;
    while (pid) { ancestors.push(pid); pid = byId.get(pid)?.parent_id ?? null; }
    const collapsedAncestors = ancestors.filter(a => collapsedBlocksRef.current.has(a));
    collapsedAncestors.forEach(a => toggleCollapse(a));
    if (zoomedBlockId && zoomedBlockId !== blockId && !ancestors.includes(zoomedBlockId)) setZoomedBlockId(null);
    ensureRendered(blockId);
    focusBlockAt(blockId, "end");
    // Big pages render progressively: wait (briefly) for the block to exist.
    let tries = 0;
    const highlight = () => {
      const el = document.querySelector(`[data-block-id="${CSS.escape(blockId)}"]`) as HTMLElement | null;
      if (!el) { if (++tries < 40) setTimeout(highlight, 50); return; }
      el.scrollIntoView({ block: "center" });
      el.classList.add("block-ref-highlight");
      setTimeout(() => el.classList.remove("block-ref-highlight"), 1600);
    };
    setTimeout(highlight, 60);
  };
  const revealBlockRef = useRef(revealBlock);
  revealBlockRef.current = revealBlock;
  const onPageLinkClickRef = useRef(onPageLinkClick);
  onPageLinkClickRef.current = onPageLinkClick;

  // UX-013: Batch operations on multi-block selection
  // ── Turn into (lib/turnInto.ts): task / checkbox / numbered / plain ──────────
  // Numbered blocks carry a block property; which blocks those are is read once
  // per page load (one batched call) and kept here, keyed by real block id.
  const [numberedIds, setNumberedIds] = useState<Set<string>>(() => new Set());
  const numberedRef = useRef(numberedIds);
  numberedRef.current = numberedIds;
  useEffect(() => {
    let cancelled = false;
    const ids = pageTree.blocks.map(b => b.id);
    if (ids.length === 0) { setNumberedIds(new Set()); return; }
    api.getPropertiesBatch(ids).then((map) => {
      if (cancelled) return;
      const s = new Set<string>();
      for (const [id, props] of Object.entries(map)) {
        if (props.some(p => p.key === LIST_TYPE_KEY && p.value === LIST_TYPE_NUMBER)) s.add(id);
      }
      setNumberedIds(s);
    }).catch(() => {});
    return () => { cancelled = true; };
  }, [pageTree]);
  const listNumberMap = useMemo(
    () => listNumbers(localBlocks.map(b => ({ id: rid(b.id), parent_id: b.parent_id ? rid(b.parent_id) : null })), numberedIds),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [localBlocks, numberedIds],
  );

  type BatchEdit = { id: string; oldContent: string; newContent: string };
  type PropEdit = { id: string; key: string; oldValue: string | null; newValue: string | null };
  /** Several blocks' text and properties changed in one step: local first, then saved, one undo entry. */
  const applyBlockBatch = (edits: BatchEdit[], propEdits: PropEdit[]) => {
    for (const e of edits) handleBlockUpdate(e.id, e.newContent);
    if (propEdits.length) {
      setNumberedIds(prev => {
        const s = new Set(prev);
        for (const p of propEdits) { if (p.newValue === null) s.delete(p.id); else s.add(p.id); }
        return s;
      });
    }
    const first = edits[0]?.id ?? propEdits[0]?.id;
    enqueue(async () => {
      try {
        for (const p of propEdits) {
          if (p.newValue === null) await api.deleteProperty(p.id, p.key);
          else await api.setProperty(p.id, "block", p.key, p.newValue);
        }
        undoStack.push({
          type: 'batch-update', blockId: rid(first!), pageId: page.id,
          edits: edits.map(e => ({ ...e, id: rid(e.id) })), propEdits, timestamp: Date.now(),
        });
      } catch (e) {
        console.error("turn into failed:", e);
        showToast(`Couldn't change the blocks: ${errorMessage(e)}`);
        onRefreshPage();
      }
    });
  };

  /** The blocks an action on `blockId` covers: the selection when it is part of it, else just that block. */
  const actionTargets = (blockId: string | null): Block[] => {
    const current = localBlocksRef.current;
    const sel = selectedRef.current;
    const ids = blockId && !sel.has(blockId) ? new Set([blockId]) : sel;
    // Whiteboard / link-preview cards are not text items.
    return current.filter(b => ids.has(b.id) && !isCardBlock(b.content));
  };

  const turnInto = (blockId: string | null, kind: TurnIntoKind) => {
    const targets = actionTargets(blockId);
    if (targets.length === 0) return;
    const edits: BatchEdit[] = [];
    const propEdits: PropEdit[] = [];
    for (const b of targets) {
      const next = turnIntoContent(b.content, kind);
      if (next !== b.content) edits.push({ id: b.id, oldContent: b.content, newContent: next });
      const realId = rid(b.id);
      const was = numberedRef.current.has(realId);
      const want = kind === "numbered" ? true : kind === "plain" ? false : was;
      if (want !== was) {
        propEdits.push({ id: realId, key: LIST_TYPE_KEY, oldValue: was ? LIST_TYPE_NUMBER : null, newValue: want ? LIST_TYPE_NUMBER : null });
      }
    }
    if (edits.length === 0 && propEdits.length === 0) return;
    applyBlockBatch(edits, propEdits);
  };
  const turnIntoRef = useRef(turnInto);
  turnIntoRef.current = turnInto;
  const turnIntoLive = useCallback((blockId: string, kind: TurnIntoKind) => turnIntoRef.current(blockId, kind), []);

  // Ctrl+Enter on a selection: every selected block moves to the state after the
  // first one's (none → TODO → DOING → DONE → none), so they stay in step.
  const cycleSelectedTasks = () => {
    const targets = actionTargets(null);
    if (targets.length === 0) return;
    const state = nextTaskState(targets[0].content);
    const edits = targets
      .map(b => ({ id: b.id, oldContent: b.content, newContent: withTaskState(b.content, state) }))
      .filter(e => e.newContent !== e.oldContent);
    if (edits.length) applyBlockBatch(edits, []);
  };
  const cycleSelectedTasksRef = useRef(cycleSelectedTasks);
  cycleSelectedTasksRef.current = cycleSelectedTasks;

  const deleteSelected = useCallback(async () => {
    // Blocks created by a just-pressed Enter must exist before they can be deleted.
    await opQueueRef.current;
    const current = localBlocksRef.current;
    const toDelete = current.filter(b => selectedBlockIds.has(b.id) || [...selectedBlockIds].some(s => rid(s) === b.id));
    if (toDelete.length === 0) {
      setSelectedBlockIds(new Set());
      setSelectionAnchor(null);
      return;
    }
    // Deleting every block of the page (Ctrl+A → Backspace) asks first (C-7).
    const chosen = new Set(toDelete.map(b => b.id));
    const parentOf = new Map(current.map(b => [b.id, b.parent_id ?? null]));
    const covered = (id: string): boolean => {
      for (let x: string | null = id, guard = 0; x && guard < 1000; x = parentOf.get(x) ?? null, guard++) {
        if (chosen.has(x)) return true;
      }
      return false;
    };
    if (current.length > 1 && current.every(b => covered(b.id))) {
      const ok = await confirmDialog({
        title: "Delete all blocks on this page?",
        message: `All ${current.length} blocks of “${page.title}” are deleted. Undo (Ctrl+Z) brings them back.`,
        confirmLabel: `Delete ${current.length} blocks`,
        danger: true,
      });
      if (!ok) return; // the selection stays
    }
    setSelectedBlockIds(new Set());
    setSelectionAnchor(null);
    // One undo entry for the whole group: every selected block plus its whole
    // subtree (deleteBlock cascades), parents-first, with properties. Undo
    // restores them all in one call with their original ids and positions.
    let snapshot: api.RestoreBlock[] = [];
    try {
      snapshot = await api.snapshotSubtrees(toDelete.map(b => rid(b.id)), current);
    } catch (e) {
      console.error("deleteSelected snapshot failed:", e);
    }
    const gone = new Set<string>();
    for (const b of toDelete) {
      // Already removed as part of an earlier selected ancestor's subtree.
      if (gone.has(b.id)) continue;
      try {
        await api.deleteBlock(b.id);
        // Mark this block's whole subtree as deleted.
        let grew = true;
        gone.add(b.id);
        while (grew) {
          grew = false;
          for (const s of snapshot) {
            if (s.parent_id && gone.has(s.parent_id) && !gone.has(s.id)) { gone.add(s.id); grew = true; }
          }
        }
      } catch (e) {
        console.error("deleteSelected failed:", e);
      }
    }
    const restore = snapshot.filter(s => gone.has(s.id));
    if (restore.length > 0) {
      const entry = { type: 'delete' as const, blockId: restore[0].id, pageId: page.id, restore, timestamp: Date.now() };
      undoStack.push(entry);
      // Say what happened and offer the way back (C-7: a selection delete was silent).
      showUndoToast(`${plural(gone.size, "block")} deleted`, () => {
        if (undoStack.peekUndo() !== entry) { showToast("That delete can't be undone from here any more — use Ctrl+Z"); return; }
        executeUndo().then(() => onRefreshPage()).catch(e => showToast(`Couldn't undo: ${errorMessage(e)}`));
      }, 8000);
    } else if (gone.size > 0) {
      showToast(`${plural(gone.size, "block")} deleted`);
    }
    onRefreshPage();
  }, [selectedBlockIds, onRefreshPage, page.id, page.title]);

  const copySelected = useCallback(() => {
    const text = filteredVisibleBlocks
      .filter(b => selectedBlockIds.has(b.id))
      .map(b => b.content)
      .join("\n");
    navigator.clipboard.writeText(text);
  }, [filteredVisibleBlocks, selectedBlockIds]);

  const copyPageToClipboard = useCallback(() => {
    const text = filteredVisibleBlocks
      .map(b => b.content)
      .join("\n");
    navigator.clipboard.writeText(text);
  }, [filteredVisibleBlocks]);

  // UX-013: Keyboard handler for batch operations on selection
  useEffect(() => {
    if (selectedBlockIds.size === 0) return;
    const isEditingTarget = (t: EventTarget | null) => {
      const el = t as HTMLElement | null;
      if (!el || typeof el.closest !== "function") return false;
      return el.isContentEditable || el.tagName === "INPUT" || el.tagName === "TEXTAREA" ||
        !!el.closest('[contenteditable="true"], .ProseMirror, .cm-editor, input, textarea');
    };
    const handler = (e: KeyboardEvent) => {
      // Keys typed inside an editor/input belong to that editor: Backspace must
      // delete a character, not every selected block; Ctrl+C copies the text.
      if (isEditingTarget(e.target)) return;
      // A canvas (whiteboard, kanban, mind map) covers the page: its keys are its
      // own. Delete on a board must never delete the selected board block below.
      if (document.querySelector(".canvas-layer")) return;
      if (e.key === "Delete" || e.key === "Backspace") {
        e.preventDefault();
        deleteSelected();
      }
      if ((e.ctrlKey || e.metaKey) && e.key === "c") {
        e.preventDefault();
        copySelected();
      }
      if (e.key === "Escape" && !hasOpenLayer()) {
        setSelectedBlockIds(new Set());
        setSelectionAnchor(null);
      }
      // Tab / Shift+Tab indent / outdent the selected blocks — one undo step. Only
      // the top of each selected subtree moves (its children come along); outdent
      // goes bottom-up so siblings keep their order. Tab elsewhere (a dialog, the
      // sidebar) keeps moving focus.
      const t = e.target as HTMLElement | null;
      if (isTabKey(e) && !e.ctrlKey && !e.metaKey && !e.altKey && !hasOpenLayer() &&
          (!t || t === document.body || !!t.closest?.(".block-list"))) {
        e.preventDefault();
        const all = localBlocksRef.current;
        const byId = new Map(all.map(b => [b.id, b]));
        const selectedAncestor = (b: Block) => {
          for (let p = b.parent_id, n = 0; p && n < 10000; p = byId.get(p)?.parent_id, n++) if (selectedBlockIds.has(p)) return true;
          return false;
        };
        const tops = all.filter(b => selectedBlockIds.has(b.id) && !selectedAncestor(b));
        if (e.shiftKey) tops.reverse();
        const moves = tops.map(b => shiftBlockRef.current(b.id, e.shiftKey ? "out" : "in", false)).filter((m): m is UndoMove => !!m);
        persistMovesRef.current(moves);
        return;
      }
      // Ctrl+Up / Ctrl+Down fold / unfold the selected blocks (C-11).
      if ((e.key === "ArrowUp" || e.key === "ArrowDown") && (e.ctrlKey || e.metaKey) && !e.altKey && !e.shiftKey) {
        e.preventDefault();
        for (const id of selectedBlockIds) setCollapsedRef.current(id, e.key === "ArrowUp");
        return;
      }
      // Keyboard navigation of the selection (e.g. after Escape left a block):
      // arrows move it (Shift extends), Enter edits the selected block.
      if ((e.key === "ArrowUp" || e.key === "ArrowDown") && !e.altKey && !e.ctrlKey && !e.metaKey) {
        const list = visibleRef.current;
        const idxs = list.map((b, i) => (selectedBlockIds.has(b.id) ? i : -1)).filter(i => i >= 0);
        if (idxs.length === 0) return;
        e.preventDefault();
        const up = e.key === "ArrowUp";
        const edge = up ? Math.min(...idxs) : Math.max(...idxs);
        const next = Math.max(0, Math.min(list.length - 1, edge + (up ? -1 : 1)));
        if (e.shiftKey) {
          const anchor = selectionAnchor ?? edge;
          const lo = Math.min(anchor, next), hi = Math.max(anchor, next);
          setSelectedBlockIds(new Set(list.slice(lo, hi + 1).map(b => b.id)));
          setSelectionAnchor(anchor);
        } else {
          setSelectedBlockIds(new Set([list[next].id]));
          setSelectionAnchor(next);
        }
        if (list[next]) {
          const id = list[next].id;
          const scroll = () => document.querySelector(`[data-block-id="${CSS.escape(id)}"]`)?.scrollIntoView({ block: "nearest" });
          if (ensureRenderedRef.current(id)) setTimeout(scroll, 30); else scroll();
        }
      }
      if (e.key === "Enter" && (e.ctrlKey || e.metaKey) && !e.shiftKey && !e.altKey) {
        e.preventDefault();
        cycleSelectedTasksRef.current();
        return;
      }
      if (e.key === "Enter" && !e.shiftKey && !e.ctrlKey && !e.metaKey && !e.altKey && selectedBlockIds.size === 1) {
        e.preventDefault();
        const [id] = [...selectedBlockIds];
        setSelectedBlockIds(new Set());
        setSelectionAnchor(null);
        // A whiteboard / link-preview card has no editor: Enter starts a new block after it.
        const sel = localBlocksRef.current.find(b => b.id === id);
        if (sel && isCardBlock(sel.content)) insertBlockAfterRef.current(id);
        else blockRefs.current.get(id)?.focus("end");
      }
    };
    // A plain click into an editor ends the block selection (shift-click extends it).
    // A right-click keeps it: the block menu then acts on the whole selection.
    const mouseHandler = (e: MouseEvent) => {
      if (e.shiftKey || e.button !== 0) return;
      if (isEditingTarget(e.target)) {
        setSelectedBlockIds(new Set());
        setSelectionAnchor(null);
      }
    };
    window.addEventListener("keydown", handler);
    window.addEventListener("mousedown", mouseHandler, true);
    return () => {
      window.removeEventListener("keydown", handler);
      window.removeEventListener("mousedown", mouseHandler, true);
    };
  }, [selectedBlockIds, selectionAnchor, deleteSelected, copySelected]);

  // Global keyboard shortcuts: Cmd/Ctrl+A to select all, Cmd/Ctrl+C to copy page
  useEffect(() => {
    const handler = (e: KeyboardEvent) => {
      const isSelectAll = (e.ctrlKey || e.metaKey) && e.key === "a";
      const isCopyPage = (e.ctrlKey || e.metaKey) && e.key === "c" && e.shiftKey;
      if (!isSelectAll && !isCopyPage) return;
      // Only intercept when focus is not in an input/textarea
      const target = e.target as HTMLElement | null;
      if (target && (target.isContentEditable ||
          target.tagName === "INPUT" || target.tagName === "TEXTAREA")) return;
      e.preventDefault();
      if (isSelectAll) {
        const allIds = new Set(filteredVisibleBlocks.map(b => b.id));
        setSelectedBlockIds(allIds);
      } else if (isCopyPage) {
        copyPageToClipboard();
      }
    };
    window.addEventListener("keydown", handler);
    return () => window.removeEventListener("keydown", handler);
  }, [filteredVisibleBlocks, copyPageToClipboard]);

  const ensureRenderedRef = useRef(ensureRendered);
  ensureRenderedRef.current = ensureRendered;
  const selectedCountRef = useRef(0);
  selectedCountRef.current = selectedBlockIds.size;

  // Redo (Ctrl+Shift+Z / Ctrl+Y) outside an editor: the block-level undo stack.
  // Inside an editor the editor's own history redoes text. Capture phase, and the
  // event stops here so a second (global) redo handler can't apply it twice.
  useEffect(() => {
    const handler = (e: KeyboardEvent) => {
      if (!(e.ctrlKey || e.metaKey) || e.altKey) return;
      const k = e.key.toLowerCase();
      const isRedo = (k === "z" && e.shiftKey) || (k === "y" && !e.shiftKey);
      if (!isRedo || undoScope()) return;
      const t = e.target as HTMLElement | null;
      if (t && (t.isContentEditable || t.tagName === "INPUT" || t.tagName === "TEXTAREA" ||
          t.closest?.(".ProseMirror, .cm-editor"))) return;
      e.preventDefault();
      e.stopPropagation();
      executeRedo()
        .then((did) => { if (did) onRefreshPageRef.current(); else showToast("Nothing to redo"); })
        .catch((err) => { console.error("redo failed:", err); showToast("Redo failed"); onRefreshPageRef.current(); });
    };
    window.addEventListener("keydown", handler, true);
    return () => window.removeEventListener("keydown", handler, true);
  }, []);
  const onRefreshPageRef = useRef(onRefreshPage);
  onRefreshPageRef.current = onRefreshPage;

  // Clear multi-block selection when page changes
  useEffect(() => {
    setSelectedBlockIds(new Set());
    setSelectionAnchor(null);
  }, [page.id]);

  // Bumped when "Link" turns an unlinked mention into a backlink (refreshes the panel).
  const [linkVersion, setLinkVersion] = useState(0);
  const [editingTitle, setEditingTitle] = useState(false);
  const [showToc, setShowToc] = useState(false);
  const hasHeadings = blocks.some(b => /^#{1,4}\s+/.test(b.content));
  const hasNesting = blocks.some(b => !!b.parent_id);
  const anyCollapsed = blocks.some(b => collapsedBlocks.has(b.id) && blocks.some(c => c.parent_id === b.id));
  const [titleDraft, setTitleDraft] = useState(page.title);
  const titleInputRef = useRef<HTMLInputElement>(null);

  // Save indicator
  const [saveIndicator, setSaveIndicator] = useState<{visible: boolean, time: number} | null>(null);
  const saveIndicatorTimeoutRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const flashSave = useCallback(() => {
    if (saveIndicatorTimeoutRef.current) clearTimeout(saveIndicatorTimeoutRef.current);
    setSaveIndicator({ visible: true, time: Date.now() });
    saveIndicatorTimeoutRef.current = setTimeout(() => setSaveIndicator(null), 1500);
  }, []);

  const handleTitleSave = () => {
    const trimmed = titleDraft.trim();
    if (trimmed && trimmed !== page.title && onRenamePage) {
      onRenamePage(trimmed);
    }
    setEditingTitle(false);
  };

  // The block list only changes with the blocks, the tree, the selection and the
  // render limit — not on the many other PageView state changes (save indicator,
  // active block, suggestions). BlockItem is memoized and ignores callback props,
  // so the handlers below read live state through refs.
  const renderBlockItem = (block: Block, idx: number) => (
    <BlockItem
      key={renderKeyRef.current.get(block.id) ?? block.id}
      ref={refFor(block.id)}
      block={block}
      depth={blockTreeInfo.getDepth(block.id)}
      dataBlockId={block.id}
      selected={selectedBlockIds.has(block.id)}
      onUpdate={handleBlockUpdate}
      onDelete={onDeleteBlock}
      onPageLinkClick={handlePageLinkClick}
      onBlockRefClick={handleBlockRefClick}
      onEnter={handleEnter}
      canEnter={canEnter}
      onBackspaceAtStart={handleBackspaceAtStart}
      onArrowUp={handleArrowUp}
      onArrowDown={handleArrowDown}
      onPasteMultiline={handlePasteMultiline}
      onPasteBlocks={handlePasteBlocks}
      onIndent={handleIndent}
      onOutdent={handleOutdent}
      // Enter on an empty block / Backspace at the start: a nested block steps
      // out a level (exactly Shift+Tab); at the top level nothing moves.
      onEnterBlank={handleOutdent}
      onOutdentAtStart={handleOutdent}
      onDeleteEmpty={handleDeleteEmpty}
      onSelectBlock={selectBlockOnly}
      onTurnInto={turnIntoLive}
      turnIntoCount={selectedBlockIds.size}
      listNumber={listNumberMap.get(rid(block.id))}
      onUndoMove={handleUndoMove}
      onEscape={handleEscape}
      onDuplicate={handleDuplicate}
      onToggleCollapse={toggleCollapseLive}
      onSetCollapsed={setCollapsedLive}
      onSetAllCollapsed={setAllCollapsedLive}
      collapsed={collapsedBlocks.has(block.id)}
      hiddenCount={collapsedBlocks.has(block.id) ? blockTreeInfo.descendantCount(block.id) : 0}
      onZoomIn={() => zoomTo(block.id, block.id)}
      hasChildren={blockTreeInfo.hasChildren(block.id)}
      isLastSibling={(() => {
        const next = filteredVisibleBlocks[idx + 1];
        if (!next) return true;
        return (next.parent_id ?? null) !== (block.parent_id ?? null);
      })()}
      isOnActivePath={false}
      onFocusBlock={(id) => { lastEditorBlockIdRef.current = id; setActiveBlockId(id); }}
      onBlurBlock={() => {
        // Only clear if no other block takes focus within 100ms
        // Prevents flash when clicking between blocks
        setTimeout(() => {
          if (activeBlockIdRef.current === block.id) {
            setActiveBlockId(null);
          }
        }, 100);
      }}
      onShiftClick={handleShiftClickLive}
      onOpenWhiteboard={onOpenWhiteboard}
      onDragReorder={handleDragReorderLive}
      onInsertTemplate={handleInsertTemplateLive}
      onSaveAsTemplate={handleSaveBlockTemplateLive}
    />
  );
  const blockListItems = useMemo(() => {
    if (!windowed) return filteredVisibleBlocks.slice(0, renderLimit).map((block, idx) => renderBlockItem(block, idx));
    // Windowed: the blocks near the viewport + the edited / dragged one; spacers between.
    const pinned: number[] = [];
    for (const id of [activeBlockId, dragPinId, enterPinId]) {
      if (!id) continue;
      const i = filteredVisibleBlocks.findIndex(b => b.id === id || b.id === rid(id));
      if (i >= 0) pinned.push(i);
    }
    const ids = filteredVisibleBlocks.map(b => b.id);
    const prefix = prefixHeights(ids, heightsRef.current, estimateHeight(heightsRef.current));
    return windowPlan(filteredVisibleBlocks.length, winStart, winEnd, pinned).map((part) => part.kind === "block"
      ? renderBlockItem(filteredVisibleBlocks[part.index], part.index)
      : <div key={`gap-${part.from}`} className="block-gap" aria-hidden="true" data-gap={`${part.from}-${part.to}`} style={{ height: prefix[part.to] - prefix[part.from] }} />);
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [filteredVisibleBlocks, renderLimit, selectedBlockIds, blockTreeInfo, collapsedBlocks, windowed, winStart, winEnd, activeBlockId, dragPinId, enterPinId, listNumberMap]);

  // Windowed: remember each shown block's height (for its spacer later), and keep
  // the view still when a block shown for the first time above it isn't as tall
  // as the spacer guessed (no native scroll anchoring in WebKitGTK).
  useLayoutEffect(() => {
    if (!windowed) return;
    const list = listRef.current, sc = scrollerRef.current;
    if (!list || !sc) return;
    const est = estimateHeight(heightsRef.current);
    const top = sc.getBoundingClientRect().top;
    let shift = 0;
    for (const child of list.children) {
      const el = child as HTMLElement;
      const id = el.dataset.blockId;
      if (!id) continue;
      const h = el.offsetHeight;
      const prev = heightsRef.current.get(id);
      if (prev === undefined && el.getBoundingClientRect().bottom <= top) shift += h - est;
      if (prev === undefined || Math.abs(prev - h) > 0.5) heightsRef.current.set(id, h);
    }
    if (Math.abs(shift) >= 1) sc.scrollTop += shift;
  }, [windowed, blockListItems]);


  return (
    <div className="page-view-wrapper">
    <div className="page-view" data-remote-scope={page.id}>
      <div className="main-header">
        {editingTitle && !page.is_journal ? (
          <input
            ref={titleInputRef}
            className="page-title-input"
            value={titleDraft}
            onChange={(e) => setTitleDraft(e.target.value)}
            onBlur={handleTitleSave}
            onKeyDown={(e) => {
              if (e.key === "Enter") handleTitleSave();
              if (e.key === "Escape") { setTitleDraft(page.title); setEditingTitle(false); }
            }}
            autoFocus
          />
        ) : (
          <h2
            className={onRenamePage && !page.is_journal ? "page-title-editable" : ""}
            onClick={() => {
              if (onRenamePage && !page.is_journal) {
                setTitleDraft(page.title);
                setEditingTitle(true);
              }
            }}
            title={onRenamePage && !page.is_journal ? "Click to rename" : undefined}
          >
            {page.icon ?? (page.is_journal ? <Icon name="calendar" size={20} className="title-icon" /> : "")} {page.is_journal && page.journal_date ? formatJournalTitle(page.journal_date) : page.title}
          </h2>
        )}
        {page.is_journal && onJournalNav && (
          <div className="journal-nav">
            <button className="btn btn-sm" onClick={() => shiftDate(-1)} title="Previous day (Alt+↑)">← Prev</button>
            <button className="btn btn-sm" onClick={() => onJournalNav(localDateKey())} title="Today (Ctrl+J)">Today</button>
            <button className="btn btn-sm" onClick={() => shiftDate(1)} title="Next day (Alt+↓)">Next →</button>
          </div>
        )}
        {hasHeadings && (
          <button
            className="prop-toggle-btn"
            onClick={() => setShowToc(t => !t)}
            title="Table of contents"
            style={{ marginLeft: "auto" }}
          >
            ≡
          </button>
        )}
        {!hasHeadings && <span style={{ marginLeft: "auto" }} />}
        {hasNesting && (
          <button
            className="prop-toggle-btn collapse-all-btn"
            data-testid="collapse-all"
            onClick={() => setAllCollapsed(!anyCollapsed)}
            title={anyCollapsed ? "Expand all blocks" : "Collapse all blocks"}
            aria-label={anyCollapsed ? "Expand all" : "Collapse all"}
          >
            <svg width="14" height="14" viewBox="0 0 14 14" aria-hidden="true">
              {anyCollapsed
                ? <path d="M3.5 3l3.5 3.5L10.5 3M3.5 7.5L7 11l3.5-3.5" fill="none" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" strokeLinejoin="round" />
                : <path d="M3.5 6.5L7 3l3.5 3.5M3.5 11L7 7.5l3.5 3.5" fill="none" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" strokeLinejoin="round" />}
            </svg>
          </button>
        )}
        {saveIndicator?.visible && (
          <span className="save-indicator" style={{
            fontSize: 12,
            color: '#22c55e',
            marginLeft: 8,
            animation: 'fadeInOut 1.5s ease-in-out',
          }}>
            ✓ Saved
          </span>
        )}
        <button
          className="prop-toggle-btn"
          onClick={() => setShowProps(p => !p)}
          title="Page info"
          aria-label="Page info"
        >
          <Icon name="info" size={16} />
        </button>
      </div>

      <RemoteImageBar pageId={page.id} blocks={blocks} onRewriteBlock={handleBlockUpdate} />

      {/* Page properties: a compact, editable row under the title (UX Wave 4: they
          used to be hidden in the info panel). Shown when the page has some, or
          while adding one (the info panel's "Add property"). */}
      {(pageProps.some((p) => !isInternalProperty(p.key)) || addingProp) && (
        <PropertyEditor
          entityId={page.id}
          entityType="page"
          properties={pageProps}
          onChange={setPageProps}
          adding={addingProp}
          onAddingChange={setAddingProp}
          variant="page"
        />
      )}

      {/* Show existing aliases inline (compact, no add button — use ⚙ properties to add) */}
      {aliases.length > 0 && (
        <div className="page-aliases">
          <span className="page-aliases-label">Aliases:</span>
          {aliases.map(alias => (
            <span key={alias} className="alias-chip">
              {alias}
              <span className="alias-remove" onClick={() => handleRemoveAlias(alias)}>×</span>
            </span>
          ))}
        </div>
      )}

      {showProps && (
        <div className="page-properties">
          <div className="page-info-summary">
            <span className="page-info-date">Updated: {formatDate(page.updated_at)}</span>
            <button
              className="page-copy-btn"
              onClick={() => copyPageToClipboard()}
              title="Copy page to clipboard"
            >
              ⎘ Copy
            </button>
            <button
              className="page-export-btn"
              onClick={() => downloadHtml(pageTree)}
              title="Export as HTML"
            >
              ↗ Export
            </button>
            <button
              className="page-export-btn"
              data-testid="info-add-property"
              onClick={() => setAddingProp(true)}
              title="Add a property to this page (shown under the title)"
            >
              <Icon name="plus" size={13} /> Add property
            </button>
            <button
              className="page-export-btn"
              data-testid="save-page-template"
              onClick={() => { void saveAsTemplate(null); }}
              title="Save this page's blocks as a template you can insert with /"
            >
              <Icon name="template" size={13} /> Save as template
            </button>
          </div>
          {/* Aliases section inside properties panel */}
          <div className="page-properties-header">
            <span className="page-properties-label">Aliases</span>
            <button
              className="page-prop-add-btn"
              onClick={() => setAddingAlias(true)}
              title="Add alias"
            >
              +
            </button>
          </div>
          <div className="page-aliases-inline">
            {aliases.map(alias => (
              <span key={alias} className="alias-chip">
                {alias}
                <span className="alias-remove" onClick={() => handleRemoveAlias(alias)}>×</span>
              </span>
            ))}
            {addingAlias && (
              <input
                className="alias-input"
                placeholder="alias..."
                value={newAlias}
                onChange={e => setNewAlias(e.target.value)}
                onKeyDown={e => {
                  if (e.key === "Enter") handleAddAlias();
                  if (e.key === "Escape") { setAddingAlias(false); setNewAlias(""); }
                }}
                onBlur={() => { if (!newAlias.trim()) setAddingAlias(false); }}
                autoFocus
              />
            )}
          </div>
        </div>
      )}

      {zoomedBlockId && (
        <div className="breadcrumb-bar">
          <span className="breadcrumb-item" onClick={() => zoomTo(null)}>
            {page.title}
          </span>
          {getBreadcrumbs(blocks, zoomedBlockId).map(b => (
            <span key={b.id}>
              <span className="breadcrumb-sep"> &rsaquo; </span>
              <span className="breadcrumb-item" onClick={() => zoomTo(b.id)}>
                {b.content.slice(0, 30) || "(empty)"}
              </span>
            </span>
          ))}
        </div>
      )}

      <div ref={scrollerRef} className={`content view-content markdown-source-view${windowed ? " is-windowed" : ""}`}>
        <div ref={listRef} className={`block-list ${getSettingsCached().fullTreeMode ? 'tree-mode' : ''}`}>
          {blockListItems}
          {!zoomedBlockId && (windowed || renderLimit >= filteredVisibleBlocks.length) && (
            <div
              className="page-tail"
              data-testid="page-tail"
              onClick={appendBlockAtEnd}
              title="Click to add a block"
              aria-label="Add a block at the end of the page"
            />
          )}

          {!zoomedBlockId && (
            <>
              {/* AI: Suggested Tags — below the blocks, so they never push the page down */}
              {suggestedTags.length > 0 && (
                <div className="ai-panel">
                  <div className="ai-panel-header">
                    <h4>AI Suggested Tags</h4>
                    <button className="ai-close" onClick={() => setSuggestedTags([])} title="Dismiss">x</button>
                  </div>
                  <div className="ai-tag-list">
                    {suggestedTags
                      .filter((t) => !dismissedTags.has(t))
                      .map((tag) => (
                        <span key={tag} className="ai-tag-chip">
                          #{tag}
                          <span className="ai-tag-accept" onClick={() => {
                            // Add as page property
                            const existing = pageProps.find((p) => p.key === "tags");
                            const currentTags = existing?.value ? existing.value.split(",").map((s) => s.trim()).filter(Boolean) : [];
                            const newTags = [...new Set([...currentTags, tag])].join(",");
                            const before = pageProps;
                            api.setProperty(page.id, "page", "tags", newTags).catch((e) => {
                              setPageProps(before);
                              showToast(`Tag not added: ${propError(e)}`);
                            });
                            setPageProps((prev) => {
                              const filtered = prev.filter((p) => p.key !== "tags");
                              return [...filtered, { id: "", entity_type: "page", key: "tags", value: newTags, entity_id: page.id, value_type: "string", created_at: "", updated_at: "" }];
                            });
                            setDismissedTags((prev) => new Set([...prev, tag]));
                          }}>+</span>
                          <span className="ai-tag-dismiss" onClick={() => setDismissedTags((prev) => new Set([...prev, tag]))}>x</span>
                        </span>
                      ))}
                  </div>
                </div>
              )}

              {/* AI: Suggested Links */}
              {suggestedLinks.length > 0 && (
                <div className="ai-panel">
                  <div className="ai-panel-header">
                    <h4>AI Suggested Links</h4>
                    <button className="ai-close" onClick={() => setSuggestedLinks([])} title="Dismiss">x</button>
                  </div>
                  <div className="ai-link-list">
                    {suggestedLinks.map((s) => (
                      <span key={s.pageId} className="ai-link-chip" title={`Suggested because it ${s.reason}`}>
                        [[{s.title}]]
                        <span className="ai-link-insert" title="Insert link" onClick={async () => {
                          // Bug #28: "+" should INSERT the wiki-link into this page, not
                          // navigate away. Append a block containing the link, then dismiss.
                          try {
                            await api.createBlock(page.id, `[[${s.title}]]`);
                            onRefreshPage();
                          } catch {
                            showToast("Failed to insert link");
                          }
                          setDismissedLinks((prev) => new Set([...prev, s.title]));
                        }}>+</span>
                        <span className="ai-link-dismiss" onClick={() => setDismissedLinks((prev) => new Set([...prev, s.title]))}>x</span>
                      </span>
                    ))}
                  </div>
                </div>
              )}

              <BacklinksPanel pageId={page.id} refreshKey={`${page.title}#${linkVersion}`} onPageClick={onPageLinkClick} onBlockClick={handleBlockRefClick} />
              <UnlinkedRefsPanel pageId={page.id} pageTitle={page.title} onPageClick={onPageLinkClick} onBlockClick={handleBlockRefClick} onLinked={() => setLinkVersion((n) => n + 1)} />
            </>
          )}
        </div>
        {selectedBlockIds.size > 0 && (
          <div className="selection-bar" role="toolbar" aria-label="Selected blocks" data-testid="selection-bar"
            onMouseDown={(e) => e.preventDefault()}>
            <span className="selection-bar-count">{plural(selectedBlockIds.size, "block")} · Turn into</span>
            {TURN_INTO.map((t) => (
              <button
                key={t.kind}
                className="btn btn-sm"
                data-testid={`selection-turn-${t.kind}`}
                title={`${t.label}: ${t.hint}${t.kind === "task" ? " (Ctrl+Enter cycles the state)" : ""}`}
                onClick={() => turnInto(null, t.kind)}
              >
                {t.label}
              </button>
            ))}
          </div>
        )}
      </div>
      {linkPreview && (
        <LinkPreview
          pageName={linkPreview.pageName}
          x={linkPreview.x}
          y={linkPreview.y}
          onClose={() => setLinkPreview(null)}
          onPageClick={onPageLinkClick}
        />
      )}
    </div>
    <TableOfContents blocks={blocks} visible={showToc} onClose={() => setShowToc(false)} />
    </div>
  );
}
