const test = require("node:test");
const assert = require("node:assert/strict");
const { openDemo, PREP } = require("./_helper");

test("financial-year numbering, whole-rupee figures, live date, sync payload shape", async () => {
  const s = await openDemo();
  try {
    const r = await s.page.evaluate(`(async function(){${PREP}
      var out={};
      out.fy=[fyStartYear(new Date(2027,2,31)),fyStartYear(new Date(2027,3,1))];
      var yr=fyStartYear();
      invoiceLog.unshift({id:"X1",invid:"OPSC-"+yr+"-IN07",html:"<p>Invoice # OPSC-"+yr+"-IN07</p>",title:"t",grandTotal:1,pending:0});
      invoiceLog.unshift({id:"X2",invid:"OPSC-"+(yr-1)+"-IN30",html:"<p>x</p>",title:"t",grandTotal:1,pending:0});
      out.nextNo=peekInvoiceNo();
      go('invoices');g('invFromTour').value=tours[0].id;invPickTour(tours[0].id);g('inv_type').value='indian';g('inv_name').value='A';invDraftRefresh(true);generateInvoice('inv');invLineQtyRate(0,'rate',10001.37);
      var inv=_curInvoice;var whole=function(x){return x===Math.round(x);};
      out.allWhole=[inv.fee,inv.taxable,inv.gstAmount,inv.grandTotal,inv.deposit,inv.pending].every(whole);
      out.taxSumHasPaise=/\\.\\d{2}/.test(document.getElementById('invTaxSum').textContent);
      closeModal();
      out.liveDate=(typeof isoToday==='function')&&todayISO===isoToday();
      // per-record sync payload against a fake backend
      var calls=[];var chain=function(t){var q={_t:t,_ops:[]};['select','eq','in','delete','upsert'].forEach(function(m){q[m]=function(){q._ops.push([m].concat([].slice.call(arguments)));return q;};});q.then=function(res){calls.push(q);return Promise.resolve({data:[],error:null}).then(res);};return q;};
      sbClient=function(){return {from:chain};};sbConfig=function(){return {url:"x",ws:"ws-test"};};
      await pushRecordsForKey("tours");var up=calls.find(function(c){return c._ops.some(function(o){return o[0]==='upsert';});});var op=up._ops.find(function(o){return o[0]==='upsert';});
      out.sync={ws:op[1][0].workspace,onConflict:op[2].onConflict,keys:PER_RECORD_KEYS.indexOf("profitLogs")>-1&&PER_RECORD_KEYS.indexOf("invoiceLog")>-1};
      return out;})()`);
    assert.deepEqual(r.fy, [2026, 2027]);
    assert.match(r.nextNo, /-IN08$/);
    assert.equal(r.allWhole, true);
    assert.equal(r.taxSumHasPaise, false);
    assert.equal(r.liveDate, true);
    assert.deepEqual(r.sync, { ws: "ws-test", onConflict: "workspace,id", keys: true });
    assert.deepEqual(s.errors, []);
  } finally { await s.close(); }
});
