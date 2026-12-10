import React from 'react';
import type { Key } from './i18n';
import { Logo, saveLang, useT } from './ui';

export function LangSwitch() {
  const { lang, setLang } = useT();
  return (
    <div className="langs" role="group" aria-label="Language">
      {(
        [
          ['ar', 'العربية'],
          ['en', 'English'],
          ['fr', 'Français'],
        ] as const
      ).map(([l, n]) => (
        <button
          key={l}
          type="button"
          aria-pressed={lang === l}
          onClick={() => {
            saveLang(l);
            setLang(l);
          }}
          lang={l}
        >
          {n}
        </button>
      ))}
    </div>
  );
}

type NavItem = { path: string; key: Key; perm?: string };
type NavGroup = { key: Key; icon: string; items: NavItem[] };

/**
 * The sidebar: a main section, then the pages that belong to it. A section
 * opens by itself when one of its pages is open; the rest remember whether
 * they were left open (this browser only). Sections an admin has no page in
 * are not shown.
 */
export const NAV_GROUPS: NavGroup[] = [
  { key: 'nav.g.home', icon: 'M3 11l9-8 9 8v9a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z', items: [{ path: '', key: 'nav.overview' }] },
  {
    key: 'nav.g.members',
    icon: 'M16 11a4 4 0 1 0-8 0 4 4 0 0 0 8 0zM4 21a8 8 0 0 1 16 0',
    items: [
      { path: 'users', key: 'nav.users', perm: 'users.read' },
      { path: 'verification', key: 'nav.verification', perm: 'verification.review' },
    ],
  },
  {
    key: 'nav.g.safety',
    icon: 'M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6z',
    items: [
      { path: 'reports', key: 'nav.reports', perm: 'reports.manage' },
      { path: 'integrity', key: 'nav.integrity', perm: 'integrity.manage' },
      { path: 'automation', key: 'nav.automation', perm: 'reports.manage' },
      { path: 'network', key: 'nav.network', perm: 'settings.manage' },
    ],
  },
  {
    key: 'nav.g.support',
    icon: 'M4 5h16v11H8l-4 4z',
    items: [
      { path: 'cases', key: 'nav.cases' },
      { path: 'support', key: 'nav.support', perm: 'support.manage' },
      { path: 'faq', key: 'nav.faq', perm: 'support.manage' },
    ],
  },
  {
    key: 'nav.g.consult',
    icon: 'M8 7V3m8 4V3M4 11h16M5 5h14a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1z',
    items: [
      { path: 'counselors', key: 'nav.counselors', perm: 'counselors.review' },
      { path: 'disputes', key: 'nav.disputes', perm: 'consultations.manage' },
      { path: 'withdrawals', key: 'nav.withdrawals', perm: 'payouts.manage' },
    ],
  },
  {
    key: 'nav.g.revenue',
    icon: 'M3 7h18v12H3zM3 11h18M7 15h3',
    items: [
      { path: 'plans', key: 'nav.plans', perm: 'plans.manage' },
      { path: 'ads', key: 'nav.ads', perm: 'settings.manage' },
    ],
  },
  {
    key: 'nav.g.product',
    icon: 'M12 3v18M3 12h18',
    items: [
      { path: 'compat', key: 'nav.compat', perm: 'settings.manage' },
      { path: 'releases', key: 'nav.releases', perm: 'settings.manage' },
    ],
  },
  {
    key: 'nav.g.system',
    icon: 'M12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z',
    items: [
      { path: 'health', key: 'nav.health', perm: 'settings.manage' },
      { path: 'monitoring', key: 'nav.monitoring', perm: 'settings.manage' },
      { path: 'otp', key: 'nav.otp', perm: 'settings.manage' },
      { path: 'settings', key: 'nav.settings', perm: 'settings.manage' },
      { path: 'team', key: 'nav.team', perm: 'admins.manage' },
      { path: 'audit', key: 'nav.audit', perm: 'audit.read' },
    ],
  },
];

/** Every page, flat (routing, titles). */
export const NAV: NavItem[] = NAV_GROUPS.flatMap((g) => g.items);

const OPEN_KEY = 'olfa.admin.nav';
function readOpen(): Record<string, boolean> {
  try {
    return JSON.parse(localStorage.getItem(OPEN_KEY) || '{}');
  } catch {
    return {};
  }
}

function SideNav({ route, can }: { route: string; can: (p?: string) => boolean }) {
  const { t } = useT();
  const [open, setOpen] = React.useState<Record<string, boolean>>(readOpen);
  const toggle = (k: string, v: boolean) => {
    const next = { ...open, [k]: v };
    setOpen(next);
    try {
      localStorage.setItem(OPEN_KEY, JSON.stringify(next));
    } catch {
      /* private mode: just not remembered */
    }
  };
  return (
    <nav aria-label={t('nav.panel')}>
      {NAV_GROUPS.map((g) => {
        const items = g.items.filter((n) => can(n.perm));
        if (!items.length) return null;
        const here = items.some((n) => n.path === route);
        const single = items.length === 1 && g.items.length === 1;
        const icon = (
          <svg className="nav-ic" viewBox="0 0 24 24" aria-hidden="true">
            <path d={g.icon} />
          </svg>
        );
        if (single)
          return (
            <a key={g.key} className="nav-top" href={'#/' + items[0].path} aria-current={here ? 'page' : undefined}>
              {icon}
              <span>{t(items[0].key)}</span>
            </a>
          );
        const isOpen = here || (open[g.key] ?? true);
        return (
          <div key={g.key} className={'nav-group' + (here ? ' here' : '')}>
            <button type="button" className="nav-head" aria-expanded={isOpen} onClick={() => toggle(g.key, !isOpen)} disabled={here}>
              {icon}
              <span>{t(g.key)}</span>
              <svg className="nav-chev" viewBox="0 0 24 24" aria-hidden="true">
                <path d="M6 9l6 6 6-6" />
              </svg>
            </button>
            {isOpen && (
              <div className="nav-sub">
                {items.map((n) => (
                  <a key={n.path} href={'#/' + n.path} aria-current={route === n.path ? 'page' : undefined}>
                    {t(n.key)}
                  </a>
                ))}
              </div>
            )}
          </div>
        );
      })}
    </nav>
  );
}


/** The signed-in admin, for permission checks inside pages. */
export const MeCtx = React.createContext<{ id: string; permissions: string[]; roles: string[] } | undefined>(undefined);
/** Whether the signed-in admin holds a permission (pages hide actions they can't take). */
export function useCan() {
  const me = React.useContext(MeCtx);
  return (p: string) => !!me && me.permissions.includes(p);
}

export function Shell({ route, me, onSignOut, children }: { route: string; me?: { name: string; email: string; permissions: string[] }; onSignOut: () => void; children: React.ReactNode }) {
  const { t } = useT();
  const can = (p?: string) => !p || !me || me.permissions.includes(p) || me.permissions.includes('*');
  return (
    <div className="shell">
      <aside className="side">
        <a className="side-brand" href="#/">
          <Logo light />
          <span>
            {t('brand')}
            <small>{t('nav.panel')}</small>
          </span>
        </a>
        <SideNav route={route} can={can} />
        <div className="side-foot">
          {me && (
            <div className="me">
              <strong>{me.name}</strong>
              <small dir="ltr">{me.email}</small>
            </div>
          )}
          <LangSwitch />
          <button type="button" className="signout" onClick={onSignOut}>
            {t('signOut')}
          </button>
        </div>
      </aside>
      <main className="main">{children}</main>
    </div>
  );
}
