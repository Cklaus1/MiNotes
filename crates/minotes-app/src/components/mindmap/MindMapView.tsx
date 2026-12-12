import { useState, useCallback, useEffect, useMemo, useRef } from "react";
import {
  ReactFlow,
  MiniMap,
  Background,
  useNodesState,
  useEdgesState,
  useReactFlow,
  ReactFlowProvider,
  type Node,
  type Edge,
} from "@xyflow/react";
import "@xyflow/react/dist/style.css";

import type { Block } from "../../lib/api";
import * as api from "../../lib/api";
import { showToast, showUndoToast } from "../../lib/toast";
import { undoStack } from "../../lib/undoStack";
import { executeRedo, executeUndo, placeBlock } from "../../lib/undoManager";
import { setUndoScope } from "../../lib/undoScope";
import { blocksToFlow, extractLabel, isTitleHeading, type LayoutDirection, type MindMapNodeData } from "./blocksToFlow";
import { loadCollapsed, saveCollapsed } from "./collapseStore";
import { buildMindMapSvg, svgToPng } from "./exportImage";
import MindMapNode from "./MindMapNode";
import { saveExport } from "../../lib/exportFile";
import { coveredAbove } from "../../lib/layers";
import { MINDMAP_LAYOUT_KEY, pageViewProps, setPageViewProp, VIEW_KEY } from "../../lib/pageView";
import Icon from "../Icon";
import "../views.css";

const nodeTypes = { mindmapNode: MindMapNode };

interface Props {
  pageId: string;
  pageTitle: string;
  isJournal?: boolean;
  journalDate?: string;
  blocks: Block[];
  onClose: () => void;
  onRefreshPage: () => void;
  onRenameTitle?: (newTitle: string) => void;
  /** Ctrl+click on a [[link]] in a node: open that page (closes the map). */
  onOpenPage?: (title: string) => void;
}

// ── Markdown outline export ──

/**
 * The page as a markdown outline: the blocks' own markdown (so [[wiki links]],
 * headings, TODO markers and formatting survive), one "- " item per block,
 * continuation lines indented under it. Like the map: empty blocks and a
 * top-level heading that repeats the page title are skipped (their children
 * move up), so the title isn't written twice.
 */
function blocksToOutline(blocks: Block[], pageTitle: string, branch?: Block): string {
  const kids = new Map<string | null, Block[]>();
  for (const b of blocks) {
    const k = b.parent_id ?? null;
    const l = kids.get(k);
    if (l) l.push(b); else kids.set(k, [b]);
  }
  for (const l of kids.values()) l.sort((a, b) => a.position - b.position);
  const seen = new Set<string>();
  const walk = (parentId: string | null, depth: number, list = kids.get(parentId) ?? []): string => {
    let out = "";
    for (const b of list) {
      if (seen.has(b.id)) continue;
      seen.add(b.id);
      const text = b.content.trim();
      if (!text || (!b.parent_id && isTitleHeading(text, pageTitle))) {
        out += walk(b.id, depth);
        continue;
      }
      const indent = "  ".repeat(depth);
      const [first, ...rest] = text.split("\n");
      out += `${indent}- ${first}\n`;
      for (const line of rest) out += `${indent}  ${line}\n`;
      out += walk(b.id, depth + 1);
    }
    return out;
  };
  return branch ? walk(null, 0, [branch]) : walk(null, 0);
}

// ── Context menu ──

interface ContextMenuState {
  x: number;
  y: number;
  nodeId: string;
  blockId: string;
}

// ── Auto-collapse threshold ──
const AUTO_COLLAPSE_THRESHOLD = 50;
const AUTO_COLLAPSE_DEPTH = 3;

const ROOT_NODE_ID = "__page_root__";
/** Fit everything, but don't blow a 1–3 node map up to 3× zoom. */
const FIT_VIEW = { padding: 0.2, maxZoom: 1.25 };

/** Phase 7: on large pages, start with branches deeper than level 3 collapsed. */
function autoCollapsed(blocks: Block[]): Set<string> {
  if (blocks.length <= AUTO_COLLAPSE_THRESHOLD) return new Set();
  const parentMap = new Map<string, string | null>();
  const hasKids = new Set<string>();
  for (const b of blocks) {
    parentMap.set(b.id, b.parent_id ?? null);
    if (b.parent_id) hasKids.add(b.parent_id);
  }
  const depthOf = (id: string): number => {
    let d = 0, cur = parentMap.get(id);
    while (cur && d < 100) { d++; cur = parentMap.get(cur); }
    return d;
  };
  return new Set(blocks.filter((b) => hasKids.has(b.id) && depthOf(b.id) >= AUTO_COLLAPSE_DEPTH).map((b) => b.id));
}

const exportName = (title: string, ext: string) =>
  `mindmap-${title.replace(/[\\/:*?"<>|\s]+/g, "-").replace(/^-+|-+$/g, "") || "page"}.${ext}`;

