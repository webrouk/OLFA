/* meetedia.com — two small jobs, no cookies, no identifiers:
 * 1. Connection check (landing pages only, <html data-net="1">): asks the Meetedia API whether this
 *    connection is allowed. Through a VPN, proxy, Tor or a data center it is not, and the page asks
 *    the visitor to turn it off. The policies (terms, privacy, …) always stay readable.
 * 2. Page speed: a sample of visits (1 in 5) sends LCP, INP, CLS, FCP and TTFB to the API.
 * Plain ES5 on purpose: it must run on every browser the site supports. */
(function () {
  var API = '__OLFA_API__';
  if (!API || API.charAt(0) === '_') return;
  var d = document, h = d.documentElement, lang = (h.lang || 'ar').slice(0, 2);
  var T = {
    ar: {
      vpn: ['أوقف VPN للمتابعة', 'يبدو أنك متصل عبر VPN. لحماية الأعضاء من الحسابات المزيفة لا تعمل ميتيديا عبر VPN أو البروكسي أو Tor. أوقفه ثم أعد المحاولة.'],
      tor: ['اتصال Tor غير مدعوم', 'لا تعمل ميتيديا عبر شبكة Tor. اتصل مباشرة ثم أعد المحاولة.'],
      proxy: ['أوقف البروكسي للمتابعة', 'يبدو أنك متصل عبر خادم بروكسي. أوقفه ثم أعد المحاولة.'],
      dc: ['اتصال من خادم وليس من شبكتك', 'يأتي هذا الاتصال من مركز بيانات. أوقف أي VPN أو بروكسي واستخدم شبكة الجوال أو المنزل.'],
      bot: ['طلبات كثيرة', 'وصلتنا طلبات كثيرة من هذا الاتصال. انتظر قليلًا ثم أعد المحاولة.'],
      retry: 'أوقفته، أعد المحاولة', checking: 'جارٍ التحقق…', privacy: 'سياسة الخصوصية', pp: '/privacy/'
    },
    en: {
      vpn: ['Turn off your VPN to continue', 'You seem to be connected through a VPN. To protect members from fake accounts, Meetedia does not work over VPNs, proxies or Tor. Turn it off and try again.'],
      tor: ['Tor is not supported', 'Meetedia does not work over the Tor network. Connect directly and try again.'],
      proxy: ['Turn off your proxy to continue', 'You seem to be connected through a proxy server. Turn it off and try again.'],
      dc: ['This connection comes from a server', 'This connection comes from a data center, not a phone or home network. Turn off any VPN or proxy and use your mobile or home network.'],
      bot: ['Too many requests', 'We received many requests from this connection. Please wait a moment and try again.'],
      retry: 'I turned it off — try again', checking: 'Checking…', privacy: 'Privacy Policy', pp: '/en/privacy/'
    },
    fr: {
      vpn: ['Désactivez votre VPN pour continuer', 'Vous semblez connecté via un VPN. Pour protéger les membres des faux comptes, Meetedia ne fonctionne pas via VPN, proxy ou Tor. Désactivez-le puis réessayez.'],
      tor: ['Tor n’est pas pris en charge', 'Meetedia ne fonctionne pas via le réseau Tor. Connectez-vous directement puis réessayez.'],
      proxy: ['Désactivez votre proxy pour continuer', 'Vous semblez connecté via un serveur proxy. Désactivez-le puis réessayez.'],
      dc: ['Cette connexion vient d’un serveur', 'Cette connexion vient d’un centre de données, pas d’un réseau mobile ou domestique. Désactivez tout VPN ou proxy.'],
      bot: ['Trop de requêtes', 'Nous avons reçu beaucoup de requêtes de cette connexion. Patientez un instant puis réessayez.'],
      retry: 'Je l’ai désactivé — réessayer', checking: 'Vérification…', privacy: 'Politique de confidentialité', pp: '/fr/privacy/'
    }
  }[lang] || null;

  function get(url, done) {
    var x = new XMLHttpRequest();
    x.open('GET', url, true);
    x.timeout = 8000;
    x.onload = function () { try { done(x.status === 200 ? JSON.parse(x.responseText) : null); } catch (e) { done(null); } };
    x.onerror = x.ontimeout = function () { done(null); };
    x.send();
  }

  // ── 1. connection check
  var gate = null;
  function setInert(on) {
    var els = d.querySelectorAll('body > header, body > main, body > footer, body > .skip');
    for (var i = 0; i < els.length; i++) { if (on) els[i].setAttribute('inert', ''); else els[i].removeAttribute('inert'); if (on) els[i].setAttribute('aria-hidden', 'true'); else els[i].removeAttribute('aria-hidden'); }
  }
  function show(reason) {
    var k = { VPN: 'vpn', TOR: 'tor', PROXY: 'proxy', DATACENTER: 'dc', BOT: 'bot' }[reason] || 'vpn';
    if (!gate) {
      gate = d.createElement('div');
      gate.className = 'netgate';
      gate.setAttribute('role', 'alertdialog');
      gate.setAttribute('aria-modal', 'true');
      gate.setAttribute('aria-labelledby', 'netgate-t');
      gate.setAttribute('aria-describedby', 'netgate-b');
      gate.innerHTML = '<div class="box"><div class="ic" aria-hidden="true"><svg width="30" height="30" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3 4.5 6v5.5c0 4.6 3.2 8.3 7.5 9.5 4.3-1.2 7.5-4.9 7.5-9.5V6Z"/><path d="M9.5 12.5 11 14l3.5-3.5"/></svg></div><h2 id="netgate-t"></h2><p id="netgate-b"></p><button type="button"></button><a></a></div>';
      d.body.appendChild(gate);
      gate.querySelector('button').onclick = function () {
        var b = this;
        b.setAttribute('aria-busy', 'true');
        b.textContent = T.checking;
        check(function () { b.removeAttribute('aria-busy'); b.textContent = T.retry; });
      };
    }
    gate.querySelector('h2').textContent = T[k][0];
    gate.querySelector('p').textContent = T[k][1];
    gate.querySelector('button').textContent = T.retry;
    var a = gate.querySelector('a');
    a.textContent = T.privacy;
    a.href = T.pp;
    h.className += ' net-blocked';
    setInert(true);
    gate.querySelector('button').focus();
  }
  function hide() {
    if (!gate) return;
    gate.parentNode.removeChild(gate);
    gate = null;
    h.className = h.className.replace(/\s*net-blocked/g, '');
    setInert(false);
  }
  function check(after) {
    get(API + '/v1/net/check', function (j) {
      if (j && j.allowed === false) show(j.reason); else hide(); // no answer = let the visitor in (the API enforces anyway)
      if (after) after();
    });
  }
  if (T && h.getAttribute('data-net') === '1') check();

  // ── 2. page speed (sample of visits)
  if (Math.random() >= 0.2 || !window.PerformanceObserver || !window.fetch) return;
  var m = {}, sent = false;
  function obs(type, cb) { try { var o = new PerformanceObserver(function (l) { var e = l.getEntries(); for (var i = 0; i < e.length; i++) cb(e[i]); }); o.observe({ type: type, buffered: true }); } catch (e) { /* not supported */ } }
  obs('largest-contentful-paint', function (e) { m.LCP = e.startTime; });
  obs('paint', function (e) { if (e.name === 'first-contentful-paint') m.FCP = e.startTime; });
  obs('layout-shift', function (e) { if (!e.hadRecentInput) m.CLS = (m.CLS || 0) + e.value; });
  obs('event', function (e) { if (e.interactionId && (!m.INP || e.duration > m.INP)) m.INP = e.duration; });
  try { var nav = performance.getEntriesByType('navigation')[0]; if (nav) m.TTFB = nav.responseStart; } catch (e) { /* older browsers */ }
  function send() {
    if (sent) return;
    sent = true;
    var body = JSON.stringify({ page: location.pathname, device: window.matchMedia && matchMedia('(max-width: 768px)').matches ? 'mobile' : 'desktop', metrics: m });
    try { fetch(API + '/v1/rum', { method: 'POST', keepalive: true, headers: { 'content-type': 'application/json' }, body: body, credentials: 'omit' }); } catch (e) { /* never mind */ }
  }
  d.addEventListener('visibilitychange', function () { if (d.visibilityState === 'hidden') send(); });
  window.addEventListener('pagehide', send);
})();
