import React, { useEffect, useState } from 'react';
import { GET, PATCH, POST, PUT } from '../api';
import type { Key } from '../i18n';
import { Badge, Btn, Field, Page, useAction, useFmt, useLoad, useT, View } from '../ui';

// Subscription management: plans (names, taglines, on/off, "most popular"),
// store products (period, reference price, on/off), features & limits, and
// the subscriptions themselves. The app reads all of it from the server, so
// changes show within about 30 seconds without an app update.
// Prices: App Store / Google Play charge the price set in their consoles; the
// reference price here is for the dashboard and a fallback label in the app.

type Product = { id: string; provider: 'APPLE' | 'GOOGLE'; productId: string; durationDays: number; isActive: boolean; referencePriceMinor: number | null; currency: string | null };
type Plan = {
  code: string;
  nameAr: string;
  nameEn: string;
  nameFr: string | null;
  taglineAr: string | null;
  taglineEn: string | null;
  taglineFr: string | null;
  highlight: boolean;
  isActive: boolean;
  sortOrder: number;
  audience: 'MEMBER' | 'PROFESSIONAL';
  entitlements: Record<string, number | boolean>;
  products: Product[];
  entitledCount: number;
};
type Values = Record<string, number | boolean>;
type Sub = {
  id: string;
  provider: string;
  status: string;
  autoRenew: boolean;
  startsAt: string;
  expiresAt: string;
  graceUntil: string | null;
  sandbox: boolean;
  lastVerifiedAt: string | null;
  productId: string | null;
  plan: { code: string };
  user: { id: string; phoneE164: string; accountType: string | null; profile: { displayName: string } | null };
  _count: { payments: number };
};
type SubList = { items: Sub[]; nextCursor: string | null };
type Summary = { byStatus: Record<string, number>; renewingIn7Days: number; endingIn7Days: number; billingIssues: number };

const DURATIONS = [7, 30, 60, 90, 180, 365];
const CURRENCIES = ['AED', 'SAR', 'QAR', 'KWD', 'BHD', 'OMR', 'JOD', 'EGP', 'MAD', 'USD', 'EUR', 'GBP'];
const STATUSES = ['ACTIVE', 'GRACE_PERIOD', 'BILLING_RETRY', 'ON_HOLD', 'PAUSED', 'CANCELLED', 'EXPIRED', 'REFUNDED', 'REVOKED', 'PENDING'];
// every member feature the app reads (quotas.module Entitlements) — nothing the app uses is missing here
const MEMBER_KEYS: [string, 'number' | 'boolean'][] = [
  ['daily_likes', 'number'],
  ['daily_messages', 'number'],
  ['daily_undos', 'number'],
  ['monthly_compliments', 'number'],
  ['visible_conversations', 'number'],
  ['voice_notes_per_conversation', 'number'],
  ['boost_interval_hours', 'number'],
  ['daily_exposure', 'number'],
  ['advanced_filters', 'boolean'],
  ['search_outside_country', 'boolean'],
  ['see_who_liked_you', 'boolean'],
  ['see_profile_viewers', 'boolean'],
  ['incognito', 'boolean'],
  ['priority_visibility', 'boolean'],
];
/** -1 (unlimited) is accepted only where the app understands it. */
const UNLIMITED_OK = new Set(['visible_conversations', 'voice_notes_per_conversation']);
const PRO_KEYS: [string, 'number' | 'boolean'][] = [
  ['directory_boost', 'number'],
  ['featured_badge', 'boolean'],
  ['profile_insights', 'boolean'],
  ['commission_percent', 'number'], // platform share of each paid consultation, 0–30 (editable on Free too)
];
const exp = (cur: string | null) => (cur && ['KWD', 'BHD', 'OMR', 'JOD'].includes(cur) ? 3 : 2);
const toMinor = (s: string, cur: string) => (s.trim() === '' ? null : Math.round(Number(s) * 10 ** exp(cur)));
const fromMinor = (m: number | null, cur: string | null) => (m == null ? '' : (m / 10 ** exp(cur)).toFixed(exp(cur)));

