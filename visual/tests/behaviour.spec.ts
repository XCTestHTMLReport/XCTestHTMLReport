import { test, expect, type Page } from '@playwright/test';
import { pathToFileURL } from 'node:url';
import { resolve } from 'node:path';

const reportURL = pathToFileURL(resolve(__dirname, '../fixtures/report.html')).href;

test('the failed filter hides passing tests', async ({ page }) => {
  await page.goto(reportURL);

  const visibleRows = () => page.locator('#view-tests .run-view.active .test-summary:visible').count();

  const all = await visibleRows();
  expect(all, 'fixture must render test rows').toBeGreaterThan(0);

  await page.locator('.pill', { hasText: /^Failed \(\d+\)$/ }).click();
  const failed = await visibleRows();

  expect(failed, 'filtering to Failed must hide rows').toBeLessThan(all);
  expect(failed, 'the fixture has failing tests, so some rows must remain').toBeGreaterThan(0);
});

// ---- #460: the expected-failure bucket ----------------------------------
//
// The defect, stated as the page saw it: an expected failure carries
// `.expected-failure` and none of the four classes the old filters knew, so
// "Passed" left it on screen — a reader asking for the tests that passed was
// shown one that did not — and "All" could not put it back, because "All" only
// ever set `display: block` on those same four. The group pass then read the
// row as hidden, so a suite of nothing but expected failures vanished from the
// tree the moment the reader touched any filter, "All" included.
//
// Three assertions, because each half fails differently: the pill exists, it
// selects exactly its own rows, and every other pill hides them.
test('expected failures have a filter of their own', async ({ page }) => {
  await page.goto(reportURL);

  const scope = '#view-tests .run-view.active';
  const expected = page.locator(`${scope} .test-summary.expected-failure`);
  const visible = () => page.locator(`${scope} .test-summary:visible`).count();

  expect(
    await expected.count(),
    'the fixture must hold an expected failure, or nothing here is under test',
  ).toBeGreaterThan(0);

  const pill = page.locator('.pill', { hasText: /^Expected failures \(\d+\)$/ });
  await expect(pill, '#460: the status must have a pill').toHaveCount(1);

  await pill.click();
  await expect(expected.first(), 'choosing it must show the expected failures').toBeVisible();
  expect(
    await visible(),
    'and only those',
  ).toBe(await expected.count());

  // The half the old code could not do at all.
  await page.locator('.pill', { hasText: /^Passed \(\d+\)$/ }).click();
  await expect(
    expected.first(),
    'a reader asking for passing tests must not be shown an expected failure',
  ).toBeHidden();

  await page.locator('.pill', { hasText: /^All \(\d+\)$/ }).click();
  await expect(expected.first(), 'and "All" must bring it back').toBeVisible();
});

// The consequence of the same defect one level up. A suite whose rows are all
// expected failures had every row unfiltered and therefore, to the group pass,
// no visible rows at all — so the suite was hidden while the reader was asking
// to see everything.
test('a suite of expected failures survives every filter that should show it', async ({ page }) => {
  await page.goto(reportURL);

  const groups = page.locator('#view-tests .run-view.active .test-summary-group');
  const withExpected = groups.filter({ has: page.locator('.test-summary.expected-failure') });
  expect(await withExpected.count(), 'the fixture must hold such a suite').toBeGreaterThan(0);

  for (const label of [/^All \(\d+\)$/, /^Expected failures \(\d+\)$/]) {
    await page.locator('.pill', { hasText: label }).click();
    await expect(
      withExpected.first(),
      `the suite holding an expected failure must stay in the tree under ${label}`,
    ).toBeVisible();
  }
});

// ---- The name filter ----------------------------------------------------

test('the name filter narrows the tree and composes with the pills', async ({ page }) => {
  await page.goto(reportURL);

  const scope = '#view-tests .run-view.active';
  const visible = () => page.locator(`${scope} .test-summary:visible`).count();
  const field = page.locator(`${scope} .tests-filter`);

  const all = await visible();
  expect(all, 'fixture must render test rows').toBeGreaterThan(1);

  await field.fill('testFails');
  const named = await visible();
  expect(named, 'typing a name must hide the rows that do not match').toBeLessThan(all);
  expect(named, 'and keep the one that does').toBeGreaterThan(0);
  // `> p.list-item >`, because a retried row nests an iteration row inside it
  // and every one of those carries a `.row-name` of its own.
  await expect(page.locator(`${scope} .test-summary:visible > p.list-item > .row-name`))
    .toHaveText([/testFails/]);

  // Composed, not replaced: a status that excludes the named row must leave
  // nothing, which is what "both filters apply" means and what a filter that
  // reset its neighbour would get wrong.
  await page.locator('.pill', { hasText: /^Passed \(\d+\)$/ }).click();
  expect(await visible(), 'Passed + "testFails" selects nothing').toBe(0);

  await field.fill('');
  const passing = await visible();
  expect(passing, 'clearing the field leaves the status filter in effect')
    .toBeGreaterThan(0);
  expect(passing, 'which still hides the failing rows').toBeLessThan(all);
});

