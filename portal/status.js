'use strict';

function classify(sample, interval, now) {
  const age = now - Date.parse(sample?.timestamp);
  if (!Number.isFinite(age)) return 'Missing';
  if (age < -60000 || age > parseInt(interval, 10) * 120000 + 15000) return 'Stale';
  return sample.success === true ? 'Healthy' : 'Failed';
}

function dashboard() {
  const $ = id => document.getElementById(id);
  const tone = state => state === 'Healthy' ? 'up' : state === 'Failed' ? 'down' : 'warn';
  const stamp = r => new Date(r.timestamp).toLocaleString();
  const latency = r => Number.isFinite(r.duration) ? Math.round(r.duration / 1e6) + ' ms' : '—';
  const key = e => JSON.stringify([e.group, e.name]);
  const groups = new Map();
  let config, busy = false, onlyIssues = false, timer;

  function createCheck(check) {
    if (!groups.has(check.group)) {
      const card = document.createElement('details');
      card.className = 'machine';
      card.open = true;
      card.innerHTML = '<summary><span></span><small></small></summary>';
      card.querySelector('span').textContent = check.group;
      groups.set(check.group, {card, rows: []});
      $('machines').append(card);
    }
    const group = groups.get(check.group);
    const row = document.createElement('details');
    row.className = 'row';
    row.innerHTML = '<summary><span class="dot"></span><span class="name"><span></span><em></em></span>' +
      '<span class="history" aria-hidden="true"></span></summary>' +
      '<div class="detail"><p></p><input type="range" min="0" aria-label="Inspect check history"><output></output></div>';
    row.querySelector('.name span').textContent = check.name.replace(/ \(.+\)$/, ' · direct');
    const slider = row.querySelector('input');
    const item = {check, row, slider, samples: []};
    slider.oninput = () => {
      const r = item.samples[slider.value];
      if (!r) return;
      item.selected = r.timestamp;
      const failures = (r.conditionResults || []).filter(c => !c.success).map(c => c.condition);
      const message = [stamp(r), r.success ? 'Passed' : 'Failed', latency(r),
        r.status && 'HTTP ' + r.status, ...(r.errors || []), ...failures].filter(Boolean).join(' · ');
      row.querySelector('output').textContent = message;
      slider.setAttribute('aria-valuetext', message);
    };
    group.rows.push(item);
    group.card.append(row);
  }

  function update(item, now) {
    const {check, row, samples, slider} = item;
    const last = samples.at(-1);
    const state = classify(last, check.interval, now);
    if (state !== 'Healthy' && item.state !== state) {
      row.open = true;
      row.parentElement.open = true;
    }
    item.state = state;
    row.querySelector('.dot').className = 'dot ' + tone(state);
    const label = row.querySelector('em');
    label.className = tone(state);
    label.textContent = state + ' · ' + check.interval + (last ? ' · ' + latency(last) : '');
    row.querySelector('.history').replaceChildren(...samples.map(r => {
      const tick = document.createElement('i');
      tick.className = r.success ? 'up' : 'down';
      tick.title = stamp(r) + ' · ' + (r.success ? 'Passed' : 'Failed') + ' · ' + latency(r);
      return tick;
    }));
    row.querySelector('p').textContent = [check.name, last?.hostname, 'Every ' + check.interval,
      last ? 'Last checked ' + stamp(last) : 'No result received'].filter(Boolean).join(' · ');
    slider.hidden = samples.length < 2;
    slider.max = Math.max(0, samples.length - 1);
    const selected = samples.findIndex(r => r.timestamp === item.selected);
    slider.value = selected >= 0 && row.open ? selected : slider.max;
    row.querySelector('output').textContent = '';
    slider.oninput();
    if (+slider.value === samples.length - 1) item.selected = null;
  }

  function filter() {
    const q = $('search').value.trim().toLowerCase();
    let count = 0;
    for (const {rows, card} of groups.values()) {
      for (const {row, check, state} of rows) {
        row.hidden = (onlyIssues && state === 'Healthy') || !key(check).toLowerCase().includes(q);
        if (!row.hidden) count++;
      }
      card.hidden = rows.every(item => item.row.hidden);
      if (onlyIssues || q) card.open = true;
    }
    $('empty').hidden = count > 0 || !groups.size;
    $('empty').textContent = q ? 'No matching checks.' : 'No checks need attention.';
  }

  function render(data) {
    const now = Date.now();
    const focus = document.activeElement;
    let healthy = 0, failed = 0, total = 0;
    for (const {rows, card} of groups.values()) {
      for (const item of rows) {
        if (data) item.samples = data.get(key(item.check)) || [];
        update(item, now);
      }
      const rank = item => ({Failed: 0, Missing: 1, Stale: 1, Healthy: 2})[item.state];
      const ordered = [...rows].sort((a,b) => rank(a) - rank(b));
      ordered.forEach(({row}, i) => {
        if (card.children[i+1] !== row) card.insertBefore(row, card.children[i+1]);
      });
      const up = rows.filter(item => item.state === 'Healthy').length;
      const badge = card.querySelector('small');
      badge.textContent = up + '/' + rows.length + ' healthy';
      badge.className = tone(ordered[0].state);
      total += rows.length;
      healthy += up;
      failed += rows.filter(item => item.state === 'Failed').length;
    }
    const health = $('health');
    health.hidden = false;
    health.className = !data ? 'warn' : failed ? 'down' : healthy === total ? 'up' : 'warn';
    health.textContent = !data ? 'Refresh failed' : healthy === total ? '✓ All ' + total + ' checks healthy'
      : (total - healthy) + ' need attention · ' + healthy + '/' + total + ' healthy';
    filter();
    if (focus && focus !== document.activeElement) focus.focus({preventScroll:true});
  }

  async function read(path) {
    const response = await fetch(path, {cache:'no-store', signal:AbortSignal.timeout(8000)});
    if (!response.ok) throw new Error(response.status);
    return response.json();
  }

  async function refresh() {
    if (busy || document.hidden) return;
    busy = true;
    clearTimeout(timer);
    $('refresh').setAttribute('aria-busy', 'true');
    try {
      if (!config) {
        config = await read('/checks.json');
        const host = location.hostname.endsWith('.local') ? config.local + '.local' : config.portal + '.' + config.domain;
        document.querySelectorAll('.fleet-mark, .fleet-tabs a:first-child').forEach(a => a.href = 'http://' + host + '/');
        config.checks.forEach(createCheck);
      }
      const list = await read('/api/v1/endpoints/statuses?page=1&pageSize=30');
      const data = new Map(list.map(e => [key(e), (e.results || []).slice(-30)]));
      render(data);
      $('updated').textContent = groups.size + ' machines · Updated ' + new Date().toLocaleTimeString();
      $('error').hidden = true;
    } catch {
      $('error').hidden = false;
      if (!$('health').textContent) $('updated').textContent = 'Waiting for data';
      render(null);
    } finally {
      busy = false;
      $('refresh').removeAttribute('aria-busy');
      if (!document.hidden) timer = setTimeout(refresh, 60000);
    }
  }

  $('filter').onclick = () => {
    onlyIssues = !onlyIssues;
    $('filter').setAttribute('aria-pressed', onlyIssues);
    filter();
  };
  $('find').onclick = () => {
    const search = $('search');
    search.hidden = !search.hidden;
    $('find').setAttribute('aria-expanded', !search.hidden);
    search.value = '';
    if (!search.hidden) search.focus();
    filter();
  };
  $('search').oninput = filter;
  $('refresh').onclick = refresh;
  document.addEventListener('visibilitychange', () => document.hidden ? clearTimeout(timer) : refresh());
  refresh();
}

if (typeof document !== 'undefined') dashboard();
else module.exports = {classify};