// ───────────── plans & prices ─────────────

function PlanDetails({ plan, onSaved }: { plan: Plan; onSaved: () => void }) {
  const { t } = useT();
  const act = useAction();
  const [f, setF] = useState({ nameAr: plan.nameAr, nameEn: plan.nameEn, nameFr: plan.nameFr ?? '', taglineAr: plan.taglineAr ?? '', taglineEn: plan.taglineEn ?? '', taglineFr: plan.taglineFr ?? '', highlight: plan.highlight, isActive: plan.isActive });
  useEffect(() => setF({ nameAr: plan.nameAr, nameEn: plan.nameEn, nameFr: plan.nameFr ?? '', taglineAr: plan.taglineAr ?? '', taglineEn: plan.taglineEn ?? '', taglineFr: plan.taglineFr ?? '', highlight: plan.highlight, isActive: plan.isActive }), [plan]);
  const free = plan.code === 'FREE';
  const bad = !f.nameAr.trim() || !f.nameEn.trim();
  return (
    <div className="panel">
      <h2>
        {plan.nameAr} <span className="muted small" dir="ltr">{plan.code}</span> {plan.isActive ? <Badge tone="wine">{t('sm.on')}</Badge> : <Badge tone="mist">{t('sm.off')}</Badge>}
      </h2>
      <p className="muted small">{t('sm.holders', { n: plan.entitledCount })}</p>
      <div className="row wrap">
        <Field label={t('sm.nameAr')}>
          <input value={f.nameAr} maxLength={40} onChange={(e) => setF({ ...f, nameAr: e.target.value })} aria-invalid={!f.nameAr.trim()} />
        </Field>
        <Field label={t('sm.nameEn')}>
          <input dir="ltr" value={f.nameEn} maxLength={40} onChange={(e) => setF({ ...f, nameEn: e.target.value })} aria-invalid={!f.nameEn.trim()} />
        </Field>
        <Field label={t('sm.nameFr')}>
          <input dir="ltr" value={f.nameFr} maxLength={40} onChange={(e) => setF({ ...f, nameFr: e.target.value })} />
        </Field>
      </div>
      {!free && (
        <>
          <Field label={t('sm.taglineAr')} hint={t('sm.taglineHint')}>
            <input value={f.taglineAr} maxLength={120} onChange={(e) => setF({ ...f, taglineAr: e.target.value })} />
          </Field>
          <div className="row wrap">
            <Field label={t('sm.taglineEn')}>
              <input dir="ltr" value={f.taglineEn} maxLength={120} onChange={(e) => setF({ ...f, taglineEn: e.target.value })} />
            </Field>
            <Field label={t('sm.taglineFr')}>
              <input dir="ltr" value={f.taglineFr} maxLength={120} onChange={(e) => setF({ ...f, taglineFr: e.target.value })} />
            </Field>
          </div>
          <label className="inline">
            <input type="checkbox" checked={f.highlight} onChange={(e) => setF({ ...f, highlight: e.target.checked })} />
            {t('sm.highlight')}
          </label>
          <p />
          <label className="inline">
            <input type="checkbox" checked={f.isActive} onChange={(e) => setF({ ...f, isActive: e.target.checked })} />
            {t('sm.forSale')}
          </label>
          {!f.isActive && <p className="muted small">{t('sm.offHint')}</p>}
        </>
      )}
      {free && <p className="muted small">{t('sm.freeAlways')}</p>}
      <div className="row end">
        <Btn
          disabled={bad || act.busy}
          onClick={async () => {
            if (await act.run(() => PATCH(`plans/${plan.code}`, free ? { nameAr: f.nameAr, nameEn: f.nameEn, nameFr: f.nameFr } : f), t('saved'))) onSaved();
          }}
        >
          {t('save')}
        </Btn>
      </div>
      {!free && <Products plan={plan} onSaved={onSaved} />}
    </div>
  );
}