// A filter over a tree has to read the tree, not only its leaves: typing the
// name of a suite that is on screen must keep that suite and the tests inside
// it, which is what the same query does in Xcode's outline. Matching leaves
// alone would empty the pane on a name the reader can see.
test('the name filter matches suite names too', async ({ page }) => {
  await page.goto(reportURL);

  const scope = '#view-tests .run-view.active';
  const suite = page.locator(`${scope} .test-summary-group`).first();
  const suiteName = (await suite.locator('.row-name').first().textContent())!.trim();
  expect(suiteName.length, 'the fixture must name its suites').toBeGreaterThan(0);

  const rowsUnderSuite = await suite.locator('.test-summary').count();
  expect(rowsUnderSuite, 'and put tests inside them').toBeGreaterThan(0);
  // The precondition that makes this a test of ancestry rather than of
  // substring matching: no test row may carry the suite's name itself.
  const selfNamed = await page.locator(`${scope} .test-summary > p.list-item > .row-name`)
    .evaluateAll((els, name) => els.filter((el) => el.textContent!.includes(name)).length, suiteName);
  expect(selfNamed, 'no row may match the suite name on its own').toBe(0);

  await page.locator(`${scope} .tests-filter`).fill(suiteName);
  await expect(suite, 'the suite the reader named must stay').toBeVisible();
  expect(
    await page.locator(`${scope} .test-summary:visible`).count(),
    'and bring the tests inside it',
  ).toBe(rowsUnderSuite);
});

// The target's name stands over its suites instead of being a row of its own
// (#267), and everything a suite's name does under a filter it has to do too.
test('the target heading filters, hides and returns with its suites', async ({ page }) => {
  await page.goto(reportURL);

  const scope = '#view-tests .run-view.active';
  const heading = page.locator(`${scope} .target-heading`);
  const field = page.locator(`${scope} .tests-filter`);
  const visible = () => page.locator(`${scope} .test-summary:visible`).count();
  await expect(heading).toHaveCount(1);
  const all = await visible();
  expect(all).toBeGreaterThan(0);

  await field.fill((await heading.textContent())!.trim());
  expect(await visible(), "the target's name must keep every test in it").toBe(all);

  await field.fill('zzz-no-such-test');
  await expect(heading, 'a heading over nothing must go').toBeHidden();

  // A digest row reveals a hidden test, and with it the target it belongs to.
  await page.locator('.digest-jump').first().click();
  await expect(heading).toBeVisible();
  expect(await visible(), 'the one test the digest named').toBe(1);

  await field.fill('');
  expect(await visible()).toBe(all);
});

// With two targets, each label goes and returns with its own rows only.
test('each target heading follows its own rows', async ({ page }) => {
  await page.goto(reportURL.replace('report.html', 'report-targets.html'));

  const scope = '#view-tests .run-view.active';
  const headings = page.locator(`${scope} .target-heading:visible`);
  const field = page.locator(`${scope} .tests-filter`);
  const both = ['SyntheticTests', 'SyntheticUITests'];
  await expect(headings).toHaveText(both);

  await field.fill('testLaunches');
  await expect(headings).toHaveText(['SyntheticUITests']);
  await field.fill('testPasses');
  await expect(headings).toHaveText(['SyntheticTests']);
  await field.fill('SyntheticUITests');
  await expect(headings).toHaveText(['SyntheticUITests']);
  await field.fill('');
  await expect(headings).toHaveText(both);

  await page.locator('.pill', { hasText: /^Failed \(\d+\)$/ }).click();
  await expect(headings).toHaveText(['SyntheticTests']);
  await page.locator('.pill', { hasText: /^All \(\d+\)$/ }).click();
  await expect(headings).toHaveText(both);
});

// A suite whose every row a filter hid must go with them, however deep it is.
// The pass A3b replaces bailed out on any group holding a sub-group, so a suite
// holding only other suites survived every filter as an empty heading.
test('a suite goes when its last visible row does', async ({ page }) => {
  await page.goto(reportURL);

  const scope = '#view-tests .run-view.active';
  const groups = page.locator(`${scope} .test-summary-group`);
  expect(await groups.count(), 'the fixture must render suites').toBeGreaterThan(0);
  await expect(groups.first()).toBeVisible();

  // A name no test carries, so every row in every suite is hidden and no
  // heading has anything left to head.
  await page.locator(`${scope} .tests-filter`).fill('zzz-no-such-test');
  await expect(
    page.locator(`${scope} .test-summary:visible`),
    'the precondition: the filter must have emptied the tree',
  ).toHaveCount(0);
  await expect(
    page.locator(`${scope} .test-summary-group:visible`),
    'so no suite heading may be left behind',
  ).toHaveCount(0);

  await page.locator(`${scope} .tests-filter`).fill('');
  await expect(groups.first(), 'and they come back when the rows do').toBeVisible();
});

