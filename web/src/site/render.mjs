// Renders the public pages to static HTML (no JavaScript needed to read them).
import { LANGS, LEGAL, site } from './content.mjs';

/** Set by build.mjs: hashed file names (cached for a year) and whether the network check runs. */
export const assets = { css: '/site.css', js: '' };

/** The site's address (canonical links, sitemap). meetedia.com by default; SITE_ORIGIN overrides it
 * while the site is still served elsewhere (e.g. SITE_ORIGIN=https://sukna.online). */
export const ORIGIN = (process.env.SITE_ORIGIN ?? 'https://meetedia.com').replace(/\/+$/, '');
if (!/^https:\/\/[a-z0-9.-]+$/.test(ORIGIN)) throw new Error('SITE_ORIGIN must be https://host');
const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
/** English is the site's main language and lives at the root; Arabic and French under /ar/ and /fr/. */
const base = (lang) => (lang === 'en' ? '/' : `/${lang}/`);
const LANG_LABEL = { ar: 'العربية', en: 'English', fr: 'Français' };
// only the weights the pages use; display=swap: text shows at once in a system font
const FONTS = 'https://fonts.googleapis.com/css2?family=Instrument+Serif:ital@0;1&family=Montserrat:wght@400;500;600;700&family=Rubik:wght@400;500;600;700;800&display=swap';

/* The logo is the name itself, set in Instrument Serif Italic (no symbol). Always the Latin name. */
const WORDMARK = '<span class="wmk" aria-hidden="true">Meetedia</span>';

function head(lang, title, desc, path, net = false) {
  const alt = LANGS.map((l) => `<link rel="alternate" hreflang="${l}" href="${ORIGIN}${base(l)}${path}">`).join('');
  return `<!DOCTYPE html>
<html lang="${lang}" dir="${site[lang].dir}"${net ? ' data-net="1"' : ''}>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${esc(title)}</title>
<meta name="description" content="${esc(desc)}">
<link rel="canonical" href="${ORIGIN}${base(lang)}${path}">${alt}<link rel="alternate" hreflang="x-default" href="${ORIGIN}/${path}">
<meta property="og:title" content="${esc(title)}"><meta property="og:description" content="${esc(desc)}"><meta property="og:type" content="website">
<meta property="og:url" content="${ORIGIN}${base(lang)}${path}"><meta property="og:locale" content="${{ ar: 'ar_AE', en: 'en_US', fr: 'fr_FR' }[lang]}"><meta property="og:site_name" content="${esc(site[lang].name)}"><meta name="twitter:card" content="summary">
<meta name="theme-color" content="#FFFFFF"><meta name="color-scheme" content="light"><meta name="format-detection" content="telephone=no">
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link rel="preconnect" href="https://fonts.googleapis.com"><link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link rel="preload" as="style" href="${FONTS}">
<link rel="stylesheet" href="${FONTS}">
<link rel="stylesheet" href="${assets.css}">
<script src="${assets.lang}"></script>
${assets.js ? `<script src="${assets.js}" defer></script>` : ''}
</head>`;
}

function header(lang, path) {
  const t = site[lang];
  const langs = LANGS.map((l) => `<a href="${base(l)}${path}" hreflang="${l}" lang="${l}"${l === lang ? ' aria-current="true"' : ''}>${LANG_LABEL[l]}</a>`).join('');
  return `<a class="skip" href="#main">${esc(t.skip)}</a>
<header class="top"><div class="wrap row">
<a class="brand" href="${base(lang)}" aria-label="${esc(t.name)}">${WORDMARK}</a>
${path ? '' : `<nav class="menu" aria-label="${esc(t.mainNav)}"><a href="#how">${t.nav.how}</a><a href="#safety">${t.nav.safety}</a><a href="#experts">${t.nav.experts}</a><a href="#faq">${t.nav.faq}</a></nav>`}
<nav class="langs" aria-label="${t.footer.lang}">${langs}</nav>
</div></header>`;
}

/** The public contact address (support). Privacy, safety and counselor addresses are in the policies. */
const CONTACT = 'support@meetedia.com';

