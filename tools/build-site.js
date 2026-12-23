#!/usr/bin/env node
/* spinfish.app — builds the website (17.10.2026): site-src/ → site/ (what Netlify publishes; no build step there).
 *   node tools/build-site.js
 * Pages: site-src/pages/<page>.<lang>.html (the body only), the frame (header, footer, languages) — here.
 * Ukrainian at /, English at /en/. Images, fonts — site/assets/ (copies of the game's; put in by hand).
 * Repo: andriiteslia/spinfish-website (separate from the game, 17.10). Netlify publishes site/ (netlify.toml).
 */
'use strict';
const fs = require('fs');
const path = require('path');

const ROOT = path.join(__dirname, '..');
const SRC = path.join(ROOT, 'site-src');
const OUT = path.join(ROOT, 'site');
// cache-busting for site.css: its own content hash, so a changed stylesheet always gets a new address (a hand-kept date was forgotten once — phones kept the old styles)
const V = require('crypto').createHash('md5').update(fs.readFileSync(path.join(SRC, 'site.css'))).digest('hex').slice(0, 8);
const ORIGIN = 'https://spinfish.app';
const EMAIL = 'support@spinfish.app';

const PAGES = {
  home:      { path: '',               uk: 'Spin Fish — гра риболовля, симулятор спінінгу на телефон', en: 'Spin Fish — spin fishing game and simulator for your phone',
    // 1.12 (SEO): the title and description in search — the words people search for (гра риболовля, симулятор, спінінг, щука, водойми)
    desc: { uk: 'Безкоштовна гра риболовля для iPhone і Android: симулятор спінінгу — щука, судак, окунь і сом на Дніпрі, Дністрі, в Карпатах, на Чорному морі й 33 водоймах Європи.',
            en: 'A free fishing game for iPhone and Android: a spin fishing simulator — pike, zander, perch and catfish on the Dnipro, the Dniester, the Black Sea and 33 waters across Europe.' } },
  privacy:   { path: 'privacy/',       uk: 'Політика конфіденційності', en: 'Privacy Policy' },
  terms:     { path: 'terms/',         uk: 'Умови користування', en: 'Terms of Use' },
  delete:    { path: 'delete-account/', uk: 'Видалити акаунт', en: 'Delete your account' },
  support:   { path: 'support/',       uk: 'Підтримка', en: 'Support' },
  thanks:    { path: 'support/thanks/', uk: 'Дякуємо!', en: 'Thank you!', noindex: true },
  invite:    { path: 'i/',             uk: 'Запрошення в Spin Fish', en: 'An invitation to Spin Fish', noindex: true },   // 23.11 (076): spinfish.app/i/<code>
};
const NAV = ['support', 'privacy', 'terms', 'delete'];   // the footer: all four
const MORE = ['privacy', 'terms', 'delete'];             // the header: «Підтримка» + these three under «Додатково»
const T = {
  uk: { desc: 'Spin Fish — мобільна гра про спінінгову риболовлю: закид свайпом, проводка, підсічка й виважування на водоймах України та Європи.',
    home: 'Головна', menu: 'Меню', docs: 'Документи', more: 'Додатково', about: 'Про гру', screens: 'Як це виглядає', copy: '© 2026 Spin Fish · Andrii Teslia, Ivano-Frankivsk, Ukraine', write: 'Пишіть нам', skip: 'До змісту', soon: 'Скоро в', get: 'Завантажити з' },
  en: { desc: 'Spin Fish is a mobile spinning fishing game: swipe to cast, retrieve, strike and play the fish on the waters of Ukraine and Europe.',
    home: 'Home', menu: 'Menu', docs: 'Documents', more: 'More', about: 'About the game', screens: 'How it looks', copy: '© 2026 Spin Fish · Andrii Teslia, Ivano-Frankivsk, Ukraine', write: 'Write to us', skip: 'Skip to content', soon: 'Coming soon to', get: 'Get it on' },
};
// 1.12 (SEO): what Google reads about the game — the app (free, iOS / Android, two languages) and the site
const ld = (lang, desc) => `<script type="application/ld+json">${JSON.stringify({ '@context': 'https://schema.org', '@graph': [
  { '@type': ['MobileApplication', 'VideoGame'], name: 'Spin Fish', url: `${ORIGIN}${lang === 'en' ? '/en/' : '/'}`, description: desc,
    applicationCategory: 'GameApplication', applicationSubCategory: lang === 'en' ? 'Fishing simulator' : 'Симулятор риболовлі',
    genre: lang === 'en' ? ['Fishing', 'Simulation', 'Sports'] : ['Риболовля', 'Симулятор', 'Спорт'],
    operatingSystem: 'iOS, Android', gamePlatform: ['iOS', 'Android'], inLanguage: ['uk', 'en'],
    image: `${ORIGIN}/assets/og${lang === 'en' ? '-en' : ''}.jpg`, offers: { '@type': 'Offer', price: '0', priceCurrency: 'USD' },
    author: { '@type': 'Person', name: 'Andrii Teslia' }, sameAs: ['https://www.instagram.com/spinfishapp/', 'https://apps.apple.com/app/id6829544942', 'https://play.google.com/store/apps/details?id=app.spinfish.game'] },
  { '@type': 'WebSite', name: 'Spin Fish', url: `${ORIGIN}/`, inLanguage: lang },
] })}</script>`;
const url = (lang, p) => `/${lang === 'en' ? 'en/' : ''}${PAGES[p].path}`;

