const test = require("node:test");
const assert = require("node:assert/strict");
const { openDemo, PREP, REGISTER } = require("./_helper");

test("participants from a registration keep their details; eBird lands on records", async () => {
  const s = await openDemo();
  try {
    const r = await s.page.evaluate(`(function(){${PREP}
      var s1={id:"SUB1",type:"register",name:"Nikhil Devasar",email:"devasar@gmail.com",phone:"98100008625",country:"India",party:3,tour:tours[0].name,start_date:d(30),end_date:d(35),created_at:new Date().toISOString(),
        data:{tourId:tours[0].id,activity:"Birding tour",ebird:"nikhild",participants:[{name:"Umesh kumar",gender:"Male",email:"umesh@x.com",phone:"9811111111",ebird:"umeshk"},{name:"Trisha Mazumder",phone:"9822222222"}]}};
      _submissions=[s1];makeBookingFromSub(s1);var bk=bookings.find(function(x){return x.fromSub==="SUB1";});syncBookingCustomers(bk);
      var cu=function(n){return customers.find(function(c){return c.name===n;})||{};};
      customers.unshift({name:"Sukanya Paul",tours:1,type:"Client"});
      _submissions.push({id:"SUB2",type:"register",name:"Amrita Ghosh",phone:"9739617609",country:"India",data:{participants:[{name:"Sukanya Paul",email:"sukanya@x.com",phone:"9733333333"}]}});
      var n=backfillParticipantDetails();
      return {participants:(bk.participants||[]).length,umesh:[cu("Umesh kumar").country,cu("Umesh kumar").phone,cu("Umesh kumar").email,(cu("Umesh kumar").details||{}).ebird],trisha:[cu("Trisha Mazumder").country,cu("Trisha Mazumder").phone],nikhilEbird:(cu("Nikhil Devasar").details||{}).ebird,backfilled:n,sukanya:[cu("Sukanya Paul").phone,cu("Sukanya Paul").email],again:backfillParticipantDetails()};})()`);
    assert.equal(r.participants, 2);
    assert.deepEqual(r.umesh, ["India", "9811111111", "umesh@x.com", "umeshk"]);
    assert.deepEqual(r.trisha, ["India", "9822222222"]);
    assert.equal(r.nikhilEbird, "nikhild");
    assert.ok(r.backfilled >= 1);
    assert.deepEqual(r.sukanya, ["9733333333", "sukanya@x.com"]);
    assert.equal(r.again, 0, "backfill is idempotent");
    assert.deepEqual(s.errors, []);
  } finally { await s.close(); }
});

test("registration form shows the eBird box for birding tours only", async () => {
  const s = await openDemo({ url: REGISTER + "?type=client&act=Birding%20tour", wait: 1200, phone: true });
  try {
    const r1 = await s.page.evaluate(`(function(){return {box:!!document.getElementById('c_ebird'),shown:getComputedStyle(document.querySelector('.ebird-only')).display};})()`);
    await s.page.selectOption("#c_activity", "Herping tour");
    const r2 = await s.page.evaluate(`getComputedStyle(document.querySelector('.ebird-only')).display`);
    assert.equal(r1.box, true); assert.equal(r1.shown, "block"); assert.equal(r2, "none");
    assert.deepEqual(s.errors, []);
  } finally { await s.close(); }
});
