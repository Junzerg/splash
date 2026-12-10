<script lang="ts">
  import RevealButton from "../ui/RevealButton.svelte";
  import AgentIcon from "../AgentIcon.svelte";
  import SegmentedControl from "../ui/SegmentedControl.svelte";
  import Switch from "../ui/Switch.svelte";
  import ChoiceGroup from "../ui/ChoiceGroup.svelte";
  import PageHeader from "./PageHeader.svelte";
  import SettingsGroup from "./SettingsGroup.svelte";
  import SettingsRow from "./SettingsRow.svelte";
  import { home } from "../../lib/paths";
  import { app } from "../../lib/sessions.svelte";
  import { prefs, setPref } from "../../lib/prefs.svelte";
  import { theme, setTheme } from "../../lib/theme.svelte";
  import { serverMode } from "../../lib/server.svelte";
  import { DEFAULT_FONT_SIZE, MIN_FONT_SIZE, MAX_FONT_SIZE, FONT_SIZE_STEP, fontSize, setFontSize } from "../../lib/font-size.svelte";

  const defaultAgent = $derived(prefs.default_agent ?? "claude");
  const isolation = $derived(prefs.default_isolation ?? "worktree");
  const notify = $derived(prefs.notify !== "off");
  // Only agents that can be picked for a session, plus the saved default if
  // it has since gone missing, so the current value always shows.
  const agentChoices = $derived(app.agents.filter((a) => a.installed || a.id === defaultAgent));
</script>

<div class="set-page">
  <PageHeader title="General">
    {#snippet lede()}Defaults for new sessions, appearance, and how Splash gets your attention.{/snippet}
  </PageHeader>

  <SettingsGroup title="Appearance">
    <SettingsRow label="Theme" desc="Choose dark, light, or follow your system setting.">
      <SegmentedControl data-testid="settings-theme" label="Theme" value={theme.preference} onchange={(v) => setTheme(v)}
        options={[{ value: "dark", label: "Dark" }, { value: "light", label: "Light" }, { value: "system", label: "System" }]} />
    </SettingsRow>
    {#if serverMode}
      <SettingsRow label="Font size" labelId="set-font-size" desc="Changes text size immediately and saves it in this browser.">
        <div class="font-size-controls" role="group" aria-labelledby="set-font-size">
          <button class="btn sm" type="button" data-testid="settings-font-size-decrease" aria-label="Decrease font size"
            disabled={fontSize.percent === MIN_FONT_SIZE} onclick={() => setFontSize(fontSize.percent - FONT_SIZE_STEP)}>A−</button>
          <output data-testid="settings-font-size-value" data-percent={fontSize.percent}>{fontSize.percent}%</output>
          <button class="btn sm" type="button" data-testid="settings-font-size-increase" aria-label="Increase font size"
            disabled={fontSize.percent === MAX_FONT_SIZE} onclick={() => setFontSize(fontSize.percent + FONT_SIZE_STEP)}>A+</button>
          <button class="btn sm ghost font-size-reset" type="button" data-testid="settings-font-size-reset" aria-label="Reset font size"
            disabled={fontSize.percent === DEFAULT_FONT_SIZE} onclick={() => setFontSize(DEFAULT_FONT_SIZE)}>Reset</button>
        </div>
      </SettingsRow>
    {/if}
  </SettingsGroup>

  <SettingsGroup title="New sessions">
    <SettingsRow label="Default agent" labelId="set-default-agent" desc="Preselected in the new-session dialog.">
      <!-- Wraps to a second row rather than squeezing the label. -->
      <div class="agent-choices">
      <ChoiceGroup data-testid="settings-default-agent" items={agentChoices} value={defaultAgent} key={(a) => a.id} title={(a) => (a.installed ? undefined : "Not installed")} labelledby="set-default-agent"
        layout="row" onchange={(a) => setPref("default_agent", a.id)}>
        {#snippet item(a)}<AgentIcon id={a.id} size={14} /><span>{a.name}</span>{/snippet}
      </ChoiceGroup>
      </div>
    </SettingsRow>
    <SettingsRow label="Where sessions work" desc="A new worktree keeps your checkout untouched; in place edits it directly.">
      <SegmentedControl data-testid="settings-isolation" label="Where sessions work" value={isolation} onchange={(v) => setPref("default_isolation", v)}
        options={[{ value: "worktree", label: "Worktree" }, { value: "in_place", label: "In place" }]} />
    </SettingsRow>
  </SettingsGroup>

  <SettingsGroup title="Notifications">
    <SettingsRow label="Notify when a background session needs you" labelId="set-notify"
      desc="A permission request, or a turn finishing while you're looking at something else.">
      <Switch data-testid="settings-notify" checked={notify} labelledby="set-notify" onchange={(on) => setPref("notify", on ? "on" : "off")} />
    </SettingsRow>
  </SettingsGroup>

  <SettingsGroup title="Storage">
    <SettingsRow data-testid="settings-row" data-key="data-folder" label="Data folder" desc="Projects, sessions and transcripts (SQLite)."
      value={home(prefs.data_dir ?? "")} valueTitle={prefs.data_dir} path>
      <RevealButton path={prefs.data_dir} />
    </SettingsRow>
    <SettingsRow data-testid="settings-row" data-key="worktrees" label="Worktrees" desc="One folder per worktree session; archiving removes it and keeps the branch."
      value={home(prefs.worktrees_dir ?? "")} valueTitle={prefs.worktrees_dir} path>
      <RevealButton path={prefs.worktrees_dir} />
    </SettingsRow>
  </SettingsGroup>
</div>

<style>
  .font-size-controls { display: flex; align-items: center; gap: 6px; }
  .font-size-controls output { min-width: 4ch; text-align: center; font-size: var(--fs-sm); font-variant-numeric: tabular-nums; }
  @container (max-width: 260px) {
    .font-size-controls { display: grid; grid-template-columns: repeat(3, auto); }
    .font-size-reset { grid-column: 1 / -1; justify-self: start; }
  }
  .agent-choices { max-width: 360px; }
  .agent-choices :global(.choice) { gap: 6px; padding: 4px 8px; font-size: var(--fs-sm); white-space: nowrap; }
  .agent-choices :global(.is-row) { justify-content: flex-end; }
</style>
