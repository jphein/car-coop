const { test, expect } = require('@playwright/test');

test.use({ viewport: { width: 320, height: 568 }, isMobile: true, hasTouch: true });

test('signed-in navigation fits narrow phones and short landscape screens', async ({ page }) => {
  test.setTimeout(120_000);
  await page.goto('/en/login');
  await page.getByLabel('Email').fill('a11y-user@test.local');
  await page.getByLabel('Password').fill('ScenarioPass123!');
  await page.getByRole('button', { name: 'Log In' }).click();
  await expect(page).toHaveURL(/\/admin\/car\/show$/);

  const links = page.locator('#mobile-bottom-nav a');
  await expect(links).toHaveCount(6);
  const paths = await links.evaluateAll(items => items.map(item => item.pathname));
  for (const path of [...paths, '/admin/car/show', '/admin/user/edit', '/admin/user/list']) {
    await page.goto(path);
    await expect(links).toHaveCount(6);
    await page.evaluate(() => {
      document.querySelector('#navbar-brand-name').textContent = 'Shared family car with a very long name';
      // Small test fixtures normally have only one page of results.
      if (document.querySelector('#mobile-nav-messages.active, #mobile-nav-expenses.active')) {
        const pager = document.createElement('div');
        pager.className = 'd-flex justify-content-center';
        pager.innerHTML = '<nav><ul class="pagination">' +
          Array.from({ length: 12 }, (_, i) => '<li class="page-item"><a class="page-link">' + i + '</a></li>').join('') +
          '</ul></nav>';
        document.querySelector('main').append(pager);
      }
    });
    for (const width of [320, 390, 768]) {
      await page.setViewportSize({ width, height: 640 });
      for (const theme of ['classic', 'paper', 'dark', 'light']) {
        const layout = await page.evaluate(async theme => {
          document.documentElement.dataset.theme = theme;
          document.querySelector('.navbar').dataset.bsTheme = theme === 'paper' ? 'light' : 'dark';
          await new Promise(resolve => requestAnimationFrame(resolve));
          await document.fonts.ready;
          const width = document.documentElement.clientWidth;
          const outside = [...document.querySelectorAll('.navbar-toggler, .mobile-nav-item, .mobile-nav-item span, .mobile-nav-item i')]
            .filter(el => {
              const r = el.getBoundingClientRect();
              return !r.width || r.left < 0 || r.right > width || r.top < 0 || r.bottom > innerHeight;
            }).map(el => el.outerHTML.slice(0, 60));
          const blocked = [...document.querySelectorAll('.navbar-toggler, .mobile-nav-item')]
            .filter(el => {
              const r = el.getBoundingClientRect();
              return !el.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2));
            }).map(el => el.id || el.className);
          const toggle = document.querySelector('.navbar-toggler').getBoundingClientRect();
          const brand = document.querySelector('.navbar-brand').getBoundingClientRect();
          return { width, scroll: document.documentElement.scrollWidth, outside, blocked,
            sameRow: toggle.top < brand.bottom && toggle.left >= brand.right,
            bar: document.querySelector('#mobile-bottom-nav').offsetHeight };
        }, theme);
        expect.soft(layout, path + ' ' + theme).toMatchObject({ width, scroll: width, outside: [], blocked: [], sameRow: true });
        expect.soft(layout.bar).toBeLessThanOrEqual(68);
      }
    }
  }

  await page.setViewportSize({ width: 568, height: 320 });
  await page.locator('.navbar-toggler').click();
  await page.locator('#nav-admin > a').click();
  await page.locator('#nav-admin .dropdown-item:visible').last().click({ trial: true });
  await page.locator('#nav-user > a').click();
  const logout = page.locator('#nav-user button');
  await logout.scrollIntoViewIfNeeded();
  await expect(logout).toBeInViewport({ ratio: 1 });
  await logout.click({ trial: true });
});
