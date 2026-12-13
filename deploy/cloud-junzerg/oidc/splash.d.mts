import type { Server } from "node:http";

type Client = { clientId: string; clientSecret: string; subjects: string[] };
export function splashIdentity(options: {
  origin: string;
  issuer: string;
  lifetime: number;
  webRoot?: string;
  web: Client;
  hosts: Record<string, Client & { upstream: string }>;
}): Promise<Server>;
