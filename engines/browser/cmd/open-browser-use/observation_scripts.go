package main

// These functions run in the top frame's isolated world. Arguments are CDP
// values, never source code. Only the most recent observation retains nodes.
const observeControls = `function(snapshot, baseline) {
  if (!/^https?:$/.test(location.protocol) || window !== top) return null;
  const url = location.href;
  const last = globalThis.__freeuseControls;
  const reuse = last && last.snapshot === baseline && last.url === url;
  const byNode = new WeakMap(), targets = new Map(), elements = [];
  const compact = s => (s || '').replace(/\s+/g, ' ').trim().slice(0, 160);
  const selector = 'a[href],button,input,textarea,select,summary,[role=button],[role=link],[role=checkbox],[role=switch],[role=tab],[role=menuitem]';
  function inspect(el) {
    if (!(el instanceof HTMLElement) || !el.isConnected || el.ownerDocument !== document ||
        !el.matches(selector) || el.closest('[inert],[aria-hidden=true]') ||
        !el.checkVisibility({opacityProperty:true, visibilityProperty:true})) return null;
    const tag = el.localName, type = el.type || '';
    if (tag === 'input' && ['file','password','hidden'].includes(type)) return null;
    if (/password|one-time-code|username|cc-|webauthn/i.test(el.autocomplete || '')) return null;
    const link = el.closest('a[href]');
    if (link && (!/^https?:$/.test(link.protocol) || link.hasAttribute('download') || (link.target && link.target !== '_self'))) return null;
    const role = compact(el.getAttribute('role')) || (tag === 'a' ? 'link' : tag === 'select' ? 'combobox' :
      tag === 'textarea' ? 'textbox' : tag !== 'input' ? 'button' :
      ['checkbox','radio'].includes(type) ? type : ['submit','button','reset'].includes(type) ? 'button' : 'textbox');
    const label = compact(el.getAttribute('aria-label') || el.labels?.[0]?.innerText ||
      el.placeholder || el.title || (tag !== 'select' && tag !== 'textarea' && el.innerText) || el.name);
    const disabled = el.matches(':disabled') || !!el.closest('[aria-disabled=true]');
    const ops = disabled ? [] : [tag === 'select' ? 'select' : 'click'];
    if (!disabled && !el.readOnly && (tag === 'textarea' || (tag === 'input' && ['text','search','url','email','tel'].includes(type)))) ops.push('fill');
    const checked = ['checkbox','radio'].includes(type) ? String(el.checked) : el.getAttribute('aria-checked') || '';
    const expanded = el.getAttribute('aria-expanded') || '';
    const options = tag === 'select' ? Array.prototype.slice.call(el.options,0,40).map(o => o.value.slice(0,160)) : undefined;
    const selected = tag === 'select' ? el.value.slice(0,160) : '';
    const filled = ops.includes('fill') && el.value.length > 0;
    const identity = JSON.stringify([tag,type,role,label,el.id,el.name,link?.href,el.form?.action]);
    return {identity, data:{role,label,ops,disabled,checked,expanded,options,selected,filled}};
  }
  let truncated = false, scanned = 0;
  for (const el of document.querySelectorAll(selector)) {
    if (++scanned > 2000 || elements.length >= 150) { truncated = true; break; }
    const info = inspect(el);
    if (!info) continue;
    const old = reuse && last.byNode.get(el);
    const ref = old && old.identity === info.identity ? old.ref : snapshot + ':' + elements.length;
    byNode.set(el, {ref, identity:info.identity});
    targets.set(ref, {el, guard:JSON.stringify(info)});
    elements.push({ref,...info.data});
  }
  function perform(ref, op, value) {
    const target = targets.get(ref);
    if (!target || location.href !== url) return 'stale';
    const {el,guard} = target;
    const live = () => JSON.stringify(inspect(el)) === guard && location.href === url;
    if (!live() || !inspect(el).data.ops.includes(op)) return 'stale';
    el.scrollIntoView({block:'center',inline:'nearest',behavior:'instant'});
    const r = el.getBoundingClientRect();
    const hit = document.elementFromPoint(r.left + r.width/2, r.top + r.height/2);
    if (!hit || !el.contains(hit)) return 'blocked';
    if (!live()) return 'stale';
    if (op === 'click') { el.click(); return 'done'; }
    if (op === 'select') {
      const option = Array.prototype.find.call(el.options, o => o.value === value);
      if (!option || option.matches(':disabled')) return 'option';
    }
    el.focus({preventScroll:true});
    if (document.activeElement !== el || !live()) return 'stale';
    el.value = value;
    el.dispatchEvent(new Event('input', {bubbles:true, composed:true}));
    el.dispatchEvent(new Event('change', {bubbles:true}));
    return 'done';
  }
  globalThis.__freeuseControls = {snapshot,url,byNode,perform};
  return {url:(location.origin + location.pathname).slice(0,2048), title:compact(document.title),
          readyState:document.readyState, elements, truncated};
}`

const performControl = `function(snapshot, ref, op, value) {
  const state = globalThis.__freeuseControls;
  if (!state || state.snapshot !== snapshot) return 'stale';
  return state.perform(ref, op, value);
}`

const waitForDOMQuiet = `function(ms) {
  return new Promise(resolve => {
    let quiet, deadline;
    const observer = new MutationObserver(reset);
    function finish(ok) {
      observer.disconnect(); clearTimeout(quiet); clearTimeout(deadline); resolve(ok);
    }
    function reset() { clearTimeout(quiet); quiet = setTimeout(() => finish(true), 80); }
    observer.observe(document, {subtree:true, childList:true, attributes:true, characterData:true});
    deadline = setTimeout(() => finish(false), ms);
    reset();
  });
}`
