import type { Page } from "@playwright/test";
import { testId } from "./testid.ts";

export class Attachments {
  private readonly page: Page;
  constructor(page: Page) { this.page = page; }

  get attach() { return testId(testId(this.page, "composer-options"), "composer-attach"); }
  get input() { return testId(this.page, "composer-file-input"); }
  get draft() { return testId(this.page, "attachment-card", { draft: "true" }); }
  get sent() { return testId(this.page, "attachment-card", { draft: "false" }); }
  get preview() { return testId(this.page, "attachment-preview"); }
  get original() { return testId(this.preview, "attachment-original"); }
  get downloadOriginal() { return testId(this.preview, "attachment-original-download"); }
  get thumbnail() { return testId(this.sent.first(), "attachment-thumbnail"); }
  get zoom() { return testId(this.preview, "attachment-zoom"); }
  remove(index: number) { return testId(this.draft.nth(index), "attachment-remove"); }
  download(index: number) { return testId(this.sent.nth(index), "attachment-download"); }
  open(index: number) { return testId(this.sent.nth(index), "attachment-open"); }
}
