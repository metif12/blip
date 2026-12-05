// blip site interactions: theme toggle, mobile nav, copy buttons, API filter.
(function () {
  'use strict';

  // Theme: toggle between light/dark, persist, fall back to system.
  var toggle = document.getElementById('theme-toggle');
  function currentTheme() {
    return document.documentElement.dataset.theme === 'dark' ? 'dark'
      : document.documentElement.dataset.theme === 'light' ? 'light'
      : (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light');
  }
  if (toggle) {
    toggle.addEventListener('click', function () {
      var next = currentTheme() === 'dark' ? 'light' : 'dark';
      document.documentElement.dataset.theme = next;
      try { localStorage.setItem('blip-theme', next); } catch (e) {}
    });
  }

  // Mobile nav.
  var navToggle = document.getElementById('nav-toggle');
  var mobileNav = document.getElementById('mobile-nav');
  if (navToggle && mobileNav) {
    navToggle.addEventListener('click', function () {
      var open = mobileNav.classList.toggle('open');
      navToggle.setAttribute('aria-expanded', open ? 'true' : 'false');
      navToggle.setAttribute('aria-label', open ? 'Close menu' : 'Open menu');
    });
    mobileNav.addEventListener('click', function (e) {
      if (e.target && e.target.tagName === 'A') {
        mobileNav.classList.remove('open');
        navToggle.setAttribute('aria-expanded', 'false');
      }
    });
  }

  // Active nav link.
  try {
    var path = window.location.pathname.split('/').pop() || 'index.html';
    var links = document.querySelectorAll('.site-nav a');
    for (var i = 0; i < links.length; i++) {
      var href = links[i].getAttribute('href');
      if (href && href.replace(/^\//, '') === path) {
        links[i].setAttribute('aria-current', 'page');
      }
    }
  } catch (e) {}

  // Copy buttons on code blocks.
  function addCopyButtons() {
    if (!navigator.clipboard) return;
    var blocks = document.querySelectorAll('pre');
    for (var i = 0; i < blocks.length; i++) {
      (function (pre) {
        if (pre.querySelector('.copy-btn')) return;
        var btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'copy-btn';
        btn.textContent = 'copy';
        btn.addEventListener('click', function () {
          var code = pre.querySelector('code');
          var text = code ? code.textContent : pre.textContent;
          navigator.clipboard.writeText(text).then(function () {
            btn.textContent = 'copied';
            setTimeout(function () { btn.textContent = 'copy'; }, 1500);
          });
        });
        pre.appendChild(btn);
      })(blocks[i]);
    }
  }
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', addCopyButtons);
  } else {
    addCopyButtons();
  }

  // API page live filter: on api.html, inject a search box after the h1
  // (api.md itself stays pinned to `blip doc` output, so the box lives in JS).
  function setupApiFilter() {
    if (!window.location.pathname.endsWith('api.html')) return;
    var h1 = document.querySelector('main h1');
    if (!h1 || document.getElementById('api-search')) return;
    var note = document.createElement('p');
    note.className = 'api-note';
    note.textContent = 'Search filters the reference below. Generated from lib/std.blip — the source of truth.';
    var search = document.createElement('input');
    search.id = 'api-search';
    search.className = 'api-search';
    search.type = 'search';
    search.placeholder = 'Filter functions… (e.g. map, table, result)';
    search.setAttribute('aria-label', 'Filter API reference');
    h1.after(search);
    search.after(note);
    search.addEventListener('input', function () {
      var q = search.value.trim().toLowerCase();
      var heads = document.querySelectorAll('main h2');
      for (var i = 0; i < heads.length; i++) {
        var h = heads[i];
        var show = !q || h.textContent.toLowerCase().indexOf(q) !== -1;
        h.style.display = show ? '' : 'none';
        var el = h.nextElementSibling;
        while (el && el.tagName !== 'H2') {
          el.style.display = show ? '' : 'none';
          el = el.nextElementSibling;
        }
      }
    });
  }
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', setupApiFilter);
  } else {
    setupApiFilter();
  }
})();
