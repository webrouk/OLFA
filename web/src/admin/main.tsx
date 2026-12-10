import React, { useEffect, useMemo, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { apiConfigured, GET, session, setSessionHandlers } from './api';
import type { Lang } from './i18n';
import { Login, NotConnected, PasswordChange, TotpSetup } from './pages/auth';
import { AuditPage } from './pages/audit';
import { TeamPage } from './pages/team';
import { AdsPage } from './pages/ads';
import { OtpPage } from './pages/otp';
import { PlansPage } from './pages/plans';
import { ReleasesPage } from './pages/releases';
import { AutomationPage } from './pages/automation';
import { CasesPage, HealthPage } from './pages/ops';
import { MonitoringPage, NetworkPage } from './pages/network';
import { CompatPage } from './pages/compat';
import { Counselors, Integrity } from './pages/counselors';
import { FaqPage, Settings } from './pages/config';
import { Disputes, Withdrawals } from './pages/money';
import { Overview } from './pages/overview';
import { Reports } from './pages/reports';
import { Tickets, TicketThread } from './pages/support';
import { UserDetailPage, Users } from './pages/users';
import { VerificationDetail, VerificationQueue } from './pages/verification';
import { MeCtx, NAV, Shell } from './shell';
import { I18nCtx, initialLang, makeT, ToastHost, useRoute, useT } from './ui';

type Me = { id: string; email: string; name: string; totpEnrolled: boolean; permissions: string[]; roles: string[] };
type Phase = 'login' | 'password' | 'setup' | 'app';

function App() {
  const { t } = useT();
  const route = useRoute();
  const [phase, setPhase] = useState<Phase>(() => (session.get() ? 'app' : 'login'));
  const [me, setMe] = useState<Me>();

  useEffect(() => {
    setSessionHandlers(() => setPhase('login'), () => setPhase('setup'), () => setPhase('password'));
  }, []);
  useEffect(() => {
    if (phase !== 'app') return;
    GET<Me>('me').then(setMe, () => {});
  }, [phase]);

  const signOut = () => {
    session.clear();
    setMe(undefined);
    setPhase('login');
  };

  if (!apiConfigured()) return <NotConnected />;
  if (phase === 'login') return <Login onDone={setPhase} />;
  if (phase === 'password') return <PasswordChange onDone={() => setPhase('app')} onSignOut={signOut} />;
  if (phase === 'setup') return <TotpSetup onDone={() => setPhase('app')} onSignOut={signOut} />;

  const [a, b] = route;
  let page: React.ReactNode;
  switch (a ?? '') {
    case '':
      page = <Overview />;
      break;
    case 'verification':
      page = b ? <VerificationDetail id={b} /> : <VerificationQueue />;
      break;
    case 'users':
      page = b ? <UserDetailPage id={b} /> : <Users />;
      break;
    case 'reports':
      page = <Reports />;
      break;
    case 'support':
      page = b ? <TicketThread id={b} /> : <Tickets />;
      break;
    case 'disputes':
      page = <Disputes />;
      break;
    case 'counselors':
      page = <Counselors />;
      break;
    case 'integrity':
      page = <Integrity />;
      break;
    case 'withdrawals':
      page = <Withdrawals />;
      break;
    case 'faq':
      page = <FaqPage />;
      break;
    case 'compat':
      page = <CompatPage />;
      break;
    case 'plans':
      page = <PlansPage />;
      break;
    case 'ads':
      page = <AdsPage />;
      break;
    case 'releases':
      page = <ReleasesPage />;
      break;
    case 'automation':
      page = <AutomationPage />;
      break;
    case 'health':
      page = <HealthPage />;
      break;
    case 'monitoring':
      page = <MonitoringPage />;
      break;
    case 'network':
      page = <NetworkPage />;
      break;
    case 'cases':
      page = <CasesPage />;
      break;
    case 'otp':
      page = <OtpPage />;
      break;
    case 'settings':
      page = <Settings />;
      break;
    case 'team':
      page = <TeamPage />;
      break;
    case 'audit':
      page = <AuditPage />;
      break;
    default:
      page = (
        <div className="state">
          <p>{t('err.notFound')}</p>
          <a className="btn ghost" href="#/">
            {t('nav.overview')}
          </a>
        </div>
      );
  }
  // A page needs its permission; the server refuses the data anyway, this just says so clearly.
  const perm = NAV.find((n) => n.path === (a ?? ''))?.perm;
  if (perm && me && !me.permissions.includes(perm)) {
    page = (
      <div className="state">
        <p>{t('err.noAccess')}</p>
        <a className="btn ghost" href="#/">
          {t('nav.overview')}
        </a>
      </div>
    );
  }
  return (
    <MeCtx.Provider value={me}>
      <Shell route={a ?? ''} me={me} onSignOut={signOut}>
        {page}
      </Shell>
    </MeCtx.Provider>
  );
}

function Root() {
  const [lang, setLang] = useState<Lang>(initialLang);
  const value = useMemo(() => ({ lang, setLang, t: makeT(lang) }), [lang]);
  useEffect(() => {
    document.documentElement.lang = lang;
    document.documentElement.dir = lang === 'ar' ? 'rtl' : 'ltr';
    document.title = value.t('title');
  }, [lang, value]);
  return (
    <I18nCtx.Provider value={value}>
      <ToastHost>
        <App />
      </ToastHost>
    </I18nCtx.Provider>
  );
}

createRoot(document.getElementById('root')!).render(<Root />);
