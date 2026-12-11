import type { IncomingMessage, ServerResponse } from "node:http";

export function mobileAuth(options: {
  origin: string;
  tinyauth: string;
  hosts: Record<string, string>;
  sessionMs?: number;
  now?: () => number;
}): (req: IncomingMessage, res: ServerResponse) => Promise<void>;
