// The Rust side's event channels, each subscribed once, from App. The state
// modules own what an event does; this only connects them. The workspace
// channel is not among them: a session's folder is read when asked
// (lib/workspace.svelte), not when its files change.
import { channel } from "../bindings";
import { writeTerm } from "../components/TerminalPane.svelte";
import { applyAgent, applyProject, applySession, currentId, sessionsRemoved } from "./sessions.svelte";
import { applyTranscript, stream } from "./transcripts.svelte";

let installed = false;
export function installLive() {
  if (installed) return;
  installed = true;
  channel("session").subscribe(applySession);
  channel("sessions_removed").subscribe((ids) => { if (ids) sessionsRemoved(ids); });
  channel("transcript").subscribe(event => applyTranscript(event,
    !document.hidden && document.hasFocus() && event?.session === currentId()));
  window.addEventListener("focus", () => stream.flushAll());
  document.addEventListener("visibilitychange", () => {
    if (!document.hidden) stream.flushAll();
  });
  channel("agents").subscribe(applyAgent);
  channel("project").subscribe(applyProject);
  channel("term").subscribe(writeTerm);
}