function ProductRow({ p, onSaved }: { p: Product; onSaved: () => void }) {
  const { t } = useT();
  const act = useAction();
  const [d, setD] = useState({ durationDays: p.durationDays, isActive: p.isActive, price: fromMinor(p.referencePriceMinor, p.currency), currency: p.currency ?? '' });
  const priceBad = (d.price.trim() !== '') !== (d.currency !== '') || (d.price.trim() !== '' && !(Number(d.price) >= 0));
  return (
    <tr>
      <td>{p.provider === 'APPLE' ? 'App Store' : 'Google Play'}</td>
      <td dir="ltr">{p.productId}</td>
      <td>
        <select value={d.durationDays} onChange={(e) => setD({ ...d, durationDays: Number(e.target.value) })} aria-label={t('sm.period')}>
          {DURATIONS.map((n) => (
            <option key={n} value={n}>
              {t(('sm.d' + n) as Key)}
            </option>
          ))}
        </select>
      </td>
      <td>
        <div className="row">
          <input dir="ltr" inputMode="decimal" style={{ width: 100 }} value={d.price} onChange={(e) => setD({ ...d, price: e.target.value })} aria-label={t('sm.refPrice')} aria-invalid={priceBad} />
          <select value={d.currency} onChange={(e) => setD({ ...d, currency: e.target.value })} aria-label={t('sm.currency')}>
            <option value="">—</option>
            {CURRENCIES.map((c) => (
              <option key={c} value={c}>
                {c}
              </option>
            ))}
          </select>
        </div>
      </td>
      <td>
        <label className="inline">
          <input type="checkbox" checked={d.isActive} onChange={(e) => setD({ ...d, isActive: e.target.checked })} />
          {t('sm.on')}
        </label>
      </td>
      <td>
        <Btn
          kind="ghost"
          disabled={priceBad || act.busy}
          onClick={async () => {
            const body = { durationDays: d.durationDays, isActive: d.isActive, referencePriceMinor: d.currency ? toMinor(d.price, d.currency) : null, currency: d.currency || null };
            if (await act.run(() => PATCH(`plan-products/${p.id}`, body), t('saved'))) onSaved();
          }}
        >
          {t('save')}
        </Btn>
      </td>
    </tr>
  );
}

