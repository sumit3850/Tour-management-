const test = require("node:test");
const assert = require("node:assert/strict");
const { openDemo, PREP } = require("./_helper");

test("phone: no sideways scroll on any view, folder cards, folded document actions", async () => {
  const s = await openDemo({ phone: true });
  try {
    const views = ["dashboard","reminders","calendar","analytics","tours","costsheet","groupquote","invoices","profit","billing","logistics","bookings","accommodation","operations","crm","requests","customers","reviews","calc","reservations"];
    const overflow = {};
    for (const v of views) {
      overflow[v] = await s.page.evaluate(`(function(){go('${v}');return document.documentElement.scrollWidth-document.documentElement.clientWidth;})()`);
    }
    const bad = Object.entries(overflow).filter(([, o]) => o > 2).map(([v, o]) => v + ":" + o);
    assert.deepEqual(bad, [], "views that scroll sideways");
    await s.page.evaluate(`(function(){${PREP}
      go('invoices');g('invFromTour').value=tours[0].id;invPickTour(tours[0].id);g('inv_name').value='Anu P';invDraftRefresh(true);generateInvoice('inv');})()`);
    await s.page.waitForTimeout(400); /* the footer folds when the modal's observer runs */
    const r = await s.page.evaluate(`(function(){${PREP}
      var out={};
      var f=document.querySelector('#modal .modal-foot');out.folded=f.classList.contains('folded');
      out.visibleButtons=[...f.querySelectorAll('.btn')].filter(function(b){return getComputedStyle(b).display!=='none';}).length;
      saveCurrentInvoice();closeModal();renderSavedInvoices();
      var row=document.querySelector('#savedInvoices .fd-row');
      out.card={dot:!!row.querySelector('.fd-dot')&&getComputedStyle(row.querySelector('.fd-l1')).display!=='none',tiles:row.querySelectorAll('.fd-fig').length,labelled:[...row.querySelectorAll('.fd-ic')].every(function(b){return !!b.dataset.l;})};
      return out;})()`);
    assert.equal(r.folded, true, "document actions fold into one bar on phones");
    assert.equal(r.visibleButtons, 1);
    assert.equal(r.card.dot, true);
    assert.equal(r.card.tiles, 2);
    assert.equal(r.card.labelled, true);
    assert.deepEqual(s.errors, []);
  } finally { await s.close(); }
});