// The last screenshots of a test were once emitted in front of its row, outside
// everything the filters touched: a hidden test left its pictures in the tree.
test('a filtered-out test takes its screenshots with it', async ({ page }) => {
  await page.goto(reportURL);

  const scope = '#view-tests .run-view.active';
  const tails = page.locator(`${scope} img.screenshot-tail`);
  const visibleTails = () => page.locator(`${scope} img.screenshot-tail:visible`).count();

  const total = await tails.count();
  expect(total, 'the fixture must render tail screenshots').toBeGreaterThan(0);
  expect(await visibleTails()).toBe(total);

  // `TestScreenshotFlow` emits a test's *last three* screenshots, and hiding
  // the row has to take all of them.
  const longestRun = await page.evaluate((selector) => {
    const rows = [...document.querySelectorAll(`${selector} .test-summary`)];
    return Math.max(...rows.map((row) => row.querySelectorAll('.screenshot-tail').length));
  }, scope);
  expect(longestRun, 'some row must carry more than one tail screenshot')
    .toBeGreaterThan(1);

  // Skipped, because the fixture's screenshots hang off tests that passed or
  // failed — so this hides every row that owns one.
  await page.locator('.pill', { hasText: /^Skipped \(\d+\)$/ }).click();
  expect(
    await visibleTails(),
    'every screenshot belongs to a row the reader asked not to see',
  ).toBe(0);

  await page.locator('.pill', { hasText: /^All \(\d+\)$/ }).click();
  expect(await visibleTails(), 'and they all come back').toBe(total);
});

// The last screenshots belong to the row above them (#267): on one line whatever
// the width, and low enough that the list stays a list. Wide pictures, because
// three phone screens fit a narrow window without having to shrink.
for (const width of [1300, 375]) {
  test(`the last screenshots sit on one line below their row at ${width}px`, async ({ page }) => {
    await page.route('**/screenshot.png', (route) => route.fulfill({
      contentType: 'image/svg+xml',
      body: '<svg xmlns="http://www.w3.org/2000/svg" width="1600" height="800"/>',
    }));
    await page.setViewportSize({ width, height: 1000 });
    await page.goto(reportURL);

    const row = page.locator('.run-view.active .test-summary.failed');
    const strip = row.locator('.screenshot-tails');
    // The fixture's test has two, and a test shows up to three.
    await strip.evaluate((el) => el.append(el.lastElementChild!.cloneNode()));
    const tails = strip.locator('.screenshot-tail');
    await expect(tails).toHaveCount(3);
    await expect.poll(() => tails.evaluateAll((els) =>
      els.every((el) => (el as HTMLImageElement).naturalWidth === 1600))).toBe(true);

    const title = (await row.locator('> .list-item').boundingBox())!;
    const boxes = await Promise.all((await tails.all()).map(async (el) => (await el.boundingBox())!));
    for (const [i, box] of boxes.entries()) {
      expect(box.y, 'below the row of its test').toBeGreaterThanOrEqual(title.y + title.height);
      expect(box.y, 'on one line').toBe(boxes[0].y);
      expect(box.height).toBeLessThanOrEqual(100);
      expect(box.width / box.height, 'not squashed').toBeCloseTo(2, 0);
      expect(box.x + box.width, 'inside the window').toBeLessThanOrEqual(width);
      if (i > 0) {
        expect(box.x, 'side by side').toBeGreaterThanOrEqual(boxes[i - 1].x + boxes[i - 1].width);
      }
    }

    // Open, the test shows all its screenshots, so these would be there twice.
    await row.locator('> .list-item > .drop-down-icon').click();
    await expect(strip).toBeHidden();
    await expect(row.locator('.screenshot-flow').first()).toBeVisible();
    await row.locator('> .list-item > .drop-down-icon').click();
    await expect(strip).toBeVisible();
  });
}

// #736: the small pictures open the preview the eye button opens.
const tailSvg = (index: number) => 'data:image/svg+xml,' + encodeURIComponent(
  `<svg xmlns="http://www.w3.org/2000/svg" width="${400 + index}" height="800"/>`);

async function openReportWithTails(page: Page) {
  // High enough for the list to show its pictures above the preview.
  await page.setViewportSize({ width: 1300, height: 1400 });
  await page.goto(reportURL);
  const row = page.locator('.run-view.active .test-summary.failed');
  const tails = row.locator('.screenshot-tail');
  await expect(tails).toHaveCount(2);
  // The fixture's pictures are one file with one name. Tell them apart.
  for (const index of [0, 1]) {
    await tails.nth(index).evaluate((el, [src, alt]) => {
      (el as HTMLImageElement).src = src;
      (el as HTMLImageElement).alt = alt;
    }, [tailSvg(index), `Picture ${index}`]);
  }
  return { row, tails, sheet: page.locator('#attachment-sheet'), close: page.locator('#attachment-close') };
}

test('a click on a small screenshot opens its preview and not its test', async ({ page }) => {
  const { row, tails, sheet, close } = await openReportWithTails(page);

  for (const index of [0, 1]) {
    await tails.nth(index).click();
    await expect(sheet).toBeVisible();
    await expect(page.locator('#screenshot')).toBeVisible();
    await expect(page.locator('#screenshot'), 'the picture clicked').toHaveAttribute('src', tailSvg(index));
    await expect(page.locator('#attachment-sheet-title')).toHaveText(`Picture ${index}`);
    await expect(row.locator('> .activities'), 'the test stays closed').toBeHidden();
  }
  await close.click();
  await expect(sheet).toBeHidden();
  await expect(tails.nth(1)).toBeFocused();

  // And it stays open when a picture of another test is clicked.
  const other = page.locator('.run-view.active .test-summary:not(.failed)').first();
  await other.locator('> .list-item > .drop-down-icon').click();
  await expect(other.locator('> .activities')).toBeVisible();
  await tails.first().click();
  await expect(sheet).toBeVisible();
  await expect(other.locator('> .activities')).toBeVisible();
});