function Products({ plan, onSaved }: { plan: Plan; onSaved: () => void }) {
  const { t } = useT();
  const act = useAction();
  const [n, setN] = useState({ provider: 'APPLE' as 'APPLE' | 'GOOGLE', productId: '', durationDays: 30, price: '', currency: '' });
  const idOk = n.provider === 'APPLE' ? /^[A-Za-z0-9._]{1,100}$/.test(n.productId) : /^[a-z0-9][a-z0-9._]{0,99}$/.test(n.productId);
  const priceBad = (n.price.trim() !== '') !== (n.currency !== '');
  return (
    <>
      <h3>{t('sm.products')}</h3>
      <p className="muted small">{t('sm.priceNote')}</p>
      <table className="table compact">
        <thead>
          <tr>
            <th>{t('sm.store')}</th>
            <th>{t('sm.productId')}</th>
            <th>{t('sm.period')}</th>
            <th>{t('sm.refPrice')}</th>
            <th>{t('sm.forSale')}</th>
            <th />
          </tr>
        </thead>
        <tbody>
          {plan.products.map((p) => (
            <ProductRow key={p.id} p={p} onSaved={onSaved} />
          ))}
        </tbody>
      </table>
      <div className="filters" style={{ marginTop: 10 }}>
        <select value={n.provider} onChange={(e) => setN({ ...n, provider: e.target.value as 'APPLE' | 'GOOGLE' })} aria-label={t('sm.store')}>
          <option value="APPLE">App Store</option>
          <option value="GOOGLE">Google Play</option>
        </select>
        <input dir="ltr" style={{ flex: '1 1 220px', width: 'auto' }} placeholder={n.provider === 'APPLE' ? 'olfa.plus.yearly' : 'olfa_plus_yearly'} value={n.productId} maxLength={100} onChange={(e) => setN({ ...n, productId: e.target.value.trim() })} aria-label={t('sm.productId')} aria-invalid={n.productId !== '' && !idOk} />
        <select value={n.durationDays} onChange={(e) => setN({ ...n, durationDays: Number(e.target.value) })} aria-label={t('sm.period')}>
          {DURATIONS.map((d) => (
            <option key={d} value={d}>
              {t(('sm.d' + d) as Key)}
            </option>
          ))}
        </select>
        <input dir="ltr" inputMode="decimal" style={{ width: 120, flex: '0 0 auto' }} placeholder={t('sm.refPrice')} value={n.price} onChange={(e) => setN({ ...n, price: e.target.value })} aria-label={t('sm.refPrice')} />
        <select value={n.currency} onChange={(e) => setN({ ...n, currency: e.target.value })} aria-label={t('sm.currency')}>
          <option value="">—</option>
          {CURRENCIES.map((c) => (
            <option key={c} value={c}>
              {c}
            </option>
          ))}
        </select>
        <Btn
          disabled={!idOk || priceBad || act.busy}
          onClick={async () => {
            const body = { provider: n.provider, productId: n.productId, durationDays: n.durationDays, referencePriceMinor: n.currency ? toMinor(n.price, n.currency) : null, currency: n.currency || null };
            if (await act.run(() => POST(`plans/${plan.code}/products`, body), t('saved'))) {
              setN({ ...n, productId: '', price: '' });
              onSaved();
            }
          }}
        >
          {t('sm.addProduct')}
        </Btn>
      </div>
      <p className="muted small">{t('sm.productIdHint')}</p>
    </>
  );
}

// ───────────── prices by country (read-only mirror of the stores) ─────────────

type StoreRow = { country: string; currency: string; amountMinor: number; syncedAt: string };
type PricedProduct = Product & { baseCountry: string | null; plan: { code: string }; storePrices: StoreRow[] };
type SyncResult = { synced: { productId: string; provider: string; storefronts: number }[]; skipped: { productId: string; provider: string; reason: string }[] };

function StorePrices() {
  const { t, lang } = useT();
  const f = useFmt();
  const act = useAction();
  const load = useLoad(() => GET<PricedProduct[]>('store-prices'));
  const [q, setQ] = useState('');
  const [last, setLast] = useState<SyncResult | null>(null);
  const names = new Intl.DisplayNames([lang], { type: 'region' });
  const match = (r: StoreRow) => {
    const s = q.trim().toLowerCase();
    return !s || r.country.toLowerCase() === s || r.currency.toLowerCase().includes(s) || (names.of(r.country) ?? '').toLowerCase().includes(s);
  };
  return (
    <>
      <p className="muted small">{t('sm.storePricesNote')}</p>
      <div className="filters">
        <input type="search" style={{ flex: '1 1 240px', width: 'auto' }} placeholder={t('sm.searchCountry')} value={q} onChange={(e) => setQ(e.target.value)} aria-label={t('sm.searchCountry')} />
        <Btn
          disabled={act.busy}
          onClick={async () => {
            let r: SyncResult | null = null;
            if (await act.run(async () => (r = await POST<SyncResult>('store-prices/sync', {})), t('sm.syncDone'))) {
              setLast(r);
              load.reload();
            }
          }}
        >
          {t('sm.syncNow')}
        </Btn>
      </div>
      {last && last.skipped.length > 0 && (
        <div className="note" role="status">
          <b>{t('sm.skipped')}:</b> {last.skipped.map((s) => `${s.provider} ${s.productId} — ${s.reason}`).join(' · ')}
        </div>
      )}
      <View load={load}>
        {(rows) => (
          <div className="stack">
            {rows.map((p) => {
              const list = p.storePrices.filter(match);
              const synced = p.storePrices.reduce<string | null>((m, r) => (!m || r.syncedAt > m ? r.syncedAt : m), null);
              return (
                <section key={p.id} className="card">
                  <h3 style={{ display: 'flex', gap: 8, alignItems: 'center', flexWrap: 'wrap' }}>
                    <Badge>{p.plan.code}</Badge> <span dir="ltr">{p.productId}</span> <span className="muted small">{p.provider === 'APPLE' ? 'App Store' : 'Google Play'} · {t(('sm.d' + p.durationDays) as Key)}</span>
                  </h3>
                  {p.storePrices.length === 0 ? (
                    <p className="muted small">{t('sm.noStorePrices')}</p>
                  ) : (
                    <>
                      <p className="muted small">
                        {f.num(p.storePrices.length)} {t('sm.storefronts')} · {t('sm.lastSync')}: {f.date(synced)}
                      </p>
                      <div style={{ maxHeight: 360, overflow: 'auto' }}>
                        <table className="table compact">
                          <thead>
                            <tr>
                              <th>{t('sm.country')}</th>
                              <th>{t('sm.currency')}</th>
                              <th>{t('sm.refPrice')}</th>
                            </tr>
                          </thead>
                          <tbody>
                            {list.map((r) => (
                              <tr key={r.country}>
                                <td>
                                  {names.of(r.country)} <span className="muted small" dir="ltr">({r.country})</span>
                                </td>
                                <td dir="ltr">{r.currency}</td>
                                <td dir="ltr">{f.money(r.amountMinor, r.currency)}</td>
                              </tr>
                            ))}
                          </tbody>
                        </table>
                      </div>
                    </>
                  )}
                </section>
              );
            })}
          </div>
        )}
      </View>
    </>
  );
}

