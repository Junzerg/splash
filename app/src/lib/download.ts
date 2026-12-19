import { dialog } from "@elyra/runtime";
import { api } from "../bindings";
import { basename } from "./paths";
import { serverBasePath, serverMode } from "./server.svelte";

// Keep the anchor in the document while the browser dispatches the download.
export function saveLink(url: string, name: string) {
  const link = document.createElement("a");
  link.href = url;
  link.download = name;
  link.hidden = true;
  document.body.append(link);
  try { link.click(); } finally { link.remove(); }
}

export async function downloadWorkspaceFile(session: string, path: string) {
  const name = basename(path);
  if (!serverMode) {
    const destination = await dialog.save({ title: "Download original file", defaultName: name });
    if (destination) await api.save_workspace_file(session, path, destination);
    return;
  }
  const href = serverBasePath + "/__workspace/download?" + new URLSearchParams({ session, path });
  const result = await fetch(href, { method: "HEAD", cache: "no-store" });
  if (result.status === 401) globalThis.dispatchEvent(new Event("splash:auth-required"));
  if (result.status === 404) throw new Error("File is missing or outside the session folder.");
  if (!result.ok || !result.headers.get("content-disposition")?.startsWith("attachment")) {
    throw new Error("Could not start the download. Check your connection and try again.");
  }
  saveLink(href, name);
}
