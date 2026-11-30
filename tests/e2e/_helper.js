/* Browser test helper: opens the console's demo mode (?demo=1) in headless
   Chromium with Playwright, on a desktop or phone viewport.
   Run: node --test tests/e2e/            (needs `npx playwright install chromium`) */
const path = require("path");
function playwright() {
  try { return require("playwright"); } catch (e) { return require("/opt/node22/lib/node_modules/playwright"); }
}
const INDEX = "file://" + path.join(__dirname, "..", "..", "index.html") + "?demo=1";
const REGISTER = "file://" + path.join(__dirname, "..", "..", "register.html");

async function openDemo(opts) {
  opts = opts || {};
  const { chromium } = playwright();
  const browser = await chromium.launch({ args: ["--no-sandbox"] });
  const page = await browser.newPage(opts.phone
    ? { viewport: { width: 412, height: 915 }, isMobile: true, hasTouch: true }
    : { viewport: { width: 1366, height: 900 } });
  const errors = [], dialogs = [];
  page.on("pageerror", e => errors.push(e.message));
  page.on("dialog", d => { dialogs.push(d.type() + ": " + d.message()); d.accept(opts.promptAnswer); });
  await page.goto(opts.url || INDEX);
  await page.waitForTimeout(opts.wait || 3200);
  return { browser, page, errors, dialogs, close: () => browser.close() };
}
/* Shared setup inside the page: GST on, first tour in the future, dates helper. */
const PREP = `
  var d=function(n){return new Date(Date.now()+n*864e5).toISOString().slice(0,10);};
  payCfg.gstin="35ABCDE1234F1Z5";payCfg.gstRate=18;payCfg.feeOn=true;payCfg.feeIndian=3;
  tours[0].start=d(40);tours[0].end=d(45);if(tours[1]){tours[1].start=d(50);tours[1].end=d(55);}
  var g=function(i){return document.getElementById(i);};`;
module.exports = { openDemo, PREP, INDEX, REGISTER };
