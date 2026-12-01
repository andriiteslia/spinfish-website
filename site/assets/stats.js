/* spinfish.app home: «Що вже наловили» — the game in numbers, live from the game server (sf_site_stats, supabase/site_stats.sql).
   The page has the numbers of the build day; this script asks the server and counts up to its numbers when the block is on screen.
   Names of species and lakes — from the game (fishing-species.js, fishing-lakes*.js), 1.12.2026. */
(function () {
  var box = document.querySelector('[data-stats]'); if (!box) return;
  var EN = document.documentElement.lang === 'en';
  var URL = 'https://gnblezvcwpluoptiouay.supabase.co/rest/v1/rpc/sf_site_stats';
  var KEY = 'sb_publishable_ao7i6oF3pBVow0sYR0Mh2w_-1dCkpag';   // publishable — the same as in the game, safe in a page
  var SP = {"perch":["Окунь","Perch"],"pike":["Щука","Pike"],"zander":["Судак","Zander"],"catfish":["Сом","Catfish"],"chub":["Головень","Chub"],"ide":["Язь","Ide"],"asp":["Жерех","Asp"],"goby":["Бичок","Goby"],"gudgeon":["Піскар","Gudgeon"],"ruffe":["Йорж","Ruffe"],"zingel":["Чоп","Zingel"],"barbel":["Марена","Barbel"],"kutum":["Вирезуб","Kutum"],"bass":["Бас","Bass"],"brown-trout":["Форель струмкова","Brown trout"],"rainbow-trout":["Форель райдужна","Rainbow trout"],"grayling":["Харіус","Grayling"],"bluefish":["Луфар","Bluefish"],"garfish":["Сарган","Garfish"],"burbot":["Налим","Burbot"],"eel":["Вугор","Eel"],"cod":["Тріска","Cod"],"halibut":["Палтус","Halibut"],"wolffish":["Зубатка","Wolffish"],"arctic-char":["Голець","Arctic char"],"salmon":["Лосось","Salmon"],"sea-trout":["Кумжа","Sea trout"],"lake-trout":["Форель озерна","Lake trout"],"carpione":["Карпіоне","Carpione"],"seabass":["Морський окунь","Sea bass"],"mackerel":["Скумбрія","Mackerel"],"bonito":["Боніто","Bonito"],"tuna":["Тунець","Tuna"],"amberjack":["Амберджек","Amberjack"],"crab":["Краб","Crab"]};
  var LK = {"prylbychi":["Прилбичі","Prylbychi"],"berezivka":["Березівка","Berezivka"],"dnister":["Дністер","Dniester"],"dnipro":["Дніпро","Dnipro"],"chornyi-omut":["Чорний Омут","Black Pool"],"basivka":["Басівка","Basivka"],"desna":["Десна","Desna"],"karpaty":["Карпати","Carpathians"],"dunai":["Дунай","Danube"],"chorne-more":["Чорне море","Black Sea"],"fegen":["Феген","Fegen"],"ourthe":["Урт","Ourthe"],"eau-dheure":["Л'О-д'Ер","Lacs de l'Eau d'Heure"],"meuse":["Маас біля Льєжа","Meuse at Liège"],"sniardwy":["Сьнярдви","Śniardwy"],"szczecin":["Щецинська затока","Szczecin Lagoon"],"vistula":["Вісла біля Варшави","Vistula at Warsaw"],"morrum":["Мерумсон","Mörrumsån"],"vanern":["Венерн","Vänern"],"ijsselmeer":["Ейсселмер","IJsselmeer"],"hollands-diep":["Холландс-Діп","Hollands Diep"],"biesbosch":["Біссбос","Biesbosch"],"moselle":["Мозель","Moselle"],"bodden":["Бодден біля Рюгена","Rügen Bodden"],"rhine":["Рейн","Rhine"],"saimaa":["Сайма","Saimaa"],"kymijoki":["Кюмійокі","Kymijoki"],"tornionjoki":["Торніонйокі","Tornionjoki"],"loch-lomond":["Лох-Ломонд","Loch Lomond"],"chew-valley":["Чу-Веллі","Chew Valley"],"tay":["Тей","River Tay"],"bracciano":["Браччано","Bracciano"],"garda":["Гарда","Lake Garda"],"po":["По","River Po"],"brittany":["Гирло Сени","Seine estuary"],"lac-du-der":["Лак-дю-Дер","Lac du Der"],"tarn":["Тарн","River Tarn"],"mequinenza":["Мекіненса","Mequinenza"],"ribarroja":["Рібарроха","Riba-Roja"],"ebro-delta":["Дельта Ебро","Ebro Delta"],"mjosa":["М'єса","Mjøsa"],"gaula":["Гаула","Gaula"],"lofoten":["Лофотени","Lofoten"]};
  var still = matchMedia('(prefers-reduced-motion: reduce)').matches;
  var fmt = function (v, dec) { return Number(v).toLocaleString(EN ? 'en-US' : 'uk-UA', { minimumFractionDigits: dec || 0, maximumFractionDigits: dec || 0 }); };
  var els = Array.prototype.slice.call(box.querySelectorAll('[data-k]'));
  var shown = false, data = null;
  var U = EN ? ['h', 'min'] : ['год', 'хв'];
  function put(el, v) {   // hours and minutes: «360 год 30 хв», the units small
    if (el.dataset.t !== 'hm') { el.textContent = fmt(v); return; }
    el.innerHTML = fmt(Math.floor(v / 60)) + '<small>' + U[0] + '</small> ' + (v % 60) + '<small>' + U[1] + '</small>';
  }
  function count(el, to) {
    if (still) { put(el, to); return; }
    var t0 = performance.now(), D = 1400;
    (function f(t) { var k = Math.min(1, (t - t0) / D); k = 1 - Math.pow(1 - k, 3);
      put(el, Math.round(to * k)); if (k < 1) requestAnimationFrame(f); })(t0);
  }
  function apply() {
    els.forEach(function (el) { var v = data ? data[el.dataset.k] : Number(el.dataset.v); if (data && v == null && el.dataset.k === 'water_m' && data.water_h != null) v = data.water_h * 60; if (v == null || isNaN(v)) v = Number(el.dataset.v); count(el, Number(v)); });
    var b = data && data.big; if (!b || !SP[b.sp]) return;
    var i = EN ? 1 : 0, f = box.querySelector('.stx__fish');
    f.querySelector('img').src = '/assets/fish/' + b.sp + '.webp';
    f.querySelector('.stx__sp').textContent = SP[b.sp][i] + ' · ' + fmt(b.kg, 3) + (EN ? ' kg' : ' кг');
    f.querySelector('.stx__at').textContent = (b.cm ? b.cm + (EN ? ' cm' : ' см') + ' · ' : '') + (LK[b.lake] ? LK[b.lake][i] : '');
  }
  var settle, ready = new Promise(function (r) { settle = r; setTimeout(r, 1500); });   // the server's numbers, or the page's after 1.5 s
  function go() { if (shown) return; shown = true; ready.then(apply); }
  var ctl = 'AbortController' in window ? new AbortController() : null;
  if (ctl) setTimeout(function () { ctl.abort(); }, 4000);
  fetch(URL, { method: 'POST', headers: { apikey: KEY, 'Content-Type': 'application/json' }, body: '{}', signal: ctl && ctl.signal })
    .then(function (r) { return r.ok ? r.json() : null; })
    .then(function (j) { if (j && typeof j === 'object' && j.kg != null) data = j; settle(); })
    .catch(function () { settle(); });
  if ('IntersectionObserver' in window) {
    els.forEach(function (el) { put(el, 0); });
    new IntersectionObserver(function (es, o) { if (es.some(function (e) { return e.isIntersecting; })) { o.disconnect(); setTimeout(go, 150); } }, { threshold: .35 }).observe(box);
  }
})();
