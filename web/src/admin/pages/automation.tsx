import React, { useState } from 'react';
import { GET, POST } from '../api';
import type { Key } from '../i18n';
import { Badge, Btn, go, Page, ReasonDialog, Stat, useAction, useFmt, useLoad, useT, View } from '../ui';

type Overview = {
  openFlags: { kind: string; autoAction: string; count: number }[];
  dormant: number;
  reportHolds: number;
  picksLast24h: number;
  repeatsHeldBack: number;
  rules: { inactiveDays: number; maxAccountsPerDevice: number; holdOnBannedDevice: boolean; holdOnDuplicatePhoto: boolean };
  picks: { count: number; rotationDays: number; hour: number };
  notifications: { messageGapSeconds: number; likeGapMinutes: number; suggestionGapHours: number; newMemberAlerts: boolean };
  autoOpenChat: boolean;
};
type Flag = {
  id: string;
  kind: string;
  autoAction: 'NONE' | 'HIDDEN';
  status: string;
  createdAt: string;
  resolvedAt: string | null;
  details: Record<string, unknown>;
  user: { id: string; status: string; lastActiveAt: string | null; moderationHoldReason: string | null; profile: { displayName: string; countryCode: string } | null };
};
const KINDS = ['', 'BANNED_DEVICE', 'DUPLICATE_PHOTO', 'DUPLICATE_DEVICE'] as const;

/**
 * What runs on its own: the rules in force (changed in Settings), what they
 * did in the last day, and the accounts they flagged for a person to review.
 * Dismissing a flag that put an account on hold lifts that hold; confirming
 * keeps it (suspend or ban from the member page if needed).
 */
