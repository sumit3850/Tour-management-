const test = require("node:test");
const assert = require("node:assert/strict");
const { openDemo, PREP } = require("./_helper");

test("quotation → lead/booking; invoice payments → same-guest booking only", async () => {
  const s = await openDemo();
  try {
    const r = await s.page.evaluate(`(function(){${PREP}
      var out={};
      // accepted quotation makes a booking (no tour), re-accept never duplicates
      var nT=tours.length,nB=bookings.length;
      quotationLog.unshift({id:"QX1",qid:"IEBT-2026-Q991",kind:"tour",tour:"Custom Herping Trip",guest:"Lena Fischer",pax:2,grand:50000,total:50000,startISO:d(30),endISO:d(35),status:"Draft",tourRef:"",html:"",date:dShort(new Date())});
      setQuoteStatus("QX1","Accepted");setQuoteStatus("QX1","Accepted");
      var bq=bookings.find(function(x){return x.fromQuote==="QX1";});
      out.quote={toursAdded:tours.length-nT,bookingsAdded:bookings.length-nB,total:bq&&bq.totalOverride,status:bq&&bq.status};
      // invoice on a tour: deposit received flows to the same guest's booking, never the POC's
      go('invoices');g('invFromTour').value=tours[0].id;invPickTour(tours[0].id);g('inv_name').value='Dr. Sarah Mitchell';invDraftRefresh(true);generateInvoice('inv');invLineQtyRate(0,'rate',10000);
      var bk=bookings.find(function(x){return x.tour===tours[0].id&&/Sarah/.test(x.guest);});
      invMarkPayment('deposit');out.deposit={bDeposit:bk.deposit,bPay:bk.pay,invDeposit:_curInvoice.deposit};
      invMarkPayment('full');out.full={bPay:bk.pay,pending:bookingPending(bk)};
      var poc=bookings.find(function(x){return x.id===tours[0].pocId;});var before=poc&&poc.totalOverride;
      _curInvoice.client.name='Nobody Here';invApplyToBooking(_curInvoice);out.pocUntouched=(poc&&poc.totalOverride)===before;
      closeModal();return out;})()`);
    assert.equal(r.quote.toursAdded, 0);
    assert.equal(r.quote.bookingsAdded, 1);
    assert.equal(r.quote.total, 50000);
    assert.equal(r.quote.status, "Confirmed");
    assert.equal(r.deposit.bDeposit, r.deposit.invDeposit);
    assert.equal(r.deposit.bPay, "Deposit");
    assert.equal(r.full.bPay, "Paid");
    assert.equal(r.full.pending, 0);
    assert.equal(r.pocUntouched, true);
    assert.deepEqual(s.errors, []);
  } finally { await s.close(); }
});
