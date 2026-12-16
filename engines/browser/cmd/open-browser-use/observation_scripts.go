package main

// These functions run in the top frame's isolated world. Arguments are CDP
// values, never source code. Only the most recent observation retains nodes.
const observeControls = `function(snapshot, baseline, {scope='',text_chars=0,budget_bytes=0,deep=false}={}) {
  if (!/^https?:$/.test(location.protocol) || window !== top) return null;
  const url = location.href;
  const last = globalThis.__freeuseControls;
  const reuse = last && last.snapshot === baseline && last.url === url;
  const byNode = new WeakMap(), targets = new Map(), elements = [];
  const compact = s => (s || '').replace(/\s+/g, ' ').trim().slice(0, 160);
  let root = document;
  if (scope) {
    let matches;
    try { matches = document.querySelectorAll(scope); } catch { return {scopeError:'invalid'}; }
    if (matches.length > 1) return {scopeError:'ambiguous'};
    root = matches[0];
  }
  const selector = 'a[href],button,input,textarea,select,summary,[role=button],[role=link],[role=checkbox],[role=switch],[role=tab],[role=menuitem],[role=option],[role=combobox],[role=textbox],[role=searchbox],[role=radio],[contenteditable]:not([contenteditable=false])';
  const visible = el => !el.closest('[inert],[aria-hidden=true]') && el.checkVisibility({opacityProperty:true,visibilityProperty:true});
  function readText() {
    if (!text_chars || !root) return {};
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    let text = '', visited = 0;
    while (walker.nextNode()) {
      if (++visited > 4000) return {text,textTruncated:true};
      const node = walker.currentNode, el = node.parentElement;
      if (!el || el.isContentEditable || el.closest('script,style,noscript,textarea,select,[contenteditable],[role=textbox],[role=searchbox]')) continue;
      const part = node.data.replace(/\s+/g,' ').trim();
      if (!part || !visible(el)) continue;
      text += (text ? ' ' : '') + part;
      if (text.length > text_chars) return {text:text.slice(0,text_chars),textTruncated:true};
    }
    return {text};
  }
  function inspect(el) {
    if (!(el instanceof HTMLElement) || !el.isConnected || el.ownerDocument !== document ||
        !el.matches(selector) || !visible(el) || (scope && !root?.contains(el))) return null;
    const tag = el.localName, type = el.type || '';
    if (tag === 'input' && ['file','password','hidden'].includes(type)) return null;
    if (/password|one-time-code|username|cc-|webauthn/i.test(el.autocomplete || '')) return null;
    const link = el.closest('a[href]');
    if (link && (!/^https?:$/.test(link.protocol) || link.hasAttribute('download') || (link.target && link.target !== '_self'))) return null;
    const inputButton = tag === 'input' && ['submit','button','reset'].includes(type);
    const editable = !!el.isContentEditable;
    const role = compact(el.getAttribute('role')) || (editable ? 'textbox' : tag === 'a' ? 'link' : tag === 'select' ? 'combobox' :
      tag === 'textarea' ? 'textbox' : tag !== 'input' ? 'button' :
      ['checkbox','radio'].includes(type) ? type : inputButton ? 'button' : 'textbox');
    const labelled = () => (el.getAttribute('aria-labelledby') || '').split(/\s+/).filter(Boolean).slice(0,8)
      .map(id => document.getElementById(id)?.innerText).filter(Boolean).join(' ');
    const label = compact(el.getAttribute('aria-label') || labelled() || el.labels?.[0]?.innerText ||
      (inputButton && el.value) || el.placeholder || el.getAttribute('aria-placeholder') || el.title ||
      (!editable && !['select','textarea','input'].includes(tag) && !['textbox','searchbox'].includes(role) && el.innerText) || el.name);
    const disabled = el.matches(':disabled') || !!el.closest('[aria-disabled=true]');
    const ops = disabled ? [] : [tag === 'select' ? 'select' : 'click'];
    const field = tag === 'textarea' || (tag === 'input' && ['text','search','url','email','tel'].includes(type));
    const writable = !disabled && !el.readOnly && el.getAttribute('aria-readonly') !== 'true';
    if (writable && field) ops.push('fill');
    if (writable && (field || editable)) ops.push('insert');
    if (!disabled && (field || editable || tag === 'select' || (el.tabIndex >= 0 && !link && tag !== 'input'))) ops.push('press');
    const checked = ['checkbox','radio'].includes(type) ? String(el.checked) : el.getAttribute('aria-checked') || '';
    const expanded = el.getAttribute('aria-expanded') || '';
    const options = tag === 'select' ? Array.prototype.slice.call(el.options,0,40).map(o => o.value.slice(0,160)) : undefined;
    const selected = tag === 'select' ? el.value.slice(0,160) : el.getAttribute('aria-selected') || '';
    const filled = editable ? !!el.textContent?.trim() : field && el.value.length > 0;
    const identity = JSON.stringify([tag,type,role,label,el.id,el.name,link?.href,el.form?.action]);
    return {identity, data:{role,label,ops,disabled,checked,expanded,options,selected,filled}};
  }
  let truncated = false, scanned = 0;
  function* candidates() {
    if (!root) return;
    if (scope && root.matches(selector)) yield root;
    yield* root.querySelectorAll(selector);
  }
  const inView = [];
  const activeId = document.activeElement?.getAttribute?.('aria-activedescendant');
  for (const el of candidates()) {
    if (++scanned > 2000 || elements.length >= (deep ? 1000 : 150)) { truncated = true; break; }
    const info = inspect(el);
    if (!info) continue;
    const old = reuse && last.byNode.get(el);
    const ref = old && old.identity === info.identity ? old.ref : snapshot + ':' + elements.length;
    byNode.set(el, {ref, identity:info.identity});
    targets.set(ref, {el, guard:JSON.stringify(info)});
    const highlighted = !!(activeId && el.id === activeId) || !!el.classList?.contains('active') || !!el.classList?.contains('selected');
    if (budget_bytes) {
      const r = el.getBoundingClientRect();
      if (r.bottom > 0 && r.top < innerHeight && r.right > 0 && r.left < innerWidth) inView.push(elements.length);
    }
    elements.push({ref,...info.data,focused:document.activeElement === el,highlighted});
  }
  function perform(ref, op, value) {
    const target = targets.get(ref);
    if (!target || location.href !== url) return 'stale';
    const {el,guard} = target;
    const live = () => {
      if (location.href !== url || JSON.stringify(inspect(el)) !== guard) return false;
      if (!scope) return true;
      const matches = document.querySelectorAll(scope);
      return matches.length === 1 && matches[0] === root;
    };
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
    if (op === 'press' || op === 'insert') return 'done';
    el.value = value;
    el.dispatchEvent(new Event('input', {bubbles:true, composed:true}));
    el.dispatchEvent(new Event('change', {bubbles:true}));
    return 'done';
  }
  globalThis.__freeuseControls = {snapshot,url,byNode,perform};
  return {url:(location.origin + location.pathname).slice(0,2048), title:compact(document.title),
          readyState:document.readyState, elements, inView, truncated,scopeMissing:!root,...readText()};
}`

