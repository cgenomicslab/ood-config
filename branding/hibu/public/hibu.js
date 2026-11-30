/* HIBU OnDemand: palette chooser, institute marks, credit line and the AI agent form.

   Loaded in the page head, after palettes.js (which defines window.HIBU_PALETTES).
   1. Before the page is drawn, it applies the user's saved palette and light/dark choice,
      so there is no flash of the default colours.
   2. Once the page is there, it adds a palette menu to the top bar and a credit block to
      the footer. Both are added from here so the portal's own templates stay untouched.
   The choice is stored in the browser (localStorage), per user and per browser. */
(function () {
  'use strict';

  var KEY_PALETTE = 'hibu.palette';
  var KEY_THEME = 'hibu.theme';           // 'light', 'dark' or '' (follow the system)
  var CONFIG = window.HIBU_PALETTES || { default: 'imbb', palettes: [] };
  var root = document.documentElement;
  var systemDark = window.matchMedia ? window.matchMedia('(prefers-color-scheme: dark)') : null;

  function stored(key) {
    try { return window.localStorage.getItem(key) || ''; } catch (e) { return ''; }
  }
  function store(key, value) {
    try { window.localStorage.setItem(key, value); } catch (e) { /* storage unavailable */ }
  }
  function known(id) {
    return CONFIG.palettes.some(function (p) { return p.id === id; });
  }
  function currentPalette() {
    var id = stored(KEY_PALETTE);
    return known(id) ? id : CONFIG.default;
  }
  function currentTheme() {
    var t = stored(KEY_THEME);
    return (t === 'light' || t === 'dark') ? t : '';
  }
  function resolvedTheme() {
    return currentTheme() || (systemDark && systemDark.matches ? 'dark' : 'light');
  }

  function apply() {
    var theme = resolvedTheme();
    root.setAttribute('data-palette', currentPalette());
    root.setAttribute('data-theme', theme);
    root.setAttribute('data-bs-theme', theme);   // lets the portal's own dark styles apply
    refreshMenu();
  }

  // ---- Palette menu ------------------------------------------------------------------------
  function el(tag, attrs, text) {
    var node = document.createElement(tag);
    Object.keys(attrs || {}).forEach(function (k) { node.setAttribute(k, attrs[k]); });
    if (text) node.textContent = text;
    return node;
  }

  function buildMenu() {
    var bar = document.getElementById('navbar');
    if (!bar || document.getElementById('hibu-pal')) return;

    var wrap = el('div', { id: 'hibu-pal', class: 'nav-item dropdown hibu-pal' });
    var toggle = el('button', {
      type: 'button', class: 'nav-link dropdown-toggle', 'data-bs-toggle': 'dropdown',
      'aria-expanded': 'false', 'aria-label': 'Colour palette', title: 'Colour palette'
    });
    toggle.appendChild(el('span', { class: 'hibu-sw', id: 'hibu-sw-current', 'aria-hidden': 'true' }));
    wrap.appendChild(toggle);

    var menu = el('div', { class: 'dropdown-menu dropdown-menu-end hibu-pal-menu', role: 'menu', 'aria-label': 'Colour palette' });
    var group = null;
    CONFIG.palettes.forEach(function (p) {
      if (p.group !== group) {
        group = p.group;
        menu.appendChild(el('h6', { class: 'dropdown-header' }, group));
      }
      var item = el('button', { type: 'button', class: 'dropdown-item', role: 'menuitemradio', 'data-palette': p.id });
      item.appendChild(el('span', { class: 'hibu-sw', 'data-p': p.id, 'aria-hidden': 'true' }));
      item.appendChild(el('span', {}, p.label));
      item.addEventListener('click', function () { store(KEY_PALETTE, p.id); apply(); });
      menu.appendChild(item);
    });

    var seg = el('div', { class: 'hibu-theme', role: 'group', 'aria-label': 'Light or dark' });
    [['light', 'Light'], ['dark', 'Dark'], ['', 'Auto']].forEach(function (t) {
      var b = el('button', { type: 'button', 'data-theme-choice': t[0] }, t[1]);
      b.addEventListener('click', function (ev) {
        ev.stopPropagation();               // keep the menu open while trying light and dark
        store(KEY_THEME, t[0]);
        apply();
      });
      seg.appendChild(b);
    });
    menu.appendChild(seg);

    wrap.appendChild(menu);
    bar.appendChild(wrap);
    refreshMenu();
  }

  function refreshMenu() {
    var wrap = document.getElementById('hibu-pal');
    if (!wrap) return;
    var palette = currentPalette();
    var theme = resolvedTheme();
    var choice = currentTheme();
    wrap.querySelectorAll('.hibu-sw[data-p]').forEach(function (sw) { sw.setAttribute('data-m', theme); });
    var current = document.getElementById('hibu-sw-current');
    if (current) { current.setAttribute('data-p', palette); current.setAttribute('data-m', theme); }
    wrap.querySelectorAll('[data-palette]').forEach(function (item) {
      item.setAttribute('aria-checked', item.getAttribute('data-palette') === palette ? 'true' : 'false');
    });
    wrap.querySelectorAll('[data-theme-choice]').forEach(function (b) {
      b.setAttribute('aria-pressed', b.getAttribute('data-theme-choice') === choice ? 'true' : 'false');
    });
  }

  // ---- Footer: credit line and institute marks -----------------------------------------------
  function markLink(mark, href, title) {
    var a = el('a', { class: 'hibu-mark', 'data-mark': mark, href: href, target: '_blank', rel: 'noopener', title: title, 'aria-label': title });
    return a;
  }

  function buildCredit() {
    var footer = document.querySelector('footer.footer');
    if (!footer || document.getElementById('hibu-credit')) return;

    var block = el('div', { id: 'hibu-credit', class: 'hibu-credit' });

    var marks = el('div', { class: 'hibu-marks' });
    var imbb = markLink('imbb', 'https://www.imbb.forth.gr/', 'Institute of Molecular Biology and Biotechnology');
    imbb.appendChild(el('span', { class: 'hibu-mark-shape' }));
    var forth = markLink('forth', 'https://www.forth.gr/', 'Foundation for Research and Technology, Hellas');
    forth.appendChild(el('span', { class: 'hibu-mark-shape' }));
    var cglab = markLink('cglab', 'https://cgenomicslab.org/', 'CGLab, Comparative Genomics Lab, IMBB-FORTH');
    var script = document.querySelector('script[src*="/hibu/hibu.js"]');
    var base = script ? script.getAttribute('src').replace(/hibu\.js.*$/, '') : '/public/hibu/';
    cglab.appendChild(el('img', { src: base + 'mark-cglab.png', alt: '' }));
    marks.appendChild(imbb);
    marks.appendChild(forth);
    marks.appendChild(cglab);
    block.appendChild(marks);

    var line = el('div', {});
    line.appendChild(el('span', { class: 'hibu-credit-name' }, 'HIBU OnDemand'));
    line.appendChild(document.createTextNode(' · built by '));
    line.appendChild(el('a', { href: 'https://cgenomicslab.org/', target: '_blank', rel: 'noopener' }, 'CGLab'));
    line.appendChild(document.createTextNode(' · powered by Open OnDemand'));
    block.appendChild(line);

    // Between the portal's own "powered by" logo and its version text.
    var last = footer.lastElementChild;
    footer.insertBefore(block, last);
  }

  // The "Start a session" form on the AI agent page: open the portal's terminal for the chosen
  // tool and folder. The address pattern comes from the page (data-terminal, with TOOL in it).
  function wireAgentForm() {
    var form = document.getElementById('hibu-agent-form');
    if (!form || form.getAttribute('data-wired')) return;
    form.setAttribute('data-wired', '1');
    form.addEventListener('submit', function (ev) {
      ev.preventDefault();
      var tool = form.querySelector('input[name="tool"]:checked');
      if (!tool) return;
      var home = form.getAttribute('data-home') || '';
      var folder = (form.querySelector('input[name="folder"]').value || '').trim();
      if (folder === '~') folder = home;
      else if (folder.indexOf('~/') === 0) folder = home + folder.slice(1);
      else if (folder && folder.charAt(0) !== '/') folder = home + '/' + folder;
      var url = form.getAttribute('data-terminal').replace('TOOL', encodeURIComponent(tool.value));
      if (folder) url += folder.split('/').map(encodeURIComponent).join('/');
      window.open(url, '_blank', 'noopener');
    });
  }

  function build() { buildMenu(); buildCredit(); wireAgentForm(); }

  // 1. Before first paint.
  apply();

  // 2. When the page is ready, and again after in-page navigation (the portal swaps page
  //    content without a full reload).
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', build);
  } else {
    build();
  }
  document.addEventListener('turbo:load', build);
  document.addEventListener('turbo:render', function () { apply(); build(); });

  // On a phone: a tap outside the open menu closes it, and does nothing else (the link or button
  // under the finger is not followed). Set once on the document, so in-page navigation keeps it.
  document.addEventListener('click', function (ev) {
    var menu = document.getElementById('navbar');
    var button = document.querySelector('nav.navbar .navbar-toggler');
    if (!menu || !button || !menu.classList.contains('show')) return;
    if (window.getComputedStyle(button).display === 'none') return;       // wide screen: no such menu
    if (ev.target.closest && ev.target.closest('nav.navbar')) return;      // a tap in the menu or the bar
    ev.preventDefault();
    ev.stopPropagation();
    button.click();
  }, true);

  // Follow the system setting while the user's choice is "Auto".
  if (systemDark && systemDark.addEventListener) {
    systemDark.addEventListener('change', function () { if (!currentTheme()) apply(); });
  }
})();
