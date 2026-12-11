import React, { useEffect, useState } from 'react';
import { GET, PUT } from '../api';
import type { Key } from '../i18n';
import { Badge, Btn, Field, Page, useAction, useLoad, useT, View } from '../ui';

type Range = { min: number; max: number; fallback: number };
type Res = {
  values: Record<string, number | string>;
  ranges: Record<string, Range>;
  last24h: { sent: number; verified: number; locked: number; expired: number; successRate: number | null };
};

const NUM_KEYS = ['otp.ttlSeconds', 'otp.resendCooldownSeconds', 'otp.maxVerifyAttempts', 'otp.perPhoneMaxRequests', 'otp.perPhoneWindowSeconds', 'otp.perIpMaxRequests', 'otp.perIpWindowSeconds'] as const;
const DOMAIN = /^(?=.{3,63}$)([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}$/;

/** Sign-in codes: how long a code lives, how often it can be asked, and the SMS autofill line. */
export function OtpPage() {
  const { t } = useT();
  const load = useLoad(() => GET<Res>('otp'));
  const act = useAction();
  const [v, setV] = useState<Record<string, number | string> | null>(null);
  useEffect(() => {
    if (load.data) setV({ ...load.data.values });
  }, [load.data]);

  const bad = (k: string, r?: Range) => {
    if (!v) return true;
    if (k === 'otp.smsDomain') return !DOMAIN.test(String(v[k] ?? ''));
    const n = Number(v[k]);
    return !r || !Number.isInteger(n) || n < r.min || n > r.max;
  };
  const combo = v ? Number(v['otp.resendCooldownSeconds']) >= Number(v['otp.ttlSeconds']) : false;

  return (
    <Page title={t('nav.otp')}>
      <p className="muted">{t('otp.intro')}</p>
      <View load={load}>
        {(d) =>
          v && (
            <div className="grid-2">
              <div className="panel">
                <h2>{t('otp.rules')}</h2>
                <div className="row wrap">
                  {NUM_KEYS.map((k) => (
                    <React.Fragment key={k}>
                    <Field label={t(('otp.k.' + k.slice(4)) as Key)} hint={t('ads.range', { a: d.ranges[k].min, b: d.ranges[k].max })}>
                      <input type="number" min={d.ranges[k].min} max={d.ranges[k].max} value={v[k]} onChange={(e) => setV({ ...v, [k]: Math.trunc(Number(e.target.value)) })} aria-invalid={bad(k, d.ranges[k])} />
                    </Field>
                    </React.Fragment>
                  ))}
                </div>
                {combo && <p className="err">{t('otp.combo')}</p>}
                <h3>{t('otp.autofill')}</h3>
                <Field label={t('otp.k.smsDomain')} hint={t('otp.domainHint')}>
                  <input dir="ltr" value={String(v['otp.smsDomain'] ?? '')} maxLength={63} onChange={(e) => setV({ ...v, 'otp.smsDomain': e.target.value.trim().toLowerCase() })} aria-invalid={bad('otp.smsDomain')} />
                </Field>
                <p className="muted small" dir="auto">
                  {t('otp.preview')}: <code dir="ltr">{`… 246810 …  @${v['otp.smsDomain']} #246810`}</code>
                </p>
                <div className="row end">
                  <Btn
                    disabled={act.busy || combo || NUM_KEYS.some((k) => bad(k, d.ranges[k])) || bad('otp.smsDomain')}
                    onClick={async () => {
                      const ok = await act.run(() => PUT('otp', { values: v }), t('saved'));
                      if (ok) load.reload();
                    }}
                  >
                    {t('save')}
                  </Btn>
                </div>
              </div>
              <div className="panel">
                <h2>{t('otp.last24h')}</h2>
                <dl className="kv">
                  <dt>{t('otp.sent')}</dt>
                  <dd>{d.last24h.sent}</dd>
                  <dt>{t('otp.verified')}</dt>
                  <dd>
                    {d.last24h.verified} {d.last24h.successRate != null && <Badge tone={d.last24h.successRate >= 70 ? 'ink' : 'wine'}>{d.last24h.successRate}%</Badge>}
                  </dd>
                  <dt>{t('otp.locked')}</dt>
                  <dd>{d.last24h.locked}</dd>
                  <dt>{t('otp.expired')}</dt>
                  <dd>{d.last24h.expired}</dd>
                </dl>
                <p className="muted small">{t('otp.security')}</p>
              </div>
            </div>
          )
        }
      </View>
    </Page>
  );
}