const performControl = `function(snapshot, ref, op, value) {
  const state = globalThis.__freeuseControls;
  if (!state || state.snapshot !== snapshot) return 'stale';
  return state.perform(ref, op, value);
}`

// Install the observer before performing the action, including synchronous clicks.
const waitForChange = `function({selector,state,text,timeout_ms}, action) {
  if (!/^https?:$/.test(location.protocol) || window !== top) return null;
  const query = () => document.querySelectorAll(selector);
  let initial;
  try { initial = query(); } catch { return {status:'invalid_selector'}; }
  const keyboard = action && (action[2] === 'press' || action[2] === 'insert');
  if (keyboard) {
    const status = (` + performControl + `)(...action);
    if (status !== 'done') return {status};
    initial = query();
  }
  const start = performance.now();
  let afterKeys;
  const pending = new Promise((resolve, reject) => {
    let deadline, sample;
    const observer = new MutationObserver(check);
    function cleanup() {
      observer.disconnect(); clearTimeout(deadline); clearInterval(sample);
    }
    function finish(status) {
      cleanup(); resolve({status,elapsed_ms:Math.round(performance.now()-start)});
    }
    function matches(records) {
      const nodes = query();
      if (state === 'changed') {
        if (nodes.length !== initial.length) return true;
        for (let i=0; i<nodes.length; i++) if (nodes[i] !== initial[i]) return true;
        const scope = new Set(nodes);
        for (const record of records) {
          for (let el=record.target; el; el=el.parentNode) if (scope.has(el)) return true;
        }
        return false;
      }
      for (const el of nodes) {
        if (!el.checkVisibility({opacityProperty:true, visibilityProperty:true}) || !el.getClientRects().length) continue;
        if (!text || el.innerText?.includes(text)) return state === 'visible';
      }
      return state === 'hidden';
    }
    function check(records=[]) {
      if (afterKeys) return;
      try {
        if (performance.now()-start >= timeout_ms) finish('timeout');
        else if (matches(records)) finish('matched');
      } catch (err) { cleanup(); reject(err); }
    }
    observer.observe(document, {subtree:true, childList:true, attributes:true, characterData:true});
    try {
      if (action && !keyboard) {
        const status = (` + performControl + `)(...action);
        if (status !== 'done') return finish(status);
      }
      deadline = setTimeout(() => finish('timeout'), Math.max(0, timeout_ms-(performance.now()-start)));
      // Styles can change without a DOM mutation, for example at the end of a transition.
      if (state !== 'changed') {
        sample = setInterval(check, 100);
        if (keyboard) afterKeys = () => { afterKeys = undefined; check(); };
        else check();
      }
    } catch (err) { cleanup(); reject(err); }
  });
  if (!keyboard) return pending;
  globalThis.__freeuseControls.pending = () => { afterKeys?.(); return pending; };
  return {status:'armed'};
}`

const finishKeyboardWait = `function() {
  const state = globalThis.__freeuseControls;
  if (!state?.pending) return null;
  const pending = state.pending;
  delete state.pending;
  return pending();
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
