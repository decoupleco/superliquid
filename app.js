// Small renderer for the demo screens: a JSON template, a state object, and an in-place DOM update.
class DCLogic {
  constructor(props) { this.props = props || {}; this.state = {}; }
  setState(next) {
    if (typeof next === 'function') next = next(this.state);
    if (!next) return;
    this.state = { ...this.state, ...next };
    SL.render();
  }
}
const SL = window.SL = {
  // Units per euro. Used if the live rates cannot be loaded.
  rates: { USD: 1.0695, EUR: 1, JPY: 173.22, GBP: 0.8371, HKD: 8.3825, AUD: 1.6412, SGD: 1.3894, CAD: 1.5361, CHF: 0.9249, MXN: 21.32, BRL: 6.042, KRW: 1426.5 },
  date: '24 December 2026',
  start(Component, template) {
    SL.template = template;
    SL.root = document.getElementById('app');
    SL.view = new Component({});
    // The homepage passes the amount and pair in the address.
    const ask = new URLSearchParams(location.search), amount = Number(ask.get('amount')), known = /^(EUR|USD|GBP|HKD|AUD|CAD|JPY|SGD|USDC|EURC|JPYC|GBPA|AUDD|XSGD)$/;
    if ('sell' in SL.view.state && amount > 0 && known.test(ask.get('sell')) && known.test(ask.get('buy')) && ask.get('sell') !== ask.get('buy'))
      SL.view.state = { ...SL.view.state, sell: ask.get('sell'), buy: ask.get('buy'), mode: ask.get('mode') === 'otc' ? 'otc' : 'quote', amount, text: amount.toLocaleString('en-US') };
    SL.render();
    if (SL.view.componentDidMount) SL.view.componentDidMount();
    fetch('https://api.frankfurter.dev/v1/latest?base=EUR&symbols=USD,JPY,GBP,HKD,AUD,SGD,CAD,CHF,MXN,BRL,KRW')
      .then(r => r.ok ? r.json() : Promise.reject())
      .then(d => {
        if (!Object.keys(SL.rates).every(k => k === 'EUR' || d.rates[k] > 0)) return;
        SL.rates = { ...d.rates, EUR: 1 };
        SL.date = new Date(d.date + 'T00:00:00Z').toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' });
        SL.render();
      }).catch(() => {});
  },
  render() {
    const values = { ...SL.view.renderVals(), SLdate: SL.date };
    patch(SL.root, SL.template[2].flatMap(n => expand(n, values)));
  }
};
const lookup = (path, scope) => path.split('.').reduce((o, k) => o == null ? o : o[k], scope);
function fill(text, scope) {
  const whole = text.match(/^\s*\{\{\s*([^}]+?)\s*\}\}\s*$/);
  if (whole) return lookup(whole[1], scope);
  return text.replace(/\{\{\s*([^}]+?)\s*\}\}/g, (_, p) => lookup(p, scope) ?? '');
}
function expand(node, scope) {
  if (typeof node === 'string') return [String(fill(node, scope) ?? '')];
  const [tag, attrs, kids] = node, inner = s => kids.flatMap(k => expand(k, s));
  if (tag === 'sc-if') return fill(attrs.value, scope) ? inner(scope) : [];
  if (tag === 'sc-for') return (fill(attrs.list, scope) || []).flatMap(item => inner({ ...scope, [attrs.as]: item }));
  const out = {};
  for (const k in attrs) out[k] = fill(attrs[k], scope);
  return [{ tag, attrs: out, kids: inner(scope) }];
}
const SVG = new Set(['svg', 'path']);
function patch(parent, kids) {
  kids.forEach((kid, i) => {
    let el = parent.childNodes[i];
    if (typeof kid === 'string') {
      if (el && el.nodeType === 3) { if (el.data !== kid) el.data = kid; return; }
      const t = document.createTextNode(kid);
      el ? parent.replaceChild(t, el) : parent.append(t);
      return;
    }
    if (!el || el.localName !== kid.tag) {
      const fresh = SVG.has(kid.tag) ? document.createElementNS('http://www.w3.org/2000/svg', kid.tag) : document.createElement(kid.tag);
      el ? parent.replaceChild(fresh, el) : parent.append(fresh);
      el = fresh;
    }
    const seen = el._seen || (el._seen = {});
    patch(el, kid.kids);
    for (const k of Object.keys(seen)) if (!(k in kid.attrs)) { /^on[A-Z]/.test(k) ? el[seen[k]] = null : el.removeAttribute(k); delete seen[k]; }
    for (const k in kid.attrs) {
      const v = kid.attrs[k];
      if (/^on[A-Z]/.test(k)) {
        const typing = k === 'onChange' && kid.tag === 'input' && kid.attrs.type !== 'checkbox';
        const name = typing ? 'oninput' : k.toLowerCase();
        el[name] = v; seen[k] = name;
      } else if (k === 'value' && (kid.tag === 'input' || kid.tag === 'select')) { if (el.value !== String(v)) el.value = v; }
      else if (k === 'checked') el.checked = !!v;
      else if (seen[k] !== v) { el.setAttribute(k, v); seen[k] = v; }
    }
  });
  while (parent.childNodes.length > kids.length) parent.lastChild.remove();
}
