import React, { useState } from 'react';
import { GET, POST, PUT } from '../api';
import type { Key } from '../i18n';
import { useCan, MeCtx } from '../shell';
import { Badge, Btn, Dialog, Field, Page, useAction, useFmt, useLoad, useT, View } from '../ui';

// The dashboard team: who can sign in, which roles they hold, and what each role
// allows. Code checks permissions only; roles are bundles of permissions.
type Member = { id: string; email: string; name: string; isActive: boolean; lastLoginAt: string | null; createdAt: string; twoFactor: boolean; passwordChangeRequired: boolean; roles: string[]; permissions: string[] };
type Roles = { roles: { key: string; name: string; permissions: string[]; members: number }[]; permissions: { key: string; description: string | null }[] };
const ROLE_ORDER = ['super_admin', 'admin', 'moderator', 'support', 'finance', 'viewer'];

export function TeamPage() {
  const { t } = useT();
  const f = useFmt();
  const me = React.useContext(MeCtx);
  const isSuper = !!me?.roles.includes('super_admin');
  const load = useLoad(() => Promise.all([GET<Member[]>('team'), GET<Roles>('team/roles')]));
  const act = useAction();
  const [adding, setAdding] = useState(false);
  const [editing, setEditing] = useState<Member | null>(null);
  const [secret, setSecret] = useState<{ email: string; password: string } | null>(null);
  const [tab, setTab] = useState<'members' | 'roles'>('members');
  const roleName = (k: string) => t(('role.' + k) as Key);

  return (
    <Page
      title={t('nav.team')}
      actions={
        <>
          <Btn kind="ghost" onClick={load.reload}>
            {t('refresh')}
          </Btn>
          <Btn onClick={() => setAdding(true)}>{t('team.add')}</Btn>
        </>
      }
    >
      <p className="muted">{t('team.intro')}</p>
      <div className="tabs" role="tablist">
        {(['members', 'roles'] as const).map((k) => (
          <button key={k} type="button" role="tab" aria-selected={tab === k} className={tab === k ? 'on' : ''} onClick={() => setTab(k)}>
            {t(('team.tab.' + k) as Key)}
          </button>
        ))}
      </div>
      <View load={load}>
        {([team, roles]) =>
          tab === 'members' ? (
            <table className="table">
              <thead>
                <tr>
                  <th>{t('team.name')}</th>
                  <th>{t('team.roles')}</th>
                  <th>{t('team.security')}</th>
                  <th>{t('team.lastLogin')}</th>
                  <th />
                </tr>
              </thead>
              <tbody>
                {team.map((m) => {
                  const self = m.id === me?.id;
                  const locked = m.roles.includes('super_admin') && !isSuper;
                  return (
                    <tr key={m.id} className={m.isActive ? '' : 'muted'}>
                      <td>
                        <strong>{m.name}</strong>
                        {self && <Badge tone="line">{t('team.you')}</Badge>}
                        <div className="small muted" dir="ltr">
                          {m.email}
                        </div>
                      </td>
                      <td>
                        <ul className="chips">
                          {m.roles.map((r) => (
                            <li key={r}>
                              <Badge tone={r === 'super_admin' ? 'wine' : 'mist'}>{roleName(r)}</Badge>
                            </li>
                          ))}
                        </ul>
                      </td>
                      <td className="small">
                        {!m.isActive ? <Badge tone="ink">{t('team.off')}</Badge> : m.passwordChangeRequired ? t('team.pendingPassword') : m.twoFactor ? t('team.2fa') : t('team.no2fa')}
                      </td>
                      <td className="small">{m.lastLoginAt ? f.date(m.lastLoginAt) : '—'}</td>
                      <td className="end">
                        {!self && !locked && (
                          <>
                            <Btn kind="ghost" onClick={() => setEditing(m)}>
                              {t('team.editRoles')}
                            </Btn>
                            <Btn
                              kind="ghost"
                              onClick={async () => {
                                if (!window.confirm(t('team.resetConfirm', { name: m.name }))) return;
                                await act.run(async () => {
                                  const r = await POST<{ temporaryPassword: string }>(`team/${m.id}/reset-access`);
                                  setSecret({ email: m.email, password: r.temporaryPassword });
                                  load.reload();
                                });
                              }}
                            >
                              {t('team.reset')}
                            </Btn>
                            <Btn
                              kind={m.isActive ? 'danger' : 'ghost'}
                              onClick={async () => {
                                if (m.isActive && !window.confirm(t('team.offConfirm', { name: m.name }))) return;
                                const ok = await act.run(() => PUT(`team/${m.id}/active`, { active: !m.isActive }), t('saved'));
                                if (ok) load.reload();
                              }}
                            >
                              {m.isActive ? t('team.switchOff') : t('team.switchOn')}
                            </Btn>
                          </>
                        )}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          ) : (
            <RoleMatrix roles={roles} />
          )
        }
      </View>
      {adding && load.data && (
        <MemberDialog
          title={t('team.add')}
          allowSuper={isSuper}
          onClose={() => setAdding(false)}
          onSubmit={async (v) => {
            let out: { temporaryPassword: string } | undefined;
            const ok = await act.run(async () => {
              out = await POST<{ id: string; temporaryPassword: string }>('team', v);
            });
            if (ok && out) {
              setAdding(false);
              setSecret({ email: v.email, password: out.temporaryPassword });
              load.reload();
            }
          }}
        />
      )}
      {editing && (
        <MemberDialog
          title={t('team.editRoles')}
          member={editing}
          allowSuper={isSuper}
          onClose={() => setEditing(null)}
          onSubmit={async (v) => {
            const ok = await act.run(() => PUT(`team/${editing.id}/roles`, { roles: v.roles }), t('saved'));
            if (ok) {
              setEditing(null);
              load.reload();
            }
          }}
        />
      )}
      {secret && (
        <Dialog title={t('team.secretTitle')} onClose={() => setSecret(null)}>
          <p>{t('team.secretBody', { email: secret.email })}</p>
          <code className="secret" dir="ltr">
            {secret.password}
          </code>
          <div className="row end">
            <Btn kind="ghost" onClick={() => navigator.clipboard?.writeText(secret.password)}>
              {t('team.copy')}
            </Btn>
            <Btn onClick={() => setSecret(null)}>{t('team.secretDone')}</Btn>
          </div>
        </Dialog>
      )}
    </Page>
  );
}

function MemberDialog({ title, member, allowSuper, onClose, onSubmit }: { title: string; member?: Member; allowSuper: boolean; onClose: () => void; onSubmit: (v: { email: string; name: string; roles: string[] }) => Promise<void> }) {
  const { t } = useT();
  const [email, setEmail] = useState(member?.email ?? '');
  const [name, setName] = useState(member?.name ?? '');
  const [roles, setRoles] = useState<string[]>(member?.roles ?? ['viewer']);
  const [busy, setBusy] = useState(false);
  const toggle = (r: string) => setRoles((x) => (x.includes(r) ? x.filter((y) => y !== r) : [...x, r]));
  return (
    <Dialog title={title} onClose={onClose}>
      <form
        className="stack"
        onSubmit={async (e) => {
          e.preventDefault();
          setBusy(true);
          await onSubmit({ email: email.trim(), name: name.trim(), roles });
          setBusy(false);
        }}
      >
        {!member && (
          <>
            <Field label={t('team.name')}>
              <input required minLength={2} maxLength={80} value={name} onChange={(e) => setName(e.target.value)} />
            </Field>
            <Field label={t('auth.email')}>
              <input type="email" required value={email} onChange={(e) => setEmail(e.target.value)} dir="ltr" />
            </Field>
          </>
        )}
        <fieldset className="checks">
          <legend>{t('team.roles')}</legend>
          {ROLE_ORDER.filter((r) => allowSuper || r !== 'super_admin').map((r) => (
            <label key={r}>
              <input type="checkbox" checked={roles.includes(r)} onChange={() => toggle(r)} /> <strong>{t(('role.' + r) as Key)}</strong>
              <span className="small muted"> — {t(('role.' + r + '.d') as Key)}</span>
            </label>
          ))}
        </fieldset>
        <div className="row end">
          <Btn kind="ghost" onClick={onClose}>
            {t('cancel')}
          </Btn>
          <Btn type="submit" disabled={busy || roles.length === 0}>
            {t('save')}
          </Btn>
        </div>
      </form>
    </Dialog>
  );
}

/** Which role holds which permission (read-only: roles change only through migrations). */
function RoleMatrix({ roles }: { roles: Roles }) {
  const { t } = useT();
  const ordered = ROLE_ORDER.map((k) => roles.roles.find((r) => r.key === k)).filter((r): r is Roles['roles'][number] => !!r);
  return (
    <div className="scroll-x">
      <table className="table matrix">
        <thead>
          <tr>
            <th>{t('team.permission')}</th>
            {ordered.map((r) => (
              <th key={r.key}>
                {t(('role.' + r.key) as Key)}
                <div className="small muted">{t('team.members', { n: r.members })}</div>
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {roles.permissions.map((p) => (
            <tr key={p.key}>
              <td>
                <strong>{t(('perm.' + p.key) as Key)}</strong>
                <div className="small muted" dir="ltr">
                  {p.key}
                </div>
              </td>
              {ordered.map((r) => (
                <td key={r.key} className="center" aria-label={r.permissions.includes(p.key) ? t('yes') : t('no')}>
                  {r.permissions.includes(p.key) ? '✓' : '—'}
                </td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

export { useCan };
