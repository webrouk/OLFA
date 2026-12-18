/* meetedia.com — language. English is the main language (the root); Arabic, French and Spanish live under
 * /ar/, /fr/ and /es/. On a first visit to an English page, a browser set to one of them goes to the
 * same page in that language. Picking a language in the header is remembered in this browser
 * (localStorage, never sent anywhere — no cookie). Plain ES5, loaded in <head> so there is no flash. */
(function () {
  var KEY = 'meetedia.lang', d = document, h = d.documentElement;
  function get() { try { return localStorage.getItem(KEY); } catch (e) { return null; } }
  function set(v) { try { localStorage.setItem(KEY, v); } catch (e) {} }
  d.addEventListener('click', function (e) {
    var a = e.target;
    while (a && a.nodeName !== 'A') a = a.parentNode;
    if (a && a.getAttribute && a.getAttribute('hreflang')) set(a.getAttribute('hreflang'));
  }, true);
  if ((h.lang || 'en').slice(0, 2) !== 'en' || get()) return;
  var prefs = navigator.languages && navigator.languages.length ? navigator.languages : [navigator.language || 'en'];
  for (var i = 0; i < prefs.length; i++) {
    var c = String(prefs[i]).slice(0, 2).toLowerCase();
    if (c === 'en') return;
    if (c === 'ar' || c === 'fr' || c === 'es') {
      location.replace('/' + c + location.pathname + location.search + location.hash);
      return;
    }
  }
})();
