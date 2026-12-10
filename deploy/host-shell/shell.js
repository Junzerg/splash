(() => {
  const DEFAULT_HOSTS = [
    { id: 'nuc', label: 'peng-nuc', tag: 'Linux', path: '/hosts/nuc/' },
    { id: 'mac', label: 'MacBook', tag: 'macOS', path: '/hosts/mac/' },
  ];

  const STORAGE_KEY = 'splash.shell.activeHost';
  const THEME_STORAGE_KEY = 'splash.theme';
  const THEME_CYCLE = ['dark', 'light', 'system'];
  const THEME_META = {
    dark: { icon: '☾', label: 'Dark' },
    light: { icon: '☀', label: 'Light' },
    system: { icon: '◐', label: 'System' },
  };
  const tabsEl = document.getElementById('host-tabs');
  const stageEl = document.getElementById('stage');
  const titleEl = document.getElementById('active-title');
  const themeBtn = document.getElementById('theme-toggle');
  const reloadBtn = document.getElementById('reload-host');
  const directLink = document.getElementById('open-direct');
  const themeColorMeta = document.querySelector('meta[name="theme-color"]');
  const lightMedia = typeof window.matchMedia === 'function'
    ? window.matchMedia('(prefers-color-scheme: light)')
    : null;

  const hostState = new Map();
  let hosts = DEFAULT_HOSTS;
  let activeId = DEFAULT_HOSTS[0].id;
  let themePreference = 'dark';

  function normalizeTheme(value) {
    return THEME_CYCLE.includes(value) ? value : 'dark';
  }

  function resolveTheme(pref) {
    if (pref === 'system') return lightMedia && lightMedia.matches ? 'light' : 'dark';
    return pref;
  }

  function readStoredTheme() {
    try {
      return normalizeTheme(localStorage.getItem(THEME_STORAGE_KEY));
    } catch {
      return 'dark';
    }
  }

  function syncThemeColor() {
    if (!themeColorMeta) return;
    const bg = getComputedStyle(document.documentElement).getPropertyValue('--bg').trim();
    if (bg) themeColorMeta.setAttribute('content', bg);
  }

  function renderThemeButton(pref, resolved) {
    if (!themeBtn) return;
    const meta = THEME_META[pref] || THEME_META.dark;
    const iconEl = themeBtn.querySelector('.theme-icon');
    const labelEl = themeBtn.querySelector('.theme-label');
    if (iconEl) iconEl.textContent = meta.icon;
    if (labelEl) labelEl.textContent = meta.label;
    const desc = pref === 'system' ? `Theme: System (${resolved})` : `Theme: ${meta.label}`;
    themeBtn.dataset.themePref = pref;
    themeBtn.setAttribute('aria-label', desc);
    themeBtn.title = `${desc} (click to switch)`;
  }

  function postThemeToFrame(frame, pref) {
    try {
      frame.contentWindow?.postMessage({ type: 'splash:set-theme', theme: pref }, location.origin);
    } catch {}
  }

  function broadcastTheme(pref, excludeWindow = null) {
    for (const rec of hostState.values()) {
      if (excludeWindow && rec.frame.contentWindow === excludeWindow) continue;
      postThemeToFrame(rec.frame, pref);
    }
  }

  function applyTheme(nextPref, { persist = true, broadcast = true, excludeWindow = null } = {}) {
    themePreference = normalizeTheme(nextPref);
    if (persist) {
      try { localStorage.setItem(THEME_STORAGE_KEY, themePreference); } catch {}
    }
    const resolved = resolveTheme(themePreference);
    document.documentElement.dataset.theme = resolved;
    syncThemeColor();
    renderThemeButton(themePreference, resolved);
    if (broadcast) broadcastTheme(themePreference, excludeWindow);
  }

  function parseInitialHash() {
    const raw = location.hash.replace(/^#/, '');
    if (!raw) return null;
    const slash = raw.indexOf('/');
    const id = slash === -1 ? raw : raw.slice(0, slash);
    const subHash = slash === -1 ? '' : `#/${raw.slice(slash + 1).replace(/^\/+/, '')}`;
    return { id, subHash };
  }

  function writeShellHash(hostId, subHash) {
    const cleanSub = (subHash || '').replace(/^#\/?/, '');
    const next = cleanSub ? `#${hostId}/${cleanSub}` : `#${hostId}`;
    if (location.hash !== next) {
      try { history.replaceState(null, '', next); } catch {}
    }
  }

  function updateTitle() {
    let totalAttention = 0;
    for (const s of hostState.values()) totalAttention += s.attentionCount || 0;
    const current = hosts.find((h) => h.id === activeId);
    const activeState = hostState.get(activeId);
    const hostLabel = current ? current.label : 'Splash';
    const prefix = totalAttention > 0 ? `(${totalAttention}) ` : '';
    document.title = `${prefix}${hostLabel} · Splash`;
    titleEl.textContent = activeState?.title || '';
  }

  function renderTab(host) {
    const record = hostState.get(host.id);
    if (!record) return;
    const { tab, dot, badge } = record;
    tab.classList.toggle('active', host.id === activeId);
    tab.setAttribute('aria-selected', String(host.id === activeId));
    let visual = 'connecting';
    if (record.status === 'auth') visual = 'auth';
    else if (record.status === 'offline') visual = 'offline';
    else if (record.busyCount > 0) visual = 'busy';
    else if (record.status === 'online') visual = 'online';
    dot.dataset.state = visual;
    const count = record.attentionCount || 0;
    badge.textContent = count > 99 ? '99+' : String(count);
    badge.hidden = count === 0;
  }

  function activateHost(hostId, subHashOverride) {
    const target = hosts.find((h) => h.id === hostId);
    if (!target) return;
    activeId = target.id;
    try { localStorage.setItem(STORAGE_KEY, activeId); } catch {}
    for (const h of hosts) {
      const rec = hostState.get(h.id);
      if (!rec) continue;
      const isActive = h.id === activeId;
      rec.frame.classList.toggle('active', isActive);
      if (isActive && subHashOverride) {
        rec.frame.src = `${h.path}${subHashOverride}`;
      }
      renderTab(h);
    }
    directLink.href = target.path;
    const activeSubHash = subHashOverride ?? hostState.get(activeId)?.subHash ?? '';
    writeShellHash(activeId, activeSubHash);
    updateTitle();
    try { hostState.get(activeId)?.frame.contentWindow?.focus(); } catch {}
  }

  async function loadHostsConfig() {
    try {
      const resp = await fetch('./hosts.json', { cache: 'no-store' });
      if (resp.ok) {
        const parsed = await resp.json();
        if (Array.isArray(parsed) && parsed.length > 0) return parsed;
      }
    } catch {}
    return DEFAULT_HOSTS;
  }

  async function init() {
    applyTheme(readStoredTheme(), { persist: false, broadcast: false });

    hosts = await loadHostsConfig();
    const initial = parseInitialHash();
    let startId = hosts[0].id;
    try {
      const saved = localStorage.getItem(STORAGE_KEY);
      if (saved && hosts.some((h) => h.id === saved)) startId = saved;
    } catch {}
    if (initial && hosts.some((h) => h.id === initial.id)) startId = initial.id;
    activeId = startId;

    for (const host of hosts) {
      const tab = document.createElement('button');
      tab.type = 'button';
      tab.className = 'host-tab';
      tab.dataset.hostId = host.id;
      const dot = document.createElement('span');
      dot.className = 'dot';
      dot.dataset.state = 'connecting';
      const label = document.createElement('span');
      label.textContent = host.label;
      const tag = document.createElement('span');
      tag.className = 'tag';
      tag.textContent = host.tag || '';
      const badge = document.createElement('span');
      badge.className = 'badge';
      badge.hidden = true;
      tab.append(dot, label);
      if (host.tag) tab.append(tag);
      tab.append(badge);
      tab.addEventListener('click', () => activateHost(host.id));
      tabsEl.append(tab);

      const frame = document.createElement('iframe');
      frame.className = 'host-frame';
      frame.title = `${host.label} Splash`;
      const initialSub = initial && initial.id === host.id ? initial.subHash : '';
      frame.src = `${host.path}${initialSub}`;
      frame.addEventListener('load', () => postThemeToFrame(frame, themePreference));
      stageEl.append(frame);

      hostState.set(host.id, {
        tab,
        dot,
        badge,
        frame,
        status: 'connecting',
        busyCount: 0,
        attentionCount: 0,
        subHash: initialSub,
        title: '',
      });
    }

    activateHost(activeId);

    window.addEventListener('message', (event) => {
      if (event.origin !== location.origin || !event.data || typeof event.data !== 'object') return;
      if (event.data.type === 'splash:switch-host') {
        const idx = Number(event.data.index);
        if (Number.isInteger(idx) && idx >= 0 && idx < hosts.length) activateHost(hosts[idx].id);
        return;
      }
      if (event.data.type === 'splash:theme-changed') {
        if (THEME_CYCLE.includes(event.data.theme)) {
          applyTheme(event.data.theme, { persist: true, broadcast: true, excludeWindow: event.source });
        }
        return;
      }
      if (event.data.type === 'splash:host-state') {
        const matched = hosts.find((h) => {
          const norm = h.path.replace(/\/+$/, '');
          return norm === (event.data.basePath || '').replace(/\/+$/, '')
            || hostState.get(h.id)?.frame.contentWindow === event.source;
        });
        if (!matched) return;
        const rec = hostState.get(matched.id);
        rec.status = event.data.status || 'online';
        rec.busyCount = Number(event.data.busyCount) || 0;
        rec.attentionCount = Number(event.data.attentionCount) || 0;
        rec.subHash = typeof event.data.hash === 'string' ? event.data.hash : rec.subHash;
        rec.title = typeof event.data.title === 'string' ? event.data.title : '';
        renderTab(matched);
        if (matched.id === activeId) {
          writeShellHash(matched.id, rec.subHash);
          updateTitle();
        } else {
          updateTitle();
        }
      }
    });

    window.addEventListener('keydown', (event) => {
      if (!event.altKey || event.metaKey || event.ctrlKey || event.shiftKey) return;
      const match = event.code.match(/^Digit([1-9])$/);
      if (!match) return;
      const idx = Number(match[1]) - 1;
      if (idx >= 0 && idx < hosts.length) {
        event.preventDefault();
        activateHost(hosts[idx].id);
      }
    });

    window.addEventListener('hashchange', () => {
      const parsed = parseInitialHash();
      if (parsed && hosts.some((h) => h.id === parsed.id)) {
        activateHost(parsed.id, parsed.subHash || undefined);
      }
    });

    reloadBtn.addEventListener('click', () => {
      const rec = hostState.get(activeId);
      if (rec) rec.frame.src = rec.frame.src;
    });

    if (themeBtn) {
      themeBtn.addEventListener('click', () => {
        const idx = THEME_CYCLE.indexOf(themePreference);
        const next = THEME_CYCLE[(idx + 1) % THEME_CYCLE.length];
        applyTheme(next);
      });
    }

    if (lightMedia) {
      lightMedia.addEventListener('change', () => {
        if (themePreference === 'system') applyTheme('system', { persist: false, broadcast: true });
      });
    }

    window.addEventListener('storage', (event) => {
      if (event.key !== THEME_STORAGE_KEY) return;
      applyTheme(event.newValue, { persist: false, broadcast: true });
    });
  }

  void init();
})();
