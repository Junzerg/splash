import type { Page } from "@playwright/test";
import { testId } from "./testid.ts";

export class PromptQueue {
  private readonly page: Page;
  constructor(page: Page) { this.page = page; }

  get list() { return testId(this.page, "composer-queue-list"); }
  get items() { return testId(this.list, "composer-queued-message"); }
  get add() { return testId(this.page, "composer-send", { delivery: "queue" }); }
  steer(index: number) { return testId(this.items.nth(index), "composer-queue-steer"); }
  get slashBusy() { return testId(this.page, "composer-slash-busy"); }
  get status() { return testId(this.list, "composer-queue-status"); }
  edit(index: number) { return testId(this.items.nth(index), "composer-queue-edit"); }
  withdraw(index: number) { return testId(this.items.nth(index), "composer-queue-withdraw"); }
  get draft() { return testId(this.list, "composer-queue-edit-input"); }
  get save() { return testId(this.list, "composer-queue-save"); }
  get cancelEdit() { return testId(this.list, "composer-queue-cancel-edit"); }
  get resume() { return testId(this.list, "composer-queue-resume"); }
}
