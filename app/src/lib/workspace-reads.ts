import { api } from "../bindings";

// Leave room for interactive commands while the workspace opens or refreshes.
const MAX_WORKSPACE_READS = 4;
const running = new Set<string>();
const queue: { key: string; start: () => void }[] = [];

function startReads() {
  while (running.size < MAX_WORKSPACE_READS) {
    const next = queue.findIndex(({ key }) => !running.has(key));
    if (next === -1) return;
    const [job] = queue.splice(next, 1);
    running.add(job.key);
    job.start();
  }
}

function workspaceRead<Args extends string[], Result>(kind: string, read: (...args: Args) => Promise<Result>) {
  const waiting = new Map<string, Promise<Result>>();
  return (...args: Args): Promise<Result> => {
    const key = JSON.stringify([kind, ...args]);
    const queued = waiting.get(key);
    if (queued) return queued;

    const result = new Promise<Result>((resolve, reject) => {
      queue.push({
        key,
        async start() {
          // If the refresh comes after this read has begun, keep one more read.
          waiting.delete(key);
          try {
            resolve(await read(...args));
          } catch (error) {
            reject(error);
          } finally {
            running.delete(key);
            startReads();
          }
        },
      });
    });
    waiting.set(key, result);
    startReads();
    return result;
  };
}

export const readWorkspaceStatus = workspaceRead("status", api.workspace_status);
export const readWorkspaceDirectory = workspaceRead("directory", api.list_dir);
export const readWorkspaceFile = workspaceRead("file", api.read_file);
export const readWorkspaceDiff = workspaceRead("diff", api.file_diff);