for (const key of ['Enter', 'Space']) {
  test(`${key} on a small screenshot opens its preview, and closing it returns the focus`, async ({ page }) => {
    const { row, tails, sheet, close } = await openReportWithTails(page);

    await page.locator('.run-view.active .tests').focus();
    while (!(await row.locator('> .list-item.selected').count())) {
      await page.keyboard.press('ArrowDown');
    }
    await page.keyboard.press('Tab');
    await expect(tails.first()).toBeFocused();
    await page.keyboard.press('Tab');
    const tail = tails.nth(1);
    await expect(tail, 'Tab reaches each picture').toBeFocused();
    await expect(tail).toHaveAccessibleName('Picture 1');
    await expect(tail).toHaveAccessibleDescription('Open preview');
    await expect(tail).toHaveRole('button');
    await expect(tail, 'a ring shows the focus').toHaveCSS('outline-style', 'solid');
    await expect(tail).toHaveCSS('outline-width', '2px');

    await page.keyboard.press(key);
    await expect(page.locator('#screenshot')).toHaveAttribute('src', tailSvg(1));
    await expect(close, 'Close must not be behind the pictures of every later test').toBeFocused();
    await expect(row.locator('> .activities')).toBeHidden();

    await page.keyboard.press(key);
    await expect(sheet).toBeHidden();
    await expect(tail).toBeFocused();
  });
}

test('holding Enter on a small screenshot leaves its preview open', async ({ page }) => {
  const { tails, sheet } = await openReportWithTails(page);
  await tails.first().focus();
  for (let i = 0; i < 3; i += 1) await page.keyboard.down('Enter');
  await page.keyboard.up('Enter');
  await expect(sheet).toBeVisible();

  // Any other key held down on Close does what it always does.
  const prevented = await page.locator('#attachment-close').evaluate((el) => !el.dispatchEvent(
    new KeyboardEvent('keydown', { key: 'Tab', repeat: true, bubbles: true, cancelable: true })));
  expect(prevented).toBe(false);
});

test('a small screenshot whose file is missing still opens the preview', async ({ page }) => {
  const { tails, sheet } = await openReportWithTails(page);
  const errors: Error[] = [];
  page.on('pageerror', (error) => errors.push(error));
  await tails.first().evaluate((el) => el.setAttribute('src', ''));
  await tails.first().dispatchEvent('click');
  await expect(sheet).toBeVisible();
  await expect(page.locator('#attachment-sheet-title')).toHaveText('Picture 0');
  expect(errors).toEqual([]);
});

test('opening a small screenshot selects its test', async ({ page }) => {
  const { row, tails, sheet } = await openReportWithTails(page);
  const selected = page.locator('.list-item.selected');
  const scope = '.run-view.active .test-summary > .list-item';

  // With nothing selected, and with another row selected.
  for (const before of [0, 1]) {
    await page.goto(reportURL);
    if (before) await page.locator(scope).last().click();
    await expect(selected).toHaveCount(before);
    await tails.first().click();
    await expect(selected).toHaveCount(1);
    await expect(row.locator('> .list-item')).toHaveClass(/selected/);
    await expect(sheet, 'and the picture stays open').toBeVisible();
    await expect(page.locator('#screenshot')).toBeVisible();
    await expect(row.locator('> .activities')).toBeHidden();
  }

  const index = await page.locator(scope).evaluateAll((els) =>
    els.findIndex((el) => el.classList.contains('selected')));
  await page.locator('#attachment-close').click();
  await page.keyboard.press('ArrowDown');
  await expect(page.locator(scope).nth(index + 1), 'the keys go on from there').toHaveClass(/selected/);
});

// With a stop for every picture, 2000 tests put Close 6000 presses away.
test('only the small screenshots of the selected test are Tab stops', async ({ page }) => {
  await page.setViewportSize({ width: 1300, height: 1400 });
  await page.goto(reportURL.replace('report.html', 'report-multi.html'));
  const view = page.locator('#view-tests .run-view.active');
  const stops = page.locator('.screenshot-tail[tabindex="0"]');
  const failed = view.locator('.test-summary.failed');
  const passed = view.locator('.test-summary.succeeded', { has: page.locator('.screenshot-tail') }).first();
  const arrowTo = async (row: typeof failed) => {
    for (let i = 0; i < 20 && !(await row.locator('> .list-item.selected').count()); i += 1) {
      await page.keyboard.press('ArrowDown');
    }
    await expect(row.locator('> .list-item')).toHaveClass(/selected/);
  };

  expect(await page.locator('.screenshot-tail').count()).toBeGreaterThan(5);
  await expect(stops, 'nothing is selected yet').toHaveCount(0);

  // Straight after loading, with the focus nowhere.
  await arrowTo(failed);
  await expect(stops).toHaveCount(2);
  for (const index of [0, 1]) {
    await page.keyboard.press('Tab');
    await expect(failed.locator('.screenshot-tail').nth(index)).toBeFocused();
  }

  // On from a picture to a later test, and back to one further up.
  await arrowTo(passed);
  await expect(stops).toHaveCount(1);
  await page.keyboard.press('Tab');
  await expect(passed.locator('.screenshot-tail')).toBeFocused();
  for (let i = 0; i < 20 && !(await failed.locator('> .list-item.selected').count()); i += 1) {
    await page.keyboard.press('ArrowUp');
  }
  await page.keyboard.press('Tab');
  await expect(failed.locator('.screenshot-tail').first()).toBeFocused();

  // A filter hides the selected test.
  await view.locator('.pill', { hasText: /^Passed/ }).click();
  await view.locator('.tests').focus();
  await page.keyboard.press('Tab');
  await expect(page.locator('.screenshot-tail:focus'), 'no stop on a hidden picture').toHaveCount(0);
  await view.locator('.tests').focus();
  await arrowTo(passed);
  await page.keyboard.press('Tab');
  await expect(passed.locator('.screenshot-tail')).toBeFocused();

  // Another device starts without a selection.
  await page.locator('#device-picker summary').click();
  await page.locator('.device-option').nth(1).click();
  await expect(stops).toHaveCount(0);
  await view.locator('.tests').focus();
  await arrowTo(failed);
  await expect(stops).toHaveCount(2);
  await page.keyboard.press('Tab');
  await expect(failed.locator('.screenshot-tail').first()).toBeFocused();
});

