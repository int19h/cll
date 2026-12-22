// Keep the theme that the reader chose in the online book.
try {
  var theme = localStorage.getItem('cll-theme');
  if (theme === 'light' || theme === 'dark') document.documentElement.dataset.theme = theme;
} catch (e) {}
