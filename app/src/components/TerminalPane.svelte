<script lang="ts" module>
  import { Terminal } from "@xterm/xterm";
  import { FitAddon } from "@xterm/addon-fit";
  import "@xterm/xterm/css/xterm.css";
  import { api, type TermEvent } from "../bindings";

  // `input` holds keys typed while a write is in flight: writes go one at a
  // time so the shell gets them in order (each is its own request).
  type Instance = { term: Terminal; fit: FitAddon; el: HTMLDivElement; lastSeq: number; exited: boolean; restarting: boolean; ready: boolean; input: string; writing: boolean };
  // One xterm per session, kept alive while you switch around.
  const instances = new Map<string, Instance>();
  const pending = new Map<string, TermEvent[]>();
  // Async terminal commands can resolve after a session was removed, or after
  // a new terminal for the same id replaced the old one. The map identity is
  // the instance lifetime token; never touch xterm after it stops matching.
  const isCurrent = (id: string, inst: Instance) => instances.get(id) === inst;

  async function sendInput(id: string, inst: Instance) {
    if (!isCurrent(id, inst) || inst.writing) return;
    inst.writing = true;
    while (isCurrent(id, inst) && inst.input) {
      const data = inst.input;
      inst.input = "";
      await api.term_write(id, data).catch(() => {});
    }
    inst.writing = false;
  }

  const decode = (b64: string) => Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));

  /** Shell output for whichever terminal it belongs to (lib/live subscribes this). */
  export function writeTerm(ev: TermEvent | undefined) {
    if (!ev) return;
    const inst = instances.get(ev.session);
    if (!inst) return;
    if (!inst.ready) {
      const queue = pending.get(ev.session) ?? [];
      queue.push(ev);
      if (queue.length > 1024) queue.shift();
      pending.set(ev.session, queue);
      return;
    }
    if (ev.seq <= inst.lastSeq) return;
    inst.lastSeq = ev.seq;
    if (ev.data) inst.term.write(decode(ev.data));
    if (ev.exited) {
      inst.exited = true;
      inst.term.write("\r\n\x1b[2m[shell exited · press any key for a new one]\x1b[0m\r\n");
    }
  }

  // xterm needs real colour strings: read the terminal tokens from app.css.
  function themeFromCss() {
    const css = getComputedStyle(document.documentElement);
    const v = (name: string) => css.getPropertyValue(`--${name}`).trim();
    const ansi = ["black", "red", "green", "yellow", "blue", "magenta", "cyan", "white"];
    const cap = (s: string) => s[0].toUpperCase() + s.slice(1);
    return {
      background: v("term-bg"),
      foreground: v("term-fg"),
      cursor: v("term-cursor"),
      cursorAccent: v("term-bg"),
      selectionBackground: v("term-selection"),
      ...Object.fromEntries(ansi.map((c) => [c, v(`ansi-${c}`)])),
      ...Object.fromEntries(ansi.map((c) => [`bright${cap(c)}`, v(`ansi-bright-${c}`)])),
    };
  }

  /** Re-apply CSS terminal tokens to every live xterm instance after a theme switch. */
  export function refreshTerminalThemes() {
    const theme = themeFromCss();
    for (const inst of instances.values()) {
      inst.term.options.theme = theme;
    }
  }

  function terminalFontSize() {
    const scale = Number(getComputedStyle(document.documentElement).getPropertyValue("--text-scale")) || 1;
    return 12.5 * scale;
  }

  export function refreshTerminalFontSizes() {
    const fontSize = terminalFontSize();
    for (const inst of instances.values()) {
      inst.term.options.fontSize = fontSize;
      if (inst.el.isConnected) inst.fit.fit();
    }
  }

  async function attach(id: string, inst: Instance): Promise<boolean> {
    if (!isCurrent(id, inst)) return false;
    inst.fit.fit();
    const a = await api.term_open(id, inst.term.cols, inst.term.rows);
    if (!isCurrent(id, inst)) return false;
    if (a.scrollback) inst.term.write(decode(a.scrollback));
    inst.lastSeq = a.seq;
    inst.exited = false;
    inst.ready = true;
    drain(id);
    void sendInput(id, inst);
    return true;
  }

  function drain(id: string) {
    const queue = pending.get(id) ?? [];
    pending.delete(id);
    queue.forEach(writeTerm);
  }

  export async function reconnectTerminals(ids: Set<string>) {
    await Promise.all([...instances].filter(([id, inst]) => ids.has(id) && inst.term.element && !inst.exited).map(async ([id, inst]) => {
      if (!isCurrent(id, inst)) return;
      inst.ready = false;
      const snapshot = await api.term_open(id, inst.term.cols, inst.term.rows);
      if (!isCurrent(id, inst)) return;
      inst.term.reset();
      if (snapshot.scrollback) inst.term.write(decode(snapshot.scrollback));
      inst.lastSeq = snapshot.seq;
      inst.ready = true;
      drain(id);
      void sendInput(id, inst);
    }));
  }

  function create(id: string): Instance {
    const el = document.createElement("div");
    el.className = "xterm-host";
    const term = new Terminal({
      fontFamily: '"JetBrains Mono Variable", "JetBrains Mono", ui-monospace, Menlo, monospace',
      fontSize: terminalFontSize(),
      lineHeight: 1.25,
      cursorBlink: true,
      allowProposedApi: false,
      scrollback: 5000,
      theme: themeFromCss(),
      macOptionIsMeta: appleClient,
    });
    const fit = new FitAddon();
    term.loadAddon(fit);
    const inst: Instance = { term, fit, el, lastSeq: 0, exited: false, restarting: false, ready: false, input: "", writing: false };
    term.onData((data) => {
      if (!isCurrent(id, inst)) return;
      if (inst.exited) {
        // Keep the key that woke the terminal up. Users naturally type a
        // whole command after `exit`; dropping the first chunk made them type
        // it all again after the fresh shell appeared.
        inst.input += data;
        if (inst.restarting) return;
        inst.restarting = true;
        inst.ready = false;
        term.reset();
        void attach(id, inst).then((attached) => {
          if (!attached || !isCurrent(id, inst)) return;
          inst.restarting = false;
        }).catch(() => {
          if (!isCurrent(id, inst)) return;
          inst.restarting = false;
          term.write("\r\n\x1b[31m[shell could not start · press any key to retry]\x1b[0m\r\n");
        });
        return;
      }
      inst.input += data;
      // The user can start typing before the shell has opened.
      if (inst.ready) void sendInput(id, inst);
    });
    term.onResize(({ cols, rows }) => {
      if (isCurrent(id, inst) && inst.ready) api.term_resize(id, cols, rows).catch(() => {});
    });
    instances.set(id, inst);
    return inst;
  }

  /** Release a terminal whose session left the client. Switching sessions
   * deliberately keeps its terminal alive; removing a session must not. */
  export function dropTerminal(id: string) {
    const inst = instances.get(id);
    if (!inst) return;
    instances.delete(id);
    pending.delete(id);
    inst.term.dispose();
    inst.el.remove();
  }
