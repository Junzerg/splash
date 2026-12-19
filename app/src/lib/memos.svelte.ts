import { serverBasePath, serverMode } from "./server.svelte";

// Only hosted workbenches use the shared OIDC gateway.
export const hostedMemos = serverMode && /^\/hosts\/[a-z0-9-]+$/.test(serverBasePath);
export type Memo = { id: string; content: string; updated: string; tags: string[]; visibility: "PRIVATE" | "PROTECTED" | "PUBLIC" };
export type Library = { items: Memo[]; next: string };

export async function memoRequest(action: string, fields: Record<string, string | boolean> = {}) {
  const body = JSON.stringify({ action, ...fields });
  const bridge = (globalThis as typeof globalThis & {
    webkit?: { messageHandlers?: { splashMemos?: { postMessage(body: string): Promise<{ status: number; body: string }> } } };
  }).webkit?.messageHandlers?.splashMemos;
  const result = bridge && await bridge.postMessage(body);
  if (result?.status === 401) throw Error("Sign in to the gateway in another Mini host, then refresh Memos.");
  const response = result ? new Response(result.body, { status: result.status }) : await fetch("/oidc/memos", {
    method: "POST", headers: { "Content-Type": "application/json" },
    body, redirect: "error", cache: "no-store",
    signal: AbortSignal.timeout(20000),
  });
  if (!response.ok) {
    const errors: Record<number, string> = {
      401: "Your Splash session ended. Reopen the workbench.",
      403: "Memos is not linked to this Splash account.",
      409: "Content or visibility changed. Copy your draft and reopen the latest memo.",
      413: "This memo is too long.",
      424: "The gateway needs a valid Memos access token.",
    };
    throw Error(errors[response.status] ?? "Could not reach Memos. Try again.");
  }
  return response.json();
}

// Preserve unsaved work when switching tabs or closing a narrow overlay.
export const notebook = $state<{
  draft?: { original?: Memo; content: string };
  saving: boolean;
  revision: number;
}>({ saving: false, revision: 0 });

export async function saveMemo(content: string, original?: Memo, confirmed = false) {
  notebook.saving = true;
  try {
    await memoRequest(original ? "edit" : "create", {
      content, ...(original && { id: original.id, previous: original.content, visibility: original.visibility, confirmed }),
    });
    notebook.revision++;
  } finally {
    notebook.saving = false;
  }
}