// ───────────── features & limits ─────────────

function Features({ plan, keys, pro, onSaved }: { plan: Plan; keys: [string, 'number' | 'boolean'][]; pro: boolean; onSaved: () => void }) {
  const { t } = useT();
  const act = useAction();
  const initial = (): Values => Object.fromEntries(keys.map(([k, ty]) => [k, plan.entitlements[k] ?? (ty === 'number' ? 0 : false)]));
  const [v, setV] = useState<Values>(initial);
  useEffect(() => setV(initial()), [plan]); // eslint-disable-line react-hooks/exhaustive-deps
  const locked = pro && plan.code === 'FREE';
  const badNum = (k: string) => {
    const n = v[k] as number;
    if (k === 'directory_boost') return !Number.isInteger(n) || n < 0 || n > 2;
    if (k === 'commission_percent') return !Number.isInteger(n) || n < 0 || n > 30;
    return !Number.isInteger(n) || n < (UNLIMITED_OK.has(k) ? -1 : 0) || n > 10000;
  };
  const invalid = keys.some(([k, ty]) => ty === 'number' && badNum(k));
  return (
    <div className="panel">
      <h2>
        {plan.nameAr} <span className="muted small" dir="ltr">{plan.code}</span>
      </h2>
      {locked && <p className="muted small">{t('plans.proFree')}</p>}
      {keys.map(([k, ty]) =>
        ty === 'boolean' ? (
          <label key={k} className="inline" style={{ display: 'flex', margin: '6px 0' }}>
            <input type="checkbox" disabled={locked} checked={v[k] === true} onChange={(e) => setV({ ...v, [k]: e.target.checked })} />
            {t(('plans.k.' + k) as Key)}
          </label>
        ) : k === 'directory_boost' ? (
          <Field key={k} label={t('plans.k.directory_boost')}>
            <select disabled={locked} value={String(v[k])} onChange={(e) => setV({ ...v, [k]: Number(e.target.value) })}>
              <option value="0">{t('plans.boost0')}</option>
              <option value="1">{t('plans.boost1')}</option>
              <option value="2">{t('plans.boost2')}</option>
            </select>
          </Field>
        ) : k === 'commission_percent' ? (
          <Field key={k} label={t('plans.k.commission_percent')} hint={badNum(k) ? t('plans.commissionBad') : t('plans.commissionHint')}>
            <input type="number" min={0} max={30} value={v[k] as number} onChange={(e) => setV({ ...v, [k]: Math.trunc(Number(e.target.value)) })} aria-invalid={badNum(k)} />
          </Field>
        ) : (
          <Field key={k} label={t(('plans.k.' + k) as Key)} hint={badNum(k) ? t(UNLIMITED_OK.has(k) ? 'plans.numBad' : 'plans.numBad0') : UNLIMITED_OK.has(k) ? t('plans.numHint') : undefined}>
            <input type="number" min={UNLIMITED_OK.has(k) ? -1 : 0} max={10000} value={v[k] as number} onChange={(e) => setV({ ...v, [k]: Math.trunc(Number(e.target.value)) })} aria-invalid={badNum(k)} />
          </Field>
        ),
      )}
      {(!locked || keys.some(([k]) => k === 'commission_percent')) && (
        <div className="row end">
          <Btn
            disabled={invalid || act.busy}
            onClick={async () => {
              // on the free counselor plan only the commission can change
              const values = locked ? { commission_percent: v.commission_percent } : v;
              if (await act.run(() => PUT(`plans/${plan.code}/entitlements`, { values }), t('saved'))) onSaved();
            }}
          >
            {t('save')}
          </Btn>
        </div>
      )}
    </div>
  );
}