function frame(lang, page, body) {
  const t = T[lang], P = PAGES[page];
  const other = lang === 'uk' ? 'en' : 'uk';
  const isHome = page === 'home';
  const link = (p) => `<a href="${url(lang, p)}"${p === page ? ' aria-current="true"' : ''}>${PAGES[p][lang]}</a>`;
  const inMore = MORE.includes(page);
  const anchor = (id) => `<a href="${url(lang, 'home')}#${id}">${t[id]}</a>`;   // the home page's sections
  const nav = anchor('about') + anchor('screens') + link('support') + `<details class="more"><summary${inMore ? ' aria-current="true"' : ''}>${t.more}<svg viewBox="0 0 12 12" width="12" height="12" aria-hidden="true"><path d="M3 4.5 6 7.5 9 4.5" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg></summary><div class="more__menu">${MORE.map(link).join('')}</div></details>`;
  const title = isHome ? P[lang] : `${P[lang]} — Spin Fish`;
  const desc = (P.desc && P.desc[lang]) || t.desc;
  // 1.12: the phone menu — the store buttons, one under the other (like the home page's: until the real links — to the home page)
  const stores = `<div class="top__menu-stores"><a class="asb" href="https://apps.apple.com/app/id6829544942" data-store="ios" rel="noopener"><img src="/assets/app-store-${lang}.svg" alt="${lang === 'en' ? 'Download on the App Store' : 'Завантажити в App Store'}" width="168" height="56"></a><a class="gp" href="https://play.google.com/store/apps/details?id=app.spinfish.game&amp;hl=${lang}" data-store="android" rel="noopener"><img src="/assets/google-play-${lang}.svg" alt="${t.get} Google Play" width="190" height="56"></a></div>`;
  return `<!doctype html>
<html lang="${lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>${title}</title>
<meta name="description" content="${desc}">
<meta name="theme-color" content="#eaf4fb">
<meta name="color-scheme" content="light">
${P.noindex ? '<meta name="robots" content="noindex">\n' : ''}<link rel="canonical" href="${ORIGIN}${url(lang, page)}">
<link rel="alternate" hreflang="uk" href="${ORIGIN}${url('uk', page)}">
<link rel="alternate" hreflang="en" href="${ORIGIN}${url('en', page)}">
<link rel="alternate" hreflang="x-default" href="${ORIGIN}${url('uk', page)}">${isHome ? '\n' + ld(lang, desc) : ''}
<link rel="icon" type="image/png" sizes="192x192" href="/assets/icon-192.png">
<link rel="apple-touch-icon" href="/assets/apple-touch-icon.png">
<link rel="preload" href="/assets/fixel-display-regular.woff2" as="font" type="font/woff2" crossorigin>
<link rel="preload" href="/assets/fixel-display-bold.woff2" as="font" type="font/woff2" crossorigin>
<link rel="stylesheet" href="/assets/site.css?v=${V}">
<meta property="og:title" content="${title}">
<meta property="og:description" content="${desc}">
<meta property="og:type" content="website">
<meta property="og:site_name" content="Spin Fish">
<meta property="og:url" content="${ORIGIN}${url(lang, page)}">
<meta property="og:locale" content="${lang === 'en' ? 'en_US' : 'uk_UA'}">
<meta property="og:image" content="${ORIGIN}/assets/og${lang === 'en' ? '-en' : ''}.jpg?v=${V}">
<meta property="og:image:type" content="image/jpeg">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:image:alt" content="${lang === 'en' ? 'Spin Fish: catch a pike right on your phone' : 'Spin Fish: лови щуку прямо в телефоні'}">
<meta name="twitter:card" content="summary_large_image">
</head>
<body class="${isHome ? 'is-hero' : ''}">
<a class="skip" href="#main">${t.skip}</a>
<header class="top"><div class="wrap">
  <a class="top__logo" href="${url(lang, 'home')}" aria-label="Spin Fish — ${t.home}"><img src="/assets/logo.webp" alt="Spin Fish" width="72" height="40"></a>
  <nav class="top__nav" aria-label="${t.home}"><span class="top__links">${nav}</span><span class="lang"><a href="${url('uk', page)}" hreflang="uk" lang="uk"${lang === 'uk' ? ' aria-current="true"' : ''}>УКР</a><a href="${url('en', page)}" hreflang="en" lang="en"${lang === 'en' ? ' aria-current="true"' : ''}>ENG</a></span><button class="top__burger" type="button" aria-expanded="false" aria-controls="topMenu" aria-label="${t.menu}"><svg viewBox="0 0 24 24" width="24" height="24" aria-hidden="true"><path class="b1" d="M4 7h16"/><path class="b2" d="M4 12h16"/><path class="b3" d="M4 17h16"/></svg></button></nav>
  <div class="top__menu" id="topMenu" hidden><nav aria-label="${t.menu}"><div class="top__menu-main">${anchor('about')}${anchor('screens')}${link('support')}</div>${stores}<div class="top__menu-docs" aria-label="${t.docs}">${MORE.map(link).join('')}</div></nav></div>
</div></header>
<main id="main">
${body.trim()}
</main>
<footer class="foot"><div class="wrap">
  <nav>${NAV.map((p) => `<a href="${url(lang, p)}">${PAGES[p][lang]}</a>`).join('')}</nav>
  <p>${t.write}: <a href="mailto:${EMAIL}">${EMAIL}</a></p>
  <p>${t.copy}</p>
</div><a class="fab-ig" href="https://www.instagram.com/spinfishapp/" target="_blank" rel="noopener" aria-label="${lang === 'en' ? 'Spin Fish on Instagram (opens in a new tab)' : 'Instagram Spin Fish (відкриється в новій вкладці)'}"><svg viewBox="0 0 24 24" width="28" height="28" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><rect x="2.5" y="2.5" width="19" height="19" rx="5.5"/><circle cx="12" cy="12" r="4.2"/><path d="M17.4 6.6h.01"/></svg></a></footer>
<script>(function () { var t = document.querySelector('.top'); if (!t) return;   // 30.11 (E): the bar turns solid once the page is scrolled
  function f() { t.classList.toggle('is-solid', scrollY > 8); } f(); addEventListener('scroll', f, { passive: true }); })();</script>
<script>(function () { var b = document.querySelector('.top__burger'), m = document.getElementById('topMenu'); if (!b || !m) return;   // phones: the menu under the burger
  function set(on) { m.hidden = !on; b.setAttribute('aria-expanded', on ? 'true' : 'false'); document.documentElement.classList.toggle('is-menu', on); }
  b.addEventListener('click', function () { set(m.hidden); });
  m.addEventListener('click', function (e) { if (e.target.closest('a')) set(false); });
  document.addEventListener('keydown', function (e) { if (e.key === 'Escape' && !m.hidden) { set(false); b.focus(); } });
  matchMedia('(min-width: 761px)').addEventListener('change', function (e) { if (e.matches) set(false); }); })();</script>
${body.includes('data-water') ? `<script src="/assets/hero-water.js?v=${V}" defer></script>
` : ''}${body.includes('data-stats') ? `<script src="/assets/stats.js?v=${V}" defer></script>
` : ''}<script>(function () { var d = document.querySelector('.top .more'); if (!d) return;   // «Додатково»: closes on a tap outside and on Esc
  document.addEventListener('click', function (e) { if (d.open && !d.contains(e.target)) d.open = false; });
  document.addEventListener('keydown', function (e) { if (e.key === 'Escape' && d.open) { d.open = false; d.querySelector('summary').focus(); } }); })();</script>
</body>
</html>
`;
}

