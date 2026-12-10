<script lang="ts">
  import { api, type Entry } from "../bindings";
  import { serverUnavailable } from "../lib/server.svelte";
  import { showError } from "../lib/system";

  type Option = { const: string; title?: string; description?: string };
  type Field = {
    type: "string" | "integer" | "number" | "boolean" | "array";
    title?: string;
    description?: string;
    default?: string | number | boolean | string[];
    enum?: string[];
    enumNames?: string[];
    oneOf?: Option[];
    items?: { enum?: string[]; anyOf?: Option[] };
    minLength?: number;
    maxLength?: number;
    minimum?: number;
    maximum?: number;
    minItems?: number;
    maxItems?: number;
    _meta?: { codex?: { isSecret?: boolean } };
  };
  type Schema = { properties: Record<string, Field>; required?: string[] };
  type Answer = string | number | boolean | string[];

  let { entry, session, count }: {
    entry: Extract<Entry, { kind: "question" }>;
    session: string;
    count: number;
  } = $props();

  const schema = $derived(JSON.parse(entry.schema_json) as Schema);
  const fields = $derived(Object.entries(schema.properties));
  let sending = $state(false);
  let validation = $state("");

  function choices(field: Field): Option[] {
    if (field.type === "array") {
      return field.items?.anyOf ?? (field.items?.enum ?? []).map((value) => ({ const: value }));
    }
    return field.oneOf ?? (field.enum ?? []).map((value, index) => ({ const: value, title: field.enumNames?.[index] }));
  }

  async function reply(answer: Record<string, Answer> | null) {
    sending = true;
    try {
      await api.resolve_question(session, entry.request_id, answer === null ? null : JSON.stringify(answer));
    } catch (error) {
      sending = false;
      showError(error);
    }
  }

  function submit(event: SubmitEvent) {
    event.preventDefault();
    const data = new FormData(event.currentTarget as HTMLFormElement);
    const answer: [string, Answer][] = [];
    validation = "";
    for (const [key, field] of fields) {
      if (field.type === "array") {
        const values = data.getAll(key).map(String);
        const minimum = field.minItems ?? (schema.required?.includes(key) ? 1 : 0);
        if (values.length < minimum || (field.maxItems !== undefined && values.length > field.maxItems)) {
          validation = `Check the number of choices for ${field.title ?? key}.`;
          return;
        }
        if (values.length || schema.required?.includes(key)) answer.push([key, values]);
        continue;
      }
      const value = data.get(key);
      if (typeof value !== "string" || value === "") continue;
      if (field.type === "number" || field.type === "integer") answer.push([key, Number(value)]);
      else if (field.type === "boolean") answer.push([key, value === "true"]);
      else answer.push([key, value]);
    }
    void reply(Object.fromEntries(answer));
  }
</script>

<form class="question" data-testid="question-form" aria-label="Agent question" onsubmit={submit}>
  <div class="heading" role="status">
    <strong>{entry.message}</strong>
    {#if count > 1}<span>{count} questions waiting</span>{/if}
  </div>
  <fieldset class="body" disabled={sending || serverUnavailable()}>
    {#each fields as [key, field] (key)}
      {@const options = choices(field)}
      {@const required = schema.required?.includes(key) ?? false}
      {@const id = `${entry.request_id}-${key}`}
      {#if field.type === "array"}
        <fieldset class="choices" data-testid="question-field" data-field={key}>
          <legend>{field.title ?? key}</legend>
          {#if field.description}<small>{field.description}</small>{/if}
          {#each options as option (option.const)}
            <label class="choice"><input type="checkbox" name={key} value={option.const} data-testid="question-choice" data-choice={option.const} checked={Array.isArray(field.default) && field.default.includes(option.const)} /><span>{option.title ?? option.const}{#if option.description}<small>{option.description}</small>{/if}</span></label>
          {/each}
        </fieldset>
      {:else}
        <div class="field-row">
          <label for={id}>{field.title ?? key}</label>
          {#if field.description}<small>{field.description}</small>{/if}
          {#if options.length || field.type === "boolean"}
            <select class="field" {id} name={key} {required} value={String(field.default ?? "")} data-testid="question-field" data-field={key}>
              <option value="">Choose an answer</option>
              {#each field.type === "boolean" ? [{ const: "true", title: "Yes" }, { const: "false", title: "No" }] : options as option (option.const)}
                <option value={option.const}>{option.title ?? option.const}{option.description ? ` (${option.description})` : ""}</option>
              {/each}
            </select>
          {:else if field.type === "integer" || field.type === "number"}
            <input class="field" {id} name={key} type="number" value={typeof field.default === "number" ? field.default : undefined} {required} min={field.minimum} max={field.maximum} step={field.type === "integer" ? 1 : "any"} data-testid="question-field" data-field={key} />
          {:else}
            <input class="field" {id} name={key} type={field._meta?.codex?.isSecret ? "password" : "text"} autocomplete="off" value={typeof field.default === "string" ? field.default : ""} {required} minlength={field.minLength} maxlength={field.maxLength} data-testid="question-field" data-field={key} />
          {/if}
        </div>
      {/if}
    {/each}
    {#if validation}<p class="error" role="alert">{validation}</p>{/if}
    <div class="actions">
      <button class="btn ghost" type="button" data-testid="question-skip" onclick={() => void reply(null)}>Skip</button>
      <button class="btn primary" type="submit" data-testid="question-submit">Send answer</button>
    </div>
  </fieldset>
</form>

<style>
  .question { flex: none; max-height: 50%; overflow: auto; margin: 8px var(--gutter); padding: 12px; border: 1px solid var(--border-strong); border-radius: var(--radius-lg); background: var(--raised); }
  .heading { display: flex; flex-wrap: wrap; justify-content: space-between; gap: 6px 12px; margin-bottom: 8px; overflow-wrap: anywhere; }
  .heading span, small { color: var(--muted); font-size: var(--fs-sm); }
  fieldset { padding: 0; border: 0; margin: 0; min-width: 0; }
  .body, .choices, .field-row { display: grid; gap: 6px; }
  .body { gap: 10px; }
  small { display: block; }
  .choice { display: flex; align-items: baseline; gap: 6px; }
  .field { width: 100%; min-width: 0; }
  .actions { display: flex; justify-content: end; flex-wrap: wrap; gap: 6px; }
  .error { color: var(--del-fg); margin: 0; }
</style>
