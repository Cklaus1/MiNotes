import { useEffect, useRef } from "react";
import { getCachedWhiteboard, loadWhiteboard, type StoredWhiteboard } from "../lib/whiteboardUtils";
import { isRemoteSrc } from "../lib/remoteImages";

const THUMB_W = 80;
const THUMB_H = 52;

interface Props {
  whiteboardId: string;
}

function drawPlaceholder(ctx: CanvasRenderingContext2D) {
  // The "draw" icon of the app's set (lib/icons.ts), centred.
  ctx.save();
  ctx.strokeStyle = "#9ca0b0";
  ctx.lineWidth = 1.75;
  ctx.lineCap = "round";
  ctx.lineJoin = "round";
  ctx.translate(THUMB_W / 2 - 12, THUMB_H / 2 - 12);
  ctx.stroke(new Path2D("M12 20h9"));
  ctx.stroke(new Path2D("M16.5 3.5a2.12 2.12 0 0 1 3 3L7 19l-4 1 1-4Z"));
  ctx.restore();
}

// Decoded board images, shared by every thumbnail (keyed by the data URL).
const decoded = new Map<string, HTMLImageElement>();
const MAX_DECODED = 60;

/** The decoded image for `src`, or null while it loads (`onReady` runs once it has). */
function thumbImage(src: string | undefined, onReady: () => void): HTMLImageElement | null {
  if (!src || !src.startsWith("data:image/") || isRemoteSrc(src)) return null;
  const hit = decoded.get(src);
  if (hit) return hit.complete && hit.naturalWidth > 0 ? hit : null;
  const el = new Image();
  el.onload = onReady;
  el.onerror = () => decoded.delete(src);
  el.src = src;
  decoded.set(src, el);
  if (decoded.size > MAX_DECODED) decoded.delete(decoded.keys().next().value as string);
  return null;
}

