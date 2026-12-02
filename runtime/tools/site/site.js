// fpstune catalogue page: search, filters, copy buttons, deep links.
// The page reads fully without this script; everything here is an addition.
(function () {
  'use strict';

  var root = document.documentElement;
  var lang = root.lang;
  var list = document.getElementById('settings');
  var announce = document.getElementById('announce');
  var rows = Array.prototype.slice.call(list.querySelectorAll('details.row'));
  var sections = Array.prototype.slice.call(list.querySelectorAll('section.category'));
  root.className = 'js';

  // Copy buttons: shown only where the browser can copy.
  if (navigator.clipboard && navigator.clipboard.writeText) {
    Array.prototype.forEach.call(document.querySelectorAll('button.copy'), function (button) {
      button.hidden = false;
      button.addEventListener('click', function () {
        var text = button.parentNode.querySelector('code').textContent;
        navigator.clipboard.writeText(text).then(function () {
          button.textContent = list.dataset.copied;
          announce.textContent = list.dataset.copied;
          setTimeout(function () {
            button.textContent = list.dataset.copy;
            announce.textContent = '';
          }, 2000);
        }, function () {
          announce.textContent = list.dataset.copyFailed;
        });
      });
    });
  }

  // Search and filters.
  var search = document.getElementById('f-search');
  var selects = {
    category: document.getElementById('f-category'),
    gain: document.getElementById('f-gain'),
    risk: document.getElementById('f-risk'),
    kind: document.getElementById('f-kind')
  };
  var restart = document.getElementById('f-restart');
  var shown = document.getElementById('shown');
  var reset = document.getElementById('f-reset');
  var empty = document.getElementById('empty');
  var texts = rows.map(function (row) {
    return (row.id + ' ' + row.textContent).toLocaleLowerCase(lang);
  });

  function filter() {
    var query = search.value.trim().toLocaleLowerCase(lang);
    var words = query ? query.split(/\s+/) : [];
    var count = 0;
    rows.forEach(function (row, i) {
      var data = row.dataset;
      var show = (!selects.category.value || data.category === selects.category.value) &&
        (!selects.gain.value || data.gain.split(' ').indexOf(selects.gain.value) !== -1) &&
        (!selects.risk.value || data.risk === selects.risk.value) &&
        (!selects.kind.value || data.kind === selects.kind.value) &&
        (!restart.checked || data.restart !== 'none') &&
        words.every(function (word) { return texts[i].indexOf(word) !== -1; });
      row.hidden = !show;
      if (show) { count += 1; }
    });
    sections.forEach(function (section) {
      section.hidden = !section.querySelector('details.row:not([hidden])');
    });
    shown.textContent = shown.dataset.template.replace('{0}', count).replace('{1}', rows.length);
    reset.hidden = count === rows.length;
    empty.hidden = count !== 0;
  }

  function clear() {
    search.value = '';
    Object.keys(selects).forEach(function (name) { selects[name].value = ''; });
    restart.checked = false;
    filter();
  }

  document.getElementById('searchbar').hidden = false;
  document.getElementById('filters').hidden = false;
  [search, restart, selects.category, selects.gain, selects.risk, selects.kind].forEach(function (control) {
    control.addEventListener('input', filter);
    control.addEventListener('change', filter);
  });
  reset.addEventListener('click', function () { clear(); search.focus(); });
  document.getElementById('empty-reset').addEventListener('click', function () { clear(); search.focus(); });
  filter();

  // Open all / close all: for reading on, for Ctrl+F in the commands, for print.
  var toggle = document.getElementById('f-toggle');
  var allOpen = false;
  function setAll(open) {
    allOpen = open;
    rows.forEach(function (row) { row.open = open; });
    toggle.textContent = open ? toggle.dataset.close : toggle.dataset.open;
  }
  toggle.addEventListener('click', function () { setAll(!allOpen); });
  window.addEventListener('beforeprint', function () { setAll(true); });

  // A deep link (#category:name) opens its row, also when a filter hides it.
  function openTarget() {
    var id;
    try { id = decodeURIComponent(location.hash.slice(1)); } catch (e) { return; }
    var target = id && document.getElementById(id);
    if (!target || !list.contains(target)) { return; }
    if (target.hidden || (target.parentNode && target.parentNode.hidden)) { clear(); }
    if (target.tagName === 'DETAILS') { target.open = true; }
    target.scrollIntoView();
  }

  window.addEventListener('hashchange', openTarget);
  openTarget();

  // The other language opens at the same setting.
  var twin = document.getElementById('twin');
  twin.addEventListener('click', function () {
    twin.href = twin.getAttribute('href').split('#')[0] + location.hash;
  });
})();
