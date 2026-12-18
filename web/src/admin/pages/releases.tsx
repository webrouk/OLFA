import React, { useEffect, useState } from 'react';
import { GET, PUT } from '../api';
import { Badge, Btn, Field, Page, useAction, useLoad, useT, View } from '../ui';

type Release = { version: string; build: number; minBuild: number; releasedAt: string; notes: { ar: string; en: string; fr: string }; storeUrl: string };
type Res = Record<'ios' | 'android', Release>;
const PLATFORMS = ['ios', 'android'] as const;
const VERSION = /^\d{1,3}\.\d{1,3}\.\d{1,3}$/;

/**
 * What is live in each store, and the oldest build that may still be used. The
 * app compares its own build number on start and on resume: below the latest
 * it offers the update; below the minimum it must update before continuing.
 */
export function ReleasesPage() {
  const { t } = useT();
  const load = useLoad(() => GET<Res>('releases'));
  return (
    <Page title={t('nav.releases')}>
      <p className="muted">{t('rel.intro')}</p>
      <View load={load}>{(d) => <div className="grid-2">{PLATFORMS.map((p) => <ReleaseForm key={p} platform={p} value={d[p]} onSaved={load.reload} />)}</div>}</View>
    </Page>
  );
}

function ReleaseForm({ platform, value, onSaved }: { platform: 'ios' | 'android'; value: Release; onSaved: () => void }) {
  const { t } = useT();
  const act = useAction();
  const [v, setV] = useState(value);
  useEffect(() => setV(value), [value]);
  const bad = {
    version: !VERSION.test(v.version),
    build: !Number.isInteger(v.build) || v.build < value.build || v.build < 1,
    minBuild: !Number.isInteger(v.minBuild) || v.minBuild < 1 || v.minBuild > v.build,
    releasedAt: !/^\d{4}-\d{2}-\d{2}$/.test(v.releasedAt),
  };
  const forcing = v.minBuild > value.minBuild;
  return (
    <div className="panel">
      <h2>
        {t(platform === 'ios' ? 'rel.ios' : 'rel.android')} <Badge tone="ink">{value.version} ({value.build})</Badge>
      </h2>
      <div className="row wrap">
        <Field label={t('rel.version')} hint="1.4.0">
          <input dir="ltr" value={v.version} onChange={(e) => setV({ ...v, version: e.target.value.trim() })} aria-invalid={bad.version} />
        </Field>
        <Field label={t('rel.build')} hint={t('rel.buildHint')}>
          <input type="number" min={value.build} value={v.build} onChange={(e) => setV({ ...v, build: Math.trunc(Number(e.target.value)) })} aria-invalid={bad.build} />
        </Field>
        <Field label={t('rel.minBuild')} hint={t('rel.minHint')}>
          <input type="number" min={1} max={v.build} value={v.minBuild} onChange={(e) => setV({ ...v, minBuild: Math.trunc(Number(e.target.value)) })} aria-invalid={bad.minBuild} />
        </Field>
        <Field label={t('rel.date')}>
          <input type="date" value={v.releasedAt} onChange={(e) => setV({ ...v, releasedAt: e.target.value })} aria-invalid={bad.releasedAt} />
        </Field>
      </div>
      <h3>{t('rel.notes')}</h3>
      {(['ar', 'en', 'fr'] as const).map((k) => (
        <Field key={k} label={k.toUpperCase()}>
          <textarea dir={k === 'ar' ? 'rtl' : 'ltr'} rows={2} maxLength={500} value={v.notes[k]} onChange={(e) => setV({ ...v, notes: { ...v.notes, [k]: e.target.value } })} />
        </Field>
      ))}
      <p className="muted small" dir="ltr">
        {v.storeUrl}
      </p>
      {forcing && <p className="err">{t('rel.forceWarn', { n: v.minBuild })}</p>}
      <div className="row end">
        <Btn
          kind={forcing ? 'danger' : 'primary'}
          disabled={act.busy || Object.values(bad).some(Boolean)}
          onClick={async () => {
            const { storeUrl: _ignored, ...body } = v;
            const ok = await act.run(() => PUT('releases/' + platform, body), t('saved'));
            if (ok) onSaved();
          }}
        >
          {t('save')}
        </Btn>
      </div>
    </div>
  );
}
