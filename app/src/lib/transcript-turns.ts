import type { Entry } from "../bindings";

export type IndexedEntry = { entry: Entry; index: number };
export type ToolEntry = Extract<Entry, { kind: "tool" }>;
export type Operation = { entry: ToolEntry; index: number };
type ActivityThought = { index: number; title: string; body: string; text: string };
export type Activity = { kind: "activity"; items: Operation[]; thought?: ActivityThought; notes: ActivityThought[] };
export type TurnRow = { kind: "entry"; item: IndexedEntry; detail: boolean } |
  Activity;
export type TranscriptTurn = {
  page?: { read(): Promise<TranscriptTurn[]>; load(): Promise<void>; error: boolean };
  key: number;
  rows: TurnRow[];
  end?: { entry: Extract<Entry, { kind: "turn_end" }>; index: number };
};

export function transcriptTurns(entries: Entry[], start = 0): TranscriptTurn[] {
  const turns: TranscriptTurn[] = [];
  let turn: TranscriptTurn = { key: start, rows: [] };

  function finish() {
    if (!turn.rows.length && !turn.end) return;
    // ACP does not mark replies as final. Only fold prose before a later
    // activity when there is a reply after that activity to keep visible.
    const lastActivity = turn.rows.findLastIndex((row) => row.kind === "activity" || row.detail);
    const hasAnswer = turn.rows.slice(lastActivity + 1).some((row) =>
      row.kind === "entry" && row.item.entry.kind === "agent");
    if (turn.end && lastActivity >= 0 && hasAnswer) {
      for (const row of turn.rows.slice(0, lastActivity)) {
        if (row.kind === "entry" && row.item.entry.kind === "agent") row.detail = true;
      }
    }
    turns.push(turn);
  }

  for (const [offset, entry] of entries.entries()) {
    const index = start + offset;
    if (entry.kind === "divider" || (entry.kind === "user" &&
      turn.rows.length && !turn.rows.some((row) => row.kind === "entry" && row.item.entry.kind === "user"))) {
      finish();
      turn = { key: index, rows: [] };
    }
    if (entry.kind === "turn_end") {
      turn.end = { entry, index };
      finish();
      turn = { key: index + 1, rows: [] };
      continue;
    }
    if (entry.kind === "tool") {
      const headings: ActivityThought[] = [];
      let previous = turn.rows.at(-1);
      while (previous?.kind === "entry") {
        const heading = activityThought(previous.item);
        if (!heading) break;
        headings.unshift(heading);
        turn.rows.pop();
        previous = turn.rows.at(-1);
      }

      if (previous?.kind === "activity") {
        previous.items.push({ entry, index });
        previous.notes.push(...headings);
      } else {
        const thought = headings.pop();
        turn.rows.push({ kind: "activity", items: [{ entry, index }], thought, notes: headings });
      }
    } else {
      const item = { entry, index };
      const previous = turn.rows.at(-1);
      const summary = previous?.kind === "activity" ? activityThought(item) : undefined;
      if (previous?.kind === "activity" && summary) {
        if (previous.thought) previous.notes.push(summary);
        else previous.thought = summary;
      } else {
        turn.rows.push({ kind: "entry", item, detail: entry.kind === "thought" });
      }
    }
  }
  finish();
  return turns;
}

function activityThought({ entry, index }: IndexedEntry): ActivityThought | undefined {
  if (entry.kind !== "thought") return;
  // Summary headings use a standalone strong line. The adapter can stream
  // several sections as one Thought, so a later complete heading can take over.
  const heading = /^(?:[ \t]*\r?\n)* {0,3}\*\*([^*\r\n]{1,120})\*\*[ \t]*(?=\r?\n|$)/.exec(entry.text);
  if (!heading?.[1].trim()) return;
  let title = heading[1].trim();
  const body = entry.text.slice(heading[0].length)
    .replace(/^ {0,3}\*\*([^*\r\n]{1,120})\*\*[ \t]*$/gm, (line, label: string) => {
      if (!label.trim()) return line;
      title = label.trim();
      return "";
    });
  return { index, title, body, text: entry.text };
}

export function liveOperationLabel(entry: ToolEntry, summary = false): string {
  const label = entry.tool_kind === "execute" ? entry.input || entry.title : entry.title;
  if (entry.status === "failed") return `Failed · ${label}`;
  if (entry.tool_kind === "execute") {
    if (entry.status === "in_progress") return `Running ${label}`;
    if (entry.status === "completed" && summary) return `Ran ${label}`;
    if (entry.status === "pending" && summary) return `Pending ${label}`;
  }
  return label;
}

export function activityLabel(items: Operation[]): string {
  const single: Record<string, string> = { execute: "Ran a command", read: "Read a file", edit: "Edited a file" };
  if (items.length === 1 && single[items[0].entry.tool_kind]) return single[items[0].entry.tool_kind];
  const names: Record<string, string> = {
    execute: "Ran commands", read: "Read files", search: "Searched", edit: "Edited files",
    delete: "Deleted files", move: "Moved files", fetch: "Fetched content", switch_mode: "Changed mode",
  };
  return [...new Set(items.map(({ entry }) => names[entry.tool_kind] ?? "Used tools"))].join(", ");
}

export function operationIcon(kind: string): string {
  const icons: Record<string, string> = { execute: "terminal", search: "search", read: "book", edit: "edit", delete: "close", move: "folder", fetch: "download" };
  return icons[kind] ?? "activity";
}

export function activityIncludes({ thought, notes, items }: Activity, index: number | null): boolean {
  return index !== null && (thought?.index === index || notes.some((note) => note.index === index) ||
    items.some((item) => item.index === index));
}
