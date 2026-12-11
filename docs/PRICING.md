# Subscription pricing by country

Meetedia sells subscriptions **only** through Apple In-App Purchase and Google Play Billing. Prices are set in the store consoles, never in Meetedia's code or database.

## How prices are set (store consoles)
- **App Store Connect** → each subscription → *Subscription Prices*: choose **one base country/region** (Meetedia: United Arab Emirates, AED) and one of Apple's price points. Apple generates comparable prices for all other storefronts, accounting for exchange rates and certain taxes, in each storefront's currency and local price conventions, and keeps them equalized as rates and taxes change (with advance notice). The base country's price is never changed by Apple.
- **Google Play Console** → each subscription → *Base plan* → *Price and availability*: set the base price; Play converts it to each country's currency, adds tax where prices include tax, and applies local price patterns. Use *Update exchange rates* when rates move.
- Adjusting a single storefront by hand is allowed by both stores, but must stay a valid price point / within Google's allowed price range for that country.

## What Meetedia does
- **App:** shows the localized price from StoreKit / Play Billing for the buyer's storefront — this is exactly what is charged. No price is hard-coded.
- **Server:** `store_product_prices` is a **read-only mirror** of every storefront's price, synced daily by the worker (`store-prices` job, 04:23 UTC) and on demand from the dashboard (*Plans → Prices by country → Sync now*):
  - Apple: App Store Connect API (`/v1/apps/{id}/subscriptionGroups` → `/v1/subscriptions/{id}/prices`), current entry per territory (scheduled future prices ignored), alpha-3 territories mapped to ISO country codes.
  - Google: Play Developer API `monetization.subscriptions` base plan `regionalConfigs` (product id `subscriptionId` or `subscriptionId:basePlanId`).
  - Amounts are stored in ISO 4217 minor units (KWD/BHD/OMR/JOD 3 decimals, JPY 0, others 2).
- `GET /v1/plans?country=XX` returns, per product, the synced price of storefront `XX` (`priceCountry`) as the fallback label, else the base reference price. The app sends the device region; the store's own price still wins.
- Credentials come from the secret manager (`ASC_ISSUER_ID`, `ASC_KEY_ID`, `ASC_PRIVATE_KEY`, `ASC_APP_ID`, `GOOGLE_SERVICE_ACCOUNT_JSON`, `GOOGLE_PACKAGE_NAME`) — never from code.

## Rules that keep us within Apple / Google policy
- Digital subscriptions are sold only through the stores' billing in the apps; no link or price for paying elsewhere.
- The app never shows a price different from the store's; the fallback label is the store's own published price for that storefront.
- Prices, free trials and renewals are disclosed as the stores require (the plans screen shows the store price, period and auto-renew terms).
