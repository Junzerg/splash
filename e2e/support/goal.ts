import type { Page } from "@playwright/test";
import { testId } from "./testid.ts";

export function goalView(page: Page) {
  const plan = testId(page, "session-plan");
  return {
    bar: testId(page, "goal-bar"),
    time: testId(page, "goal-time"),
    details: testId(page, "goal-details"),
    summary: testId(page, "goal-summary"),
    objective: testId(page, "goal-objective"),
    marker: testId(page, "sidebar-goal"),
    edit: testId(page, "goal-edit"),
    draft: testId(page, "goal-draft"),
    reset: testId(page, "goal-reset"),
    save: testId(page, "goal-save"),
    pause: testId(page, "goal-pause"),
    resume: testId(page, "goal-resume"),
    resumeSend: testId(page, "goal-resume-send"),
    reported: testId(page, "goal-reported"),
    remove: testId(page, "goal-delete"),
    plan,
    toggle: testId(plan, "transcript-disclosure", { kind: "plan" }),
    step: (status: string) => testId(plan, "plan-item", { status }),
  };
}
