import { useState, useRef } from "react";
import * as api from "../lib/api";
import { attachmentMarkdown, displaySrc, storeFile } from "../lib/attachments";
import {
  ID_CARD_TYPES,
  type IdCardType,
  type PersonalIdCard,
  computeExpiryReminderDates,
  computeExpiryStatus,
  encodeCode39Bars,
  loadLocalIdCards,
  maskSensitiveValue,
  parseMrzTd3,
  saveLocalIdCards,
} from "../lib/idVault";
import { useEscapeToClose } from "../lib/escapeStack";
import { showToast } from "../lib/toast";
import { errorMessage } from "../lib/errors";
import Icon from "./Icon";

interface Props {
  onClose: () => void;
  onChanged?: () => void;
}

const TYPE_LABELS: Record<IdCardType, string> = {
  drivers_license: "Driver License",
  passport: "Passport",
  health_insurance: "Health Insurance",
  auto_insurance: "Auto Insurance",
  membership: "Membership / Barcode",
  custom: "Custom Card",
};

export default function PersonalIdVault({ onClose, onChanged }: Props) {
  const [cards, setCards] = useState<PersonalIdCard[]>(() => loadLocalIdCards());
  const [revealIds, setRevealIds] = useState(false);
  const [barcodeModal, setBarcodeModal] = useState<{ label: string; value: string } | null>(null);

  // Add card form
  const [cardType, setCardType] = useState<IdCardType>("drivers_license");
  const [label, setLabel] = useState("");
  const [fullName, setFullName] = useState("");
  const [idNumber, setIdNumber] = useState("");
  const [groupNumber, setGroupNumber] = useState("");
  const [issuer, setIssuer] = useState("");
  const [expiryDate, setExpiryDate] = useState("");
  const [barcodeValue, setBarcodeValue] = useState("");
  const [mrz1, setMrz1] = useState("");
  const [mrz2, setMrz2] = useState("");
  const [frontSrc, setFrontSrc] = useState("");
  const [backSrc, setBackSrc] = useState("");
  const frontRef = useRef<HTMLInputElement>(null);
  const backRef = useRef<HTMLInputElement>(null);

  useEscapeToClose(true, () => {
    if (barcodeModal) setBarcodeModal(null);
    else onClose();
  }, "canvas");

  const persist = (next: PersonalIdCard[]) => {
    setCards(next);
    saveLocalIdCards(next);
  };

  const handleParseMrz = () => {
    const parsed = parseMrzTd3(mrz1, mrz2);
    if (!parsed) {
      showToast("Paste two 44-character ICAO passport MRZ lines first.");
      return;
    }
    setCardType("passport");
    if (!label.trim()) setLabel(`${parsed.issuingState || "Passport"} Passport`);
    setFullName(parsed.fullName);
    setIdNumber(parsed.documentNumber);
    setIssuer(parsed.issuingState);
    if (parsed.expiryDate) setExpiryDate(parsed.expiryDate);
    if (!barcodeValue) setBarcodeValue(parsed.documentNumber);
    showToast(`Parsed passport MRZ for ${parsed.fullName}`);
  };

  const handlePhotoSide = async (
    e: React.ChangeEvent<HTMLInputElement>,
    side: "front" | "back",
  ) => {
    const f = e.target.files?.[0];
    e.target.value = "";
    if (!f) return;
    try {
      const att = await storeFile(f);
      const md = attachmentMarkdown(att);
      const m = /\(([^)]+)\)/.exec(md);
      const src = m ? m[1] : "";
      if (side === "front") setFrontSrc(src);
      else setBackSrc(src);
      showToast(`Attached ${side} card scan`);
    } catch (err) {
      showToast(`Could not store scan: ${errorMessage(err)}`);
    }
  };

  const handleSaveCard = async () => {
    const cleanLabel = label.trim() || TYPE_LABELS[cardType];
    const fields: Record<string, string> = {};
    if (fullName.trim()) fields.full_name = fullName.trim();
    if (idNumber.trim()) fields.id_number = idNumber.trim();
    if (groupNumber.trim()) fields.group_number = groupNumber.trim();
    if (issuer.trim()) fields.issuer = issuer.trim();

    const newCard: PersonalIdCard = {
      id: `idcard_${Date.now()}`,
      cardType,
      label: cleanLabel,
      fields,
      frontImageSrc: frontSrc || undefined,
      backImageSrc: backSrc || undefined,
      expiryDate: expiryDate || undefined,
      barcodeValue: (barcodeValue.trim() || idNumber.trim()) || undefined,
      updatedAt: new Date().toISOString(),
    };
    persist([newCard, ...cards]);

    // Optionally schedule 90d & 30d MiNotes expiry reminder note automatically
    if (expiryDate) {
      const rems = computeExpiryReminderDates(expiryDate);
      if (rems) {
        try {
          const remPage = await api.createPage(`Expiry Reminder — ${cleanLabel} (${expiryDate})`);
          await api.createBlock(remPage.id, `- [ ] Renew ${cleanLabel} before ${expiryDate} #personal #id-vault`);
          await api.setProperty(remPage.id, "page", "reminder_at", rems.day30, "text");
          onChanged?.();
        } catch { /* ignore duplicate title */ }
      }
    }

    setLabel("");
    setFullName("");
    setIdNumber("");
    setGroupNumber("");
    setIssuer("");
    setExpiryDate("");
    setBarcodeValue("");
    setMrz1("");
    setMrz2("");
    setFrontSrc("");
    setBackSrc("");
    showToast(`Saved “${cleanLabel}” to Personal ID Vault`);
  };

  const handleCopy = async (val: string, fieldName: string) => {
    try {
      await navigator.clipboard?.writeText(val);
      showToast(`Copied ${fieldName}`);
    } catch {
      showToast("Clipboard unavailable");
    }
  };

  const handleDelete = (id: string) => {
    persist(cards.filter((c) => c.id !== id));
    showToast("Removed card from ID Vault");
  };

  return (
    <div className="id-vault-view" data-testid="personal-id-vault" role="region" aria-label="Personal ID Vault">
      <div className="id-vault-header">
        <div className="id-vault-title-row">
          <Icon name="lock" size={18} />
          <h2>Personal ID Vault</h2>
        </div>
        <div className="id-vault-head-actions">
          <button
            type="button"
            className="btn btn-sm"
            onClick={() => setRevealIds((v) => !v)}
            data-testid="id-vault-reveal-btn"
          >
            <Icon name={revealIds ? "lock" : "unlock"} size={14} /> {revealIds ? "Mask IDs" : "Reveal IDs"}
          </button>
          <button type="button" className="btn btn-sm" onClick={onClose} aria-label="Close Personal ID Vault">
            <Icon name="x" size={14} />
          </button>
        </div>
      </div>

      <div className="id-vault-notice">
        <Icon name="info" size={14} />
        <span>
          Private local reference vault (use notebook encryption &amp; LockGate for encryption at rest). For TSA/government-verified mobile IDs (ISO 18013-5 mDL), use Google Wallet or Apple Wallet.
        </span>
      </div>

      <div className="id-vault-form">
        <div className="id-vault-form-row">
          <select
            value={cardType}
            onChange={(e) => setCardType(e.target.value as IdCardType)}
            aria-label="ID card type"
          >
            {ID_CARD_TYPES.map((t) => (
              <option key={t} value={t}>{TYPE_LABELS[t]}</option>
            ))}
          </select>
          <input type="text" placeholder="Card label (e.g. Health Insurance)" value={label} onChange={(e) => setLabel(e.target.value)} />
          <input type="date" value={expiryDate} onChange={(e) => setExpiryDate(e.target.value)} title="Expiry date (auto-schedules 30d reminder)" />
        </div>
        <div className="id-vault-form-row">
          <input type="text" placeholder="Full name (also autofills PDF signing)" value={fullName} onChange={(e) => setFullName(e.target.value)} />
          <input type="text" placeholder="ID / License / Member #" value={idNumber} onChange={(e) => setIdNumber(e.target.value)} />
          <input type="text" placeholder="Group # / Issuer (optional)" value={groupNumber} onChange={(e) => setGroupNumber(e.target.value)} />
          <input type="text" placeholder="Barcode value (optional)" value={barcodeValue} onChange={(e) => setBarcodeValue(e.target.value)} />
        </div>
        <div className="id-vault-form-row">
          <input type="text" placeholder="Optional Passport MRZ Line 1 (44 chars)" value={mrz1} onChange={(e) => setMrz1(e.target.value)} />
          <input type="text" placeholder="Optional Passport MRZ Line 2 (44 chars)" value={mrz2} onChange={(e) => setMrz2(e.target.value)} />
          <button type="button" className="btn btn-sm" onClick={handleParseMrz}>
            Parse MRZ
          </button>
        </div>
        <div className="id-vault-form-row">
          <input ref={frontRef} type="file" accept="image/*" capture="environment" style={{ display: "none" }} onChange={(e) => void handlePhotoSide(e, "front")} />
          <input ref={backRef} type="file" accept="image/*" capture="environment" style={{ display: "none" }} onChange={(e) => void handlePhotoSide(e, "back")} />
          <button type="button" className="btn btn-sm" onClick={() => frontRef.current?.click()}>
            <Icon name="image" size={14} /> {frontSrc ? "Front Scanned" : "Scan Front (ID-1)"}
          </button>
          <button type="button" className="btn btn-sm" onClick={() => backRef.current?.click()}>
            <Icon name="image" size={14} /> {backSrc ? "Back Scanned" : "Scan Back (ID-1)"}
          </button>
          <button type="button" className="btn btn-sm btn-primary" onClick={() => void handleSaveCard()} data-testid="id-vault-save-btn">
            <Icon name="plus" size={14} /> Save Card
          </button>
        </div>
      </div>

      <div className="id-vault-grid">
        {cards.map((c) => {
          const status = computeExpiryStatus(c.expiryDate);
          return (
            <article key={c.id} className="id-vault-card" data-testid={`id-card-${c.id}`}>
              <div className="id-vault-card-head">
                <div>
                  <strong>{c.label}</strong>
                  <span className="id-vault-card-type">{TYPE_LABELS[c.cardType]}</span>
                </div>
                {c.expiryDate && (
                  <span className={`id-vault-expiry id-vault-expiry-${status}`}>
                    {status === "expired" ? "Expired" : status === "expiring_30d" ? "Expires soon" : status === "expiring_90d" ? "Renew soon" : "Valid"} · {c.expiryDate}
                  </span>
                )}
              </div>

              {(c.frontImageSrc || c.backImageSrc) && (
                <div className="id-vault-photos">
                  {c.frontImageSrc && <img className="id-vault-photo" src={displaySrc(c.frontImageSrc)} alt={`${c.label} front`} />}
                  {c.backImageSrc && <img className="id-vault-photo" src={displaySrc(c.backImageSrc)} alt={`${c.label} back`} />}
                </div>
              )}

              <div className="id-vault-fields">
                {Object.entries(c.fields).map(([k, v]) => {
                  const isSensitive = /id|number|license|member|group/i.test(k);
                  const shown = revealIds || !isSensitive ? v : maskSensitiveValue(v);
                  return (
                    <div key={k} className="id-vault-field-row">
                      <span className="id-vault-field-k">{k.replace(/_/g, " ")}</span>
                      <span className="id-vault-field-v">{shown}</span>
                      <button type="button" className="btn btn-sm" onClick={() => void handleCopy(v, k)} title={`Copy ${k}`}>
                        <Icon name="copy" size={12} />
                      </button>
                    </div>
                  );
                })}
              </div>

              <div className="id-vault-card-foot">
                {c.barcodeValue && (
                  <button
                    type="button"
                    className="btn btn-sm"
                    onClick={() => setBarcodeModal({ label: c.label, value: c.barcodeValue! })}
                  >
                    <Icon name="external" size={13} /> Show Barcode
                  </button>
                )}
                <button type="button" className="btn btn-sm" onClick={() => handleDelete(c.id)} title="Remove card">
                  <Icon name="trash" size={13} />
                </button>
              </div>
            </article>
          );
        })}
        {cards.length === 0 && (
          <div className="id-vault-empty">
            No personal ID or membership cards saved yet. Scan your health insurance, license, passport bio page, or loyalty barcode above.
          </div>
        )}
      </div>

      {barcodeModal && (() => {
        const enc = encodeCode39Bars(barcodeModal.value);
        return (
          <div className="id-barcode-modal" onClick={() => setBarcodeModal(null)}>
            <div className="id-barcode-sheet" onClick={(e) => e.stopPropagation()}>
              <h3>{barcodeModal.label}</h3>
              <svg
                className="id-barcode-svg"
                viewBox={`0 0 ${Math.max(1, enc.totalWidth)} 60`}
                preserveAspectRatio="none"
                role="img"
                aria-label={`Barcode ${barcodeModal.value}`}
              >
                {enc.bars.map((b, i) => (
                  <rect key={i} x={b.x} y={0} width={b.w} height={60} fill="#000" />
                ))}
              </svg>
              <div className="id-barcode-text">{barcodeModal.value}</div>
              <button type="button" className="btn btn-sm btn-primary" onClick={() => setBarcodeModal(null)}>
                Done
              </button>
            </div>
          </div>
        );
      })()}
    </div>
  );
}
