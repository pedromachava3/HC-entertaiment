import Link from "next/link";
import { Gift } from "lucide-react";
import { formatDateShort } from "@/lib/format";
import { promoText, type Promo } from "@/lib/promo";
import { cn } from "@/lib/utils";

/** Faixa de destaque da promoção activa ("paga 5, ganha 1 grátis"). */
export function PromoBanner({ promo, href, className }: { promo: Promo; href?: string; className?: string }) {
  const until = promo.endsAt
    ? new Date(promo.endsAt).toLocaleDateString("en-CA", { timeZone: "Africa/Maputo" })
    : null;
  const body = (
    <>
      <span className="flex size-12 shrink-0 items-center justify-center rounded-full bg-ink text-amber-300">
        <Gift className="size-6" />
      </span>
      <span className="min-w-0">
        <span className="block text-xs font-bold uppercase tracking-[0.25em] text-ink/70">{promo.label}</span>
        <span className="block font-display text-3xl uppercase leading-none sm:text-4xl">{promoText(promo)}</span>
        <span className="mt-1 block text-sm font-semibold text-ink/80">
          Compre {promo.buy} bilhetes do mesmo tipo e leve {promo.buy + promo.free}.
          {until ? ` Válido até ${formatDateShort(until)}.` : ""}
        </span>
      </span>
    </>
  );
  const cls = cn(
    "flex items-center gap-4 rounded-2xl bg-gradient-to-r from-amber-300 via-amber-400 to-hc-red p-4 text-ink shadow-xl sm:p-5",
    href && "transition hover:brightness-110",
    className,
  );
  return href ? <Link href={href} className={cls}>{body}</Link> : <div className={cls}>{body}</div>;
}