// ───────────── welcome period for new Free accounts ─────────────

type Welcome = { days: number; daily_likes: number; daily_messages: number; daily_undos: number; monthly_compliments: number };
const WELCOME_MAX: Record<keyof Welcome, number> = { days: 90, daily_likes: 1000, daily_messages: 200, daily_undos: 200, monthly_compliments: 500 };

function FreeWelcome() {
  const { t } = useT();
  const load = useLoad(() => GET<Welcome>('plans/free-welcome'));
  const act = useAction();
  const [w, setW] = useState<Welcome | null>(null);
  useEffect(() => {
    if (load.data) setW(load.data);
  }, [load.data]);
  const bad = (k: keyof Welcome) => !w || !Number.isInteger(w[k]) || w[k] < 0 || w[k] > WELCOME_MAX[k];
  const keys = Object.keys(WELCOME_MAX) as (keyof Welcome)[];
  return (
    <div className="panel">
      <h2>{t('plans.welcome')}</h2>
      <p className="muted small">{t('plans.welcomeIntro')}</p>
      <View load={load}>
        {() =>
          w && (
            <>
              <div className="row wrap">
                {keys.map((k) => (
                  <React.Fragment key={k}>
                    <Field label={t(k === 'days' ? 'plans.welcomeDays' : (('plans.k.' + k) as Key))} hint={t('ads.range', { a: 0, b: WELCOME_MAX[k] })}>
                      <input type="number" min={0} max={WELCOME_MAX[k]} value={w[k]} onChange={(e) => setW({ ...w, [k]: Math.trunc(Number(e.target.value)) })} aria-invalid={bad(k)} />
                    </Field>
                  </React.Fragment>
                ))}
              </div>
              <p className="muted small">{w.days === 0 ? t('plans.welcomeOff') : t('plans.welcomeOn', { n: w.days })}</p>
              <div className="row end">
                <Btn disabled={act.busy || keys.some(bad)} onClick={async () => { if (await act.run(() => PUT('plans/free-welcome', w), t('saved'))) load.reload(); }}>
                  {t('save')}
                </Btn>
              </div>
            </>
          )
        }
      </View>
    </div>
  );
}

// ───────────── subscriptions ─────────────

