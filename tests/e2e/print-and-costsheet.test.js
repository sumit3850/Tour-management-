const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { openDemo, PREP } = require("./_helper");

test("printed invoice is two A4 pages with the payment details on page 2", async () => {
  const s = await openDemo();
  try {
    const html = await s.page.evaluate(`(async function(){${PREP}
      payCfg.upi="islandexplorer@sbi";payAccounts=[{id:"PA1i",kind:"in",name:"SBI",holder:"Island Explorer",acc:"40123456789",bank:"State Bank of India",branch:"Port Blair",ifsc:"SBIN0000123",addr:"Port Blair"}];payCfg.printIn="PA1i";
      go('invoices');g('invFromTour').value=tours[0].id;invPickTour(tours[0].id);g('inv_name').value='Dr. Sarah Mitchell';invDraftRefresh(true);generateInvoice('inv');invLineQtyRate(0,'rate',10000);
      var ifr=document.createElement('iframe');ifr.style.width='900px';ifr.style.height='1200px';document.body.appendChild(ifr);
      var w=ifr.contentWindow;w.print=function(){};w.focus=function(){};window.open=function(){return w;};
      printQuotation();await new Promise(function(r){setTimeout(r,900);});
      return w.document.documentElement.outerHTML;})()`);
    const tmp = path.join(os.tmpdir(), "ieo-print-" + Date.now() + ".html");
    fs.writeFileSync(tmp, html);
    const p2 = await s.browser.newPage();
    await p2.goto("file://" + tmp); await p2.waitForTimeout(800); await p2.emulateMedia({ media: "print" });
    const pdf = await p2.pdf({ format: "A4", printBackground: true, margin: { top: "8mm", bottom: "8mm", left: "10mm", right: "10mm" } });
    const pages = (pdf.toString("latin1").match(/\/Type\s*\/Page[^s]/g) || []).length;
    assert.equal(pages, 2);
    assert.ok(/invPage2/.test(html) && /Bank transfer/.test(html), "page 2 carries the bank details");
    fs.unlinkSync(tmp);
    assert.deepEqual(s.errors, []);
  } finally { await s.close(); }
});

test("cost sheet makes rate cards for other nights from the selected card", async () => {
  const s = await openDemo();
  try {
    const r = await s.page.evaluate(`(function(){
      go('costsheet');csTour="T1";renderCostSheet();
      document.getElementById('csNightsN').value='3';csMakeNights();
      var k=Object.keys(SHEET_DATA).find(function(x){return /_3N$/.test(x);});var c=SHEET_DATA[k];var b2=SHEET_DATA.T1.indian["2"],n2=c.indian["2"];
      var before=tourKeys().length;csTour="T1";csMakeNightsSet();
      return {label:calcTourLabel(k),nights:n2.nights,acc:[b2.accommodation,n2.accommodation],ship:[b2.ship,n2.ship],entry:[b2.entry,n2.entry],total:n2.total===n2.ship+n2.accommodation+n2.vehicle+n2.guide+n2.entry+n2.food,setAdded:tourKeys().length-before};})()`);
    assert.equal(r.label, "03N · South Andaman");
    assert.equal(r.nights, 3);
    assert.equal(r.acc[1], Math.round(r.acc[0] * 3 / 5));
    assert.equal(r.ship[0], r.ship[1]); assert.equal(r.entry[0], r.entry[1]);
    assert.equal(r.total, true);
    assert.equal(r.setAdded, 9, "2–12 night set adds the nine missing cards");
    assert.deepEqual(s.errors, []);
  } finally { await s.close(); }
});
