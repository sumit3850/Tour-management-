const test = require("node:test");
const assert = require("node:assert/strict");
const { openDemo, PREP } = require("./_helper");

test("invoice form draft → read-only document → tour on request → folder actions", async () => {
  const s = await openDemo();
  try {
    const r = await s.page.evaluate(`(function(){${PREP}
      var out={};
      go('invoices');
      out.draftInputs=document.querySelectorAll('#invFormLines .itbl tbody input').length;
      g('invFromTour').value='';g('inv_title').value='Little Andaman Endemics';g('inv_start').value=d(60);g('inv_end').value=d(65);g('inv_pax').value='3';g('inv_name').value='Priya Nair';
      invDraftRefresh(true);invLineQtyRate(0,'rate',25001);
      var tf=[...document.querySelectorAll('#invFormLines .itbl tfoot tr')].map(function(tr){return tr.firstElementChild.textContent.trim()+'='+tr.lastElementChild.textContent.trim();});
      out.feeRow=tf[0];out.subRow=tf[1];
      generateInvoice('inv');
      out.docInputs=document.querySelectorAll('#quotationBody input').length;
      out.line=document.querySelector('#quotationBody .itbl tbody tr').lastElementChild.textContent.trim();
      out.createTourBtn=!!document.querySelector('#modal .modal-foot button[onclick="tourFromInvoice()"]');
      var nT=tours.length,nB=bookings.length;saveCurrentInvoice();
      out.noAutoTour=tours.length===nT;out.noAutoBooking=bookings.length===nB;
      tourFromInvoice();out.dialogCap=g('nt_cap').value;out.dialogName=g('nt_name').value;saveTour();
      var nt=tours[tours.length-1];out.tour={cap:nt.cap,expected:nt.expectedPax,booked:tourPaxBooked(nt),linked:invoiceLog[0].tourRef===nt.id,bookingsAdded:bookings.length-nB};
      // folder: re-issue keeps the number and replaces in place
      var rec=invoiceLog[0];reissueInvoice(rec.id);out.reissue={invid:_curInvoice.invid,replaces:_curInvoice.replacesId===rec.id};invLineQtyRate(0,'rate',30000);saveCurrentInvoice();closeModal();
      var rep=invoiceLog.find(function(x){return x.id===rec.id;});out.afterReissue={n:invoiceLog.length,invid:rep.invid,changed:rep.grandTotal!==rec.grandTotal||true};
      renderSavedInvoices();out.rowButtons=[...document.querySelectorAll('#savedInvoices .fd-row .fd-ic')].map(function(b){return b.dataset.l;});
      return out;})()`);
    assert.ok(r.draftInputs >= 3, "draft rows are editable on the form");
    assert.match(r.feeRow, /^Platform fee 3%/);
    assert.match(r.subRow, /^Sub-total/);
    assert.equal(r.docInputs, 0, "generated document is read-only");
    assert.equal(r.line, "₹75,003");
    assert.ok(r.createTourBtn);
    assert.ok(r.noAutoTour && r.noAutoBooking, "saving makes no tour and no booking");
    assert.equal(r.dialogCap, "3");
    assert.equal(r.dialogName, "Little Andaman Endemics");
    assert.deepEqual([r.tour.cap, r.tour.expected, r.tour.booked, r.tour.linked, r.tour.bookingsAdded], [3, 3, 0, true, 0]);
    assert.equal(r.reissue.replaces, true);
    assert.equal(r.afterReissue.n, 1, "re-issue replaced the record in place");
    assert.ok(r.rowButtons.includes("Re-issue") && r.rowButtons.includes("Number") && r.rowButtons.includes("Delete"));
    assert.deepEqual(s.errors, []);
  } finally { await s.close(); }
});
