import { useEffect, useRef, useState } from "react";
import ImportDialog from "./ImportDialog";
import * as api from "../lib/api";
import { attachmentMarkdown, type Attachment } from "../lib/attachments";
import { errorMessage } from "../lib/errors";
import { useCapabilities } from "../lib/notebooks";
import { OPEN_IMPORT, openImport, setNextImportPick } from "../lib/importPicks";
import { registerTestApi } from "../lib/testApi";
import { showToast } from "../lib/toast";

interface Props {
  onOpenPage: (titleOrId: string) => unknown;
  onRefresh: () => unknown;
}

/**
 * Mount point for Import and attachments: the Import dialog (opened with the
 * `minotes:open-import` event — notebook menu, empty state, Ctrl+Shift+I), and
 * files dropped from the OS onto a block in the desktop app, which are stored
 * as attachments and appended to that block.
 */
export default function ImportMount({ onOpenPage, onRefresh }: Props) {
  const [open, setOpen] = useState<{ kind?: api.ImportSourceKind } | null>(null);

  useEffect(() => {
    const onOpen = (e: Event) => setOpen({ kind: (e as CustomEvent<api.ImportSourceKind | undefined>).detail });
    const onKey = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.shiftKey && !e.altKey && (e.key === "I" || e.key === "i")) {
        e.preventDefault();
        setOpen({});
      }
    };
    window.addEventListener(OPEN_IMPORT, onOpen);
    window.addEventListener("keydown", onKey);
    registerTestApi({
      openImport: (kind?: api.ImportSourceKind) => openImport(kind),
      setNextImportPick: (paths: string[] | string | null) => setNextImportPick(paths),
    } as any);
    return () => {
      window.removeEventListener(OPEN_IMPORT, onOpen);
      window.removeEventListener("keydown", onKey);
    };
  }, []);

  // Appends stored attachments to a block (both drop paths below).
  const attachToBlock = async (blockId: string, stored: Attachment[]) => {
    if (!stored.length) return;
    const b = await api.getBlock(blockId);
    if (!b) return;
    const refs = stored.map(attachmentMarkdown).join("\n");
    await api.updateBlock(blockId, b.content.trim() ? `${b.content}\n${refs}` : refs);
    await onRefresh();
    showToast(`Attached ${stored.length} file${stored.length === 1 ? "" : "s"}`);
  };
  const attachRef = useRef(attachToBlock);
  attachRef.current = attachToBlock;

  // Where the OS drop arrives as HTML5 `File`s (Windows, where Tauri's native
  // drop handler is off so blocks can be dragged; browser mode): files dropped
  // on a block become attachments in it, and a file dropped anywhere else is
  // refused — it must never navigate the window away from the app. Block drags
  // carry no "Files", and the whiteboard handles its own drops.
  const caps = useCapabilities();
  const html5Drop = !api.isTauri || !caps.native_file_drop;
  useEffect(() => {
    if (!html5Drop) return;
    const hasFiles = (e: DragEvent) => !!e.dataTransfer && [...e.dataTransfer.types].includes("Files");
    const onOver = (e: DragEvent) => {
      if (!hasFiles(e)) return;
      e.preventDefault();
      const onBlock = !!(e.target as HTMLElement | null)?.closest?.("[data-block-id]");
      if (e.dataTransfer && !e.defaultPrevented) e.dataTransfer.dropEffect = onBlock ? "copy" : "none";
    };
    const onDrop = (e: DragEvent) => {
      if (!hasFiles(e)) return;
      const alreadyTaken = e.defaultPrevented;
      e.preventDefault();
      const target = e.target as HTMLElement | null;
      if (alreadyTaken || target?.closest?.(".canvas-layer")) return;
      const blockId = target?.closest?.("[data-block-id]")?.getAttribute("data-block-id");
      const files = [...(e.dataTransfer?.files ?? [])];
      if (!blockId || !files.length) return;
      (async () => {
        try {
          const stored: Attachment[] = [];
          for (const f of files) {
            stored.push(await api.storeAttachment(f.name, f.type || "application/octet-stream", new Uint8Array(await f.arrayBuffer())));
          }
          await attachRef.current(blockId, stored);
        } catch (err) {
          showToast(`Couldn't attach the dropped file: ${errorMessage(err)}`);
        }
      })();
    };
    window.addEventListener("dragover", onOver);
    window.addEventListener("drop", onDrop);
    return () => {
      window.removeEventListener("dragover", onOver);
      window.removeEventListener("drop", onDrop);
    };
  }, [html5Drop]);

  // Desktop (Linux, macOS): files dropped on a block become attachments in it.
  useEffect(() => {
    if (!api.isTauri || !caps.native_file_drop) return;
    let unlisten: (() => void) | null = null;
    let dead = false;
    import("@tauri-apps/api/webview").then(({ getCurrentWebview }) =>
      getCurrentWebview().onDragDropEvent(async (ev) => {
        if (ev.payload.type !== "drop") return;
        const ratio = window.devicePixelRatio || 1;
        const { x, y } = ev.payload.position;
        const el = document.elementFromPoint(x / ratio, y / ratio) as HTMLElement | null;
        const blockEl = el?.closest("[data-block-id]") as HTMLElement | null;
        const blockId = blockEl?.getAttribute("data-block-id");
        if (!blockId) return;
        try {
          await attachRef.current(blockId, await api.storeDroppedFiles());
        } catch (e) {
          showToast(`Couldn't attach the dropped file: ${e}`);
        }
      }),
    ).then((u) => { if (dead) u(); else unlisten = u; }).catch(() => {});
    return () => { dead = true; unlisten?.(); };
  }, [caps.native_file_drop]);

  if (!open) return null;
  return <ImportDialog initialKind={open.kind} onClose={() => setOpen(null)} onOpenPage={onOpenPage} onRefresh={onRefresh} />;
}
