import { describe, it, expect } from "vitest";
import {
  computeExpiryReminderDates,
  computeExpiryStatus,
  encodeCode39Bars,
  maskSensitiveValue,
  parseMrzTd3,
} from "./idVault";

describe("idVault (Personal Encrypted Reference ID Vault helpers)", () => {
  it("parses ICAO 9303 2-line TD3 Passport MRZ accurately", () => {
    const res = parseMrzTd3(
      "P<USAKLAUS<<CHRIS<<<<<<<<<<<<<<<<<<<<<<<<<<<",
      "1234567890USA8001151M3005152<<<<<<<<<<<<<<04",
    );
    expect(res).toEqual({
      documentType: "P",
      issuingState: "USA",
      surname: "KLAUS",
      givenNames: "CHRIS",
      fullName: "CHRIS KLAUS",
      documentNumber: "123456789",
      nationality: "USA",
      birthDate: "1980-01-15",
      sex: "M",
      expiryDate: "2030-05-15",
    });
    expect(parseMrzTd3("too short", "bad")).toBeNull();
  });

  it("masks sensitive values and computes expiry statuses and 90d/30d reminders", () => {
    expect(maskSensitiveValue("123456789")).toBe("••••• 6789");
    expect(maskSensitiveValue("99")).toBe("••");

    const now = new Date("2026-12-12T12:00:00");
    expect(computeExpiryStatus("2026-12-01", now)).toBe("expired");
    expect(computeExpiryStatus("2026-12-25", now)).toBe("expiring_30d");
    expect(computeExpiryStatus("2027-02-15", now)).toBe("expiring_90d");
    expect(computeExpiryStatus("2029-05-01", now)).toBe("valid");

    const rem = computeExpiryReminderDates("2027-05-01");
    expect(rem).toEqual({ day90: "2027-01-31T09:00", day30: "2027-04-01T09:00" });
  });

  it("encodes valid Code-39 SVG barcode bars with start/stop guards", () => {
    const enc = encodeCode39Bars("COSTCO-4829");
    expect(enc.bars.length).toBeGreaterThan(20);
    expect(enc.totalWidth).toBeGreaterThan(100);
    expect(encodeCode39Bars("")).toEqual({ bars: [], totalWidth: 0 });
  });
});
