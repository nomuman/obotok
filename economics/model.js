'use strict';
// 同じ式をブラウザと集計スクリプトで共有。金額は円、割合はパーセント。
const Obotok = (() => {
  const defaults = Object.freeze({
    mau: 10000, percent: 3, annualMix: 50, monthly: 280, annual: 2400,
    tax: 10, fee: 15, gb: 1, copies: 2, churn: 3, grace: 3,
    fx: 150, usdGB: 0.0185, writes: 300, reads: 1000, usdA: 4.5, usdB: 0.36,
    perUser: 0.5, perPaid: 10, fixed: 10000, labor: 300000, ads: 0,
  });
  const sizes = [100, 1000, 3000, 10000, 30000, 50000, 100000, 300000, 1000000];
  const scenarios = {
    low: {percent: 1}, base: {}, high: {percent: 5}, full: {gb: 5},
    highFee: {fee: 26}, stress: {percent: 1, gb: 5, fee: 26},
    annualOnly: {annualMix: 100}, monthlyOnly: {annualMix: 0},
  };
  // Remove floating point noise at exact billing boundaries.
  const billed = (quantity, free, unit = 1) =>
    Math.max(0, Math.ceil((quantity - free) / unit - 1e-9));
  function estimate(changes = {}) {
    const p = {...defaults, ...changes};
    for (const [key, value] of Object.entries(p)) {
      if (!Object.hasOwn(defaults, key) || !Number.isFinite(value) || value < 0)
        throw new RangeError(key);
    }
    for (const key of ['percent', 'annualMix', 'churn', 'fee', 'tax'])
      if (p[key] > 100) throw new RangeError(key);
    if (!Number.isSafeInteger(p.mau) || !Number.isInteger(p.copies) || p.copies < 1)
      throw new RangeError('mau / copies');
    const paid = Math.round(p.mau * p.percent / 100);
    const price = p.monthly * (1 - p.annualMix / 100) + p.annual / 12 * p.annualMix / 100;
    const gross = paid * price;
    const tax = gross - gross / (1 + p.tax / 100);
    const fee = gross * p.fee / 100;
    const proceeds = gross - tax - fee;
    const graceGB = paid * p.gb * p.copies * (p.churn / 100) * p.grace;
    const totalGB = paid * p.gb * p.copies + graceGB;
    const storage = billed(totalGB, 10) * p.usdGB * p.fx;
    const ops = (billed(paid * p.writes, 1e6, 1e6) * p.usdA +
                 billed(paid * p.reads, 10e6, 1e6) * p.usdB) * p.fx;
    const service = p.mau * p.perUser + paid * p.perPaid;
    const operating = storage + ops + service + p.fixed + p.ads;
    const beforeLabor = proceeds - operating;
    const afterLabor = beforeLabor - p.labor;
    return {mau: p.mau, percent: p.percent, paid, free: p.mau - paid,
      price, gross, tax, fee, proceeds, graceGB, totalGB, storage, ops, service,
      fixed: p.fixed, ads: p.ads, operating, beforeLabor, labor: p.labor, afterLabor};
  }
  function threshold(changes = {}, key = 'afterLabor') {
    // Operation costs change in steps. Scan through 1M in increments of 100.
    const p = {...changes};
    for (let mau = 100; mau <= 1000000; mau += 100) {
      p.mau = mau;
      if (estimate(p)[key] >= 0) return mau;
    }
    return null;
  }
  return {defaults, sizes, scenarios, estimate, threshold};
})();
if (typeof module !== 'undefined') module.exports = Obotok;
