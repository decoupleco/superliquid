// Homepage request box: three kinds of intent, with a mid-market estimate for currency exchange.
{
  const byId = id => document.getElementById(id);
  const coins = { USDC: 'USD', EURC: 'EUR', JPYC: 'JPY', GBPA: 'GBP', AUDD: 'AUD', XSGD: 'SGD', MXNB: 'MXN' };
  // Units per euro. Used if the live rates cannot be loaded.
  let rates = { USD: 1.0695, EUR: 1, JPY: 173.22, GBP: 0.8371, AUD: 1.6412, SGD: 1.3894, MXN: 21.32 };
  const from = byId('from'), to = byId('to'), amount = byId('amt');
  for (const list of [from, to]) for (const code of Object.keys(coins)) list.add(new Option(code));
  from.value = 'USDC'; to.value = 'EURC';
  let last = [from.value, to.value];

  const sum = () => parseFloat(amount.value.replace(/[^\d.]/g, '')) || 0;
  function draw() {
    // Choosing the currency already on the other side swaps the two.
    if (from.value === to.value) (from.value === last[0] ? from : to).value = from.value === last[0] ? last[1] : last[0];
    last = [from.value, to.value];
    const digits = to.value === 'JPYC' ? 0 : 2;
    const result = sum() * rates[coins[to.value]] / rates[coins[from.value]];
    byId('got').textContent = result.toLocaleString('en-US', { minimumFractionDigits: digits, maximumFractionDigits: digits });
    byId('go').href = `app.html?sell=${from.value}&buy=${to.value}&amount=${sum()}`;
  }
  for (const el of [from, to, amount]) el.addEventListener('input', draw);
  amount.addEventListener('blur', () => { amount.value = sum().toLocaleString('en-US'); });

  const labels = { fx: 'You sell', lend: 'You lend', earn: 'You deposit' };
  for (const button of document.querySelectorAll('[data-mode]')) button.addEventListener('click', () => {
    const mode = button.dataset.mode;
    for (const b of document.querySelectorAll('[data-mode]')) b.setAttribute('aria-pressed', b === button);
    for (const p of document.querySelectorAll('[data-panel]')) p.hidden = p.dataset.panel !== mode;
    byId('amt-label').textContent = labels[mode];
  });

  draw();
  fetch('https://api.frankfurter.dev/v1/latest?base=EUR&symbols=USD,JPY,GBP,AUD,SGD,MXN')
    .then(r => r.ok ? r.json() : Promise.reject())
    .then(d => {
      if (Object.keys(rates).every(k => k === 'EUR' || d.rates[k] > 0)) { rates = { ...d.rates, EUR: 1 }; draw(); }
    }).catch(() => {});
}