/** Render a thumbnail from already-parsed whiteboard data (null = never saved). */
function renderThumbnail(canvas: HTMLCanvasElement, data: StoredWhiteboard | null) {
  const ctx = canvas.getContext("2d");
  if (!ctx) return;

  ctx.fillStyle = data?.canvasBg === "dark" ? "#1e1e2e" : "#eff1f5";
  ctx.fillRect(0, 0, THUMB_W, THUMB_H);

  if (!data) {
    drawPlaceholder(ctx);
    return;
  }

  try {
    const lines = data.lines || [];
    const notes = data.notes || [];

    const arrows = data.arrows || [];
    const boxes = data.boxes || [];
    const texts = data.texts || [];
    const images = data.images || [];

    if (lines.length === 0 && notes.length === 0 && arrows.length === 0 && boxes.length === 0 && texts.length === 0 && images.length === 0) {
      drawPlaceholder(ctx);
      return;
    }

    // Find bounding box of all elements
    let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
    for (const line of lines) {
      for (const pt of line.points) {
        minX = Math.min(minX, pt.x); minY = Math.min(minY, pt.y);
        maxX = Math.max(maxX, pt.x); maxY = Math.max(maxY, pt.y);
      }
    }
    for (const note of notes) {
      minX = Math.min(minX, note.x); minY = Math.min(minY, note.y);
      maxX = Math.max(maxX, note.x + (note.width || 150)); maxY = Math.max(maxY, note.y + (note.height || 100));
    }
    for (const a of arrows) {
      minX = Math.min(minX, a.x1, a.x2); minY = Math.min(minY, a.y1, a.y2);
      maxX = Math.max(maxX, a.x1, a.x2); maxY = Math.max(maxY, a.y1, a.y2);
    }
    for (const b of boxes) {
      minX = Math.min(minX, b.x); minY = Math.min(minY, b.y);
      maxX = Math.max(maxX, b.x + b.width); maxY = Math.max(maxY, b.y + b.height);
    }
    for (const t of texts) {
      if (!t.text) continue;
      minX = Math.min(minX, t.x); minY = Math.min(minY, t.y);
      maxX = Math.max(maxX, t.x + 150); maxY = Math.max(maxY, t.y + 30);
    }
    for (const img of images) {
      minX = Math.min(minX, img.x); minY = Math.min(minY, img.y);
      maxX = Math.max(maxX, img.x + img.width); maxY = Math.max(maxY, img.y + img.height);
    }

    // Scale to fit
    const pad = 4;
    const contentW = maxX - minX || 1;
    const contentH = maxY - minY || 1;
    const scale = Math.min((THUMB_W - pad * 2) / contentW, (THUMB_H - pad * 2) / contentH);
    const offsetX = pad + ((THUMB_W - pad * 2) - contentW * scale) / 2;
    const offsetY = pad + ((THUMB_H - pad * 2) - contentH * scale) / 2;

    const tx = (x: number) => (x - minX) * scale + offsetX;
    const ty = (y: number) => (y - minY) * scale + offsetY;

    // Draw lines
    for (const line of lines) {
      if (line.points.length < 2) continue;
      ctx.strokeStyle = line.color || "#89b4fa";
      ctx.lineWidth = Math.max(1, (line.width || 2) * scale * 0.5);
      ctx.lineCap = "round";
      ctx.lineJoin = "round";
      ctx.beginPath();
      ctx.moveTo(tx(line.points[0].x), ty(line.points[0].y));
      for (let i = 1; i < line.points.length; i++) {
        ctx.lineTo(tx(line.points[i].x), ty(line.points[i].y));
      }
      ctx.stroke();
    }

    // Draw notes as small rectangles
    for (const note of notes) {
      ctx.fillStyle = note.color || "#f9e2af";
      ctx.globalAlpha = 0.7;
      ctx.fillRect(
        tx(note.x),
        ty(note.y),
        (note.width || 150) * scale,
        (note.height || 100) * scale
      );
      ctx.globalAlpha = 1;
    }

    // Draw arrows
    for (const a of arrows) {
      ctx.strokeStyle = a.color || "#f38ba8";
      ctx.lineWidth = Math.max(1, (typeof a.width === "number" ? a.width : 2) * scale * 0.5);
      ctx.beginPath();
      ctx.moveTo(tx(a.x1), ty(a.y1));
      ctx.lineTo(tx(a.x2), ty(a.y2));
      ctx.stroke();
    }

    // Draw boxes
    for (const b of boxes) {
      ctx.strokeStyle = b.color || "#a6e3a1";
      ctx.lineWidth = Math.max(1, scale);
      ctx.strokeRect(tx(b.x), ty(b.y), b.width * scale, b.height * scale);
    }

    // Draw texts as small dots/marks
    for (const t of texts) {
      if (!t.text) continue;
      ctx.fillStyle = t.color || "#cdd6f4";
      ctx.globalAlpha = 0.6;
      ctx.fillRect(tx(t.x), ty(t.y), Math.min(40, 150 * scale), Math.min(6, 20 * scale));
      ctx.globalAlpha = 1;
    }

    // Draw images: the picture itself once decoded (embedded data: URLs only —
    // a web address is never loaded); until then an outlined placeholder.
    let drawn = 0;
    for (const img of images) {
      const ix = tx(img.x), iy = ty(img.y);
      const iw = img.width * scale, ih = img.height * scale;
      const el = thumbImage(img.dataUrl, () => renderThumbnail(canvas, data));
      if (el) {
        ctx.drawImage(el, ix, iy, iw, ih);
        drawn++;
        canvas.dataset.imagesDrawn = String(drawn);
        continue;
      }
      ctx.strokeStyle = "#7287a8";
      ctx.lineWidth = 1;
      ctx.strokeRect(ix, iy, iw, ih);
      // Cross lines to indicate "image here"
      ctx.beginPath();
      ctx.moveTo(ix, iy); ctx.lineTo(ix + iw, iy + ih);
      ctx.moveTo(ix + iw, iy); ctx.lineTo(ix, iy + ih);
      ctx.strokeStyle = "rgba(114, 135, 168, 0.4)";
      ctx.stroke();
    }
  } catch {
    drawPlaceholder(ctx);
  }
}

export default function WhiteboardThumbnail({ whiteboardId }: Props) {
  const canvasRef = useRef<HTMLCanvasElement>(null);

  // Render from the in-memory cache immediately, then from the DB (parsed once,
  // shared with the editor via whiteboardUtils' cache).
  useEffect(() => {
    let cancelled = false;
    const draw = (d: StoredWhiteboard | null) => {
      if (!cancelled && canvasRef.current) renderThumbnail(canvasRef.current, d);
    };
    draw(getCachedWhiteboard(whiteboardId) ?? null);
    loadWhiteboard(whiteboardId).then(draw).catch(() => { /* keep placeholder */ });
    return () => { cancelled = true; };
  }, [whiteboardId]);

  // Re-render when the editor saves this board (data is already in the cache).
  useEffect(() => {
    const handler = (e: Event) => {
      if ((e as CustomEvent).detail === whiteboardId && canvasRef.current) {
        renderThumbnail(canvasRef.current, getCachedWhiteboard(whiteboardId) ?? null);
      }
    };
    window.addEventListener("whiteboard-saved", handler);
    return () => window.removeEventListener("whiteboard-saved", handler);
  }, [whiteboardId]);

  return (
    <canvas
      ref={canvasRef}
      width={THUMB_W}
      height={THUMB_H}
      className="whiteboard-thumbnail"
    />
  );
}
