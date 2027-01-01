import { test, expect } from '@playwright/test';
import AxeBuilder from '@axe-core/playwright';
import { pathToFileURL } from 'node:url';
import { resolve } from 'node:path';

// The coverage card (#313). `report-coverage` has a name made of markup, one of
// 152 characters without a space, and a target without lines.
// `report-coverage-many` has 50 targets in two bundles, and no failure.
const url = (name: string) =>
  pathToFileURL(resolve(__dirname, `../fixtures/${name}.html`)).href;

const NARROW = { width: 375, height: 812 };
const WIDE = { width: 1440, height: 900 };

test('a target name made of markup stays text', async ({ page }) => {
  await page.goto(url('report-coverage'));

  await expect(page.locator('.coverage-card img')).toHaveCount(0);
  await expect(page.locator('.coverage-name').first())
    .toHaveText('<img src=x onerror=alert(1)> & "Co" [[TITLE]]');
});

for (const viewport of [NARROW, WIDE]) {
  for (const name of ['report-coverage', 'report-coverage-many']) {
    test(`${name} fits a window ${viewport.width} wide`, async ({ page }) => {
      await page.setViewportSize(viewport);
      await page.goto(url(name));

      const { card, outside, overlapping } = await page.evaluate(() => {
        const box = document.querySelector('.coverage-card')!.getBoundingClientRect();
        const rows = [...document.querySelectorAll('.coverage-targets li')];
        return {
          card: { left: box.left, right: box.right },
          outside: rows.flatMap((row) => [...row.children]).filter((part) => {
            const { left, right } = part.getBoundingClientRect();
            return left < box.left || right > box.right;
          }).length,
          overlapping: rows.filter((row) => {
            const [label, percentage] = [...row.children].map((c) => c.getBoundingClientRect());
            return label.width < 60 || label.right > percentage.left;
          }).length,
        };
      });
      expect(card.left).toBeGreaterThanOrEqual(0);
      expect(card.right).toBeLessThanOrEqual(viewport.width);
      expect(outside, 'parts cut off by the edge of the card').toBe(0);
      expect(overlapping, 'names squeezed or under their number').toBe(0);
      expect(
        await page.evaluate(() => document.documentElement.scrollWidth),
      ).toBeLessThanOrEqual(viewport.width);
    });

    for (const colorScheme of ['light', 'dark'] as const) {
      test(`${name} has no accessibility violation, ${viewport.width} wide, ${colorScheme}`, async ({ page }) => {
        await page.emulateMedia({ colorScheme });
        await page.setViewportSize(viewport);
        await page.goto(url(name));
        await expect(page.locator('.coverage-targets li').first()).toBeVisible();

        const { violations } = await new AxeBuilder({ page }).include('#run-summary').analyze();
        expect(violations.map((v) => `[${v.impact}] ${v.id}: ${v.help}`)).toEqual([]);
      });
    }
  }
}

test('50 targets scroll in the band and leave the tests in view', async ({ page }) => {
  await page.setViewportSize(WIDE);
  await page.goto(url('report-coverage-many'));

  await expect(page.locator('.coverage-targets li')).toHaveCount(50);
  const overflow = await page.locator('#run-summary')
    .evaluate((band) => band.scrollHeight - band.clientHeight);
  expect(overflow).toBeGreaterThan(0);
  await expect(page.locator('#view-tests .test-summary').first()).toBeInViewport();
});

test('a keyboard reaches the card, scrolls it and folds it', async ({ page }) => {
  await page.setViewportSize(NARROW);
  await page.goto(url('report-coverage-many'));
  const summary = page.locator('.coverage-card > summary');
  const last = page.locator('.coverage-targets li').last();
  await expect(last).not.toBeInViewport();

  for (let i = 0; i < 10; i += 1) {
    await page.keyboard.press('Tab');
    if (await summary.evaluate((el) => el === document.activeElement)) break;
  }
  await expect(summary).toBeFocused();
  expect(await summary.evaluate((el) => getComputedStyle(el).outlineStyle)).toBe('solid');

  await page.keyboard.press('End');
  await expect(last).toBeInViewport();

  await page.keyboard.press('Enter');
  await expect(last).toBeHidden();
  await page.keyboard.press('Enter');
  await expect(last).toBeVisible();
});

test('a screen reader gets the heading and each target as a list item', async ({ page }) => {
  await page.goto(url('report-coverage'));

  await expect(page.locator('.coverage-card')).toMatchAriaSnapshot(`
    - group:
      - heading "Code Coverage" [level=2]
      - list:
        - listitem: /onerror.* 33\\.3% 1 of 3 lines/
        - listitem: /AVeryLongTargetName.* 99\\.9% 12345 of 12346 lines/
        - listitem: Package – no lines to run
        - listitem: Shop.app 63.2% 1234 of 1953 lines
        - listitem: AppTests.xctest (test target) 90.0% 90 of 100 lines
  `);
});
