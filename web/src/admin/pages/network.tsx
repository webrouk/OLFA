import React, { useEffect, useState } from 'react';
import { api, DEL, GET, POST, PUT } from '../api';
import type { Key } from '../i18n';
import { Badge, Btn, Field, Page, Stat, useAction, useFmt, useLoad, useT, View } from '../ui';

type Kind = 'VPN' | 'TOR' | 'PROXY' | 'DATACENTER' | 'BOT';
const KINDS: Kind[] = ['VPN', 'TOR', 'PROXY', 'DATACENTER', 'BOT'];
type Policy = { mode: 'off' | 'flag' | 'block'; block: Record<Kind, boolean>; exemptAdmins: boolean; allowUsers: string[]; burstPerMinute: number; banMinutes: number; locationCheck: boolean };
type Ev = { id: string; at: string; action: 'FLAG' | 'BLOCK' | 'PAUSE'; kinds: Kind[]; signals: string[]; score: number; country: string | null; ipPrefix: string; route: string; userId: string | null; isAdmin: boolean };
type Overview = {
  policy: Policy;
  lists: { source: string; kind: string; count: number }[];
  listsRefreshed: { at: string; out: Record<string, number | string> } | null;
  last24h: { action: string; kind: string; n: number }[];
  countries: { country: string | null; n: number }[];
  daily: { day: string; blocked: number; flagged: number }[];
  recent: Ev[];
  flags: { id: string; userId: string; kind: string; details: Record<string, unknown>; createdAt: string }[];
};
type Range = { id: string; cidr: string; kind: string; label: string | null; created_at: string; expires_at: string | null };
type TestResult = { ip: string; prefix: string; private: boolean; matches: { kind: string; label?: string }[]; classification: { kinds: Kind[]; signals: string[]; score: number; country: string | null }; member: { action: string; reason: string | null }; admin: { action: string; reason: string | null } };

const actTone = (a: string) => (a === 'BLOCK' || a === 'PAUSE' ? 'wine' : 'line') as 'wine' | 'line';

/**
 * Network security: VPN, Tor, proxy, data-center and scripted connections are
 * refused (or only recorded) by the policy below; addresses are kept as a
 * readable /24 prefix only. Location checks raise flags for a person to look
 * at — they never block on their own.
 */
