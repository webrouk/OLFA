import React, { useState } from 'react';
import { GET, POST } from '../api';
import type { Key } from '../i18n';
import { Badge, Btn, Page, Stat, useAction, useFmt, useLoad, useT, View } from '../ui';

type Check = { name: string; status: 'ok' | 'degraded' | 'down'; detail: string; latencyMs?: number };
type Ev = { id: string; kind: string; checkName: string | null; status: string; severity: string | null; title: string; details: Record<string, unknown>; startedAt: string; resolvedAt: string | null };
type Health = { live: { overall: Check['status']; checks: Check[]; at: string }; incidents: Ev[]; events: Ev[]; errors: { route: string; message: string; count: number; lastSeen: string }[] };

const tone = (s: string) => (s === 'ok' ? 'mist' : s === 'degraded' ? 'line' : 'wine') as 'mist' | 'line' | 'wine';

/**
 * System health: live checks (database, Redis, storage, worker heartbeat, queues,
 * API error rate and p95), incidents opened and closed by the monitor (every
 * minute — the team's channel gets an alert for each), the nightly maintenance
 * and daily reports, and the server errors of the last 24 hours.
 */
export function HealthPage() {
  const { t } = useT();
  const fmt = useFmt();
  const load = useLoad(() => GET<Health>('ops/health'));
  const act = useAction();
  return (
    <Page title={t('nav.health')} actions={<Btn kind="ghost" onClick={load.reload}>{t('ops.refresh')}</Btn>}>
      <p className="muted">{t('ops.intro')}</p>
      <View load={load}>
        {(h) => {
          const open = h.incidents.filter((i) => i.status === 'OPEN');
          const lastMaint = h.events.find((e) => e.kind === 'MAINTENANCE');
          return (
            <>
              <div className="stats">
                <Stat label={t('ops.overall')} value={<Badge tone={tone(h.live.overall)}>{t(('ops.st.' + h.live.overall) as Key)}</Badge>} />
                <Stat label={t('ops.openIncidents')} value={fmt.num(open.length)} />
                <Stat label={t('ops.errors24')} value={fmt.num(h.errors.reduce((a, e) => a + e.count, 0))} />
                <Stat label={t('ops.lastMaint')} value={lastMaint ? fmt.date(lastMaint.startedAt) : '—'} />
              </div>
              <div className="panel">
                <h2>{t('ops.checks')} <span className="muted small">{fmt.date(h.live.at)}</span></h2>
                <table className="table">
                  <thead><tr><th>{t('ops.check')}</th><th>{t('ops.status')}</th><th>{t('ops.detail')}</th></tr></thead>
                  <tbody>
                    {h.live.checks.map((c) => (
                      <tr key={c.name}><td dir="ltr">{c.name}</td><td><Badge tone={tone(c.status)}>{t(('ops.st.' + c.status) as Key)}</Badge></td><td dir="ltr" className="small">{c.detail}</td></tr>
                    ))}
                  </tbody>
                </table>
              </div>
              <div className="grid-2">
                <div className="panel">
                  <h2>{t('ops.incidents')}</h2>
                  {h.incidents.length === 0 ? <p className="muted">{t('ops.noIncidents')}</p> : (
                    <table className="table"><tbody>
                      {h.incidents.map((i) => (
                        <tr key={i.id}>
                          <td dir="ltr">{i.checkName}</td>
                          <td><Badge tone={i.status === 'OPEN' ? 'wine' : 'mist'}>{t(i.status === 'OPEN' ? 'ops.ongoing' : 'ops.resolved')}</Badge></td>
                          <td className="small">{fmt.date(i.startedAt)}{i.resolvedAt ? ` → ${fmt.date(i.resolvedAt)}` : ''}</td>
                        </tr>
                      ))}
                    </tbody></table>
                  )}
                </div>
                <div className="panel">
                  <h2>{t('ops.events')}</h2>
                  <table className="table"><tbody>
                    {h.events.map((e) => (
                      <tr key={e.id}><td><Badge>{t(('ops.k.' + e.kind) as Key)}</Badge></td><td className="small" dir="ltr">{e.title}</td><td className="small">{fmt.date(e.startedAt)}</td></tr>
                    ))}
                  </tbody></table>
                  <div className="row end">
                    <Btn kind="dark" disabled={act.busy} onClick={() => act.run(() => POST('ops/maintenance/run'), t('ops.maintQueued'))}>{t('ops.runMaint')}</Btn>
                  </div>
                </div>
              </div>
              <div className="panel">
                <h2>{t('ops.errorsTitle')}</h2>
                {h.errors.length === 0 ? <p className="muted">{t('ops.noErrors')}</p> : (
                  <table className="table">
                    <thead><tr><th>{t('ops.where')}</th><th>{t('ops.message')}</th><th>{t('ops.count')}</th><th>{t('ops.lastSeen')}</th></tr></thead>
                    <tbody>{h.errors.map((e, i) => <tr key={i}><td dir="ltr" className="small">{e.route}</td><td dir="ltr" className="small">{e.message}</td><td>{fmt.num(e.count)}</td><td className="small">{fmt.date(e.lastSeen)}</td></tr>)}</tbody>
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

type Case = {
  id: string; source: 'TICKET' | 'REPORT' | 'DISPUTE'; sourceId: string; kind: string; severity: 'LOW' | 'MEDIUM' | 'HIGH' | 'CRITICAL'; route: 'AUTO' | 'HUMAN';
  autoAnswer: string | null; reasons: string[]; slaDueAt: string; firstResponseAt: string | null; escalations: number; status: string; createdAt: string;
  assignee: { id: string; name: string } | null; member: { id: string; profile: { displayName: string } | null } | null; subjectUser: { id: string; profile: { displayName: string } | null } | null;
};
const SRC_LINK: Record<Case['source'], (c: Case) => string> = { TICKET: (c) => `#/support/${c.sourceId}`, REPORT: () => '#/reports', DISPUTE: () => '#/disputes' };
const SEV_TONE: Record<Case['severity'], 'wine' | 'ink' | 'line' | 'mist'> = { CRITICAL: 'wine', HIGH: 'ink', MEDIUM: 'line', LOW: 'mist' };

/**
 * Complaints center: every support request, report and consultation dispute,
 * classified by kind and severity with its reply deadline. Simple questions were
 * answered automatically; the rest are assigned to the least busy team member
 * who can handle them. Overdue cases rise one level by themselves.
 */
export function CasesPage() {
  const { t } = useT();
  const fmt = useFmt();
  const [status, setStatus] = useState<'OPEN' | 'CLOSED'>('OPEN');
  const [mine, setMine] = useState(false);
  const load = useLoad(() => GET<{ items: Case[] }>('ops/cases', { status, mine: String(mine) }), [status, mine]);
  const act = useAction();
  const due = (c: Case) => {
    if (c.firstResponseAt) return <span className="muted small">{t('cs.replied')}</span>;
    const m = Math.round((new Date(c.slaDueAt).getTime() - Date.now()) / 60000);
    return m < 0 ? <Badge tone="wine">{t('cs.overdue', { n: Math.abs(Math.round(m / 60)) })}</Badge> : <span className="small">{m < 120 ? t('cs.inMin', { n: m }) : t('cs.inH', { n: Math.round(m / 60) })}</span>;
  };
  return (
    <Page title={t('nav.cases')}>
      <p className="muted">{t('cs.intro')}</p>
      <div className="row wrap">
        {(['OPEN', 'CLOSED'] as const).map((s) => <Btn key={s} kind={status === s ? 'dark' : 'ghost'} aria-pressed={status === s} onClick={() => setStatus(s)}>{t(('cs.s.' + s) as Key)}</Btn>)}
        <label className="row small"><input type="checkbox" checked={mine} onChange={(e) => setMine(e.target.checked)} /> {t('cs.mine')}</label>
      </div>
      <View load={load} empty={(d) => d.items.length === 0}>
        {(d) => (
          <>
            <div className="stats">
              {(['CRITICAL', 'HIGH', 'MEDIUM', 'LOW'] as const).map((s) => <Stat key={s} label={t(('cs.sev.' + s) as Key)} value={fmt.num(d.items.filter((c) => c.severity === s).length)} />)}
            </div>
            <table className="table">
              <thead><tr><th>{t('cs.severity')}</th><th>{t('cs.case')}</th><th>{t('cs.who')}</th><th>{t('cs.route')}</th><th>{t('cs.due')}</th><th>{t('cs.assignee')}</th><th /></tr></thead>
              <tbody>
                {d.items.map((c) => (
                  <tr key={c.id}>
                    <td><Badge tone={SEV_TONE[c.severity]}>{t(('cs.sev.' + c.severity) as Key)}</Badge>{c.escalations > 0 && <div className="muted small">{t('cs.raised', { n: c.escalations })}</div>}</td>
                    <td><a href={SRC_LINK[c.source](c)}>{t(('cs.src.' + c.source) as Key)} · {t(('cs.k.' + c.kind) as Key)}</a><div className="muted small">{fmt.date(c.createdAt)}</div></td>
                    <td className="small">{c.member?.profile?.displayName ?? '—'}{c.subjectUser ? <> → {c.subjectUser.profile?.displayName ?? '—'}</> : null}</td>
                    <td>{c.route === 'AUTO' ? <Badge>{t('cs.auto')}</Badge> : <Badge tone="ink">{t('cs.human')}</Badge>}</td>
                    <td>{due(c)}</td>
                    <td className="small">{c.assignee?.name ?? '—'}</td>
                    <td>{c.status === 'OPEN' && <Btn kind="ghost" disabled={act.busy} onClick={() => act.run(async () => { await POST(`ops/cases/${c.id}/take`); load.reload(); }, t('saved'))}>{t('cs.take')}</Btn>}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </>
        )}
      </View>
    </Page>
  );
}