test('closing the preview of a screenshot that is now hidden focuses the list', async ({ page }) => {
  const { row, tails, sheet, close } = await openReportWithTails(page);
  await tails.first().click();
  await expect(sheet).toBeVisible();
  // The disclosure alone: pressing the row would dismiss the preview.
  await row.locator('> .list-item > .drop-down-icon').dispatchEvent('click');
  await expect(tails.first()).toBeHidden();
  await close.click();
  await expect(page.locator('.run-view.active .tests')).toBeFocused();
});

// Xcode's second number, and the reason it is `aria-live`: it answers to the
// filter, so a reader who cannot see the tree still learns what changed.
test('the executions count answers to the filters', async ({ page }) => {
  await page.goto(reportURL);

  const scope = '#view-tests .run-view.active';
  const count = page.locator(`${scope} .view-toolbar-count`);

  // The fixture's parameterized row ran three times and its retried row twice,
  // so the run holds more executions than tests — the case this figure exists
  // for, asserted before it is filtered.
  await expect(count).toHaveText('9 executions');
  await expect(
    page.locator(`${scope} .test-summary[data-runs]`),
    'the rows that account for the difference must say so',
  ).toHaveCount(2);

  await page.locator('.pill', { hasText: /^Skipped \(\d+\)$/ }).click();
  await expect(count, 'one skipped test that ran once').toHaveText('1 execution');

  await page.locator(`${scope} .tests-filter`).fill('nothing matches this');
  await expect(count, 'and a filter that selects nothing states nothing')
    .toHaveText('0 executions');
});

// ---- The log filter -----------------------------------------------------
//
// Possible at all because A3b renders the log in the page. Behind the iframe
// it replaces, the log was a `file://` sibling or a `data:` URI — a foreign
// origin either way — so no control in this page could have read a line of it,
// which is why A3a's Logs toolbar carried an inert label.
test('the log filter narrows the log to matching lines', async ({ page }) => {
  await page.goto(reportURL);
  await page.locator('#tab-logs').click();

  const body = page.locator('#view-logs .run-view.active .log-body');
  const count = page.locator('#view-logs .run-view.active .view-toolbar-count');

  const lines = (await body.textContent())!.replace(/\n$/, '').split('\n');
  expect(lines.length, 'the fixture must render a log with lines in it')
    .toBeGreaterThan(1);
  await expect(count).toHaveText(`${lines.length} lines`);

  await page.locator('#view-logs .run-view.active .log-filter').fill('line two');
  await expect(body, 'only the matching line survives').toHaveText(/line two/);
  expect((await body.textContent())!.split('\n').filter(Boolean))
    .toHaveLength(1);
  await expect(count, 'and the toolbar states the narrowing')
    .toHaveText(`1 of ${lines.length} lines`);

  await page.locator('#view-logs .run-view.active .log-filter').fill('');
  expect((await body.textContent())!.replace(/\n$/, '').split('\n'))
    .toHaveLength(lines.length);
  await expect(count).toHaveText(`${lines.length} lines`);
});

// The failure digest (#439, A1). Its jump is the one piece of the summary
// header that is behaviour rather than markup, and it has four things to undo
// before the row is on screen — none of which a rendered-HTML assertion can
// see.
test('a digest jump expands the failing test it names', async ({ page }) => {
  await page.goto(reportURL);

  const jump = page.locator('.digest-jump').first();
  const name = (await jump.textContent())?.trim();
  expect(name, 'the fixture must render a failure digest').toBeTruthy();

  const uuid = await jump.getAttribute('data-target');
  const disclosure = page.locator(`#activities-${uuid}, #iterations-${uuid}`).first();
  await expect(disclosure, 'the test starts collapsed').toBeHidden();

  await jump.click();

  await expect(disclosure, 'the jump must expand the test').toBeVisible();
  await expect(
    page.locator('#view-tests .run-view.active .list-item.selected').first(),
    'the jump must select the row it scrolled to',
  ).toContainText(name!);
});

