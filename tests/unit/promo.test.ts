import { describe, expect, it } from "vitest";
import { activePromo, freeFor } from "@/lib/promo";
import { computeTotals } from "@/lib/pricing";

const promo = { buy: 5, free: 1, label: "Black Friday", endsAt: null };
const types = [{ id: "normal", priceCents: 30000 }, { id: "vip", priceCents: 70000 }];

describe("promoção paga 5, ganha 1", () => {
  it("4 pagos: sem oferta", () => expect(freeFor(4, promo)).toBe(0));
  it("5 pagos: 1 grátis", () => expect(freeFor(5, promo)).toBe(1));
  it("10 pagos: 2 grátis", () => expect(freeFor(10, promo)).toBe(2));
  it("sem promoção: 0", () => expect(freeFor(10, null)).toBe(0));
  it("total cobra só os pagos", () => {
    const t = computeTotals(types, { normal: 5 }, promo);
    expect(t.totalCents).toBe(150000);
    expect(t.freeQuantity).toBe(1);
  });
  it("conta por tipo de bilhete", () => expect(computeTotals(types, { normal: 3, vip: 2 }, promo).freeQuantity).toBe(0));
  it("promoção expirada fica inactiva", () => {
    expect(activePromo({ promo_buy: 5, promo_ends_at: "2026-01-01T00:00:00Z" }, new Date("2026-02-01"))).toBeNull();
    expect(activePromo({ promo_buy: 5, promo_ends_at: "2026-12-31T00:00:00Z" }, new Date("2026-02-01"))?.buy).toBe(5);
    expect(activePromo({ promo_buy: null })).toBeNull();
  });
});
