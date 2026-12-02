/* Minimal stand-in for the Design canvas runtime, so the storyboard .html files
   open in any browser. Supports {{holes}}, <sc-if>, <sc-for>, onClick and setState. */
(function () {
  class DCLogic {
    constructor(props) { this.props = props || {}; this.state = {}; }
    setState(patch) { Object.assign(this.state, patch); if (this.__render) this.__render(); }
    forceUpdate() { if (this.__render) this.__render(); }
  }
  window.DCLogic = DCLogic;

  const HOLE = /\{\{\s*([^}]+?)\s*\}\}/g;
  const WHOLE = /^\{\{\s*([^}]+?)\s*\}\}$/;

  function lookup(path, scope) {
    if (path === 'true') return true;
    if (path === 'false') return false;
    if (/^-?\d+(\.\d+)?$/.test(path)) return Number(path);
    return path.split('.').reduce((o, k) => (o == null ? undefined : o[k]), scope);
  }

  function interpolate(str, scope) {
    return str.replace(HOLE, (_, p) => { const v = lookup(p, scope); return v == null ? '' : String(v); });
  }

  function renderInto(parent, node, scope) {
    if (node.nodeType === 3) { parent.appendChild(document.createTextNode(interpolate(node.textContent, scope))); return; }
    if (node.nodeType !== 1) return;
    const tag = node.localName;
    if (tag === 'sc-if') {
      const m = (node.getAttribute('value') || '').match(WHOLE);
      if (m && lookup(m[1], scope)) node.childNodes.forEach(c => renderInto(parent, c, scope));
      return;
    }
    if (tag === 'sc-for') {
      const m = (node.getAttribute('list') || '').match(WHOLE);
      const list = (m && lookup(m[1], scope)) || [];
      const as = node.getAttribute('as') || 'item';
      list.forEach((item, i) => {
        const s = Object.create(scope); s[as] = item; s.$index = i;
        node.childNodes.forEach(c => renderInto(parent, c, s));
      });
      return;
    }
    if (tag === 'script') return;
    const el = node.namespaceURI === 'http://www.w3.org/1999/xhtml' ? document.createElement(node.localName) : document.createElementNS(node.namespaceURI, node.localName);
    for (const a of Array.from(node.attributes)) {
      if (a.name.startsWith('hint-')) continue;
      const whole = a.value.match(WHOLE);
      if (a.name.startsWith('on') && whole) {
        const fn = lookup(whole[1], scope);
        if (typeof fn === 'function') el.addEventListener(a.name.slice(2).toLowerCase(), fn);
        continue;
      }
      let val = a.value;
      if (a.name === 'href') val = val.replace(/\.dc\.html$/, '.html');
      el.setAttribute(a.name, interpolate(val, scope));
    }
    if (tag === 'style') { el.textContent = node.textContent; parent.appendChild(el); return; }
    node.childNodes.forEach(c => renderInto(el, c, scope));
    parent.appendChild(el);
  }

  document.addEventListener('DOMContentLoaded', () => {
    const host = document.querySelector('x-dc');
    const script = document.querySelector('script[data-dc-script]');
    if (!host || !script) return;
    const template = host.cloneNode(true);
    const Component = new Function('DCLogic', script.textContent + '\nreturn Component;')(DCLogic);
    const inst = new Component({});
    inst.__render = () => {
      const frag = document.createDocumentFragment();
      template.childNodes.forEach(c => renderInto(frag, c, inst.renderVals()));
      host.replaceChildren(frag);
    };
    inst.__render();
  });
})();
