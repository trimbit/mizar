// A file of its own because the Content Security Policy blocks inline scripts.
// Same rules as applyTheme() in theme.js, but before the first paint so the page never flashes in the other theme.
(function () {
  var theme = 'auto';
  try { theme = localStorage.getItem('theme') || 'auto'; } catch (_) {}
  var dark = theme === 'auto'
    ? matchMedia('(prefers-color-scheme: dark)').matches
    : /^(dark|ember|midnight|moonlight|nord|slate)$/.test(theme);
  var root = document.documentElement;
  root.dataset.theme = root.dataset.bsTheme = dark ? 'dark' : 'light';
  var meta = document.querySelector('meta[name="theme-color"]');
  meta.content = dark ? meta.dataset.dark : meta.dataset.light;
})();