export function AutomationPage() {
  const { t } = useT();
  const fmt = useFmt();
  const ov = useLoad(() => GET<Overview>('automation'));
  const [status, setStatus] = useState<'OPEN' | 'CONFIRMED' | 'DISMISSED'>('OPEN');
  const [kind, setKind] = useState('');
  const flags = useLoad(() => GET<{ items: Flag[] }>('automation/flags', { status, ...(kind ? { kind } : {}) }), [status, kind]);
  const act = useAction();
  const [deciding, setDeciding] = useState<{ flag: Flag; decision: 'CONFIRMED' | 'DISMISSED' } | null>(null);
  const yes = (b: boolean) => t(b ? 'auto.on' : 'auto.off');
  return (
    <Page title={t('nav.automation')}>
      <p className="muted">{t('auto.intro')}</p>
      <View load={ov}>
        {(o) => (
          <>
            <div className="stats">
              <Stat label={t('auto.openFlags')} value={fmt.num(o.openFlags.reduce((a, f) => a + f.count, 0))} />
              <Stat label={t('auto.held')} value={fmt.num(o.openFlags.filter((f) => f.autoAction === 'HIDDEN').reduce((a, f) => a + f.count, 0))} />
              <Stat label={t('auto.reportHolds')} value={fmt.num(o.reportHolds)} href="#/reports" />
              <Stat label={t('auto.dormant')} value={fmt.num(o.dormant)} />
              <Stat label={t('auto.picks24')} value={fmt.num(o.picksLast24h)} />
              <Stat label={t('auto.repeats')} value={fmt.num(o.repeatsHeldBack)} />
            </div>
            <div className="grid-2">
              <div className="panel">
                <h2>{t('auto.rulesMatch')}</h2>
                <dl className="kv">
                  <dt>{t('auto.r.autoChat')}</dt><dd>{yes(o.autoOpenChat)}</dd>
                  <dt>{t('auto.r.picks')}</dt><dd>{t('auto.r.picksV', { n: o.picks.count, h: o.picks.hour, d: o.picks.rotationDays })}</dd>
                  <dt>{t('auto.r.newMember')}</dt><dd>{yes(o.notifications.newMemberAlerts)} · {t('auto.r.gapH', { n: o.notifications.suggestionGapHours })}</dd>
                  <dt>{t('auto.r.msgGap')}</dt><dd>{t('auto.r.sec', { n: o.notifications.messageGapSeconds })}</dd>
                  <dt>{t('auto.r.likeGap')}</dt><dd>{t('auto.r.min', { n: o.notifications.likeGapMinutes })}</dd>
                </dl>
              </div>
              <div className="panel">
                <h2>{t('auto.rulesAccounts')}</h2>
                <dl className="kv">
                  <dt>{t('auto.r.inactive')}</dt><dd>{o.rules.inactiveDays ? t('auto.r.days', { n: o.rules.inactiveDays }) : t('auto.off')}</dd>
                  <dt>{t('auto.r.reports')}</dt><dd>{t('auto.r.reportsV')}</dd>
                  <dt>{t('auto.r.device')}</dt><dd>{t('auto.r.deviceV', { n: o.rules.maxAccountsPerDevice })}</dd>
                  <dt>{t('auto.r.banned')}</dt><dd>{yes(o.rules.holdOnBannedDevice)}</dd>
                  <dt>{t('auto.r.photo')}</dt><dd>{yes(o.rules.holdOnDuplicatePhoto)}</dd>
                </dl>
                <p className="muted small">{t('auto.rulesWhere')}</p>
              </div>
            </div>
          </>
        )}
      </View>

      <h2>{t('auto.flags')}</h2>
      <div className="row wrap" role="group" aria-label={t('auto.flags')}>
        {(['OPEN', 'CONFIRMED', 'DISMISSED'] as const).map((s) => (
          <Btn key={s} kind={status === s ? 'dark' : 'ghost'} aria-pressed={status === s} onClick={() => setStatus(s)}>{t(('auto.s.' + s) as Key)}</Btn>
        ))}
        <select value={kind} onChange={(e) => setKind(e.target.value)} aria-label={t('auto.kind')}>
          {KINDS.map((k) => <option key={k} value={k}>{k ? t(('auto.k.' + k) as Key) : t('auto.allKinds')}</option>)}
        </select>
      </div>
      <View load={flags} empty={(d) => d.items.length === 0}>
        {(d) => (
          <table className="table">
            <thead>
              <tr><th>{t('auto.member')}</th><th>{t('auto.kind')}</th><th>{t('auto.did')}</th><th>{t('auto.when')}</th><th /></tr>
            </thead>
            <tbody>
              {d.items.map((f) => (
                <tr key={f.id}>
                  <td>
                    <button className="link" onClick={() => go(`users/${f.user.id}`)}>{f.user.profile?.displayName ?? f.user.id.slice(0, 8)}</button>
                    <div className="muted small">{f.user.status}{f.user.lastActiveAt ? ` · ${fmt.day(f.user.lastActiveAt)}` : ''}</div>
                  </td>
                  <td>
                    {t(('auto.k.' + f.kind) as Key)}
                    <div className="muted small">{t(('auto.kd.' + f.kind) as Key, { n: Number(f.details.devicePeers ?? 0) + 1 })}</div>
                  </td>
                  <td>{f.autoAction === 'HIDDEN' ? <Badge tone="wine">{t('auto.didHold')}</Badge> : <Badge>{t('auto.didFlag')}</Badge>}</td>
                  <td>{fmt.date(f.createdAt)}</td>
                  <td className="row">
                    {f.status === 'OPEN' ? (
                      <>
                        <Btn kind="ghost" disabled={act.busy} onClick={() => setDeciding({ flag: f, decision: 'DISMISSED' })}>{t(f.autoAction === 'HIDDEN' ? 'auto.dismissLift' : 'auto.dismiss')}</Btn>
                        <Btn kind="dark" disabled={act.busy} onClick={() => setDeciding({ flag: f, decision: 'CONFIRMED' })}>{t('auto.confirm')}</Btn>
                      </>
                    ) : (
                      <span className="muted small">{fmt.date(f.resolvedAt)}</span>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </View>
      {deciding && (
        <ReasonDialog
          title={t(deciding.decision === 'DISMISSED' ? 'auto.dismissTitle' : 'auto.confirmTitle')}
          confirm={t(deciding.decision === 'DISMISSED' ? 'auto.dismiss' : 'auto.confirm')}
          min={3}
          onClose={() => setDeciding(null)}
          onSubmit={(note) =>
            act.run(async () => {
              await POST(`automation/flags/${deciding.flag.id}/resolve`, { decision: deciding.decision, note });
              setDeciding(null);
              flags.reload();
              ov.reload();
            }, t('saved'))
          }
        />
      )}
    </Page>
  );
}
