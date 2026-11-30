import { Injectable, Logger } from '@nestjs/common';
import { PrismaService } from '../../common/infra';
import { StorefrontPrice } from '../../domain/store-prices';
import { StoreGateway } from './store.gateway';

export type StorePriceSyncResult = { synced: { productId: string; provider: string; storefronts: number }[]; skipped: { productId: string; provider: string; reason: string }[] };

/**
 * Copies each storefront's subscription price from App Store Connect and
 * Google Play into store_product_prices (read-only mirror). Runs daily in the
 * worker and on demand from the dashboard. Prices themselves are only ever
 * changed in the store consoles, where Apple/Google handle exchange rates,
 * taxes and local price patterns.
 */
@Injectable()
export class StorePricesService {
  private readonly log = new Logger('StorePrices');
  constructor(
    private readonly prisma: PrismaService,
    private readonly store: StoreGateway,
  ) {}

  async sync(): Promise<StorePriceSyncResult> {
    const products = await this.prisma.planProduct.findMany({ where: { isActive: true, provider: { in: ['APPLE', 'GOOGLE'] } }, select: { id: true, provider: true, productId: true } });
    const out: StorePriceSyncResult = { synced: [], skipped: [] };
    for (const p of products) {
      const can = p.provider === 'APPLE' ? this.store.canReadApplePrices : this.store.canReadGooglePrices;
      if (!can) {
        out.skipped.push({ productId: p.productId, provider: p.provider, reason: 'store API not configured' });
        continue;
      }
      let prices: StorefrontPrice[];
      try {
        prices = p.provider === 'APPLE' ? await this.store.appleSubscriptionPrices(p.productId) : await this.store.googleSubscriptionPrices(p.productId);
      } catch (e) {
        out.skipped.push({ productId: p.productId, provider: p.provider, reason: e instanceof Error ? e.message : String(e) });
        continue;
      }
      if (prices.length === 0) {
        out.skipped.push({ productId: p.productId, provider: p.provider, reason: 'no prices published' });
        continue;
      }
      const now = new Date();
      await this.prisma.$transaction([
        // a storefront the store no longer sells in disappears from the mirror
        this.prisma.storeProductPrice.deleteMany({ where: { planProductId: p.id, country: { notIn: prices.map((x) => x.country) } } }),
        ...prices.map((x) =>
          this.prisma.storeProductPrice.upsert({
            where: { planProductId_country: { planProductId: p.id, country: x.country } },
            create: { planProductId: p.id, country: x.country, currency: x.currency, amountMinor: BigInt(x.amountMinor), syncedAt: now },
            update: { currency: x.currency, amountMinor: BigInt(x.amountMinor), syncedAt: now },
          }),
        ),
      ]);
      out.synced.push({ productId: p.productId, provider: p.provider, storefronts: prices.length });
    }
    this.log.log(`store prices: ${out.synced.length} synced, ${out.skipped.length} skipped`);
    return out;
  }

  /** Dashboard: every product's storefront prices. */
  async list() {
    const rows = await this.prisma.planProduct.findMany({
      orderBy: [{ provider: 'asc' }, { durationDays: 'asc' }],
      select: { id: true, provider: true, productId: true, durationDays: true, baseCountry: true, referencePriceMinor: true, currency: true, plan: { select: { code: true } }, storePrices: { orderBy: { country: 'asc' } } },
    });
    return rows.map((r) => ({ ...r, storePrices: r.storePrices.map((x) => ({ country: x.country, currency: x.currency, amountMinor: Number(x.amountMinor), syncedAt: x.syncedAt })) }));
  }
}