let n = 0;
for (const page of Object.keys(PAGES)) {
  for (const lang of ['uk', 'en']) {
    const src = path.join(SRC, 'pages', `${page}.${lang}.html`);
    if (!fs.existsSync(src)) throw new Error(`missing ${src}`);
    const body = fs.readFileSync(src, 'utf8').replace(/\{\{EMAIL\}\}/g, EMAIL).replace(/\{\{(uk|en):(\w+)\}\}/g, (m, l, p) => url(l, p));
    const dir = path.join(OUT, lang === 'en' ? 'en' : '', PAGES[page].path);
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(path.join(dir, 'index.html'), frame(lang, page, body));
    n++;
  }
}
// 404 (Netlify serves /404.html for any missing path)
fs.writeFileSync(path.join(OUT, '404.html'), frame('uk', 'thanks', fs.readFileSync(path.join(SRC, 'pages', '404.html'), 'utf8')).replace(/<title>[^<]*<\/title>/, '<title>404 — Spin Fish</title>'));
fs.copyFileSync(path.join(SRC, 'site.css'), path.join(OUT, 'assets', 'site.css'));
fs.writeFileSync(path.join(OUT, 'robots.txt'), `User-agent: *\nAllow: /\nSitemap: ${ORIGIN}/sitemap.xml\n`);
const pages = Object.keys(PAGES).filter((p) => !PAGES[p].noindex);
// 1.12 (SEO): the date of the last change and both languages of every page
const LASTMOD = '2026-12-23';   // change when the pages change
fs.writeFileSync(path.join(OUT, 'sitemap.xml'), `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">\n${
  pages.flatMap((p) => ['uk', 'en'].map((l) => `  <url><loc>${ORIGIN}${url(l, p)}</loc><lastmod>${LASTMOD}</lastmod>${
    ['uk', 'en'].map((a) => `<xhtml:link rel="alternate" hreflang="${a}" href="${ORIGIN}${url(a, p)}"/>`).join('')}<xhtml:link rel="alternate" hreflang="x-default" href="${ORIGIN}${url('uk', p)}"/></url>`)).join('\n')}\n</urlset>\n`);
// security headers + long cache for assets (Netlify reads site/_headers)
fs.writeFileSync(path.join(OUT, '_headers'), `/*
  X-Content-Type-Options: nosniff
  Referrer-Policy: strict-origin-when-cross-origin
  X-Frame-Options: DENY
  Permissions-Policy: camera=(), microphone=(), geolocation=()
/0rf4cicfxqj1k5ui16q1u0ut/*
  X-Robots-Tag: noindex, nofollow, noarchive
  Referrer-Policy: no-referrer
  Cache-Control: no-store
`);   // the second block — the owner's hidden dashboard (e33ce4b): never indexed, no referrer, never cached
// 23.11 (076): «Запросити друга» — spinfish.app/i/<code> (and /en/i/<code>) show the invite page; the code is read from the address
fs.writeFileSync(path.join(OUT, '_redirects'), `/i/*     /i/index.html     200\n/en/i/*  /en/i/index.html  200\n`);
// Netlify config — netlify.toml at the repo root (publish = "site", no build step)
console.log(`site/: ${n} pages + 404, robots.txt, sitemap.xml, _headers, _redirects`);
