// Records a short clip and three pictures of a report, for the demo site.
//
//   node record-demo.mjs <report.html> <output-dir>
//
// Writes demo.mp4, demo.gif, report-light.png, report-dark.png and
// report-phone.png. Needs `npx playwright install chromium` and ffmpeg.
//
// Every step checks that the report did what the caption says, so a control
// that moved or stopped working fails the run instead of being filmed. Nothing
// about the tests is typed in here: their names and numbers come from the
// report, which needs one failed test with a screen recording.
import { chromium, expect } from '@playwright/test';
import { execFileSync } from 'node:child_process';
import { mkdirSync, rmSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const [report, outArg] = process.argv.slice(2);
if (!report || !outArg) {
  console.error('usage: node record-demo.mjs <report.html> <output-dir>');
  process.exit(2);
}
const url = pathToFileURL(resolve(report)).href;
const out = resolve(outArg);
const desktop = { width: 1280, height: 800 };
const phone = { width: 390, height: 800 };
const recordingButton = '.preview-button[data-kind="video"]';
const failedStep = '.failure-message > p';

async function openReport(browser, options) {
  const page = await browser.newPage(options);
  page.setDefaultTimeout(5000);
  // The report is one large file, and three pages load it at the same time.
  await page.goto(url, { timeout: 60000 });
  return page;
}

// The first failure in the summary whose test has a screen recording, and the
// row of that test further down.
async function findFailure(page) {
  const target = await page.evaluate((button) => [...document.querySelectorAll('.digest-jump')]
    .map((jump) => jump.dataset.target)
    .find((id) => ['activities-', 'iterations-']
      .some((prefix) => document.getElementById(prefix + id)?.querySelector(button))),
  recordingButton);
  if (!target) throw new Error(`${report} has no failed test with a screen recording`);
  return {
    jump: page.locator(`.digest-jump[data-target="${target}"]`),
    test: page.locator('.test-summary', {
      has: page.locator(`[id="activities-${target}"], [id="iterations-${target}"]`),
    }),
  };
}

// Jumps to the failed test and shows the step that failed. Returns the part of
// the page to go on with: the test, or one attempt if it ran more than once.
async function jumpToFailure(page, { jump, test }) {
  await jump.click();
  await expect(test.locator('.list-item').first()).toBeInViewport();

  // The report leaves attempts closed. Take a failed one that was recorded if
  // there is one, so that the recording shown next is of the same failure.
  const failed = test.locator('.iteration.failed');
  const recorded = failed.filter({ has: page.locator(recordingButton) });
  let shown = test;
  if (await failed.count()) shown = (await recorded.count() ? recorded : failed).first();

  const step = await openStepsTo(page, shown, failedStep);
  await step.scrollIntoViewIfNeeded();
  await expect(step, 'the step that failed must be on screen').toBeInViewport();
  return await recorded.count() ? shown : test;
}

// Opens whatever is closed around the first match, from the outside in.
async function openStepsTo(page, within, selector) {
  const match = within.locator(selector).first();
  await expect(match, `the failed test must have a ${selector}`).toBeAttached();
  const closed = within.locator('.iterations, .activities, .sub-activities, .attachments')
    .filter({ has: page.locator(selector) })
    .filter({ visible: false });
  for (let left = await closed.count(); left > 0 && !(await match.isVisible()); left -= 1) {
    await closed.first().locator('xpath=..').locator('> p > .drop-down-icon').click();
  }
  await expect(match, `opening the steps must show ${selector}`).toBeVisible();
  return match;
}

async function picture(browser, name, colorScheme, viewport) {
  const page = await openReport(browser, { viewport, colorScheme, deviceScaleFactor: 2 });
  await jumpToFailure(page, await findFailure(page));
  await page.screenshot({ path: join(out, `${name}.png`) });
  await page.close();
}

async function clip(browser, path) {
  const page = await openReport(browser, { viewport: desktop, colorScheme: 'light' });
  const view = page.locator('#view-tests .run-view.active');
  const failure = await findFailure(page);
  const total = Number(await page.locator('.donut-center strong').first().innerText());
  expect(total).toBeGreaterThan(0);

  // Over the empty right half of the summary, so it never covers a result.
  const caption = async (text, readFor, action) => {
    const overlay = await page.screencast.showOverlay(`<div style="position:fixed; right:48px;
      top:112px; padding:14px 24px; border-radius:12px; background:#111; color:#fff;
      font:600 24px/1.35 -apple-system, system-ui, sans-serif; white-space:nowrap;
      box-shadow:0 6px 24px #0006">${text}</div>`);
    await page.waitForTimeout(700);
    await action?.();
    await page.waitForTimeout(readFor);
    await overlay.dispose();
  };

  await page.screencast.start({ path, size: desktop, quality: 100 });
  await page.screencast.showActions({
    cursor: 'pointer',
    duration: 600,
    style: {
      title: 'display:none',
      point: 'width:26px; height:26px; border-radius:50%; background:#1163cc66',
    },
  });

  await caption('$ xchtmlreport -i TestResults.xcresult &nbsp;→&nbsp; index.html', 1500);
  await caption(`${total} ${total === 1 ? 'test' : 'tests'} on one page`, 900);
  let shown;
  await caption('Click a failure to see where it broke', 1300, async () => {
    shown = await jumpToFailure(page, failure);
  });

  await caption('Open the screen recording from that test', 1000, async () => {
    const button = await openStepsTo(page, shown, recordingButton);
    const video = page.locator('#video');
    // Its last seconds: a recording starts on the Home Screen, before the app
    // is open, and the failure is at the end. A shorter one plays in full.
    await video.evaluate((element, seconds) => {
      element.addEventListener('loadedmetadata', () => {
        element.currentTime = Math.max(0, element.duration - seconds);
      }, { once: true });
    }, 3);
    await button.click();
    await expect(video).toBeVisible();
    await expect(video, 'the recording must play to its end')
      .toHaveJSProperty('ended', true, { timeout: 10000 });
  });
  await page.locator('#attachment-close').click();
  await expect(page.locator('#attachment-sheet')).toBeHidden();

  await caption('Show only the failed tests', 1200, async () => {
    const failed = view.locator('.test-summary.failed');
    const all = await failed.count();
    // From the top, so that the list is seen to get shorter.
    await view.locator('.tests').evaluate((list) => list.scrollTo({ top: 0, behavior: 'smooth' }));
    await page.waitForTimeout(600);
    await view.locator('.pill[data-filter="failed"]').click();
    await expect(failed.filter({ visible: true })).toHaveCount(all);
    await expect(view.locator('.test-summary:not(.failed):visible')).toHaveCount(0);
  });

  await caption('Dark mode too', 1200, async () => {
    const background = () => page.evaluate(() => getComputedStyle(document.body).backgroundColor);
    const light = await background();
    await page.emulateMedia({ colorScheme: 'dark' });
    await expect.poll(background, 'the page must turn dark').not.toBe(light);
  });
  await caption('One file. Opens in any browser, no Xcode needed.', 1600);

  await page.screencast.stop();
  await page.close();
}

function ffmpeg(...args) {
  execFileSync('ffmpeg', ['-y', '-loglevel', 'error', ...args], { stdio: ['ignore', 'ignore', 'inherit'] });
}

ffmpeg('-version'); // Missing? Then say so now, not after the recording.
mkdirSync(out, { recursive: true });
const raw = join(out, 'raw.webm');
// The full Chromium: the headless shell cannot play an .mp4 recording.
const browser = await chromium.launch({ channel: 'chromium' });
try {
  await Promise.all([
    picture(browser, 'report-light', 'light', desktop),
    picture(browser, 'report-dark', 'dark', desktop),
    picture(browser, 'report-phone', 'light', phone),
  ]);
  // On its own, so that nothing else slows the clip down.
  await clip(browser, raw);
} finally {
  await browser.close();
}

ffmpeg('-i', raw, '-c:v', 'libx264', '-crf', '20', '-pix_fmt', 'yuv420p',
  '-movflags', '+faststart', join(out, 'demo.mp4'));
ffmpeg('-i', raw, '-vf', 'fps=8,scale=960:-1:flags=lanczos,split[a][b];'
  + '[a]palettegen=max_colors=128[p];[b][p]paletteuse=dither=none:diff_mode=rectangle',
join(out, 'demo.gif'));
rmSync(raw);
