'use strict';
const [file, names, initial] = JSON.parse(document.getElementById('notebook').textContent);
const box = document.getElementById('cells');
const files = document.getElementById('files');
const state = document.getElementById('state');
const all = () => Array.from(box.children);
const src = c => c.querySelector('.src');
const text = c => c.classList.contains('text');
const say = message => { state.textContent = message; };
let token = new URLSearchParams(location.search).get('token');
let csrf = document.body.dataset.csrf;
let dirty = false, running = false, saving = false, version = 0;

function edited() {
  dirty = true;
  version++;
  say('edited');
}

function element(tag, content = '', className = '') {
  const node = document.createElement(tag);
  node.textContent = content;
  node.className = className;
  return node;
}

// Only create the small set of formatting elements ourselves. Neither
// markdown, Python output nor a server error is ever interpreted as HTML.
function inline(node, line) {
  let parent = node;
  for (const part of line.split(/(`|\*\*|\*)/)) {
    const tag = part === '`' ? 'code' : part === '**' ? 'strong' : part === '*' ? 'em' : null;
    if (!tag || (parent.localName === 'code' && tag !== 'code')) parent.append(part);
    else if (parent.localName === tag) parent = parent.parentNode;
    else {
      const child = element(tag);
      parent.append(child);
      parent = child;
    }
  }
}

function show(c) {
  const view = c.querySelector('.view');
  view.replaceChildren();
  let block, code;
  for (const line of src(c).value.split('\n')) {
    const heading = line.match(/^(#{1,6}) (.*)$/);
    if (line.trimStart().startsWith('```')) {
      block = null;
      if (code) code = null;
      else {
        const pre = element('pre');
        code = element('code');
        pre.append(code);
        view.append(pre);
      }
    } else if (code) code.append(line + '\n');
    else if (!line.trim()) block = null;
    else if (heading) {
      const title = element('h' + heading[1].length);
      inline(title, heading[2]);
      view.append(title);
      block = null;
    } else if (/^[-*] /.test(line)) {
      if (block?.localName !== 'ul') view.append(block = element('ul'));
      const item = element('li');
      inline(item, line.slice(2));
      block.append(item);
    } else {
      if (block?.localName !== 'p') view.append(block = element('p'));
      else block.append(' ');
      inline(block, line);
    }
  }
  c.classList.remove('edit');
}

function fit(t) {
  if (t.offsetParent === null) return;
  t.style.height = 'auto';
  t.style.height = (t.scrollHeight + 2) + 'px';
}

function fitAll() { all().forEach(c => fit(src(c))); }

function edit(c) {
  c.classList.add('edit');
  fit(src(c));
  src(c).focus();
}

function cell({ text, source }) {
  const c = document.getElementById('cell').content.firstElementChild.cloneNode(true);
  c.classList.add(text ? 'text' : 'code');
  src(c).value = source;
  src(c).setAttribute('aria-label', text ? 'Markdown' : 'Python');
  if (text) show(c);
  return c;
}

function add(after, text) {
  const c = cell({ text, source: '' });
  if (after) after.after(c); else box.append(c);
  edit(c);
  edited();
  return c;
}

function url(path, params = {}) {
  const query = new URLSearchParams({file, ...params});
  if (token) query.set('token', token);
  return path + '?' + query;
}

// Fetch a new CSRF token after a restart without throwing away edits.
async function renew() {
  if (token) {
    const answer = prompt('Paste the address printed by the restarted notebook server:');
    if (!answer) return false;
    token = answer.includes('token=') ? new URL(answer).searchParams.get('token') : answer.trim();
  }
  const r = await fetch(url(''));
  if (!r.ok) return false;
  const page = new DOMParser().parseFromString(await r.text(), 'text/html');
  csrf = page.body.dataset.csrf;
  if (!csrf) return false;
  history.replaceState(null, '', url(''));
  return true;
}

async function post(path, body, params, retry = true) {
  const response = await fetch(url(path, params), {
    method: 'POST', headers: {'X-CSRF-Token': csrf}, body, redirect: 'error'
  });
  if (response.status === 403 && retry && await renew()) return post(path, body, params, false);
  if (!response.ok) throw new Error(await response.text() || response.statusText);
  if (response.status !== 204) return response.json();
}

function source() {
  return all().map(c => {
    const value = src(c).value;
    if (!text(c)) return '# %%\n' + value;
    const lines = value.split('\n').map(line => !line ? '#' : (line.startsWith('%') ? '#\\' : '# ') + line);
    return '# %% [markdown]\n' + lines.join('\n');
  }).join('\n\n') + '\n';
}

async function settle() {
  if (!all().some(c => !text(c) && /^# %%/m.test(src(c).value))) return;
  const before = version;
  const cells = await post('cells', source());
  if (version !== before) throw new Error('Notebook changed. Please try again.');
  box.replaceChildren(...cells.map(cell));
  fitAll();
}

async function save() {
  if (saving) return;
  saving = true;
  try {
    await settle();
    const before = version;
    await post('save', source());
    if (before === version) {
      dirty = false;
      say('saved ' + new Date().toLocaleTimeString());
    }
  } catch (e) { say('not saved: ' + e.message); }
  finally { saving = false; }
}

function goto(c, line) {
  const t = src(c);
  const lines = t.value.split('\n');
  let from = 0;
  for (let i = 0; i < line - 1 && i < lines.length; i++) from += lines[i].length + 1;
  t.focus();
  t.setSelectionRange(from, from + (lines[line - 1] || '').length);
  c.scrollIntoView({block: 'nearest'});
}

function report(c, {ok, ms, spot, stdout, stderr}, cells) {
  const result = element('div', '', 'res ' + (ok ? 'ok' : 'fail'));
  const bar = element('div', '', 'bar');
  bar.append(element('span', ok ? 'ok' : 'error', 'state'));
  if (spot && cells[spot[0]]) {
    const [index, line] = spot;
    const jump = element('button', `cell ${index + 1}, line ${line}`, 'where');
    jump.onclick = () => goto(cells[index], line);
    bar.append(jump);
  }
  if (ms !== undefined) bar.append(element('span', ms + ' ms', 'time'));
  result.append(bar);
  if (stdout) result.append(element('pre', stdout, 'stdout'));
  if (stderr) result.append(element('pre', stderr, 'stderr'));
  if (!stdout && !stderr) result.append(element('pre', '(no output)', 'none'));
  c.querySelector('.out').replaceChildren(result);
}

async function run(c, advance = false) {
  if (running) return;
  running = true;
  let busy = [];
  try {
    const index = c ? all().indexOf(c) : null;
    await settle();
    const cells = all();
    const selected = cells[index];
    for (const item of cells) {
      if (text(item) && item.classList.contains('edit')) show(item);
    }
    const body = source();
    if (advance && selected) {
      const next = selected.nextElementSibling || add(selected, false);
      (text(next) ? next.querySelector('.view') : src(next)).focus();
    }
    if (selected && text(selected)) return;
    busy = selected ? [selected] : cells.filter(item => !text(item));
    if (!busy.length) return;
    busy.forEach(item => {
      item.classList.add('busy');
      item.querySelector('.out').replaceChildren();
    });
    say(selected ? `running cell ${index + 1}` : 'running all cells');
    const reports = await post('run', body, selected ? {cell: index} : {});
    for (const result of reports) report(selected || cells[result.cell], result, cells);
    say(reports.some(r => !r.ok) ? 'error' : selected ? 'ran cell ' + (index + 1) : 'ran all cells');
  } catch (e) {
    if (busy.length) report(busy[0], {ok: false, stderr: e.message}, []);
    say('run failed: ' + e.message);
  } finally {
    busy.forEach(item => item.classList.remove('busy'));
    running = false;
  }
}

async function make() {
  let name = prompt('Name of the new notebook (letters, digits, -, _ and .):')?.trim();
  if (!name) return;
  if (!name.endsWith('.py')) name += '.py';
  try {
    await post('new', '', {name});
    files.add(new Option(name));
    location.href = url('', {file: name});
  } catch (e) { say('not made: ' + e.message); }
}

window.addEventListener('beforeunload', e => {
  if (dirty) { e.preventDefault(); e.returnValue = true; }
});
files.onchange = () => {
  const next = files.value;
  files.value = file;
  location.href = url('', {file: next});
};

document.addEventListener('click', e => {
  const button = e.target.closest('[data-do]');
  if (!button) return;
  const c = button.closest('.cell');
  switch (button.dataset.do) {
    case 'new': return make();
    case 'run': return run(c);
    case 'run-all': return run(null);
    case 'save': return save();
    case 'up': c.previousElementSibling?.before(c); break;
    case 'down': c.nextElementSibling?.after(c); break;
    case 'add-code': return add(c, false);
    case 'add-text': return add(c, true);
    case 'del': c.remove(); if (!box.firstElementChild) add(null, false); break;
  }
  edited();
});

box.addEventListener('dblclick', e => {
  if (e.target.closest('.view')) edit(e.target.closest('.cell'));
});
box.addEventListener('input', e => { fit(e.target); edited(); });
document.addEventListener('keydown', e => {
  const t = e.target;
  const c = t.closest('.cell');
  if ((e.ctrlKey || e.metaKey) && e.key === 's') { e.preventDefault(); return save(); }
  if (t.matches('.view') && e.key === 'Enter') { e.preventDefault(); return edit(c); }
  if (!t.matches('.src')) return;
  if (e.key === 'Enter' && (e.shiftKey || e.ctrlKey || e.metaKey)) {
    e.preventDefault();
    return run(c, e.shiftKey);
  }
  let insert;
  if (e.key === 'Enter') {
    const line = t.value.slice(0, t.selectionStart).split('\n').pop();
    insert = '\n' + line.match(/^\s*/)[0] + (!text(c) && line.trimEnd().endsWith(':') ? '    ' : '');
  } else if (e.key === 'Tab' && !e.shiftKey) insert = '  ';
  else return;
  e.preventDefault();
  t.setRangeText(insert, t.selectionStart, t.selectionEnd, 'end');
  t.dispatchEvent(new Event('input', {bubbles: true}));
});

document.title = file + ' - Aither Notebook';
document.getElementById('name').textContent = file;
for (const name of names) files.add(new Option(name, name, false, file === name));
box.append(...initial.map(cell));
window.addEventListener('resize', fitAll);
fitAll();