// A failure is drawn inside the step it happened in (#323), so a closed step
// can hide one. The steps that hold a failure start open, and a jump reopens
// them if the reader closed one.
test('a failure inside nested steps is on screen, and a jump brings it back', async ({ page }) => {
  await page.goto(reportURL);

  const jump = page.locator('.digest-jump').first();
  const test = page.locator(`#activities-${await jump.getAttribute('data-target')}`);
  const row = (name: string, within = test) =>
    within.locator('.activity', { has: page.locator(`xpath=./p/span[text()="${name}"]`) });
  const outer = row('Failing step');
  const inner = row('Inner failing step', outer);
  const failure = inner.getByText('assertion failed inside a step');

  await jump.click();
  await expect(failure, 'no click is needed beyond opening the test').toBeVisible();
  await expect(outer).toHaveClass(/activity-assertion-failure/);
  await expect(inner).toHaveClass(/activity-assertion-failure/);
  await expect(row('Step that passed')).not.toHaveClass(/activity-assertion-failure/);
  await expect(
    test.getByText('assertion failed inside a step'),
    'and it is drawn once',
  ).toHaveCount(1);

  const chevron = outer.locator('> p > .drop-down-icon');
  await expect(chevron).toHaveClass(/dropped/);
  await chevron.click();
  await expect(failure, 'the first click closes an open step').toBeHidden();
  await expect(chevron).not.toHaveClass(/dropped/);

  await jump.click();
  await expect(failure).toBeVisible();
  await expect(chevron).toHaveClass(/dropped/);
});

// A message is drawn with the line breaks and indentation it was written with
// (#155), in the digest and on the failure's own row. The step around the
// failure is red too, but its name is not a message and stays on one line.
test('a multi-line failure message keeps its lines', async ({ page }) => {
  await page.goto(pathToFileURL(resolve(__dirname, '../fixtures/report-multiline.html')).href);

  const lines = (el: HTMLElement | SVGElement) => {
    const range = document.createRange();
    range.selectNodeContents(el);
    return new Set([...range.getClientRects()].filter((r) => r.width > 0).map((r) => r.top)).size;
  };
  const drawn = [];
  for (const name of ['testMultiline()', 'testSingle()']) {
    const digest = page.locator('.failure-digest li', { hasText: name });
    const jump = digest.locator('.digest-jump');
    await jump.click();
    const steps = page.locator(`#activities-${await jump.getAttribute('data-target')}`);
    const message = steps.locator('.failure-message > p > .row-name');
    await expect(message).toBeVisible();
    drawn.push({
      digest: await digest.locator('.digest-message').evaluate(lines),
      row: await message.evaluate(lines),
      step: await steps.locator('> .activity > p > .row-name').evaluate(lines),
    });
    await expect(message).toHaveText(/^Expected: <100> & more/);
  }
  expect(drawn).toEqual([
    { digest: 2, row: 2, step: 1 },
    { digest: 1, row: 1, step: 1 },
  ]);
  expect(
    await page.locator('.failure-message > p > .row-name').first().innerText(),
    'the indentation survives',
  ).toBe('Expected: <100> & more\n      Which is: -300');
});

// What a failure says beyond its message (#656) starts folded, and opens and
// closes from the keyboard.
test('the details of a failure unfold from the keyboard', async ({ page }) => {
  await page.goto(reportURL);

  const jump = page.locator('.failure-digest li', { hasText: 'testFails()' })
    .locator('.digest-jump').first();
  await jump.click();
  const steps = page.locator(`#activities-${await jump.getAttribute('data-target')}`);
  const summary = steps.locator('.activity-details > summary');
  const text = steps.locator('.activity-details > pre');
  await expect(summary).toBeVisible();
  await expect(text).toBeHidden();

  // The tree is the stop before its content.
  await page.locator('#view-tests .run-view.active .tests').focus();
  for (let i = 0; i < 40 && !(await summary.evaluate((el) => el === document.activeElement)); i += 1) {
    await page.keyboard.press('Tab');
  }
  await expect(summary).toBeFocused();
  await page.keyboard.press('Enter');
  await expect(text).toBeVisible();
  expect(await text.innerText()).toBe('(\n\t0   Synthetic  <main> & more + 42\n)');
  await page.keyboard.press('Space');
  await expect(text).toBeHidden();
});

// A digest row for a test the active filter has hidden still has to reach it.
test('a digest jump reveals a row the filter has hidden', async ({ page }) => {
  await page.goto(reportURL);

  // "Passed" hides every failing row, which is every row the digest lists.
  await page.locator('.pill', { hasText: /^Passed \(\d+\)$/ }).click();

  const jump = page.locator('.digest-jump').first();
  const uuid = await jump.getAttribute('data-target');
  const row = page.locator(`#activities-${uuid}, #iterations-${uuid}`).first()
    .locator('xpath=ancestor::div[contains(@class,"test-summary")][1]');
  await expect(row, 'the Passed filter must have hidden the failing row').toBeHidden();

  await jump.click();
  await expect(row, 'the jump must reveal it anyway').toBeVisible();
});

