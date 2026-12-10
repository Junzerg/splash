import type { Page } from "@playwright/test";
import { testId } from "./testid.ts";

export function questions(page: Page) {
  const form = testId(page, "question-form");
  return {
    form,
    field: (key: string) => testId(form, "question-field", { field: key }),
    choice: (key: string, value: string) => testId(testId(form, "question-field", { field: key }), "question-choice", { choice: value }),
    submit: testId(form, "question-submit"),
    skip: testId(form, "question-skip"),
  };
}
