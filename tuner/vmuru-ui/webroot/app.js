/* Vmuru Tuner WebUI — KernelSU module bridge + controls.
 * Runs inside the KernelSU/SukiSU manager WebView (global `ksu` object).
 */
(function () {
  'use strict';

  const $ = (s, r) => (r || document).querySelector(s);
  const hasKsu = typeof window.ksu !== 'undefined' && window.ksu && typeof window.ksu.exec === 'function';

  /* ---------------- KernelSU exec bridge ---------------- */
  let cbN = 0;
  function exec(cmd) {
    return new Promise((resolve, reject) => {
      if (!hasKsu) { reject(new Error('ksu API unavailable')); return; }
      const name = '__ksu_' + Date.now() + '_' + (cbN++);
      window[name] = (errno, stdout, stderr) => {
        try { delete window[name]; } catch (e) {}
        resolve({ errno: Number(errno) || 0, stdout: stdout || '', stderr: stderr || '' });
      };
      try { window.ksu.exec(cmd, '{}', name); }
      catch (e) { try { delete window[name]; } catch (_) {} reject(e); }
    });
  }
  const q = s => "'" + String(s).replace(/'/g, "'\\''") + "'";
  async function cat(p) { return (await exec('cat ' + q(p) + ' 2>/dev/null')).stdout.trim(); }
  async function writePath(p, v) { return exec('echo ' + q(v) + ' > ' + q(p) + ' 2>/dev/null'); }

  /* ---------------- Paths ---------------- */
  const CL = p => '/sys/devices/system/cpu/cpufreq/policy' + p;
  const MALI = '/sys/devices/platform/11500000.mali';
  const GPU = '/sys/kernel/gpu';
  const MIF = '/sys/class/devfreq/17000010.devfreq_mif';
  const INT = '/sys/class/devfreq/17000020.devfreq_int';
  const BOOST = '/sys/class/input_booster';
  const MODDIR = '/data/adb/modules/vmuru-ui';

  const KNOBS = [
    { id: 'gov0', path: CL(0) + '/scaling_governor' },
    { id: 'min0', path: CL(0) + '/scaling_min_freq' },
    { id: 'max0', path: CL(0) + '/scaling_max_freq' },
    { id: 'sup0', path: CL(0) + '/schedutil/up_rate_limit_us' },
    { id: 'sdn0', path: CL(0) + '/schedutil/down_rate_limit_us' },
    { id: 'gov4', path: CL(4) + '/scaling_governor' },
    { id: 'min4', path: CL(4) + '/scaling_min_freq' },
    { id: 'max4', path: CL(4) + '/scaling_max_freq' },
    { id: 'sup4', path: CL(4) + '/schedutil/up_rate_limit_us' },
    { id: 'sdn4', path: CL(4) + '/schedutil/down_rate_limit_us' },
    { id: 'ggov', path: GPU + '/gpu_governor' },
    { id: 'ghs', path: MALI + '/highspeed_clock' },
    { id: 'ghsl', path: MALI + '/highspeed_load' },
    { id: 'ghsd', path: MALI + '/highspeed_delay' },
    { id: 'gpoll', path: MALI + '/polling_speed' },
    { id: 'gpoff', path: GPU + '/gpu_poweroff_delay' },
    { id: 'gmin', path: GPU + '/gpu_min_clock' },
    { id: 'gmax', path: GPU + '/gpu_max_clock' },
    { id: 'mifmin', path: MIF + '/min_freq' },
    { id: 'mifmax', path: MIF + '/max_freq' },
    { id: 'intmin', path: INT + '/min_freq' },
    { id: 'intmax', path: INT + '/max_freq' },
    { id: 'iosched', path: '/sys/block/mmcblk0/queue/scheduler', sched: true },
    { id: 'ra', path: '/sys/block/mmcblk0/queue/read_ahead_kb' },
    { id: 'nrq', path: '/sys/block/mmcblk0/queue/nr_requests' },
    { id: 'swappiness', path: '/proc/sys/vm/swappiness' },
    { id: 'ib-en', path: BOOST + '/enable_event' },
    { id: 'ib-head', path: BOOST + '/touch/head' },
    { id: 'ib-tail', path: BOOST + '/touch/tail' },
  ];

  const DEFAULTS = {
    sup0: '500', sdn0: '6000', sup4: '500', sdn4: '6000',
    ghs: '754000', ghsl: '68', ghsd: '0', gpoll: '16', gpoff: '100',
  };

  /* ---------------- Helpers ---------------- */
  function fillSelect(sel, values, current) {
    if (!sel) return;
    sel.innerHTML = '';
    const seen = new Set();
    (values || []).forEach(v => {
      v = String(v).trim();
      if (!v || seen.has(v)) return;
      seen.add(v);
      const o = document.createElement('option');
      o.value = v; o.textContent = v;
      sel.appendChild(o);
    });
    if (current != null && !seen.has(String(current).trim())) {
      const o = document.createElement('option'); o.value = current; o.textContent = current; sel.appendChild(o);
    }
    if (current != null) sel.value = String(current).trim();
  }
  function mhz(v) { v = parseInt(v, 10); return isNaN(v) ? '–' : (v / 1000).toFixed(v % 1000 ? 1 : 0); }
  function setText(id, t) { const e = $(id); if (e) e.textContent = t; }

  function log(msg, cls) {
    const c = $('#console'); if (!c) return;
    const line = document.createElement('div');
    if (cls) line.className = cls;
    line.textContent = '· ' + msg;
    c.appendChild(line); c.scrollTop = c.scrollHeight;
  }
  let toastT;
  function toast(msg) {
    const t = $('#toast'); if (!t) return;
    t.textContent = msg; t.classList.add('show');
    clearTimeout(toastT); toastT = setTimeout(() => t.classList.remove('show'), 2200);
    if (hasKsu && window.ksu.toast) { try { window.ksu.toast(msg); } catch (e) {} }
  }

  /* ---------------- Load ---------------- */
  async function load() {
    // Kernel version chip
    setText('#kernel-ver', (await cat('/proc/sys/kernel/osrelease')) || 'vmuru');

    // CPU selects
    for (const p of [0, 4]) {
      const govs = (await cat(CL(p) + '/scaling_available_governors')).split(/\s+/).filter(Boolean);
      const freqs = (await cat(CL(p) + '/scaling_available_frequencies')).split(/\s+/).filter(Boolean);
      const curGov = await cat(CL(p) + '/scaling_governor');
      fillSelect($('#gov' + p), govs, curGov);
      fillSelect($('#min' + p), freqs, await cat(CL(p) + '/scaling_min_freq'));
      fillSelect($('#max' + p), freqs, await cat(CL(p) + '/scaling_max_freq'));
      setText('#cur-gov' + p, curGov || '–');
    }

    // GPU
    const gfreqs = (await cat(GPU + '/gpu_freq_table')).split(/\s+/).filter(v => v && v !== '0');
    const ggovs = (await cat(GPU + '/gpu_available_governor')).split(/[\s,]+/).map(s => s.trim()).filter(s => s && !/^\[|\]|Current/i.test(s));
    const curGgov = await cat(GPU + '/gpu_governor');
    fillSelect($('#ggov'), ggovs.length ? ggovs : ['Interactive'], curGgov);
    setText('#cur-ggov', curGgov || '–');
    fillSelect($('#ghs'), gfreqs, await cat(MALI + '/highspeed_clock'));
    fillSelect($('#gmin'), ['0'].concat(gfreqs), await cat(GPU + '/gpu_min_clock'));
    fillSelect($('#gmax'), ['0'].concat(gfreqs), await cat(GPU + '/gpu_max_clock'));

    // Bus
    fillSelect($('#mifmin'), (await cat(MIF + '/available_frequencies')).split(/\s+/).filter(Boolean), await cat(MIF + '/min_freq'));
    fillSelect($('#mifmax'), (await cat(MIF + '/available_frequencies')).split(/\s+/).filter(Boolean), await cat(MIF + '/max_freq'));
    fillSelect($('#intmin'), (await cat(INT + '/available_frequencies')).split(/\s+/).filter(Boolean), await cat(INT + '/min_freq'));
    fillSelect($('#intmax'), (await cat(INT + '/available_frequencies')).split(/\s+/).filter(Boolean), await cat(INT + '/max_freq'));

    // I/O scheduler
    const schedRaw = await cat('/sys/block/mmcblk0/queue/scheduler');
    const schedCur = ((schedRaw.match(/\[([^\]]+)\]/) || [])[1] || '').trim();
    const schedList = schedRaw.replace(/\[|\]/g, '').split(/\s+/).filter(Boolean);
    fillSelect($('#iosched'), schedList, schedCur);

    // Scalar knobs
    for (const k of KNOBS) {
      if (['gov0', 'min0', 'max0', 'gov4', 'min4', 'max4', 'ggov', 'ghs', 'gmin', 'gmax', 'mifmin', 'mifmax', 'intmin', 'intmax', 'iosched'].includes(k.id)) continue;
      const el = $('#' + k.id); if (!el) continue;
      let v = await cat(k.path);
      if (k.id === 'ib-en') { el.checked = v === '1'; continue; }
      el.value = v;
      if (k.id === 'ghsl') { $('#ghsl-v') && setText('#ghsl-v', v); }
    }

    await refreshThermal();
    await refreshStats();
  }

  /* ---------------- Apply ---------------- */
  async function applyAll(silent) {
    const bar = $('#bar'); bar && bar.classList.add('disabled');
    let ok = 0, fail = 0;
    const write = async (path, val) => {
      if (val === undefined || val === null || val === '') return;
      const r = await writePath(path, val);
      if (r.errno === 0) ok++; else { fail++; log('write ' + path + ' = ' + val + ' → errno ' + r.errno, 'bad'); }
    };
    for (const p of [0, 4]) {
      await write(KNOB('gov' + p), val('#gov' + p));
      await write(KNOB('min' + p), val('#min' + p));
      await write(KNOB('max' + p), val('#max' + p));
      await write(KNOB('sup' + p), val('#sup' + p));
      await write(KNOB('sdn' + p), val('#sdn' + p));
    }
    await write(GPU + '/gpu_governor', val('#ggov'));
    for (const k of ['ghs', 'ghsl', 'ghsd', 'gpoll', 'gpoff', 'gmin', 'gmax', 'mifmin', 'mifmax', 'intmin', 'intmax', 'ra', 'nrq', 'swappiness', 'ib-head', 'ib-tail']) {
      await write(KNOB(k), val('#' + k));
    }
    await write('/sys/block/mmcblk0/queue/scheduler', val('#iosched'));
    await write(BOOST + '/enable_event', $('#ib-en') && $('#ib-en').checked ? '1' : '0');

    log('applied ' + ok + ' value(s)' + (fail ? ', ' + fail + ' failed' : ''), fail ? 'bad' : 'ok');
    if (!silent) toast('Applied ' + ok + (fail ? ' · ' + fail + ' failed' : ''));
    bar && bar.classList.remove('disabled');
  }
  const KNOB = id => { const k = KNOBS.find(x => x.id === id); return k ? k.path : null; };
  const val = sel => { const e = $(sel); return e ? e.value : null; };

  /* ---------------- Save (persist for service.sh) ---------------- */
  async function save() {
    const lines = ['#!/system/bin/sh', '# Vmuru Tuner saved profile — sourced by service.sh', 'setv() { [ -e "$1" ] && echo "$2" > "$1" 2>/dev/null; }', ''];
    const put = (path, v) => { if (path && v !== undefined && v !== null && v !== '') lines.push('setv ' + q(path) + ' ' + q(v)); };
    for (const p of [0, 4]) {
      put(KNOB('gov' + p), val('#gov' + p)); put(KNOB('min' + p), val('#min' + p)); put(KNOB('max' + p), val('#max' + p));
      put(KNOB('sup' + p), val('#sup' + p)); put(KNOB('sdn' + p), val('#sdn' + p));
    }
    put(GPU + '/gpu_governor', val('#ggov'));
    for (const k of ['ghs', 'ghsl', 'ghsd', 'gpoll', 'gpoff', 'gmin', 'gmax', 'mifmin', 'mifmax', 'intmin', 'intmax', 'ra', 'nrq', 'swappiness', 'ib-head', 'ib-tail']) put(KNOB(k), val('#' + k));
    put('/sys/block/mmcblk0/queue/scheduler', val('#iosched'));
    put(BOOST + '/enable_event', $('#ib-en') && $('#ib-en').checked ? '1' : '0');

    const script = lines.join('\n') + '\n';
    await exec('mkdir -p ' + q(MODDIR));
    const b64 = btoa(unescape(encodeURIComponent(script)));
    const r = await exec('echo ' + q(b64) + ' | base64 -d > ' + q(MODDIR + '/config.sh'));
    if (r.errno === 0) { log('saved profile → ' + MODDIR + '/config.sh', 'ok'); toast('Profile saved'); }
    else { log('save failed: ' + r.stderr, 'bad'); toast('Save failed'); }
  }

  /* ---------------- Presets ---------------- */
  const PRESETS = {
    eco: { sup: '1000', sdn: '4000', ghs: '598000', ghsl: '60', gpoll: '16', gpoff: '50' },
    balanced: { sup: '500', sdn: '6000', ghs: '754000', ghsl: '68', gpoll: '16', gpoff: '100' },
    performance: { sup: '500', sdn: '8000', ghs: '1001000', ghsl: '55', gpoll: '16', gpoff: '200' },
    gaming: { sup: '300', sdn: '16000', ghs: '1001000', ghsl: '50', gpoll: '16', gpoff: '400' },
  };
  async function applyPreset(name) {
    const p = PRESETS[name]; if (!p) return;
    ['0', '4'].forEach(c => {
      $('#sup' + c).value = p.sup; $('#sdn' + c).value = p.sdn;
    });
    $('#ghs').value = p.ghs; $('#ghsl').value = p.ghsl; setText('#ghsl-v', p.ghsl);
    $('#gpoll').value = p.gpoll; $('#gpoff').value = p.gpoff;
    document.querySelectorAll('#presets button').forEach(b => b.classList.toggle('on', b.dataset.preset === name));
    await applyAll(true);
    toast(name.charAt(0).toUpperCase() + name.slice(1) + ' profile applied');
  }

  function resetDefaults() {
    for (const [k, v] of Object.entries(DEFAULTS)) { const el = $('#' + k); if (el) el.value = v; }
    setText('#ghsl-v', DEFAULTS.ghsl);
    document.querySelectorAll('#presets button').forEach(b => b.classList.remove('on'));
    toast('Reverted to defaults (press Apply)');
  }

  /* ---------------- Live stats ---------------- */
  const ZONES = { l0: 'LITTLE0', l1: 'LITTLE1', g3d: 'G3D', batt: 'battery' };
  async function zoneTemp(name) {
    const r = await exec("for z in /sys/class/thermal/thermal_zone*; do [ \"$(cat $z/type 2>/dev/null)\" = " + q(name) + " ] && cat $z/temp; done");
    const v = parseInt(r.stdout.trim(), 10);
    return isNaN(v) ? null : Math.round(v / 100) / 10;
  }
  function paintTemp(key, t) {
    setText('#v-' + key, t == null ? '–' : t.toFixed(1));
    const m = $('#m-' + key); if (m) m.style.width = Math.max(0, Math.min(100, ((t - 25) / 50) * 100)) + '%';
    const tile = $('#tile-' + key); if (tile) tile.className = 'tile ' + (t >= 62 ? 'temp-hot' : t >= 48 ? 'temp-warm' : 'temp-cool');
  }
  async function refreshStats() {
    paintTemp('l0', await zoneTemp('LITTLE0'));
    paintTemp('l1', await zoneTemp('LITTLE1'));
    paintTemp('g3d', await zoneTemp('G3D'));
    paintTemp('batt', await zoneTemp('battery'));
    setText('#v-cpu0', mhz(await cat(CL(0) + '/scaling_cur_freq')));
    setText('#v-cpu4', mhz(await cat(CL(4) + '/scaling_cur_freq')));
    setText('#v-gpu', mhz(await cat(GPU + '/gpu_clock')));
    setText('#v-mif', mhz(await cat(MIF + '/cur_freq')));
    const c = $('#refresh-chip'); if (c) c.lastChild.textContent = new Date().toLocaleTimeString();
  }
  async function refreshThermal() {
    const r = await exec("for z in /sys/class/thermal/thermal_zone*; do echo \"$(cat $z/type 2>/dev/null)=$(cat $z/temp 2>/dev/null)\"; done");
    const host = $('#thermal-list'); if (!host) return;
    host.innerHTML = '';
    r.stdout.trim().split('\n').filter(Boolean).forEach(line => {
      const [t, v] = line.split('=');
      const c = parseInt(v, 10); const deg = isNaN(c) ? '–' : (c / 1000).toFixed(1);
      const d = document.createElement('div'); d.className = 'row';
      d.innerHTML = '<div class="label"><b>' + (t || '?') + '</b></div><span class="chip">' + deg + ' °C</span>';
      host.appendChild(d);
    });
  }

  /* ---------------- Raw access ---------------- */
  async function rawRead() { const p = $('#raw-path').value.trim(); if (!p) return; log(p + ' = ' + (await cat(p) || '(empty)')); toast('Read ' + p); }
  async function rawWrite() { const p = $('#raw-path').value.trim(), v = $('#raw-val').value; if (!p) return; const r = await writePath(p, v); log((r.errno === 0 ? 'wrote ' : 'write failed ') + p + ' = ' + v, r.errno === 0 ? 'ok' : 'bad'); }

  /* ---------------- Bind ---------------- */
  function bind() {
    $('#btn-apply') && $('#btn-apply').addEventListener('click', () => applyAll(false));
    $('#btn-reload') && $('#btn-reload').addEventListener('click', () => { toast('Reloading…'); load().then(() => toast('Reloaded')); });
    $('#btn-reset') && $('#btn-reset').addEventListener('click', resetDefaults);
    $('#ghsl') && $('#ghsl').addEventListener('input', e => setText('#ghsl-v', e.target.value));
    $$('#presets button').forEach(b => b.addEventListener('click', () => applyPreset(b.dataset.preset)));
    $('#raw-read') && $('#raw-read').addEventListener('click', rawRead);
    $('#raw-write') && $('#raw-write').addEventListener('click', rawWrite);
    // double tap header saves
    let lastTap = 0;
    document.querySelector('.appbar') && document.querySelector('.appbar').addEventListener('click', e => {
      const now = Date.now(); if (now - lastTap < 350) save(); lastTap = now;
    });
  }

  /* ---------------- Boot ---------------- */
  function boot() {
    if (!hasKsu) { $('#loading').classList.add('hidden'); $('#nosu').classList.remove('hidden'); return; }
    $('#loading').classList.add('hidden');
    $('#app').classList.remove('hidden');
    $('#bar').classList.remove('hidden');
    bind();
    load().then(() => { log('connected · kernel ' + ($('#kernel-ver').textContent || ''), 'ok'); toast('Vmuru Tuner ready'); })
      .catch(e => { log('load error: ' + e, 'bad'); });
    setInterval(() => { refreshStats().catch(() => {}); }, 2000);
    setInterval(() => { refreshThermal().catch(() => {}); }, 6000);
  }
  document.addEventListener('DOMContentLoaded', boot);
})();