// The jump brings back that test's own screenshots and nobody else's (#585), and
// the next filter change decides about them again. It also opens the test, which
// then shows them among its steps and no longer below its row (#267).
test('a digest jump brings back the screenshots of the row it reveals', async ({ page }) => {
  await page.goto(reportURL);

  const scope = '#view-tests .run-view.active';
  const pill = (label: RegExp) => page.locator('.pill', { hasText: label });
  // For every such screenshot on screen, the name of its test.
  const ownersOnScreen = () =>
    page.locator(`${scope} :is(.screenshot-tail, .screenshot-flow):visible`).evaluateAll((images) =>
      images.map((image) =>
        image.closest('.test-summary')?.querySelector('.row-name')?.textContent?.trim()));

  const jump = page.locator('.digest-jump').first();
  const name = (await jump.textContent())!.trim();
  const all = await ownersOnScreen();
  const own = all.filter((owner) => owner === name);
  expect(own.length, 'the failing test must have several tails').toBeGreaterThan(1);
  expect(all.length, 'and other tests some of their own').toBeGreaterThan(own.length);

  // "Skipped" hides every row that owns a screenshot.
  await pill(/^Skipped \(\d+\)$/).click();
  expect(await ownersOnScreen()).toEqual([]);

  await jump.click();
  expect(await ownersOnScreen(), 'the revealed test has its screenshots').toEqual(own);

  await pill(/^Passed \(\d+\)$/).click();
  const passed = await ownersOnScreen();
  expect(passed.length, 'passing tests have screenshots too').toBeGreaterThan(0);
  expect(passed, 'the next filter takes them away with the row').not.toContain(name);

  await pill(/^All \(\d+\)$/).click();
  expect(await ownersOnScreen()).toEqual(all);
});

// The screenshots of the tests above can still be loading when the jump scrolls,
// and under a filter that leaves little after the row it is not at the top of the pane, so
// scroll anchoring does not hold it: each image pushed it further down. The
// jump follows its row until the reader does something of their own.
for (const readerScrolls of [false, true]) {
  const title = readerScrolls
    ? 'screenshots that load after the reader scrolled do not move the page'
    : 'a digest jump keeps its row on screen while screenshots load above it';
  test(title, async ({ page }) => {
    await page.setViewportSize({ width: 1280, height: 1000 });
    let release = () => {};
    const released = new Promise<void>((done) => { release = done; });
    await page.route('**/screenshot.png', async (route) => {
      await released;
      await route.fulfill({
        contentType: 'image/svg+xml',
        body: '<svg xmlns="http://www.w3.org/2000/svg" width="390" height="844"/>',
      });
    });
    // Not `load`, which waits for the images this test is holding back.
    await page.goto(reportURL, { waitUntil: 'domcontentloaded' });

    const scope = '#view-tests .run-view.active';
    const tree = page.locator(`${scope} .tests`);
    const scrollTop = () => tree.evaluate((el) => el.scrollTop);
    // Leaves one test on screen, above the one jumped to. It has one low
    // screenshot, so it takes a few like it to push a row out of the pane.
    await page.locator(`${scope} .test-summary.expected-failure`).evaluate((el) => {
      for (let i = 0; i < 7; i++) el.before(el.cloneNode(true));
    });
    await page.locator('.pill', { hasText: /^Expected failures \(\d+\)$/ }).click();
    await page.locator('.digest-jump').first().click();
    const row = page.locator(`${scope} .test-summary.failed > p.list-item`);
    await expect(row).toBeInViewport();

    if (readerScrolls) {
      expect(await scrollTop(), 'there must be somewhere to scroll back to').toBeGreaterThan(0);
      await tree.hover();
      await page.mouse.wheel(0, -2000);
      await expect.poll(scrollTop).toBe(0);
    }

    release();
    const tails = page.locator(`${scope} img.screenshot-tail:visible`);
    await expect.poll(
      () => tails.evaluateAll((els) => els.map((el) => (el as HTMLElement).offsetHeight > 90)),
      'the screenshots above must have loaded, and taken up room',
    ).toEqual(Array(8).fill(true));

    if (readerScrolls) {
      expect(await scrollTop(), 'the page stays where the reader put it').toBe(0);
    } else {
      await expect(row, 'the row the reader asked for is still there').toBeInViewport();
    }
  });
}

// …and the toolbar has to say so. Revealing the row is half the answer: the
// count beside the pills is `aria-live`, so it is the whole of the notice a
// screen-reader user gets that the pane changed. Left at the figure the filter
// wrote, it announces nothing while a row appears, and states a total the
// reader beside them can disprove by counting the screen.
//
// Summed from the rows rather than pinned to a literal, because the claim is
// an invariant — the toolbar answers for what is visible — and a literal would
// be a second fixture-dependent number to maintain beside the pill labels.
test('a digest jump keeps the executions count level with the rows on screen', async ({ page }) => {
  await page.goto(reportURL);

  const scope = '#view-tests .run-view.active';
  const count = page.locator(`${scope} .view-toolbar-count`);
  const label = (executions: number) =>
    executions === 1 ? '1 execution' : `${executions} executions`;
  const executionsOnScreen = () =>
    page.locator(`${scope} .test-summary:visible`).evaluateAll((rows) =>
      rows.reduce(
        (sum, row) => sum + (parseInt(row.getAttribute('data-runs') ?? '', 10) || 1),
        0,
      ));

  // "Passed" hides every failing row, which is every row the digest lists.
  await page.locator('.pill', { hasText: /^Passed \(\d+\)$/ }).click();
  const filtered = await executionsOnScreen();
  expect(filtered, 'the fixture must leave passing rows on screen').toBeGreaterThan(0);
  await expect(count, 'the filter states its own figure').toHaveText(label(filtered));

  await page.locator('.digest-jump').first().click();

  const revealed = await executionsOnScreen();
  expect(
    revealed,
    'the jump must have put a row the filter hid back on screen, or this asserts nothing',
  ).toBeGreaterThan(filtered);
  await expect(
    count,
    'so the count must follow the pane, not the pills that no longer describe it',
  ).toHaveText(label(revealed));
});

