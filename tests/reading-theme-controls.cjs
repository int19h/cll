function themeControls(page) {
  const narrow = page.viewportSize().width <= 512;
  const toggle = page.locator(narrow ? '.reading-more-toggle' : '.reading-theme-toggle');
  const menu = page.locator(narrow ? '#reading-more' : '#reading-theme');
  return {toggle, menu};
}

async function chooseTheme(page, name) {
  const {toggle, menu} = themeControls(page);
  await toggle.click();
  await menu.getByRole('button', {name, exact: true}).click();
}

module.exports = {themeControls, chooseTheme};