export function NetworkPage() {
  const { t } = useT();
  const fmt = useFmt();
  const load = useLoad(() => GET<Overview>('network'));
  const ranges = useLoad(() => GET<Range[]>('network/ranges'));
  const act = useAction();
  const [policy, setPolicy] = useState<Policy | null>(null);
  const [nr, setNr] = useState({ cidr: '', kind: 'ALLOW', label: '', days: '' });
  const [ip, setIp] = useState('');
  const [test, setTest] = useState<TestResult | null>(null);
  const [allow, setAllow] = useState('');
  useEffect(() => {
    if (load.data) {
      setPolicy(load.data.policy);
      setAllow(load.data.policy.allowUsers.join('\n'));
    }
  }, [load.data]);

  return (
    <Page
      title={t('nav.network')}
      actions={
        <>
          <Btn kind="ghost" onClick={() => act.run(() => POST('network/lists/refresh', {}), t('net.refreshQueued'))}>{t('net.refreshLists')}</Btn>
          <Btn kind="ghost" onClick={load.reload}>{t('ops.refresh')}</Btn>
        </>
      }
    >
      <p className="muted">{t('net.intro')}</p>
      <View load={load}>
        {(o) => {
          const sum = (pred: (r: { action: string }) => boolean) => o.last24h.filter(pred).reduce((a, r) => a + r.n, 0);
          const byKind = (k: string) => o.last24h.filter((r) => r.kind === k && r.action !== 'FLAG').reduce((a, r) => a + r.n, 0);
          const listCount = (src: string) => o.lists.filter((l) => l.source === src).reduce((a, l) => a + l.count, 0);
          return (
            <>
              <div className="stats">
                <Stat label={t('net.mode')} value={<Badge tone={o.policy.mode === 'block' ? 'wine' : o.policy.mode === 'flag' ? 'line' : 'mist'}>{t(('net.mode.' + o.policy.mode) as Key)}</Badge>} />
                <Stat label={t('net.blocked24')} value={fmt.num(sum((r) => r.action !== 'FLAG'))} />
                <Stat label={t('net.flagged24')} value={fmt.num(sum((r) => r.action === 'FLAG'))} />
                <Stat label={t('net.openFlags')} value={fmt.num(o.flags.length)} />
              </div>

              {policy && (
                <div className="panel">
                  <h2>{t('net.policy')}</h2>
                  <div className="row wrap">
                    <Field label={t('net.mode')}>
                      <select value={policy.mode} onChange={(e) => setPolicy({ ...policy, mode: e.target.value as Policy['mode'] })}>
                        {(['block', 'flag', 'off'] as const).map((m) => <option key={m} value={m}>{t(('net.mode.' + m) as Key)}</option>)}
                      </select>
                    </Field>
                    <Field label={t('net.burst')} hint={t('net.burstHint')}>
                      <input type="number" min={60} max={100000} value={policy.burstPerMinute} onChange={(e) => setPolicy({ ...policy, burstPerMinute: Math.trunc(Number(e.target.value)) })} />
                    </Field>
                    <Field label={t('net.pause')} hint={t('net.pauseHint')}>
                      <input type="number" min={1} max={1440} value={policy.banMinutes} onChange={(e) => setPolicy({ ...policy, banMinutes: Math.trunc(Number(e.target.value)) })} />
                    </Field>
                  </div>
                  <h3>{t('net.refuse')}</h3>
                  <div className="row wrap">
                    {KINDS.map((k) => (
                      <label className="inline" key={k}>
                        <input type="checkbox" checked={policy.block[k]} disabled={policy.mode !== 'block'} onChange={(e) => setPolicy({ ...policy, block: { ...policy.block, [k]: e.target.checked } })} />
                        {t(('net.k.' + k) as Key)}
                      </label>
                    ))}
                  </div>
                  <div className="row wrap" style={{ marginTop: 10 }}>
                    <label className="inline"><input type="checkbox" checked={policy.exemptAdmins} onChange={(e) => setPolicy({ ...policy, exemptAdmins: e.target.checked })} />{t('net.exemptAdmins')}</label>
                    <label className="inline"><input type="checkbox" checked={policy.locationCheck} onChange={(e) => setPolicy({ ...policy, locationCheck: e.target.checked })} />{t('net.locationCheck')}</label>
                  </div>
                  <Field label={t('net.allowUsers')} hint={t('net.allowUsersHint')}>
                    <textarea dir="ltr" rows={3} value={allow} onChange={(e) => setAllow(e.target.value)} />
                  </Field>
                  <div className="row end">
                    <Btn
                      disabled={act.busy}
                      onClick={async () => {
                        const allowUsers = allow.split(/[\s,]+/).map((x) => x.trim()).filter(Boolean);
                        const ok = await act.run(() => PUT('network/policy', { ...policy, allowUsers }), t('saved'));
                        if (ok) load.reload();
                      }}
                    >
                      {t('save')}
                    </Btn>
                  </div>
                  <p className="muted small">{t('net.honest')}</p>
                </div>
              )}

              <div className="grid-2">
                <div className="panel">
                  <h2>{t('net.byKind')}</h2>
                  <ul className="bars">
                    {KINDS.map((k) => {
                      const n = byKind(k);
                      const max = Math.max(1, ...KINDS.map(byKind));
                      return (
                        <li key={k}><span className="bar-l">{t(('net.k.' + k) as Key)}</span><span className="bar-t"><span className="bar-f" style={{ width: `${Math.round((100 * n) / max)}%` }} /></span><span className="bar-v" dir="ltr">{fmt.num(n)}</span></li>
                      );
                    })}
                  </ul>
                  {o.countries.length > 0 && (
                    <p className="muted small" style={{ marginTop: 10 }}>{t('net.countries')}: <span dir="ltr">{o.countries.map((c) => `${c.country ?? '??'} ${c.n}`).join(' · ')}</span></p>
                  )}
                </div>
                <div className="panel">
                  <h2>{t('net.lists')}</h2>
                  <table className="table"><tbody>
                    {[['TOR_LIST', 'net.k.TOR'], ['VPN_LIST', 'net.k.VPN'], ['DC_LIST', 'net.k.DATACENTER'], ['MANUAL', 'net.manual']].map(([src, k]) => (
                      <tr key={src}><td>{t(k as Key)}</td><td dir="ltr">{fmt.num(listCount(src))}</td></tr>
                    ))}
                  </tbody></table>
                  <p className="muted small">{o.listsRefreshed ? `${t('net.refreshed')} ${fmt.date(o.listsRefreshed.at)}` : t('net.neverRefreshed')}</p>
                  {o.listsRefreshed && Object.entries(o.listsRefreshed.out).some(([, v]) => typeof v === 'string') && (
                    <p className="err small" dir="ltr">{Object.entries(o.listsRefreshed.out).filter(([, v]) => typeof v === 'string').map(([k, v]) => `${k}: ${v}`).join(' · ')}</p>
                  )}
                </div>
              </div>

              <div className="panel">
                <h2>{t('net.test')}</h2>
                <div className="row wrap">
                  <input dir="ltr" placeholder="203.0.113.7" value={ip} onChange={(e) => setIp(e.target.value.trim())} style={{ maxWidth: 260 }} />
                  <Btn kind="ghost" disabled={!ip || act.busy} onClick={() => act.run(async () => setTest(await POST<TestResult>('network/test', { ip })))}>{t('net.check')}</Btn>
                </div>
                {test && (
                  <table className="table" style={{ marginTop: 10 }}><tbody>
                    <tr><td>{t('net.prefix')}</td><td dir="ltr">{test.prefix}{test.private ? ` · ${t('net.private')}` : ''}</td></tr>
                    <tr><td>{t('net.kinds')}</td><td>{test.classification.kinds.length ? test.classification.kinds.map((k) => <Badge key={k} tone="wine">{t(('net.k.' + k) as Key)}</Badge>) : <Badge tone="mist">{t('net.clean')}</Badge>}</td></tr>
                    <tr><td>{t('net.score')}</td><td dir="ltr">{test.classification.score} · {test.classification.country ?? '—'}</td></tr>
                    <tr><td>{t('net.forMember')}</td><td><Badge tone={actTone(test.member.action)}>{t(('net.a.' + test.member.action) as Key)}</Badge></td></tr>
                    <tr><td>{t('net.forAdmin')}</td><td><Badge tone={actTone(test.admin.action)}>{t(('net.a.' + test.admin.action) as Key)}</Badge></td></tr>
                    <tr><td>{t('net.signals')}</td><td dir="ltr" className="small">{test.classification.signals.join(', ') || '—'}</td></tr>
                  </tbody></table>
                )}
              </div>

              <div className="panel">
                <h2>{t('net.ranges')}</h2>
                <p className="muted small">{t('net.rangesIntro')}</p>
                <div className="row wrap">
                  <input dir="ltr" placeholder="203.0.113.0/24" value={nr.cidr} onChange={(e) => setNr({ ...nr, cidr: e.target.value.trim() })} style={{ maxWidth: 220 }} aria-label="CIDR" />
                  <select value={nr.kind} onChange={(e) => setNr({ ...nr, kind: e.target.value })} aria-label={t('net.kinds')}>
                    {['ALLOW', 'VPN', 'PROXY', 'DATACENTER', 'TOR'].map((k) => <option key={k} value={k}>{t(('net.k.' + k) as Key)}</option>)}
                  </select>
                  <input placeholder={t('net.label')} value={nr.label} maxLength={80} onChange={(e) => setNr({ ...nr, label: e.target.value })} style={{ maxWidth: 200 }} />
                  <input type="number" min={1} max={3650} placeholder={t('net.days')} value={nr.days} onChange={(e) => setNr({ ...nr, days: e.target.value })} style={{ maxWidth: 110 }} aria-label={t('net.days')} />
                  <Btn
                    disabled={!nr.cidr || act.busy}
                    onClick={async () => {
                      const ok = await act.run(() => POST('network/ranges', { cidr: nr.cidr, kind: nr.kind, ...(nr.label ? { label: nr.label } : {}), ...(nr.days ? { days: Math.trunc(Number(nr.days)) } : {}) }), t('saved'));
                      if (ok) { setNr({ cidr: '', kind: 'ALLOW', label: '', days: '' }); ranges.reload(); }
                    }}
                  >
                    {t('net.add')}
                  </Btn>
                </div>
                <View load={ranges} empty={(r) => r.length === 0}>
                  {(rs) => (
                    <table className="table" style={{ marginTop: 10 }}>
                      <tbody>
                        {rs.map((r) => (
                          <tr key={r.id}>
                            <td dir="ltr">{r.cidr}</td>
                            <td><Badge tone={r.kind === 'ALLOW' ? 'ink' : 'wine'}>{t(('net.k.' + r.kind) as Key)}</Badge></td>
                            <td>{r.label ?? ''}</td>
                            <td className="small">{r.expires_at ? `${t('net.until')} ${fmt.day(r.expires_at)}` : t('net.permanent')}</td>
                            <td><Btn kind="ghost" onClick={async () => { if (await act.run(() => DEL(`network/ranges/${r.id}`), t('saved'))) ranges.reload(); }}>{t('remove')}</Btn></td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  )}
                </View>
              </div>

              {o.flags.length > 0 && (
                <div className="panel">
                  <h2>{t('net.flags')}</h2>
                  <p className="muted small">{t('net.flagsIntro')}</p>
                  <table className="table"><tbody>
                    {o.flags.map((f) => (
                      <tr key={f.id}>
                        <td><a href={`#/users/${f.userId}`}>{t(('net.f.' + f.kind) as Key)}</a></td>
                        <td dir="ltr" className="small">{Object.entries(f.details).map(([k, v]) => `${k}: ${Array.isArray(v) ? v.join('/') : String(v)}`).join(' · ')}</td>
                        <td className="small">{fmt.date(f.createdAt)}</td>
                      </tr>
                    ))}
                  </tbody></table>
                </div>
              )}

              <div className="panel">
                <h2>{t('net.recent')}</h2>
                {o.recent.length === 0 ? <p className="muted">{t('net.none')}</p> : (
                  <table className="table">
                    <thead><tr><th>{t('net.when')}</th><th>{t('net.action')}</th><th>{t('net.kinds')}</th><th>{t('net.prefix')}</th><th>{t('net.route')}</th></tr></thead>
                    <tbody>
                      {o.recent.map((e) => (
                        <tr key={e.id}>
                          <td className="small">{fmt.date(e.at)}</td>
                          <td><Badge tone={actTone(e.action)}>{t(('net.a.' + e.action) as Key)}</Badge>{e.isAdmin ? <span className="muted small"> · {t('net.team')}</span> : null}</td>
                          <td>{e.kinds.map((k) => t(('net.k.' + k) as Key)).join(' · ') || '—'}</td>
                          <td dir="ltr" className="small">{e.ipPrefix} {e.country ?? ''}</td>
                          <td dir="ltr" className="small">{e.route}</td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                )}
              </div>
            </>
          );
        }}
      </View>
    </Page>
  );
}

type Monitoring = {
  days: number;
  configured: boolean;
  uptime: { name: string; url: string; pct: number | null; p95: number | null; certDays: number | null; state: 'up' | 'down' | 'unknown'; last: { at: string; ok: boolean; ms: number; status: number | null; error: string | null } | null; hours: (number | null)[] }[];
  incidents: number;
  api: { requests: number; errors: number; p95: number | null };
  vitals: { metric: string; p75: number | null; samples: number }[];
  pages: { page: string; lcpP75: number | null; samples: number }[];
  serverErrors: { route: string; message: string; count: number }[];
  appErrors: { route: string; message: string; count: number }[];
  network: { blocked: number; flagged: number };
  reports: { id: string; title: string; startedAt: string; details: { text?: string; worst?: string } }[];
};
const LIMIT: Record<string, [number, number]> = { LCP: [2500, 4000], INP: [200, 500], CLS: [0.1, 0.25], FCP: [1800, 3000], TTFB: [800, 1800] };
const rate = (m: string, v: number) => (v <= LIMIT[m][0] ? 'good' : v <= LIMIT[m][1] ? 'ni' : 'poor');

/**
 * Monitoring: the site and the API checked from outside every 5 minutes,
 * the API's own figures, page speed measured in visitors' browsers, errors
 * from the server and the app, and the developer's reports.
 */
export function MonitoringPage() {
  const { t } = useT();
  const fmt = useFmt();
  const [days, setDays] = useState<'1' | '7'>('1');
  const load = useLoad(() => GET<Monitoring>('ops/monitoring', { days }), [days]);
  const act = useAction();
  return (
    <Page
      title={t('nav.monitoring')}
      actions={
        <>
          <select value={days} onChange={(e) => setDays(e.target.value as '1' | '7')} aria-label={t('mon.period')}>
            <option value="1">{t('mon.day')}</option>
            <option value="7">{t('mon.week')}</option>
          </select>
          <Btn kind="ghost" onClick={() => act.run(() => api('POST', 'ops/report', {}, { days }), t('mon.reportQueued'))}>{t('mon.sendReport')}</Btn>
        </>
      }
    >
      <p className="muted">{t('mon.intro')}</p>
      <View load={load}>
        {(m) => (
          <>
            <div className="stats">
              <Stat label={t('mon.uptime')} value={m.uptime.length ? `${Math.min(...m.uptime.map((u) => u.pct ?? 100))}%` : '—'} />
              <Stat label={t('mon.incidents')} value={fmt.num(m.incidents)} />
              <Stat label={t('mon.apiErr')} value={m.api.requests ? `${((100 * m.api.errors) / m.api.requests).toFixed(2)}%` : '—'} />
              <Stat label={t('mon.apiP95')} value={m.api.p95 == null ? '—' : `${m.api.p95} ms`} />
            </div>
            <div className="panel">
              <h2>{t('mon.outside')}</h2>
              {!m.configured ? <p className="note small">{t('mon.notConfigured')}</p> : (
                <table className="table">
                  <thead><tr><th>{t('mon.target')}</th><th>{t('mon.state')}</th><th>{t('mon.uptime')}</th><th>p95</th><th>{t('mon.cert')}</th><th>{t('mon.hours')}</th></tr></thead>
                  <tbody>
                    {m.uptime.map((u) => (
                      <tr key={u.name}>
                        <td><b>{u.name}</b><div dir="ltr" className="muted small">{u.url}</div></td>
                        <td><Badge tone={u.state === 'down' ? 'wine' : u.state === 'up' ? 'ink' : 'mist'}>{t(('mon.s.' + u.state) as Key)}</Badge>{u.last && !u.last.ok ? <div className="err small" dir="ltr">{u.last.error}</div> : null}</td>
                        <td dir="ltr">{u.pct ?? '—'}%</td>
                        <td dir="ltr">{u.p95 == null ? '—' : `${u.p95} ms`}</td>
                        <td dir="ltr">{u.certDays == null ? '—' : <span className={u.certDays < 14 ? 'err' : ''}>{u.certDays} d</span>}</td>
                        <td><span className="strip" aria-label={t('mon.hours')}>{u.hours.map((h, i) => <i key={i} className={h == null ? 'n' : h === 1 ? 'ok' : h === 0 ? 'bad' : 'part'} />)}</span></td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              )}
            </div>
            <div className="grid-2">
              <div className="panel">
                <h2>{t('mon.vitals')}</h2>
                <table className="table"><tbody>
                  {m.vitals.map((v) => (
                    <tr key={v.metric}>
                      <td dir="ltr"><b>{v.metric}</b></td>
                      <td dir="ltr">{v.p75 == null ? '—' : v.metric === 'CLS' ? v.p75.toFixed(3) : `${Math.round(v.p75)} ms`}</td>
                      <td>{v.p75 == null ? null : <Badge tone={rate(v.metric, v.p75) === 'good' ? 'ink' : rate(v.metric, v.p75) === 'ni' ? 'line' : 'wine'}>{t(('mon.r.' + rate(v.metric, v.p75)) as Key)}</Badge>}</td>
                      <td className="muted small">{fmt.num(v.samples)}</td>
                    </tr>
                  ))}
                </tbody></table>
                <p className="muted small">{t('mon.vitalsNote')}</p>
              </div>
              <div className="panel">
                <h2>{t('mon.errors')}</h2>
                {[...m.serverErrors.map((e) => ({ ...e, src: 'API' })), ...m.appErrors.map((e) => ({ ...e, src: t('mon.app') }))].sort((a, b) => b.count - a.count).slice(0, 12).map((e, i) => (
                  <div key={i} className="small" style={{ padding: '6px 0', borderBottom: '1px solid var(--mist)' }}>
                    <Badge tone="mist">{e.src}</Badge> <b dir="ltr">{e.route}</b> ×{e.count}<div className="muted" dir="ltr">{e.message}</div>
                  </div>
                ))}
                {!m.serverErrors.length && !m.appErrors.length && <p className="muted">{t('mon.noErrors')}</p>}
                <p className="muted small" style={{ marginTop: 8 }}>{t('mon.network')}: {fmt.num(m.network.blocked)} / {fmt.num(m.network.flagged)}</p>
              </div>
            </div>
            <div className="panel">
              <h2>{t('mon.reports')}</h2>
              <p className="muted small">{t('mon.reportsIntro')}</p>
              {m.reports.length === 0 ? <p className="muted">{t('mon.noReports')}</p> : m.reports.map((r) => (
                <details key={r.id}>
                  <summary>{r.title} <span className="muted small">{fmt.date(r.startedAt)}</span></summary>
                  <pre dir="ltr" className="small" style={{ whiteSpace: 'pre-wrap' }}>{r.details.text ?? ''}</pre>
                </details>
              ))}
            </div>
          </>
        )}
      </View>
    </Page>
  );
}
