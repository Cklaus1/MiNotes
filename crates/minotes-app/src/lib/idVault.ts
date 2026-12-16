/**
 * Personal Encrypted Reference ID Card Vault helpers (zero external deps):
 * - 6 structured card templates (Driver's License, Passport, Health/Auto Insurance, Membership, Custom)
 * - ICAO 9303 TD3 2-line Passport MRZ parser
 * - Sensitive field masking + expiry status + 90d/30d expiry reminder schedule
 * - Pure Code-39 SVG barcode encoder for crisp full-brightness checkout/gate scanning
 *
 * Note: Private local reference vault (not a government-issued TSA ISO 18013-5 mDL).
 */

export const ID_CARD_TYPES = [
  "drivers_license",
  "passport",
  "health_insurance",
  "auto_insurance",
  "membership",
  "custom",
] as const;

export type IdCardType = (typeof ID_CARD_TYPES)[number];

export interface PersonalIdCard {
  id: string;
  cardType: IdCardType;
  label: string;
  fields: Record<string, string>;
  frontImageSrc?: string;
  backImageSrc?: string;
  expiryDate?: string;
  barcodeValue?: string;
  updatedAt: string;
}

export interface MrzTd3Result {
  documentType: string;
  issuingState: string;
  surname: string;
  givenNames: string;
  fullName: string;
  documentNumber: string;
  nationality: string;
  birthDate: string;
  sex: string;
  expiryDate: string;
}

export type ExpiryStatus = "expired" | "expiring_30d" | "expiring_90d" | "valid";

const VAULT_STORAGE_KEY = "minotes-personal-id-vault-v1";

export function parseMrzTd3(line1: string, line2: string): MrzTd3Result | null {
  const l1 = String(line1 ?? "").toUpperCase().replace(/\s+/g, "");
  const l2 = String(line2 ?? "").toUpperCase().replace(/\s+/g, "");
  if (l1.length < 44 || l2.length < 44) return null;

  const documentType = l1.slice(0, 2).replace(/</g, "").trim();
  const issuingState = l1.slice(2, 5).replace(/</g, "").trim();
  const nameRaw = l1.slice(5, 44);
  const [rawSurname, rawGiven = ""] = nameRaw.split("<<");
  const surname = rawSurname.replace(/</g, " ").trim();
  const givenNames = rawGiven.replace(/</g, " ").trim();
  const fullName = [givenNames, surname].filter(Boolean).join(" ");

  const documentNumber = l2.slice(0, 9).replace(/</g, "").trim();
  const nationality = l2.slice(10, 13).replace(/</g, "").trim();
  const dobRaw = l2.slice(13, 19);
  const sexRaw = l2.slice(20, 21);
  const expRaw = l2.slice(21, 27);

  const fmtDate = (yymmdd: string, pivotYear: number): string => {
    if (!/^\d{6}$/.test(yymmdd)) return "";
    const yy = parseInt(yymmdd.slice(0, 2), 10);
    const century = yy > pivotYear ? 1900 : 2000;
    return `${century + yy}-${yymmdd.slice(2, 4)}-${yymmdd.slice(4, 6)}`;
  };

  return {
    documentType,
    issuingState,
    surname,
    givenNames,
    fullName,
    documentNumber,
    nationality,
    birthDate: fmtDate(dobRaw, 30),
    sex: sexRaw === "M" || sexRaw === "F" ? sexRaw : "",
    expiryDate: fmtDate(expRaw, 99), // Expiry dates are 20xx
  };
}

export function maskSensitiveValue(val: string, keepLast = 4): string {
  const s = String(val ?? "").trim();
  if (!s) return "";
  if (s.length <= keepLast) return "•".repeat(s.length);
  return `${"•".repeat(Math.min(8, s.length - keepLast))} ${s.slice(-keepLast)}`;
}

export function computeExpiryStatus(
  expiryIso?: string | null,
  now: Date = new Date(),
): ExpiryStatus {
  const clean = String(expiryIso ?? "").trim();
  if (!clean) return "valid";
  const exp = new Date(`${clean.slice(0, 10)}T23:59:59`);
  if (isNaN(exp.getTime())) return "valid";
  const diffDays = Math.floor((exp.getTime() - now.getTime()) / (24 * 60 * 60 * 1000));
  if (diffDays < 0) return "expired";
  if (diffDays <= 30) return "expiring_30d";
  if (diffDays <= 90) return "expiring_90d";
  return "valid";
}

