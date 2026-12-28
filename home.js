// Homepage request box: three kinds of intent, with a mid-market estimate for currency exchange.
{
  const byId = id => document.getElementById(id);
  const money = ['EUR', 'USD', 'GBP', 'HKD', 'AUD', 'CAD', 'JPY', 'SGD'];
  const coins = { USDC: 'USD', EURC: 'EUR', JPYC: 'JPY', GBPA: 'GBP', AUDD: 'AUD', XSGD: 'SGD' };
  // Units per euro. Used if the live rates cannot be loaded.
  let rates = { USD: 1.0695, EUR: 1, JPY: 173.22, GBP: 0.8371, HKD: 8.3825, AUD: 1.6412, SGD: 1.3894, CAD: 1.5361 };
  const from = byId('from'), to = byId('to'), amount = byId('amt');
  for (const list of [from, to]) for (const [label, codes] of [['Currencies', money], ['Stablecoins', Object.keys(coins)]]) {
    const group = document.createElement('optgroup');
    group.label = label;
    for (const code of codes) group.append(new Option(code));
    list.append(group);
  }
  from.value = 'EUR'; to.value = 'USD';
  let last = [from.value, to.value], mode = 'fx';
  const unit = code => rates[coins[code] || code];

  const sum = () => parseFloat(amount.value.replace(/[^\d.]/g, '')) || 0;
  function draw() {
    // Choosing the currency already on the other side swaps the two.
    if (from.value === to.value) (from.value === last[0] ? from : to).value = from.value === last[0] ? last[1] : last[0];
    last = [from.value, to.value];
    const digits = /^JPY/.test(to.value) ? 0 : 2;
    const rate = unit(to.value) / unit(from.value), result = sum() * rate;
    byId('got').textContent = result.toLocaleString('en-US', { minimumFractionDigits: digits, maximumFractionDigits: digits });
    byId('line').textContent = mode === 'otc' ? 'For larger trades. A dealing desk sets your rate. Demo only.' : `1 ${from.value} = ${rate.toLocaleString('en-US', { maximumSignificantDigits: 5 })} ${to.value}, mid-market. Demo only.`;
    byId('go').textContent = mode === 'otc' ? 'Request an OTC quote' : 'See quotes';
    byId('go').href = `app.html?mode=${mode === 'otc' ? 'otc' : 'quote'}&sell=${from.value}&buy=${to.value}&amount=${sum()}`;
  }
  for (const el of [from, to, amount]) el.addEventListener('input', draw);
  byId('flip').addEventListener('click', () => { [from.value, to.value] = [to.value, from.value]; last = [from.value, to.value]; draw(); });
  amount.addEventListener('blur', () => { amount.value = sum().toLocaleString('en-US'); });

  const labels = { fx: 'You sell', otc: 'You sell', lend: 'You lend', earn: 'You deposit' };
  for (const button of document.querySelectorAll('[data-mode]')) button.addEventListener('click', () => {
    mode = button.dataset.mode;
    for (const b of document.querySelectorAll('[data-mode]')) b.setAttribute('aria-pressed', b === button);
    for (const p of document.querySelectorAll('[data-panel]')) p.hidden = p.dataset.panel !== (mode === 'fx' || mode === 'otc' ? 'swap' : mode);
    byId('amt-label').textContent = labels[mode];
    draw();
  });

  draw();
  fetch('https://api.frankfurter.dev/v1/latest?base=EUR&symbols=USD,JPY,GBP,HKD,AUD,SGD,CAD')
    .then(r => r.ok ? r.json() : Promise.reject())
    .then(d => {
      if (Object.keys(rates).every(k => k === 'EUR' || d.rates[k] > 0)) { rates = { ...d.rates, EUR: 1 }; draw(); }
    }).catch(() => {});
}
