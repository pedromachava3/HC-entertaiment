/** Promoção "paga N, ganha M grátis" por evento. O servidor (create_order) é a fonte de verdade. */
export type Promo = { buy: number; free: number; label: string; endsAt: string | null };

type PromoFields = {
  promo_buy?: number | null;
  promo_free?: number | null;
  promo_label?: string | null;
  promo_ends_at?: string | null;
};

export function activePromo(e: PromoFields, now: Date = new Date()): Promo | null {
  if (!e.promo_buy) return null;
  if (e.promo_ends_at && new Date(e.promo_ends_at) <= now) return null;
  return {
    buy: e.promo_buy,
    free: e.promo_free ?? 1,
    label: e.promo_label?.trim() || "Promoção",
    endsAt: e.promo_ends_at ?? null,
  };
}

/** Bilhetes oferecidos para uma quantidade paga de um tipo. */
export function freeFor(paid: number, promo: Promo | null): number {
  if (!promo || paid < promo.buy) return 0;
  return Math.floor(paid / promo.buy) * promo.free;
}

export function promoText(p: Pick<Promo, "buy" | "free">): string {
  return `Paga ${p.buy}, ganha ${p.free} grátis`;
}