export function computeExpiryReminderDates(expiryIso: string): { day90: string; day30: string } | null {
  const clean = String(expiryIso ?? "").trim();
  if (!/^\d{4}-\d{2}-\d{2}/.test(clean)) return null;
  const exp = new Date(`${clean.slice(0, 10)}T09:00:00`);
  if (isNaN(exp.getTime())) return null;
  const shift = (days: number) => {
    const d = new Date(exp.getTime() - days * 24 * 60 * 60 * 1000);
    const pad = (n: number) => String(n).padStart(2, "0");
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T09:00`;
  };
  return { day90: shift(90), day30: shift(30) };
}

/** Pure Code-39 pattern table (9 elements per character: bar/space alternating, w=3, n=1). */
const CODE39_TABLE: Record<string, string> = {
  "0": "nnnwwnwnn", "1": "wnnwnnnnw", "2": "nnwwnnnnw", "3": "wnwwnnnnn",
  "4": "nnnwwnnnw", "5": "wnnwwnnnn", "6": "nnwwwnnnn", "7": "nnnwnnwnw",
  "8": "wnnwnnwnn", "9": "nnwwnnwnn", A: "wnnnnwnnw", B: "nnwnnwnnw",
  C: "wnwnnwnnn", D: "nnnnwwnnw", E: "wnnnwwnnn", F: "nnwnwwnnn",
  G: "nnnnnwwnw", H: "wnnnnwwnn", I: "nnwnnwwnn", J: "nnnnwwwnn",
  K: "wnnnnnnww", L: "nnwnnnnww", M: "wnwnnnnwn", N: "nnnnwnnww",
  O: "wnnnwnnwn", P: "nnwnwnnwn", Q: "nnnnnnwww", R: "wnnnnnwwn",
  S: "nnwnnnwwn", T: "nnnnwnwwn", U: "wwnnnnnnw", V: "nwwnnnnnw",
  W: "wwwnnnnnn", X: "nwnnwnnnw", Y: "wwnnwnnnn", Z: "nwwnwnnnn",
  "-": "nwnnnnwnw", ".": "wwnnnnwnn", " ": "nwwnnnwnn", "*": "nwnnwnwnn",
};

/** Returns SVG rect segments `{ x, width }[]` and total unit width for Code-39 barcode rendering. */
export function encodeCode39Bars(rawText: string): { bars: Array<{ x: number; w: number }>; totalWidth: number } {
  const clean = String(rawText ?? "")
    .toUpperCase()
    .replace(/[^0-9A-Z.\- ]/g, "")
    .slice(0, 32);
  if (!clean) return { bars: [], totalWidth: 0 };
  const full = `*${clean}*`;
  const bars: Array<{ x: number; w: number }> = [];
  let x = 0;
  for (let i = 0; i < full.length; i++) {
    const pat = CODE39_TABLE[full[i]];
    if (!pat) continue;
    for (let j = 0; j < pat.length; j++) {
      const w = pat[j] === "w" ? 3 : 1;
      if (j % 2 === 0) bars.push({ x, w });
      x += w;
    }
    x += 1; // inter-character narrow gap
  }
  return { bars, totalWidth: x };
}

export function loadLocalIdCards(): PersonalIdCard[] {
  try {
    const raw = localStorage.getItem(VAULT_STORAGE_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? (parsed as PersonalIdCard[]) : [];
  } catch {
    return [];
  }
}

export function saveLocalIdCards(cards: PersonalIdCard[]): void {
  try {
    localStorage.setItem(VAULT_STORAGE_KEY, JSON.stringify(cards));
  } catch { /* ignore */ }
}

/** Extract primary signer full name / ID autofill profile for PDF signing. */
export function getIdVaultAutofill(): { fullName: string; idNumber: string } {
  const cards = loadLocalIdCards();
  let fullName = "";
  let idNumber = "";
  for (const c of cards) {
    if (!fullName && c.fields.full_name) fullName = c.fields.full_name;
    if (!idNumber && (c.fields.document_number || c.fields.id_number || c.fields.member_id)) {
      idNumber = c.fields.document_number || c.fields.id_number || c.fields.member_id;
    }
  }
  return { fullName, idNumber };
}
