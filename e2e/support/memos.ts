import type { Page } from "@playwright/test";
import { testId } from "./testid.ts";

export function memos(page: Page) {
  const first = testId(page, "memos-item").first();
  return {
    tab: testId(testId(page, "side-tabs"), "tab", { tab: "memos" }),
    remember: testId(page, "entry-save-memo").last(),
    items: testId(page, "memos-item"),
    new: testId(page, "memos-new"),
    editor: testId(page, "memos-editor"),
    acknowledge: testId(page, "memos-acknowledge"),
    cancel: testId(page, "memos-cancel"),
    save: testId(page, "memos-save"),
    search: testId(page, "memos-search"),
    tag: (tag: string) => testId(first, "memos-tag", { tag }),
    quote: testId(first, "memos-quote"),
    edit: testId(first, "memos-edit"),
    remove: testId(first, "memos-delete"),
    confirm: testId(first, "memos-confirm"),
    empty: testId(page, "memos-empty"),
    error: testId(page, "memos-error"),
  };
}
