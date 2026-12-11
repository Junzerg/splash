import { api, type Attachment } from "../bindings";
import { serverBasePath, serverMode } from "./server.svelte";

const MIB = 1024 * 1024;
const MAX_FILE = 20 * MIB;
const MAX_MESSAGE = 40 * MIB;
const MAX_COUNT = 4;

export const attachmentDrafts: Record<string, File[]> = $state({});

export function addAttachments(session: string, added: File[]) {
  const files = [...(attachmentDrafts[session] ?? []), ...added];
  if (files.some((file) => file.size > MAX_FILE)) throw new Error("Each attachment must be 20 MiB or smaller.");
  if (files.length > MAX_COUNT || files.reduce((size, file) => size + file.size, 0) > MAX_MESSAGE) {
    throw new Error("Attach up to four files totaling 40 MiB.");
  }
  attachmentDrafts[session] = files;
}

export function isPreviewImage(type: string) {
  return /^(image\/(png|jpeg|webp|gif))$/.test(type);
}

export function fileType(name: string) {
  const dot = name.lastIndexOf(".");
  const ext = dot > 0 ? name.slice(dot + 1) : "";
  return /^[a-z\d]{1,10}$/i.test(ext) ? ext.toUpperCase() : "File";
}

function encode(file: File): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result).split(",", 2)[1] ?? "");
    reader.onerror = () => reject(reader.error ?? new Error("Could not read the file."));
    reader.readAsDataURL(file);
  });
}

export async function sendAttachments(session: string, text: string, queued: boolean, files: File[]) {
  if (!serverMode) {
    return api.send_attachments(session, text, queued,
      await Promise.all(files.map(async (file) => ({ name: file.name, data: await encode(file) }))));
  }
  const header = new TextEncoder().encode(JSON.stringify({
    session, text, queued, files: files.map(({ name, size }) => ({ name, size })),
  }));
  const length = new ArrayBuffer(4);
  new DataView(length).setUint32(0, header.length, true);
  const response = await fetch(serverBasePath + "/__attachments/send", {
    method: "POST",
    body: new Blob([length, header, ...files], { type: "application/octet-stream" }),
  });
  if (!response.ok) {
    if (response.status === 401) globalThis.dispatchEvent(new Event("splash:auth-required"));
    throw new Error(await response.text() || "Could not send the attachments.");
  }
}

function attachmentUrl(session: string, file: Attachment) {
  return serverBasePath + "/__attachments/" + encodeURIComponent(session) + "/" + encodeURIComponent(file.id);
}

export async function attachmentImage(session: string, file: Attachment, thumbnail: boolean) {
  if (serverMode) return attachmentUrl(session, file) + (thumbnail ? "?thumbnail" : "");
  const data = await api.read_attachment(session, file.id, thumbnail);
  return "data:" + file.mime + ";base64," + data;
}

export async function downloadAttachment(session: string, file: Attachment) {
  let url = attachmentUrl(session, file) + "?download";
  if (!serverMode) {
    const data = await api.read_attachment(session, file.id, false);
    const bytes = Uint8Array.from(atob(data), (character) => character.charCodeAt(0));
    url = URL.createObjectURL(new Blob([bytes], { type: "application/octet-stream" }));
  }
  const link = document.createElement("a");
  link.href = url;
  link.download = file.name;
  link.click();
  if (!serverMode) setTimeout(() => URL.revokeObjectURL(url), 1000);
}
