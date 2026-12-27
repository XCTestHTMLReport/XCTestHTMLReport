import { test, expect, type Page } from '@playwright/test';
import { createServer, type Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import { existsSync, readFileSync } from 'node:fs';
import { extname, resolve } from 'node:path';

// Attached files, opened from a report that is served over HTTP. That is where
// a file shares the report's origin; from disk a browser may treat every file
// as an origin of its own, and may ignore `download`.
//
// `.log` goes out as `application/octet-stream` and `.dat` with no type at
// all, as real servers do: the first a browser will not display, and in the
// second it goes by the contents.
const fixtures = resolve(__dirname, '../fixtures');
const types: Record<string, string> = {
  '.html': 'text/html',
  '.log': 'application/octet-stream',
  '.png': 'image/png',
  '.svg': 'image/svg+xml',
  '.txt': 'text/plain',
  '.xhtml': 'application/xhtml+xml',
};

let server: Server;
let origin: string;

test.beforeAll(async () => {
  server = createServer((request, response) => {
    const path = resolve(fixtures, `.${new URL(request.url!, 'http://localhost').pathname}`);
    if (!existsSync(path)) {
      response.writeHead(404).end();
      return;
    }
    const type = types[extname(path)];
    response.writeHead(200, type ? { 'content-type': type } : {}).end(readFileSync(path));
  });
  await new Promise<void>((done) => { server.listen(0, '127.0.0.1', done); });
  origin = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});

test.afterAll(async () => {
  await new Promise((done) => { server.close(done); });
});

const link = (page: Page) => page.locator('#file-attachment a');

// Dispatched rather than clicked: the row sits inside a collapsed activity,
// and the disclosure is not what is under test.
async function open(page: Page, report: string, name: string) {
  await page.goto(`${origin}/${report}.html`);
  await select(page, name);
}

async function select(page: Page, name: string) {
  await page.locator('.attachment', { hasText: name })
    .locator('.preview-button').dispatchEvent('click');
}

const reports = ['report-attachments', 'report-attachments-inline'];

// `page.dat` only linked: inline it is `application/octet-stream`, which not
// every browser displays.
for (const [report, name] of [...reports.map((r) => [r, 'page.html']), [reports[0], 'page.dat']]) {
  test(`${report}: ${name} runs its scripts in a frame of its own`, async ({ page }) => {
    await open(page, report, name);

    const frame = page.frameLocator('#text-attachment');
    await expect(frame.locator('#state'), 'its own scripts must run').toHaveText('script ran');
    expect(
      await frame.locator('body').evaluate(() => self.origin),
      'the page must not share the origin of the report',
    ).toBe('null');
    expect(
      await page.locator('#text-attachment')
        .evaluate((el: HTMLIFrameElement) => el.contentDocument === null),
      'the report and the page must not reach each other',
    ).toBe(true);
  });
}

for (const report of reports) {
  test(`${report}: text is previewed`, async ({ page }) => {
    await open(page, report, 'note.txt');
    await expect(page.frameLocator('#text-attachment').locator('body'))
      .toContainText('synthetic attachment body');
  });

  // Every kind the sheet shows in its frame or offers as a link. `binary.dat`
  // and `run.log` are files a browser may not display; the others would open
  // as a page without `download`.
  for (const name of [
    'page.html', 'page.dat', 'binary.dat', 'note.txt', 'run.log', 'drawing.svg', 'page.xhtml',
  ]) {
    test(`${report}: Download saves ${name}`, async ({ page, context }) => {
      await open(page, report, name);
      await expect(link(page)).toBeVisible();
      await expect(link(page)).toHaveText(`Download ${name}`);

      const saving = page.waitForEvent('download');
      await link(page).click();
      const download = await saving;

      expect(download.suggestedFilename()).toBe(name);
      expect(readFileSync(await download.path())).toEqual(readFileSync(resolve(fixtures, name)));
      expect(context.pages(), 'and must not open it').toHaveLength(1);
    });
  }

  test(`${report}: a name without an extension gets that of its file`, async ({ page }) => {
    await open(page, report, 'File');
    await expect(link(page)).toHaveText('Download File');
    await expect(link(page)).toHaveAttribute('download', 'File.txt');
  });

  test(`${report}: a file that is missing is not offered`, async ({ page }) => {
    await open(page, report, 'missing.bin');
    await expect(link(page)).toHaveText('missing.bin is missing from this report');
    await expect(link(page), 'an empty link is the report itself').not.toHaveAttribute('href');
  });

  test(`${report}: a file never shows the contents of the one before it`, async ({ page }) => {
    await page.route('**/run.log', (route) => route.fulfill({
      contentType: 'text/plain', path: resolve(fixtures, 'run.log'),
    }));
    await open(page, report, 'run.log');
    const contents = page.frameLocator('#text-attachment').locator('body');
    await expect(contents).toContainText('Synthetic run log line one');
    const steps = await page.evaluate(() => history.length);

    // Not every browser displays this one, and one that does not leaves the
    // frame as it was.
    await select(page, 'binary.dat');
    await expect(link(page)).toHaveText('Download binary.dat');
    await expect(contents).not.toContainText('Synthetic run log');

    await select(page, 'note.txt');
    await expect(contents).toContainText('synthetic attachment body');
    expect(await page.evaluate(() => history.length), 'Back must still leave the report').toBe(steps);
    await expect(page.locator('#text-attachment'), 'nor may the frame lose its limits')
      .toHaveAttribute('sandbox', 'allow-scripts');
  });

  test(`${report}: arrowing quickly ends on the attachment selected`, async ({ page }) => {
    await page.goto(`${origin}/${report}.html`);
    await page.locator('.attachments').evaluate((el) => {
      for (let node: HTMLElement | null = el as HTMLElement; node; node = node.parentElement) {
        if (getComputedStyle(node).display === 'none') node.style.display = 'block';
      }
    });
    // From the first attachment to the fourth, three times over.
    await page.locator('.attachment .row-name', { hasText: 'page.html' }).click();
    for (const key of ['ArrowDown', 'ArrowUp', 'ArrowDown', 'ArrowUp', 'ArrowDown']) {
      await page.evaluate((code) => {
        for (let i = 0; i < 3; i += 1) {
          document.activeElement!.dispatchEvent(
            new KeyboardEvent('keydown', { keyCode: code, bubbles: true }),
          );
        }
      }, key === 'ArrowDown' ? 40 : 38);
    }
    await expect(page.locator('#attachment-sheet-title')).toHaveText('note.txt');
    await expect(page.locator('#text-attachment')).toHaveCount(1);
    await expect(page.frameLocator('#text-attachment').locator('body'))
      .toHaveText('synthetic attachment body');
  });

  test(`${report}: an image has no Download link`, async ({ page }) => {
    await open(page, report, 'note.txt');
    await expect(link(page)).toBeVisible();
    await select(page, 'shot.png');
    await expect(page.locator('#screenshot')).toBeVisible();
    await expect(link(page), 'nor one left from another attachment').toBeHidden();
  });

  // A browser draws an image without bytes as a broken one (#653).
  test(`${report}: an empty image is said to be empty, and not drawn`, async ({ page }) => {
    await page.goto(`${origin}/${report}.html`);
    const row = page.locator('.attachment', { hasText: 'empty.png' });
    await expect(row.locator('.row-name')).toHaveText('empty.png (empty)');
    await expect(row.locator('.preview-button')).toHaveCount(0);
    const strip = page.locator('.screenshot-flow, .screenshot-tail');
    await expect(strip, 'shot.png, in both places').toHaveCount(2);
    for (const image of await strip.all()) {
      await expect(image).toHaveAttribute('alt', 'shot.png');
    }
  });
}

// Browsers differ on what these clicks do to a link that saves, and only some
// would open the file, so this looks at the event and not only at its outcome.
for (const [name, type, init] of [
  ['the command key', 'click', { metaKey: true }],
  ['the control key', 'click', { ctrlKey: true }],
  ['the shift key', 'click', { shiftKey: true }],
  ['the middle button', 'auxclick', { button: 1 }],
] as const) {
  test(`Download saves with ${name} too`, async ({ page, context }) => {
    await open(page, reports[0], 'page.xhtml');

    const saving = page.waitForEvent('download');
    const handled = await link(page).evaluate((el, [eventType, options]) =>
      !el.dispatchEvent(new MouseEvent(eventType, {
        bubbles: true, cancelable: true, ...options,
      })), [type, init] as const);

    expect(handled, 'the browser must not act on the click itself').toBe(true);
    expect((await saving).suggestedFilename()).toBe('page.xhtml');
    expect(context.pages()).toHaveLength(1);
  });
}

for (const [name, options] of [
  ['A right-click', { modifiers: [] }],
  ['A right-click with shift', { modifiers: ['Shift'] }],
  ['A right-click with command', { modifiers: ['Meta'] }],
  ['A right-click with control', { modifiers: ['Control'] }],
] as const) {
  test(`${name} does not save`, async ({ page, context }) => {
    await open(page, reports[0], 'page.xhtml');
    let saved = 0;
    page.on('download', () => { saved += 1; });

    await link(page).click({ button: 'right', modifiers: [...options.modifiers] });
    // Long enough for a download to have begun.
    await page.waitForTimeout(500);

    expect(saved).toBe(0);
    expect(context.pages()).toHaveLength(1);
  });
}

// Control-click is how a Mac asks for the menu.
test('A click with the control key saves, except on a Mac', async ({ page, context }) => {
  await open(page, reports[0], 'page.xhtml');
  let saved = 0;
  page.on('download', () => { saved += 1; });

  await link(page).click({ modifiers: ['Control'] });
  await page.waitForTimeout(500);

  expect(saved).toBe(process.platform === 'darwin' ? 0 : 1);
  expect(context.pages()).toHaveLength(1);
});

for (const keys of ['Enter', 'Meta+Enter', 'Control+Enter', 'Shift+Enter']) {
  test(`Download saves with ${keys} on the keyboard`, async ({ page, context }) => {
    await open(page, reports[0], 'page.xhtml');

    const saving = page.waitForEvent('download');
    await link(page).press(keys);

    expect((await saving).suggestedFilename()).toBe('page.xhtml');
    expect(context.pages()).toHaveLength(1);
  });
}