// The narrow layout's scroll lock (#439, A2). Below 700px `#container` is a
// column, so the tree is sized on the block axis by a flex item's automatic
// minimum — its content's height. Without `min-height: 0` the list grew to
// hold every row (measured: 376px of pane hanging 192px below a 500px
// viewport) instead of scrolling inside its share, and because `body` sets
// `overflow: hidden` that overflow was not merely unscrolled but unreachable.
//
// 500px of viewport height rather than a phone's 812: the assertion has to be
// about the layout rule, not about whether this fixture's five tests happen to
// be taller than a particular screen. At 812 the synthetic report overflows by
// five pixels and the test would pass on a broken build.
//
// Scrolled with the wheel, not `scrollIntoView`. A programmatic scroll moves
// an `overflow: hidden` box perfectly well, which is exactly why the bug
// survived this long: the row is reachable by script and unreachable by the
// person reading the report. The wheel is what a reader has.
test('the last test row can be scrolled to at 375px', async ({ page }) => {
  await page.setViewportSize({ width: 375, height: 500 });
  await page.goto(reportURL);

  const rows = page.locator('#view-tests .run-view.active .test-summary > p.list-item');
  expect(await rows.count(), 'the fixture must render test rows').toBeGreaterThan(0);

  const geometry = await page.locator('#view-tests .run-view.active .tests').evaluate((el) => ({
    bottom: el.getBoundingClientRect().bottom,
    scrollHeight: el.scrollHeight,
    clientHeight: el.clientHeight,
    viewport: document.documentElement.clientHeight,
  }));

  // The pane has to live inside the window. When it does not, the rows past
  // the fold are behind `overflow: hidden` with nothing able to scroll them.
  expect(
    geometry.bottom,
    'the test list hangs below the viewport instead of scrolling inside it',
  ).toBeLessThanOrEqual(geometry.viewport + 1);

  // …and the rows have to be inside *its* scrollable overflow, not spilled.
  expect(
    geometry.scrollHeight,
    'the rows must overflow the list, which is the thing that scrolls',
  ).toBeGreaterThan(geometry.clientHeight);

  await page.mouse.move(180, geometry.bottom - 20);
  for (let i = 0; i < 12; i++) await page.mouse.wheel(0, 200);

  await expect(
    rows.last(),
    'the last row must come on screen for a reader with a wheel',
  ).toBeInViewport();
});

// The Logs tab gets the column to itself (#439, A2). The summary band
// describes the test run and says nothing about the log, so it stands down
// while the log is showing — and has to come back, at both widths, because a
// header that only ever disappears is a worse bug than one that never moves.
for (const width of [1440, 375]) {
  test(`the summary header stands down for the Logs tab at ${width}px`, async ({ page }) => {
    await page.setViewportSize({ width, height: 812 });
    await page.goto(reportURL);

    const summary = page.locator('#run-summary');
    const logs = page.locator('#view-logs');
    await expect(summary, 'the band starts in the layout').toBeVisible();

    await page.locator('#tab-logs').click();
    await expect(summary, 'Logs must reclaim the band').toBeHidden();
    await expect(logs, 'the log must take its place').toBeVisible();

    await page.locator('#tab-tests').click();
    await expect(summary, 'Tests must put the band back').toBeVisible();
  });
}

test('arrow keys move the selection', async ({ page }) => {
  await page.goto(reportURL);

  await page.locator('#view-tests .run-view.active .test-summary > .list-item').first().click();
  const before = await page.locator('#view-tests .run-view.active .list-item.selected').first().textContent();

  await page.keyboard.press('ArrowDown');
  const after = await page.locator('#view-tests .run-view.active .list-item.selected').first().textContent();

  expect(after, 'ArrowDown must move the selection').not.toBe(before);
});

// ---- #695: the reason of an expected failure ----------------------------

test('the reason of an expected failure shows once its test is open', async ({ page }) => {
  await page.goto(reportURL);
  const row = page.locator('.test-summary.expected-failure').first();
  const reason = row.locator('.expected-failure-reason');
  await expect(reason, 'a closed test shows only its name').toBeHidden();

  await row.locator('.drop-down-icon').first().click();
  await expect(reason).toBeVisible();
  await expect(reason).toHaveText(/^\s*Expected failure:\s+The server rejects <empty> names\s*$/);

  // The label and a reason of one line share a line, in the middle of the row.
  const [box, label, text] = await Promise.all([
    reason.boundingBox(),
    reason.locator('.reason-label').boundingBox(),
    reason.locator('.row-name').boundingBox(),
  ]);
  expect(Math.abs(label!.y - text!.y)).toBeLessThan(1);
  expect(Math.abs(text!.y + text!.height / 2 - (box!.y + box!.height / 2))).toBeLessThan(1.5);
});
