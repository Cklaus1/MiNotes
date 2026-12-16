import { useRef, useState } from "react";

interface Props {
  label: string;
  initialDataUrl?: string;
  onSave: (dataUrl: string) => void;
}

/** Smooth touch/mouse ink canvas for drawing reusable signatures or initials. */
export default function PdfSignPad({ label, initialDataUrl, onSave }: Props) {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const drawingRef = useRef(false);
  const [hasInk, setHasInk] = useState(false);

  const getPoint = (e: React.PointerEvent<HTMLCanvasElement>) => {
    const cv = canvasRef.current!;
    const rect = cv.getBoundingClientRect();
    return {
      x: ((e.clientX - rect.left) * cv.width) / rect.width,
      y: ((e.clientY - rect.top) * cv.height) / rect.height,
    };
  };

  const handleDown = (e: React.PointerEvent<HTMLCanvasElement>) => {
    const cv = canvasRef.current;
    if (!cv) return;
    cv.setPointerCapture(e.pointerId);
    const ctx = cv.getContext("2d");
    if (!ctx) return;
    drawingRef.current = true;
    const p = getPoint(e);
    ctx.strokeStyle = "#0f172a";
    ctx.lineWidth = 2.6;
    ctx.lineCap = "round";
    ctx.lineJoin = "round";
    ctx.beginPath();
    ctx.moveTo(p.x, p.y);
    setHasInk(true);
  };

  const handleMove = (e: React.PointerEvent<HTMLCanvasElement>) => {
    if (!drawingRef.current || !canvasRef.current) return;
    const ctx = canvasRef.current.getContext("2d");
    if (!ctx) return;
    const p = getPoint(e);
    ctx.lineTo(p.x, p.y);
    ctx.stroke();
  };

  const handleUp = () => {
    drawingRef.current = false;
  };

  const handleClear = () => {
    const cv = canvasRef.current;
    if (!cv) return;
    cv.getContext("2d")?.clearRect(0, 0, cv.width, cv.height);
    setHasInk(false);
  };

  const handleSave = () => {
    const cv = canvasRef.current;
    if (!cv || !hasInk) return;
    onSave(cv.toDataURL("image/png"));
  };

  return (
    <div className="pdf-sign-pad" data-testid="pdf-sign-pad">
      <div className="pdf-sign-pad-head">
        <span>{label}</span>
        {initialDataUrl && <img className="pdf-sign-preview-mini" src={initialDataUrl} alt={label} />}
      </div>
      <canvas
        ref={canvasRef}
        width={300}
        height={96}
        className="pdf-sign-canvas"
        onPointerDown={handleDown}
        onPointerMove={handleMove}
        onPointerUp={handleUp}
        onPointerLeave={handleUp}
      />
      <div className="pdf-sign-pad-actions">
        <button type="button" className="btn btn-sm" onClick={handleClear}>
          Clear
        </button>
        <button type="button" className="btn btn-sm btn-primary" disabled={!hasInk} onClick={handleSave}>
          Save {label}
        </button>
      </div>
    </div>
  );
}