function MindMapInner({ pageId, pageTitle, isJournal, journalDate, blocks, onClose, onRefreshPage, onRenameTitle, onOpenPage }: Props) {
  // Collapsed branches are shared with the outline and persisted (collapseStore).
  const [collapsedIds, setCollapsedIds] = useState<Set<string>>(
    () => loadCollapsed(pageId, blocks) ?? autoCollapsed(blocks),
  );
  const blocksRef = useRef(blocks);
  blocksRef.current = blocks;
  const loadedPageRef = useRef(pageId);
  useEffect(() => {
    if (loadedPageRef.current === pageId) return;
    loadedPageRef.current = pageId;
    setCollapsedIds(loadCollapsed(pageId, blocksRef.current) ?? autoCollapsed(blocksRef.current));
  }, [pageId]);
  const toggleCollapse = useCallback((blockId: string) => {
    setCollapsedIds((prev) => {
      const next = new Set(prev);
      if (next.has(blockId)) next.delete(blockId);
      else next.add(blockId);
      saveCollapsed(pageId, next, blocksRef.current);
      return next;
    });
  }, [pageId]);
  const [direction, setDirectionState] = useState<LayoutDirection>("LR");
  // Layout and "open as mind map" are remembered per page (page properties,
  // written only when the user picks them — lib/pageView.ts).
  const [opensAsMap, setOpensAsMap] = useState(false);
  useEffect(() => {
    let cancelled = false;
    pageViewProps(pageId, true).then((m) => {
      if (cancelled) return;
      const l = m.get(MINDMAP_LAYOUT_KEY);
      if (l === "LR" || l === "TB" || l === "radial") { setDirectionState(l); setTimeout(() => reactFlowRef.current?.fitView(FIT_VIEW), 350); }
      setOpensAsMap(m.get(VIEW_KEY) === "mindmap");
    }).catch(() => {});
    return () => { cancelled = true; };
  }, [pageId]);
  const setDirection = useCallback((d: LayoutDirection) => {
    setDirectionState(d);
    setPageViewProp(pageId, MINDMAP_LAYOUT_KEY, d === "LR" ? null : d).catch(() => {});
  }, [pageId]);
  const toggleOpensAsMap = useCallback((on: boolean) => {
    setOpensAsMap(on);
    setPageViewProp(pageId, VIEW_KEY, on ? "mindmap" : null)
      .then(() => showToast(on ? `“${pageTitle}” now opens as a mind map` : `“${pageTitle}” opens as a page again`))
      .catch((e) => showToast(`Couldn't save: ${e}`));
  }, [pageId, pageTitle]);
  // Search: matching nodes stand out, the rest is dimmed while the box has text.
  const [query, setQuery] = useState("");
  const searchRef = useRef<HTMLInputElement>(null);
  const openPageRef = useRef(onOpenPage);
  openPageRef.current = onOpenPage;
  const [selectedNodeId, setSelectedNodeId] = useState<string | null>(null);
  const [contextMenu, setContextMenu] = useState<ContextMenuState | null>(null);
  const [focusSubtreeRoot, setFocusSubtreeRoot] = useState<string | null>(null);
  const [autoEditNodeId, setAutoEditNodeId] = useState<string | null>(null);
  const [showLayoutMenu, setShowLayoutMenu] = useState(false);
  const [showExportMenu, setShowExportMenu] = useState(false);
  const [showMinimap, setShowMinimap] = useState(false);
  // While a node is dragged: the node under the pointer it would land on (its new parent).
  const [dropTargetId, setDropTargetId] = useState<string | null>(null);
  const dropTargetRef = useRef<string | null>(null);
  const reactFlow = useReactFlow();
  const reactFlowRef = useRef(reactFlow);
  reactFlowRef.current = reactFlow;
  const prevNodesRef = useRef<Node[]>([]);

  // Blocks filtered by focus mode
  const visibleBlocks = useMemo(() => {
    if (!focusSubtreeRoot) return blocks;
    // Show only the subtree rooted at focusSubtreeRoot
    const ids = new Set<string>();
    const collect = (parentId: string) => {
      ids.add(parentId);
      for (const b of blocks) {
        if (b.parent_id === parentId) collect(b.id);
      }
    };
    collect(focusSubtreeRoot);
    return blocks.filter((b) => ids.has(b.id));
  }, [blocks, focusSubtreeRoot]);

  const focusTitle = useMemo(() => {
    if (!focusSubtreeRoot) return pageTitle;
    const block = blocks.find((b) => b.id === focusSubtreeRoot);
    return block ? extractLabel(block.content) : pageTitle;
  }, [focusSubtreeRoot, blocks, pageTitle]);

  // Convert blocks to ReactFlow nodes/edges
  // Node callbacks go through a ref so they always see current state, and are
  // attached to every layout (a re-layout replaces node data wholesale — doing
  // this in a separate effect lost onSave after any edit that kept the count).
  const handlersRef = useRef({
    save: (_blockId: string, _text: string) => {},
    editEnd: (_blockId: string, _text: string) => {},
    toggle: (_blockId: string) => {},
  });
  const renameRef = useRef(onRenameTitle);
  renameRef.current = onRenameTitle;
  const canRename = !!onRenameTitle;
  const { nodes: layoutNodes, edges: layoutEdges } = useMemo(() => {
    const flow = blocksToFlow(visibleBlocks, focusTitle, collapsedIds, direction, autoEditNodeId);
    const nodes = flow.nodes.map((node) => {
      const d = node.data as unknown as MindMapNodeData;
      const id = d.blockId;
      return {
        ...node,
        data: {
          ...node.data,
          autoEdit: autoEditNodeId !== null && id === autoEditNodeId,
          onSave: id ? (text: string) => handlersRef.current.save(id, text) : undefined,
          onEditEnd: id ? (text: string) => handlersRef.current.editEnd(id, text) : undefined,
          onToggleCollapse: id ? () => handlersRef.current.toggle(id) : undefined,
          onRenameTitle: d.isRoot && canRename ? (t: string) => renameRef.current?.(t) : undefined,
          onOpenLink: (t: string) => openPageRef.current?.(t),
          isJournal: d.isRoot ? isJournal : undefined,
          journalDate: d.isRoot ? journalDate : undefined,
        },
      };
    });
    return { nodes, edges: flow.edges };
  }, [visibleBlocks, focusTitle, collapsedIds, direction, autoEditNodeId, canRename, isJournal, journalDate]);

  const [nodes, setNodes, onNodesChange] = useNodesState(layoutNodes);
  const [edges, setEdges, onEdgesChange] = useEdgesState(layoutEdges);

  // Animate layout transitions + entrance animation for new nodes
  useEffect(() => {
    const oldPositions = new Map(prevNodesRef.current.map((n) => [n.id, { ...n.position }]));
    const oldNodeIds = new Set(prevNodesRef.current.map((n) => n.id));
    prevNodesRef.current = layoutNodes;

    // Mark new nodes for entrance animation
    const markedNodes = layoutNodes.map((node) => {
      if (!oldNodeIds.has(node.id) && oldNodeIds.size > 0) {
        return { ...node, data: { ...node.data, isNew: true } };
      }
      return node;
    });

    // Clear isNew flag after animation completes
    let isNewTimer: ReturnType<typeof setTimeout> | null = null;
    if (markedNodes.some((n) => (n.data as unknown as MindMapNodeData).isNew)) {
      isNewTimer = setTimeout(() => {
        setNodes((nds) =>
          nds.map((n) => {
            const d = n.data as unknown as MindMapNodeData;
            if (d.isNew) return { ...n, data: { ...n.data, isNew: false } };
            return n;
          })
        );
      }, 300);
    }

    if (oldPositions.size === 0) {
      setNodes(markedNodes);
      setEdges(layoutEdges);
      return () => { if (isNewTimer) clearTimeout(isNewTimer); };
    }

    const duration = 300;
    const start = performance.now();

    function tick(now: number) {
      const t = Math.min((now - start) / duration, 1);
      const ease = t < 0.5 ? 2 * t * t : 1 - (-2 * t + 2) ** 2 / 2;

      setNodes(
        markedNodes.map((node) => {
          const old = oldPositions.get(node.id);
          if (!old) return node;
          return {
            ...node,
            position: {
              x: old.x + (node.position.x - old.x) * ease,
              y: old.y + (node.position.y - old.y) * ease,
            },
          };
        })
      );

      if (t < 1) rafId = requestAnimationFrame(tick);
      else { clearTimeout(settleTimer); setEdges(layoutEdges); }
    }

    // Tracked so a newer layout (or unmount) cancels this loop instead of
    // letting two animation loops fight over node positions.
    let rafId = requestAnimationFrame(tick);
    // rAF doesn't fire in a hidden tab or a frameless (headless/GPU-less)
    // renderer; make sure the new layout still lands once the animation is due.
    const settleTimer = setTimeout(() => {
      cancelAnimationFrame(rafId);
      setNodes(layoutNodes);
      setEdges(layoutEdges);
    }, duration + 150);
    setEdges(layoutEdges);
    return () => {
      cancelAnimationFrame(rafId);
      clearTimeout(settleTimer);
      if (isNewTimer) clearTimeout(isNewTimer);
    };
  }, [layoutNodes, layoutEdges, setNodes, setEdges]);

  // Phase 7: Edge highlighting — highlight path from root to selected node
  useEffect(() => {
    if (!selectedNodeId) {
      setEdges((eds) => eds.map((e) => ({ ...e, style: undefined, animated: false })));
      return;
    }
    // Build path from selected → root
    const pathEdgeIds = new Set<string>();
    let current = selectedNodeId;
    while (current) {
      const edge = edges.find((e) => e.target === current);
      if (edge) {
        pathEdgeIds.add(edge.id);
        current = edge.source;
      } else {
        break;
      }
    }
    setEdges((eds) =>
      eds.map((e) => ({
        ...e,
        style: pathEdgeIds.has(e.id)
          ? { stroke: "#89b4fa", strokeWidth: 2.5 }
          : { stroke: "rgba(166, 173, 200, 0.15)", strokeWidth: 1 },
        animated: pathEdgeIds.has(e.id),
      }))
    );
  }, [selectedNodeId]);

  // Minimap: show on bottom-right hover or M key hold
  const minimapHoverRef = useRef<HTMLDivElement>(null);
  const onViewportChange = useCallback(() => {}, []);

  // Fit view on mount
  useEffect(() => {
    setTimeout(() => reactFlow.fitView(FIT_VIEW), 100);
  }, []);

  // Refit when focus mode changes
  useEffect(() => {
    setTimeout(() => reactFlow.fitView(FIT_VIEW), 350);
  }, [focusSubtreeRoot]);

  // Phase 7: Arrow key navigation
  const navigateToNode = useCallback((nodeId: string) => {
    setSelectedNodeId(nodeId);
    const node = nodes.find((n) => n.id === nodeId);
    if (node) {
      reactFlow.setCenter(node.position.x + 80, node.position.y + 20, { zoom: reactFlow.getZoom(), duration: 200 });
    }
  }, [nodes, reactFlow]);

  // Create block and auto-enter edit mode on the new node. The new (empty)
  // block stays visible while it is being edited; see editEnd.
  // Nodes added in the map and not saved yet: their first save is one 'create'
  // undo step (an abandoned empty node leaves none).
  const createdHereRef = useRef(new Set<string>());
  const createAndEdit = useCallback((parentId?: string) => {
    api.createBlock(pageId, "", parentId).then((newBlock) => {
      createdHereRef.current.add(newBlock.id);
      setAutoEditNodeId(newBlock.id);
      onRefreshPage();
    }).catch((e) => showToast(`Couldn't add a node: ${e}`));
  }, [pageId, onRefreshPage]);

  // First node of an empty map: reuse a lone empty top-level block (a fresh
  // page has one) rather than piling up invisible empty blocks.
  const addFirstNode = useCallback(() => {
    const reusable = blocks.find((b) => !b.parent_id && b.content.trim() === "" && !blocks.some((c) => c.parent_id === b.id));
    if (reusable) setAutoEditNodeId(reusable.id);
    else createAndEdit(undefined);
  }, [blocks, createAndEdit]);

  // After an auto-edited (new) node is saved, keep it pinned until the refreshed
  // blocks carry its content, so it doesn't blink out while it is still empty.
  const pendingAutoEditDone = useRef<string | null>(null);
  useEffect(() => {
    const id = pendingAutoEditDone.current;
    if (!id) return;
    const b = blocks.find((x) => x.id === id);
    if (!b || b.content.trim() !== "") {
      pendingAutoEditDone.current = null;
      setAutoEditNodeId((cur) => (cur === id ? null : cur));
    }
  }, [blocks]);

  handlersRef.current = {
    save: (blockId, text) => {
      const oldContent = blocks.find((b) => b.id === blockId)?.content ?? "";
      const created = createdHereRef.current.delete(blockId);
      api.updateBlock(blockId, text)
        .then(() => {
          undoStack.push(created
            ? { type: "create", blockId, pageId, newContent: text, origin: "mindmap", timestamp: Date.now() }
            : { type: "update", blockId, pageId, oldContent, newContent: text, origin: "mindmap", timestamp: Date.now() });
        })
        .then(onRefreshPage)
        .catch((e) => showToast(`Couldn't save: ${e}`));
    },
    editEnd: (blockId, text) => {
      if (blockId !== autoEditNodeId) return;
      if (text.trim() === "") {
        // A new node left empty is abandoned: remove its block.
        setAutoEditNodeId(null);
        const b = blocks.find((x) => x.id === blockId);
        createdHereRef.current.delete(blockId);
        if (b && b.content.trim() === "" && !blocks.some((c) => c.parent_id === blockId)) {
          api.deleteBlock(blockId).then(onRefreshPage).catch(() => {});
        }
      } else {
        pendingAutoEditDone.current = blockId;
        setTimeout(() => setAutoEditNodeId((cur) => (cur === blockId ? null : cur)), 3000);
      }
    },
    toggle: toggleCollapse,
  };

  // Delete a node and its branch, with an Undo toast that restores the whole
  // subtree under its original ids (like Kanban cards and the outline).
  const deleteNode = useCallback(async (blockId: string) => {
    const block = blocks.find((b) => b.id === blockId);
    if (!block) return;
    const snapshot = await api.snapshotSubtrees([blockId], blocks).catch(() => null);
    const label = extractLabel(block.content, 40);
    const descendants = snapshot ? snapshot.length - 1 : 0;
    try {
      await api.deleteBlock(blockId);
    } catch (e) {
      showToast(`Couldn't delete: ${e}`);
      return;
    }
    setSelectedNodeId(null);
    onRefreshPage();
    const msg = descendants > 0
      ? `Deleted "${label}" and ${descendants} child node${descendants === 1 ? "" : "s"}`
      : `Deleted "${label}"`;
    if (snapshot) {
      const entry = { type: "delete" as const, blockId, pageId, restore: snapshot, origin: "mindmap" as const, timestamp: Date.now() };
      undoStack.push(entry);
      showUndoToast(msg, () => {
        if (undoStack.peekUndo() !== entry) { showToast("That delete can't be undone from here any more — use Ctrl+Z"); return; }
        executeUndo().then(onRefreshPage).catch((e) => showToast(`Couldn't undo: ${e}`));
      }, 8000);
    } else {
      showToast(msg);
    }
  }, [blocks, pageId, onRefreshPage]);

  const hasBlockNodes = layoutNodes.length > 1;

  // M key hold: show minimap while held
  useEffect(() => {
    const down = (e: KeyboardEvent) => {
      if (e.key === "m" && !e.ctrlKey && !e.metaKey && document.activeElement?.tagName !== "INPUT") {
        setShowMinimap(true);
      }
    };
    const up = (e: KeyboardEvent) => {
      if (e.key === "m") setShowMinimap(false);
    };
    window.addEventListener("keydown", down);
    window.addEventListener("keyup", up);
    return () => { window.removeEventListener("keydown", down); window.removeEventListener("keyup", up); };
  }, []);

  // Keyboard shortcuts
  useEffect(() => {
    const handler = (e: KeyboardEvent) => {
      // A dialog, menu or panel over the map gets the keys (and Esc).
      if (coveredAbove("canvas")) return;
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "f") {
        e.preventDefault();
        searchRef.current?.focus();
        searchRef.current?.select();
        return;
      }
      if (e.key === "Escape") {
        e.preventDefault();
        if (contextMenu) { setContextMenu(null); return; }
        if (focusSubtreeRoot) { setFocusSubtreeRoot(null); return; }
        onClose();
        return;
      }

      const typing = document.activeElement?.tagName === "INPUT" || document.activeElement?.tagName === "TEXTAREA";
      // Empty map, or the page (root) node selected: Tab / Enter adds a
      // top-level node — the only way to start a map from scratch.
      if ((e.key === "Tab" || (e.key === "Enter" && !e.shiftKey)) && !typing && !e.ctrlKey && !e.metaKey && !e.altKey
          && !focusSubtreeRoot && (selectedNodeId === ROOT_NODE_ID || (!selectedNodeId && !hasBlockNodes))) {
        e.preventDefault();
        if (hasBlockNodes) createAndEdit(undefined);
        else addFirstNode();
        return;
      }

      if (!selectedNodeId || typing) return;
      const nodeData = nodes.find((n) => n.id === selectedNodeId)?.data as unknown as MindMapNodeData | undefined;

      if (e.key === "ArrowRight" && selectedNodeId === ROOT_NODE_ID) {
        e.preventDefault();
        const first = layoutEdges.find((edge) => edge.source === ROOT_NODE_ID);
        if (first) navigateToNode(first.target);
        return;
      }

      // Arrow key navigation
      if (e.key === "ArrowRight" && nodeData?.blockId) {
        e.preventDefault();
        // Go to first child
        const child = blocks.find((b) => b.parent_id === nodeData.blockId);
        if (child && !collapsedIds.has(nodeData.blockId!)) navigateToNode(child.id);
        return;
      }
      if (e.key === "ArrowLeft") {
        e.preventDefault();
        if (nodeData?.blockId) {
          // Go to parent
          const block = blocks.find((b) => b.id === nodeData.blockId);
          if (block?.parent_id) navigateToNode(block.parent_id);
          else navigateToNode(ROOT_NODE_ID);
        }
        return;
      }
      if (e.key === "ArrowDown" && nodeData?.blockId) {
        e.preventDefault();
        // Next sibling
        const block = blocks.find((b) => b.id === nodeData.blockId);
        if (block) {
          const siblings = blocks
            .filter((b) => (b.parent_id ?? null) === (block.parent_id ?? null))
            .sort((a, b) => a.position - b.position);
          const idx = siblings.findIndex((s) => s.id === block.id);
          if (idx < siblings.length - 1) navigateToNode(siblings[idx + 1].id);
        }
        return;
      }
      if (e.key === "ArrowUp" && nodeData?.blockId) {
        e.preventDefault();
        // Previous sibling
        const block = blocks.find((b) => b.id === nodeData.blockId);
        if (block) {
          const siblings = blocks
            .filter((b) => (b.parent_id ?? null) === (block.parent_id ?? null))
            .sort((a, b) => a.position - b.position);
          const idx = siblings.findIndex((s) => s.id === block.id);
          if (idx > 0) navigateToNode(siblings[idx - 1].id);
        }
        return;
      }

      if (!nodeData?.blockId) return;

      if (e.key === "Tab") {
        e.preventDefault();
        createAndEdit(nodeData.blockId ?? undefined);
      }
      if (e.key === "Enter" && !e.shiftKey) {
        if (document.activeElement?.tagName === "INPUT") return;
        e.preventDefault();
        if (direction === "radial") {
          createAndEdit(nodeData.blockId ?? undefined);
        } else {
          const block = blocks.find((b) => b.id === nodeData.blockId);
          if (block) {
            createAndEdit(block.parent_id ?? undefined);
          }
        }
      }
      if (e.key === "Delete" || e.key === "Backspace") {
        if (typing) return;
        e.preventDefault();
        deleteNode(nodeData.blockId!);
      }
    };
    window.addEventListener("keydown", handler);
    return () => window.removeEventListener("keydown", handler);
  }, [selectedNodeId, nodes, blocks, pageId, onClose, onRefreshPage, collapsedIds, contextMenu, focusSubtreeRoot,
      navigateToNode, createAndEdit, addFirstNode, deleteNode, hasBlockNodes, layoutEdges, direction]);

  // Track selection
  const onSelectionChange = useCallback(({ nodes: selected }: { nodes: Node[] }) => {
    setSelectedNodeId(selected[0]?.id ?? null);
  }, []);

  // Ctrl+Z / Ctrl+Shift+Z / Ctrl+Y while the map is open undo and redo only
  // changes made in the map (moves, deletes, new nodes, renames) — never an
  // outline edit from before it was opened (lib/undoScope.ts).
  const refreshRef = useRef(onRefreshPage);
  refreshRef.current = onRefreshPage;
  useEffect(() => {
    setUndoScope("mindmap");
    const onKey = (e: KeyboardEvent) => {
      if (!(e.ctrlKey || e.metaKey) || e.altKey) return;
      const k = e.key.toLowerCase();
      const redo = (k === "z" && e.shiftKey) || (k === "y" && !e.shiftKey);
      if (!redo && !(k === "z" && !e.shiftKey)) return;
      const t = e.target as HTMLElement | null;
      if (t && (t.isContentEditable || t.tagName === "INPUT" || t.tagName === "TEXTAREA")) return; // the field's own undo
      if (coveredAbove("canvas")) return;
      e.preventDefault();
      const next = redo ? undoStack.peekRedo() : undoStack.peekUndo();
      if (next?.origin !== "mindmap") {
        showToast(redo ? "Nothing to redo in the mind map" : "Nothing to undo in the mind map");
        return;
      }
      (redo ? executeRedo() : executeUndo())
        .then(() => refreshRef.current())
        .catch((err) => { showToast(`Couldn't ${redo ? "redo" : "undo"}: ${err}`); refreshRef.current(); });
    };
    window.addEventListener("keydown", onKey);
    return () => { window.removeEventListener("keydown", onKey); setUndoScope(null); };
  }, []);

  // Drag to rearrange. The node under the POINTER is the drop target (outlined
  // while dragging); dropping on it makes the dragged node its last child, on the
  // page node: top level. Dropped anywhere else, the node snaps back and nothing
  // changes. Each move is one 'move' undo entry (Ctrl+Z, or the toast's Undo).
  const isDescendantOrSelf = useCallback((blockId: string, ofBlockId: string) => {
    const parentOf = new Map<string, string | null>();
    for (const b of blocks) parentOf.set(b.id, b.parent_id ?? null);
    for (let cur: string | null = blockId; cur; cur = parentOf.get(cur) ?? null) {
      if (cur === ofBlockId) return true;
    }
    return false;
  }, [blocks]);

  const dropTargetAt = useCallback((event: React.MouseEvent | MouseEvent | TouchEvent, dragged: Node): string | null => {
    const d = dragged.data as unknown as MindMapNodeData;
    if (!d.blockId || d.isRoot) return null;
    const pt = "touches" in event ? event.touches[0] ?? event.changedTouches[0] : event;
    if (!pt) return null;
    const p = reactFlow.screenToFlowPosition({ x: pt.clientX, y: pt.clientY });
    for (const node of nodes) {
      if (node.id === dragged.id) continue;
      const nd = node.data as unknown as MindMapNodeData;
      if (!nd.isRoot && !nd.blockId) continue;
      // Focus mode: the page node is titled after the focused block, but dropping
      // on it would send the node to the page's top level, out of view.
      if (nd.isRoot && focusSubtreeRoot) continue;
      if (nd.blockId && isDescendantOrSelf(nd.blockId, d.blockId)) continue; // never into its own branch
      const w = node.measured?.width ?? 150, h = node.measured?.height ?? 40;
      if (p.x >= node.position.x && p.x <= node.position.x + w && p.y >= node.position.y && p.y <= node.position.y + h) {
        return node.id;
      }
    }
    return null;
  }, [nodes, reactFlow, isDescendantOrSelf, focusSubtreeRoot]);

  // The dragged node's visible branch moves with it: where each node started,
  // relative to the dragged one (set on drag start, cleared on drop).
  const branchRef = useRef<{ id: string; x: number; y: number; offsets: Map<string, { x: number; y: number }> } | null>(null);
  const onNodeDragStart = useCallback((_event: React.MouseEvent | MouseEvent | TouchEvent, dragged: Node) => {
    const d = dragged.data as unknown as MindMapNodeData;
    branchRef.current = null;
    if (!d.blockId || d.isRoot) return;
    const offsets = new Map<string, { x: number; y: number }>();
    for (const n of nodes) {
      const nd = n.data as unknown as MindMapNodeData;
      if (n.id !== dragged.id && nd.blockId && isDescendantOrSelf(nd.blockId, d.blockId)) {
        offsets.set(n.id, { x: n.position.x - dragged.position.x, y: n.position.y - dragged.position.y });
      }
    }
    if (offsets.size) branchRef.current = { id: dragged.id, x: dragged.position.x, y: dragged.position.y, offsets };
  }, [nodes, isDescendantOrSelf]);

  const onNodeDrag = useCallback((event: React.MouseEvent | MouseEvent | TouchEvent, dragged: Node) => {
    const branch = branchRef.current;
    if (branch && branch.id === dragged.id) {
      setNodes((ns) => ns.map((n) => {
        const o = branch.offsets.get(n.id);
        return o ? { ...n, position: { x: dragged.position.x + o.x, y: dragged.position.y + o.y } } : n;
      }));
    }
    const target = dropTargetAt(event, dragged);
    if (target !== dropTargetRef.current) {
      dropTargetRef.current = target;
      setDropTargetId(target);
    }
  }, [dropTargetAt, setNodes]);

  const onNodeDragStop = useCallback(
    (_event: React.MouseEvent | MouseEvent | TouchEvent, draggedNode: Node) => {
      const targetId = dropTargetRef.current;
      dropTargetRef.current = null;
      branchRef.current = null;
      setDropTargetId(null);
      const d = draggedNode.data as unknown as MindMapNodeData;
      const target = targetId ? nodes.find((n) => n.id === targetId) : undefined;
      const dragged = d.blockId ? blocks.find((b) => b.id === d.blockId) : undefined;
      if (!target || !dragged) { onRefreshPage(); return; } // snap back
      const td = target.data as unknown as MindMapNodeData;
      // The page node stands for the top level (in focus mode: the focused block).
      const toParentId = td.blockId ?? null;
      const fromParentId = dragged.parent_id ?? null;
      if (toParentId === fromParentId) { onRefreshPage(); return; } // already its parent: snap back
      const siblings = blocks.filter((b) => (b.parent_id ?? null) === toParentId && b.id !== dragged.id);
      const toPosition = siblings.length ? Math.max(...siblings.map((b) => b.position)) + 1 : 0;
      const move = { id: dragged.id, fromParentId, fromPosition: dragged.position, toParentId, toPosition };
      const label = td.isRoot ? "the top level" : `“${extractLabel(blocks.find((b) => b.id === toParentId)?.content ?? "", 40)}”`;
      placeBlock(dragged.id, toParentId, toPosition)
        .then(() => {
          const entry = { type: "move" as const, blockId: dragged.id, pageId, moves: [move], origin: "mindmap" as const, timestamp: Date.now() };
          undoStack.push(entry);
          showUndoToast(`Moved to ${label}`, () => {
            if (undoStack.peekUndo() !== entry) { showToast("That move can't be undone from here any more — use Ctrl+Z"); return; }
            executeUndo().then(onRefreshPage).catch((e) => showToast(`Couldn't undo: ${e}`));
          });
        })
        .catch((e) => showToast(`Couldn't move it: ${e}`))
        .finally(onRefreshPage);
    },
    [nodes, blocks, pageId, onRefreshPage]
  );

  // Right-click context menu
  const onNodeContextMenu = useCallback(
    (event: React.MouseEvent, node: Node) => {
      event.preventDefault();
      const d = node.data as unknown as MindMapNodeData;
      if (!d.blockId) return;
      setContextMenu({ x: event.clientX, y: event.clientY, nodeId: node.id, blockId: d.blockId });
    },
    []
  );

  // Context menu actions
  const handleAddChild = useCallback(() => {
    if (!contextMenu) return;
    createAndEdit(contextMenu.blockId);
    setContextMenu(null);
  }, [contextMenu, createAndEdit]);

  const handleAddSibling = useCallback(() => {
    if (!contextMenu) return;
    if (direction === "radial") {
      createAndEdit(contextMenu.blockId);
    } else {
      const block = blocks.find((b) => b.id === contextMenu.blockId);
      createAndEdit(block?.parent_id ?? undefined);
    }
    setContextMenu(null);
  }, [contextMenu, blocks, createAndEdit, direction]);

  const handleDeleteNode = useCallback(() => {
    if (!contextMenu) return;
    deleteNode(contextMenu.blockId);
    setContextMenu(null);
  }, [contextMenu, deleteNode]);

  const handleCopyBranch = useCallback(() => {
    if (!contextMenu) return;
    const block = blocks.find((b) => b.id === contextMenu.blockId);
    if (!block) return;
    navigator.clipboard.writeText(blocksToOutline(blocks, pageTitle, block));
    setContextMenu(null);
  }, [contextMenu, blocks, pageTitle]);

  const handleFocusSubtree = useCallback(() => {
    if (!contextMenu) return;
    setFocusSubtreeRoot(contextMenu.blockId);
    setContextMenu(null);
  }, [contextMenu]);

  // Export: a standalone SVG rebuilt from the layout (labels included), see exportImage.ts.
  const overlayRef = useRef<HTMLDivElement>(null);

  // Refit when the window (the map's area) is resized — unless the user has
  // panned or zoomed by hand since the last fit.
  const userMovedRef = useRef(false);
  const fitAll = useCallback(() => { userMovedRef.current = false; reactFlow.fitView(FIT_VIEW); }, [reactFlow]);
  useEffect(() => {
    const el = overlayRef.current;
    if (!el) return;
    let t: ReturnType<typeof setTimeout> | undefined;
    const ro = new ResizeObserver(() => {
      if (userMovedRef.current) return;
      clearTimeout(t);
      t = setTimeout(() => reactFlow.fitView(FIT_VIEW), 120);
    });
    ro.observe(el);
    return () => { ro.disconnect(); clearTimeout(t); };
  }, [reactFlow]);

  // Bring a newly added node into view (it may land outside the viewport).
  useEffect(() => {
    if (!autoEditNodeId) return;
    const t = setTimeout(() => {
      const n = reactFlow.getNode(autoEditNodeId);
      const rect = overlayRef.current?.getBoundingClientRect();
      if (!n || !rect) return;
      const { x, y, zoom } = reactFlow.getViewport();
      const w = n.measured?.width ?? 180, h = n.measured?.height ?? 40;
      const sx = n.position.x * zoom + x, sy = n.position.y * zoom + y;
      if (sx < 0 || sy < 0 || sx + w * zoom > rect.width || sy + h * zoom > rect.height - 40) {
        reactFlow.setCenter(n.position.x + w / 2, n.position.y + h / 2, { zoom: Math.min(zoom, 1.25), duration: 200 });
      }
    }, 400);
    return () => clearTimeout(t);
  }, [autoEditNodeId, layoutNodes, reactFlow]);
  const renderSvg = useCallback(() => {
    if (!overlayRef.current) return null;
    const out = buildMindMapSvg(reactFlow.getNodes(), overlayRef.current);
    return out.svg ? out : null;
  }, [reactFlow]);

  const handleExportPng = useCallback(async () => {
    const out = renderSvg();
    if (!out) return;
    try {
      const png = await svgToPng(out.svg, out.width, out.height);
      await saveExport(exportName(pageTitle, "png"), png, "Mind map PNG");
    } catch (e) {
      showToast(`Export failed: ${e}`);
    }
  }, [pageTitle, renderSvg]);

  const handleExportSvg = useCallback(async () => {
    const out = renderSvg();
    if (!out) return;
    try {
      await saveExport(exportName(pageTitle, "svg"), new Blob([out.svg], { type: "image/svg+xml" }), "Mind map SVG");
    } catch (e) {
      showToast(`Export failed: ${e}`);
    }
  }, [pageTitle, renderSvg]);

  const handleExportMd = useCallback(async () => {
    const outline = `# ${pageTitle}\n\n${blocksToOutline(blocks, pageTitle)}`;
    try {
      await saveExport(exportName(pageTitle, "md"), new Blob([outline], { type: "text/markdown" }), "Markdown outline");
    } catch (e) {
      showToast(`Export failed: ${e}`);
    }
  }, [pageTitle, blocks]);

  const matchIds = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return null;
    const words = q.split(/\s+/);
    const ids = new Set<string>();
    for (const n of nodes) {
      const d = n.data as unknown as MindMapNodeData;
      const text = `${d.label} ${d.fullContent}`.toLowerCase();
      if (words.every((w) => text.includes(w))) ids.add(n.id);
    }
    return ids;
  }, [nodes, query]);
  const shownNodes = useMemo(() => {
    const shown = matchIds
      ? nodes.map((n) => ({ ...n, data: { ...n.data, match: matchIds.has(n.id) } }))
      : nodes;
    return dropTargetId
      ? shown.map((n) => (n.id === dropTargetId ? { ...n, className: `${n.className ?? ""} mm-drop-target`.trim() } : n))
      : shown;
  }, [nodes, matchIds, dropTargetId]);
  const matchOrder = useRef(0);
  /** Enter in the search box: centre the next match. */
  const nextMatch = useCallback(() => {
    if (!matchIds || matchIds.size === 0) return;
    const list = nodes.filter((n) => matchIds.has(n.id));
    const n = list[matchOrder.current++ % list.length];
    const w = n.measured?.width ?? 150, h = n.measured?.height ?? 40;
    userMovedRef.current = true;
    reactFlow.setCenter(n.position.x + w / 2, n.position.y + h / 2, { zoom: Math.max(reactFlow.getZoom(), 1), duration: 200 });
  }, [matchIds, nodes, reactFlow]);

  // Breadcrumb for focus mode
  const breadcrumbs = useMemo(() => {
    if (!focusSubtreeRoot) return [];
    const crumbs: Array<{ id: string; label: string }> = [];
    let cur = focusSubtreeRoot;
    while (cur) {
      const block = blocks.find((b) => b.id === cur);
      if (block) {
        crumbs.unshift({ id: block.id, label: extractLabel(block.content) });
        cur = block.parent_id ?? "";
      } else {
        break;
      }
    }
    return crumbs;
  }, [focusSubtreeRoot, blocks]);

  return (
    <div className="mindmap-overlay" ref={overlayRef} onClick={() => contextMenu && setContextMenu(null)}>
      <div className="mindmap-toolbar">
        {/* Breadcrumb in focus mode */}
        {focusSubtreeRoot && (
          <div className="mindmap-toolbar-group mindmap-breadcrumb">
            <span className="mindmap-breadcrumb-item" onClick={() => setFocusSubtreeRoot(null)}>
              {pageTitle}
            </span>
            {breadcrumbs.map((crumb) => (
              <span key={crumb.id}>
                <span className="mindmap-breadcrumb-sep"> › </span>
                <span
                  className="mindmap-breadcrumb-item"
                  onClick={() => setFocusSubtreeRoot(crumb.id === focusSubtreeRoot ? null : crumb.id)}
                >
                  {crumb.label}
                </span>
              </span>
            ))}
          </div>
        )}

        <div className="mindmap-toolbar-group mindmap-search">
          <Icon name="search" size={14} />
          <input
            ref={searchRef}
            type="search"
            className="mindmap-search-input"
            placeholder="Find in map… (Ctrl+F)"
            aria-label="Find in the mind map"
            value={query}
            onChange={(e) => { setQuery(e.target.value); matchOrder.current = 0; }}
            onKeyDown={(e) => {
              if (e.key === "Enter") { e.preventDefault(); nextMatch(); }
              if (e.key === "Escape") {
                e.preventDefault();
                e.stopPropagation(); // the map's own Escape (close) must not run too
                if (query) setQuery(""); else searchRef.current?.blur();
              }
            }}
          />
          {matchIds && <span className="mindmap-search-count" aria-live="polite">{matchIds.size} match{matchIds.size === 1 ? "" : "es"}</span>}
        </div>
        <label className="graph-toggle mindmap-open-as" title="Open this page as a mind map from now on (a view:: mindmap page property)">
          <input type="checkbox" checked={opensAsMap} onChange={(e) => toggleOpensAsMap(e.target.checked)} />
          Open as mind map
        </label>
        <div className="mindmap-toolbar-group">
          <button className="btn btn-sm" onClick={fitAll} title="Fit all nodes">
            Fit
          </button>
          <button className="btn btn-sm" onClick={() => reactFlow.zoomIn()} title="Zoom in">+</button>
          <button className="btn btn-sm" onClick={() => reactFlow.zoomOut()} title="Zoom out">−</button>
        </div>
        <div className="mindmap-toolbar-group" style={{ position: "relative" }}>
          <button
            className="btn btn-sm"
            onClick={() => { setShowLayoutMenu((v) => !v); setShowExportMenu(false); }}
          >
            Layout ▾
          </button>
          {showLayoutMenu && (
            <div className="mindmap-dropdown" onClick={() => setShowLayoutMenu(false)}>
              <button
                className={direction === "LR" ? "active" : ""}
                onClick={() => { setDirection("LR"); setTimeout(fitAll, 350); }}
              >
                ↔ Horizontal
              </button>
              <button
                className={direction === "TB" ? "active" : ""}
                onClick={() => { setDirection("TB"); setTimeout(fitAll, 350); }}
              >
                ↕ Vertical
              </button>
              <button
                className={direction === "radial" ? "active" : ""}
                onClick={() => { setDirection("radial"); setTimeout(fitAll, 350); }}
              >
                ◎ Radial
              </button>
            </div>
          )}
        </div>
        <div className="mindmap-toolbar-group" style={{ position: "relative" }}>
          <button
            className="btn btn-sm"
            onClick={() => { setShowExportMenu((v) => !v); setShowLayoutMenu(false); }}
          >
            Export ▾
          </button>
          {showExportMenu && (
            <div className="mindmap-dropdown" onClick={() => setShowExportMenu(false)}>
              <button onClick={handleExportPng}>PNG Image</button>
              <button onClick={handleExportSvg}>SVG Vector</button>
              <button onClick={handleExportMd}>Markdown (.md)</button>
            </div>
          )}
        </div>
      </div>

      <ReactFlow
        nodes={shownNodes}
        edges={edges}
        onNodesChange={onNodesChange}
        onEdgesChange={onEdgesChange}
        onSelectionChange={onSelectionChange}
        onNodeDragStart={onNodeDragStart}
        onNodeDrag={onNodeDrag}
        onNodeDragStop={onNodeDragStop}
        nodeDragThreshold={6}
        onNodeContextMenu={onNodeContextMenu}
        onPaneClick={() => { setContextMenu(null); setSelectedNodeId(null); setShowLayoutMenu(false); setShowExportMenu(false); }}
        onViewportChange={onViewportChange}
        onMoveStart={(e) => { if (e) userMovedRef.current = true; }}
        nodeTypes={nodeTypes}
        fitView
        fitViewOptions={FIT_VIEW}
        minZoom={0.1}
        maxZoom={3}
        nodesDraggable
        defaultEdgeOptions={{ type: "smoothstep", animated: false }}
        proOptions={{ hideAttribution: true }}
      >
        <Background gap={20} color="rgba(255,255,255,0.03)" />
        {showMinimap && (
          <MiniMap
            nodeColor={(node) => {
              const d = node.data as unknown as MindMapNodeData;
              if (d.isRoot) return "#89b4fa";
              if (d.todoState === "done") return "#a6e3a1";
              // Same palette as the pills and the kanban: TODO blue, DOING yellow.
              if (d.todoState === "todo") return "#89b4fa";
              if (d.todoState === "doing") return "#f9e2af";
              return "#585b70";
            }}
            maskColor="rgba(0,0,0,0.2)"
            className="mm-minimap-fade"
            zoomable
            pannable
          />
        )}
      </ReactFlow>

      {/* Empty map: the page node has nothing to hang off it yet. */}
      {!hasBlockNodes && !focusSubtreeRoot && autoEditNodeId === null && (
        <div
          className="mm-empty-hint"
          role="note"
          style={{
            position: "absolute", left: "50%", bottom: "18%", transform: "translateX(-50%)",
            display: "flex", flexDirection: "column", alignItems: "center", gap: 8,
            color: "var(--text-secondary)", fontSize: 13, textAlign: "center", zIndex: 5,
          }}
        >
          <span>This page has no content yet.</span>
          <button className="btn btn-sm btn-primary" onClick={(e) => { e.stopPropagation(); addFirstNode(); }}>
            + Add first node
          </button>
          <span style={{ fontSize: 12, color: "var(--text-muted)" }}>
            or select the page node and press Tab
          </span>
        </div>
      )}

      {/* Bottom-right hover zone to trigger minimap */}
      <div
        className={showMinimap ? "mm-minimap-hover-area" : "mm-minimap-trigger"}
        ref={minimapHoverRef}
        onMouseEnter={() => setShowMinimap(true)}
        onMouseLeave={() => setShowMinimap(false)}
      />

      {/* Context menu */}
      {contextMenu && (
        <div
          className="mindmap-context-menu"
          style={{ left: contextMenu.x, top: contextMenu.y }}
          onClick={(e) => e.stopPropagation()}
        >
          <button onClick={handleAddChild}>Add child</button>
          <button onClick={handleAddSibling}>{direction === "radial" ? "Add outward" : "Add sibling"}</button>
          <button onClick={handleFocusSubtree}>Focus subtree</button>
          <button onClick={handleCopyBranch}>Copy branch</button>
          <div className="mindmap-context-sep" />
          <button onClick={handleDeleteNode} className="danger">Delete</button>
        </div>
      )}
    </div>
  );
}

export default function MindMapView(props: Props) {
  return (
    <ReactFlowProvider>
      <MindMapInner {...props} />
    </ReactFlowProvider>
  );
}