function Subscriptions() {
  const { t } = useT();
  const f = useFmt();
  const act = useAction();
  const [q, setQ] = useState('');
  const [flt, setFlt] = useState({ q: '', status: '', plan: '', provider: '' });
  const [cursor, setCursor] = useState<string | undefined>();
  const summary = useLoad(() => GET<Summary>('subscriptions/summary'));
  const load = useLoad(() => GET<SubList>('subscriptions', { ...flt, cursor }), [flt.q, flt.status, flt.plan, flt.provider, cursor]);
  const tone = (s: string): 'wine' | 'ink' | 'mist' | 'line' => (['ACTIVE', 'GRACE_PERIOD'].includes(s) ? 'wine' : s === 'CANCELLED' ? 'ink' : ['BILLING_RETRY', 'ON_HOLD'].includes(s) ? 'line' : 'mist');
  return (
    <>
      <View load={summary}>
        {(s) => (
          <div className="stats" style={{ marginBottom: 16 }}>
            {(['ACTIVE', 'CANCELLED', 'EXPIRED'] as const).map((k) => (
              <div className="stat" key={k}>
                <span className="stat-v">{f.num(s.byStatus[k] ?? 0)}</span>
                <span className="stat-l">{t(('sm.s.' + k) as Key)}</span>
              </div>
            ))}
            <div className="stat">
              <span className="stat-v">{f.num(s.billingIssues)}</span>
              <span className="stat-l">{t('sm.billing')}</span>
            </div>
            <div className="stat">
              <span className="stat-v">{f.num(s.renewingIn7Days)}</span>
              <span className="stat-l">{t('sm.renewing')}</span>
            </div>
            <div className="stat">
              <span className="stat-v">{f.num(s.endingIn7Days)}</span>
              <span className="stat-l">{t('sm.ending')}</span>
            </div>
          </div>
        )}
      </View>
      <form
        className="filters"
        onSubmit={(e) => {
          e.preventDefault();
          setCursor(undefined);
          setFlt((x) => ({ ...x, q: q.trim() }));
        }}
      >
        <input type="search" placeholder={t('sm.searchSubs')} value={q} onChange={(e) => setQ(e.target.value)} aria-label={t('sm.searchSubs')} maxLength={40} />
        <select value={flt.status} onChange={(e) => (setCursor(undefined), setFlt((x) => ({ ...x, status: e.target.value })))} aria-label={t('col.status')}>
          <option value="">{t('u.allStatuses')}</option>
          {STATUSES.map((s) => (
            <option key={s} value={s}>
              {t(('sm.s.' + s) as Key)}
            </option>
          ))}
        </select>
        <select value={flt.plan} onChange={(e) => (setCursor(undefined), setFlt((x) => ({ ...x, plan: e.target.value })))} aria-label={t('sm.plan')}>
          <option value="">{t('sm.allPlans')}</option>
          {['PLUS', 'PREMIUM', 'PRO_PLUS', 'PRO_PREMIUM'].map((p) => (
            <option key={p} value={p}>
              {p}
            </option>
          ))}
        </select>
        <select value={flt.provider} onChange={(e) => (setCursor(undefined), setFlt((x) => ({ ...x, provider: e.target.value })))} aria-label={t('sm.store')}>
          <option value="">{t('sm.allStores')}</option>
          <option value="APPLE">App Store</option>
          <option value="GOOGLE">Google Play</option>
        </select>
        <Btn type="submit">{t('search')}</Btn>
      </form>
      <View load={load} empty={(d) => d.items.length === 0}>
        {(d) => (
          <>
            <table className="table">
              <thead>
                <tr>
                  <th>{t('col.member')}</th>
                  <th>{t('sm.plan')}</th>
                  <th>{t('col.status')}</th>
                  <th>{t('sm.store')}</th>
                  <th>{t('sm.renews')}</th>
                  <th>{t('sm.verified')}</th>
                  <th />
                </tr>
              </thead>
              <tbody>
                {d.items.map((s) => (
                  <tr key={s.id}>
                    <td>
                      <a href={`#/users/${s.user.id}`}>{s.user.profile?.displayName ?? '—'}</a>
                      <div className="muted small" dir="ltr">
                        {s.user.phoneE164}
                      </div>
                    </td>
                    <td dir="ltr">{s.plan.code}</td>
                    <td>
                      <Badge tone={tone(s.status)}>{t(('sm.s.' + s.status) as Key)}</Badge> {s.sandbox && <Badge tone="mist">{t('sm.sandbox')}</Badge>}
                    </td>
                    <td>{s.provider === 'APPLE' ? 'App Store' : s.provider === 'GOOGLE' ? 'Google Play' : s.provider}</td>
                    <td>
                      {f.day(s.expiresAt)}
                      <div className="muted small">{s.status === 'ACTIVE' ? (s.autoRenew ? t('sm.autoOn') : t('sm.autoOff')) : s.status === 'GRACE_PERIOD' && s.graceUntil ? t('sm.graceUntil', { d: f.day(s.graceUntil) }) : ''}</div>
                    </td>
                    <td className="small">
                      {f.date(s.lastVerifiedAt)}
                      <div className="muted small">{t('sm.payments', { n: s._count.payments })}</div>
                    </td>
                    <td>
                      <Btn
                        kind="ghost"
                        disabled={act.busy}
                        onClick={async () => {
                          if (await act.run(() => POST(`subscriptions/${s.id}/resync`), t('sm.resynced'))) load.reload();
                        }}
                      >
                        {t('sm.resync')}
                      </Btn>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
            <div className="row end">
              {cursor && (
                <Btn kind="ghost" onClick={() => setCursor(undefined)}>
                  {t('sm.first')}
                </Btn>
              )}
              {d.nextCursor && (
                <Btn kind="ghost" onClick={() => setCursor(d.nextCursor ?? undefined)}>
                  {t('sm.more')}
                </Btn>
              )}
            </div>
          </>
        )}
      </View>
    </>
  );
}

// ───────────── page ─────────────

export function PlansPage() {
  const { t } = useT();
  const [tab, setTab] = useState<'plans' | 'features' | 'prices' | 'subs'>('plans');
  const load = useLoad(() => GET<Plan[]>('catalog'));
  const group = (plans: Plan[], pro: boolean) => plans.filter((p) => (pro ? p.code === 'FREE' || p.audience === 'PROFESSIONAL' : p.audience === 'MEMBER'));
  return (
    <Page title={t('nav.plans')}>
      <p className="muted">{t('plans.intro')}</p>
      <div className="tabs" role="tablist">
        {(['plans', 'features', 'prices', 'subs'] as const).map((k) => (
          <button key={k} role="tab" aria-selected={tab === k} className={tab === k ? 'on' : ''} onClick={() => setTab(k)}>
            {t(('sm.tab.' + k) as Key)}
          </button>
        ))}
      </div>
      {tab === 'subs' ? (
        <Subscriptions />
      ) : tab === 'prices' ? (
        <StorePrices />
      ) : (
        <View load={load}>
          {(plans) => (
            <>
              <h2>{t('plans.members')}</h2>
              <div className={tab === 'plans' ? 'stack' : 'grid-3'}>
                {group(plans, false).map((p) => (tab === 'plans' ? <PlanDetails key={p.code} plan={p} onSaved={load.reload} /> : <Features key={p.code} plan={p} keys={MEMBER_KEYS} pro={false} onSaved={load.reload} />))}
              </div>
              {tab === 'features' && <FreeWelcome />}
              <h2>{t('plans.counselors')}</h2>
              <p className="muted small">{t('plans.counselorsIntro')}</p>
              <div className={tab === 'plans' ? 'stack' : 'grid-3'}>
                {group(plans, true)
                  .filter((p) => tab === 'features' || p.code !== 'FREE')
                  .map((p) => (tab === 'plans' ? <PlanDetails key={'pro-' + p.code} plan={p} onSaved={load.reload} /> : <Features key={'pro-' + p.code} plan={p} keys={PRO_KEYS} pro onSaved={load.reload} />))}
              </div>
            </>
          )}
        </View>
      )}
    </Page>
  );
}
