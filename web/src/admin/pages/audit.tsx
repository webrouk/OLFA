import React, { useState } from 'react';
import { GET } from '../api';
import { Btn, Field, Page, useFmt, useLoad, useT, View } from '../ui';

type Entry = { id: string; actorType: string; actorId: string | null; actorName: string | null; action: string; entityType: string; entityId: string; reason: string | null; createdAt: string };
type Res = { items: Entry[]; next: string | null };

/** Who did what, newest first (admin actions, member actions that matter, system jobs). */
export function AuditPage() {
  const { t } = useT();
  const f = useFmt();
  const [action, setAction] = useState('');
  const [entityId, setEntityId] = useState('');
  const [pages, setPages] = useState<Entry[]>([]);
  const [next, setNext] = useState<string | null>(null);
  const load = useLoad(async () => {
    const r = await GET<Res>('audit', { action: action || undefined, entityId: entityId || undefined });
    setPages([]);
    setNext(r.next);
    return r.items;
  }, [action, entityId]);
  const more = async () => {
    if (!next) return;
    const r = await GET<Res>('audit', { action: action || undefined, entityId: entityId || undefined, before: next });
    setPages((x) => [...x, ...r.items]);
    setNext(r.next);
  };
  return (
    <Page title={t('nav.audit')} actions={<Btn kind="ghost" onClick={load.reload}>{t('refresh')}</Btn>}>
      <div className="filters">
        <Field label={t('audit.action')} hint={t('audit.actionHint')}>
          <input value={action} onChange={(e) => setAction(e.target.value.trim())} dir="ltr" placeholder="admin." />
        </Field>
        {/* tampering attempts: refused tokens, another person's id, unknown fields, rate limits, wrong codes */}
        <Btn kind={action === 'security.' ? 'primary' : 'ghost'} onClick={() => setAction(action === 'security.' ? '' : 'security.')}>
          {t('audit.security')}
        </Btn>
        <Field label={t('audit.entity')}>
          <input value={entityId} onChange={(e) => setEntityId(e.target.value.trim())} dir="ltr" />
        </Field>
      </div>
      <View load={load} empty={(d) => d.length === 0}>
        {(first) => (
          <>
            <table className="table">
              <thead>
                <tr>
                  <th>{t('audit.when')}</th>
                  <th>{t('audit.who')}</th>
                  <th>{t('audit.action')}</th>
                  <th>{t('audit.entity')}</th>
                  <th>{t('audit.reason')}</th>
                </tr>
              </thead>
              <tbody>
                {[...first, ...pages].map((e) => (
                  <tr key={e.id}>
                    <td className="small">{f.date(e.createdAt)}</td>
                    <td className="small">{e.actorType === 'ADMIN' ? e.actorName ?? e.actorId?.slice(0, 8) : t(e.actorType === 'USER' ? 'audit.member' : 'audit.system')}</td>
                    <td dir="ltr">
                      <code>{e.action}</code>
                    </td>
                    <td className="small" dir="ltr">
                      {e.entityType} · {e.entityId.slice(0, 12)}
                    </td>
                    <td className="small">{e.reason ?? '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
            {next && (
              <div className="row center">
                <Btn kind="ghost" onClick={more}>
                  {t('audit.more')}
                </Btn>
              </div>
            )}
          </>
        )}
      </View>
    </Page>
  );
}