</script>

<script lang="ts">
  import { appleClient } from "../lib/platform";
  import { onDestroy } from "svelte";

  let { session }: { session: string } = $props();
  let host: HTMLDivElement | undefined = $state();
  let current: Instance | null = null;

  $effect(() => {
    const id = session;
    if (!host) return;
    const box = host;
    let inst = instances.get(id);
    const fresh = !inst;
    if (!inst) inst = create(id);
    // Session events can replace the view while the same shell is mounted.
    // Reparenting its DOM node would blur the active terminal input.
    if (current === inst && inst.el.parentElement === box) return;
    current?.el.remove();
    box.appendChild(inst.el);
    current = inst;
    const i = inst;
    if (fresh) i.term.open(i.el);
    document.fonts.ready.then(() => {
      if (!isCurrent(id, i)) return;
      if (fresh) void attach(id, i).catch(() => {});
      else if (i.el.isConnected) i.fit.fit();
    });
  });

  // Refit when the pane is resized.
  $effect(() => {
    if (!host) return;
    const ro = new ResizeObserver(() => {
      if (current?.ready || current?.term.element) current.fit.fit();
    });
    ro.observe(host);
    return () => ro.disconnect();
  });

  onDestroy(() => current?.el.remove());
</script>

<div class="pane" bind:this={host}></div>

<style>
  .pane { position: absolute; inset: 0; padding: 6px 0 0 12px; background: var(--term-bg); }
  .pane :global(.xterm-host) { width: 100%; height: 100%; }
  .pane :global(.xterm) { height: 100%; }
  .pane :global(.xterm-viewport) { background: transparent !important; }
</style>