function footer(lang) {
  const t = site[lang];
  const b = base(lang);
  return `<footer class="foot"><div class="wrap row">
<div class="brand light">${WORDMARK}</div>
<nav aria-label="${t.nav.legal}"><a href="${b}terms/">${t.footer.terms}</a><a href="${b}privacy/">${t.footer.privacy}</a><a href="${b}professional/">${t.footer.pro}</a><a href="${b}community/">${t.footer.community}</a><a href="${b}child-safety/">${t.footer.child}</a><a href="${b}delete-account/">${t.footer.del}</a></nav>
<small>© ${new Date().getUTCFullYear()} ${esc(t.name)} · ${t.footer.rights} · <a href="mailto:${CONTACT}" dir="ltr">${CONTACT}</a></small>
</div></footer>`;
}

const lines = (s) => esc(s).replace(/\n/g, '<br>');

export function landing(lang) {
  const t = site[lang];
  return `${head(lang, t.metaTitle, t.metaDesc, '', true)}
<body>
${header(lang, '')}
<main id="main" tabindex="-1">
<section class="hero"><div class="wrap">
<p class="kicker">${esc(t.hero.kicker)}</p>
<h1>${lines(t.hero.title)}</h1>
<p class="lead">${esc(t.hero.body)}</p>
<p class="status"><span class="dot" aria-hidden="true"></span>${esc(t.hero.status)}</p>
</div></section>
<section class="pillars"><div class="wrap grid3">
${t.pillars.map(([h, p], i) => `<article class="card"><span class="num">0${i + 1}</span><h2>${esc(h)}</h2><p>${esc(p)}</p></article>`).join('\n')}
</div></section>
<section id="how" class="band"><div class="wrap">
<h2 class="title">${esc(t.how.title)}</h2>
<ol class="steps">${t.how.steps.map(([h, p]) => `<li><h3>${esc(h)}</h3><p>${esc(p)}</p></li>`).join('')}</ol>
</div></section>
<section id="safety"><div class="wrap">
<h2 class="title">${esc(t.safety.title)}</h2>
<div class="grid2">${t.safety.items.map(([h, p]) => `<article class="item"><h3>${esc(h)}</h3><p>${esc(p)}</p></article>`).join('')}</div>
</div></section>
<section id="experts" class="dark"><div class="wrap narrow">
<h2 class="title">${esc(t.experts.title)}</h2>
<p class="lead">${esc(t.experts.body)}</p>
</div></section>
<section id="faq"><div class="wrap narrow">
<h2 class="title">${esc(t.faq.title)}</h2>
${t.faq.items.map(([q, a]) => `<details><summary>${esc(q)}</summary><p>${esc(a)}</p></details>`).join('\n')}
</div></section>
</main>
${footer(lang)}
</body></html>
`;
}

export function legalPage(lang, kind, legal) {
  const t = site[lang];
  const d = legal[LEGAL[kind][lang]];
  const body = (s) =>
    s
      .split('\n')
      .filter((x) => x.trim())
      .map((x) => (x.trim().startsWith('•') ? `<li>${esc(x.trim().slice(1).trim())}</li>` : `<p>${esc(x)}</p>`))
      .join('')
      .replace(/(<li>.*?<\/li>)+/g, (m) => `<ul>${m}</ul>`);
  return `${head(lang, `${d.title} — ${t.name}`, d.intro.slice(0, 155), `${kind}/`)}
<body>
${header(lang, `${kind}/`)}
<main id="main" class="legal" tabindex="-1"><div class="wrap narrow">
<a class="back" href="${base(lang)}">${esc(t.back)}</a>
<h1>${esc(d.title)}</h1>
<p class="updated">${esc(d.updated)}</p>
<p class="lead">${esc(d.intro)}</p>
${d.sections.map(([h, b]) => `<section><h2>${esc(h)}</h2>${body(b)}</section>`).join('\n')}
</div></main>
${footer(lang)}
</body></html>
`;
}

export const pages = (legal) => {
  const out = {};
  for (const l of LANGS) {
    const b = l === 'en' ? '' : `${l}/`;
    out[`${b}index.html`] = landing(l);
    for (const k of Object.keys(LEGAL)) out[`${b}${k}/index.html`] = legalPage(l, k, legal);
  }
  return out;
};
