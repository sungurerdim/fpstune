// fpstune catalogue page: search, filters, copy buttons, deep links.
// The page reads fully without this file; everything here is an addition.
(function () {
  'use strict';

  var lang = document.documentElement.lang;
  var main = document.getElementById('settings');
  var announce = document.getElementById('announce');
  var rows = Array.prototype.slice.call(main.querySelectorAll('details.row'));

  // Copy buttons: shown only where the browser can copy.
  if (navigator.clipboard && navigator.clipboard.writeText) {
    Array.prototype.forEach.call(document.querySelectorAll('button.copy'), function (button) {
      button.hidden = false;
      button.addEventListener('click', function () {
        var text = button.parentNode.querySelector('code').textContent;
        navigator.clipboard.writeText(text).then(function () {
          button.textContent = main.dataset.copied;
          announce.textContent = main.dataset.copied;
          setTimeout(function () {
            button.textContent = main.dataset.copy;
            announce.textContent = '';
          }, 2000);
        }, function () {
          announce.textContent = main.dataset.copyFailed;
        });
      });
    });
  }

  // Search and filters.
  var filters = document.getElementById('filters');
  var search = document.getElementById('f-search');
  var category = document.getElementById('f-category');
  var risk = document.getElementById('f-risk');
  var kind = document.getElementById('f-kind');
  var restart = document.getElementById('f-restart');
  var shown = document.getElementById('shown');
  var sections = Array.prototype.slice.call(main.querySelectorAll('section.category'));
  var texts = rows.map(function (row) {
    return (row.id + ' ' + row.textContent).toLocaleLowerCase(lang);
  });

  function filter() {
    var query = search.value.trim().toLocaleLowerCase(lang);
    var count = 0;
    rows.forEach(function (row, i) {
      var data = row.dataset;
      var show = (!category.value || data.category === category.value) &&
        (!risk.value || data.risk === risk.value) &&
        (!kind.value || data.kind === kind.value) &&
        (!restart.checked || data.restart !== 'none') &&
        (!query || texts[i].indexOf(query) !== -1);
      row.hidden = !show;
      if (show) { count += 1; }
    });
    sections.forEach(function (section) {
      section.hidden = !section.querySelector('details.row:not([hidden])');
    });
    shown.textContent = shown.dataset.template.replace('{0}', count).replace('{1}', rows.length);
  }

  filters.hidden = false;
  filters.addEventListener('input', filter);
  filters.addEventListener('change', filter);
  filter();

  // A deep link (#category:name) opens its row.
  function openTarget() {
    var id;
    try { id = decodeURIComponent(location.hash.slice(1)); } catch (e) { return; }
    var row = id && document.getElementById(id);
    if (row && row.tagName === 'DETAILS' && !row.hidden) {
      row.open = true;
      row.scrollIntoView();
    }
  }

  window.addEventListener('hashchange', openTarget);
  openTarget();
})();
