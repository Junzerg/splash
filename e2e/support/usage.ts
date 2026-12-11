import type { Page } from "@playwright/test";
import { testId } from "./testid.ts";

export class Usage {
  readonly page: Page;

  constructor(page: Page) { this.page = page; }

  sessionRow(id: string) { return testId(this.page, "sidebar-session", { "session-id": id }); }

  get trigger() { return testId(this.page, "context-ring"); }
  get panel() { return testId(this.page, "usage-panel"); }
  get refresh() { return testId(this.panel, "usage-refresh"); }
  get resets() { return testId(this.panel, "usage-reset"); }
  get providerLink() { return testId(this.panel, "usage-provider-link"); }
  get windows() { return testId(this.panel, "usage-window"); }
}
