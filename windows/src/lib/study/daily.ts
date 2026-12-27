import type { AppSettings } from "../product/types.ts";
import type { Availability, Notice } from "./types.ts";

export type Recommendation = "selectBook" | "checkGroup" | "resume" | "review" | "learn"
    | "later" | "chooseCount" | "completed" | "empty";
export type Plan = ReturnType<typeof dailyPlan>;

// Match the Mac daily plan. Group sizes are defaults, not daily quotas.
export function dailyPlan(snapshot: Availability | null, notice: Notice | null, settings: AppSettings) {
    const { newCount: available, dueCount: due, learned, reviews, nextStep } = snapshot ??
        { newCount:0, dueCount:0, learned:0, reviews:0, nextStep:null };
    const goal = settings.dailyGoalEnabled ? Math.min(settings.dailyNewWordGoal, learned + available) : null;
    const allowance = goal === null ? available : Math.max(0, goal - learned);
    const newGroup = Math.min(allowance, available, settings.dailyNewWordCount);
    const reviewGroup = Math.min(due, settings.dailyReviewWordCount);
    const planned = Math.min(learned, goal ?? learned);
    const recommendation: Recommendation =
        !snapshot ? "selectBook" :
        notice ? (notice.valid ? "resume" : "checkGroup") :
        reviewGroup > 0 ? "review" :
        goal !== null && newGroup > 0 ? "learn" :
        nextStep !== null ? "later" :
        learned + reviews > 0 ? "completed" :
        goal === null && available ? "chooseCount" : "empty";
    return {
        goal, planned, extra: learned - planned, newGroup, reviewGroup, recommendation,
        reviewTotal: reviews + due, choose: goal === null || newGroup === 0,
        maximum: Math.min(available, 100)
    };
}

export function newCount(plan: Plan, choice?: number) {
    if (!plan.choose) return plan.newGroup;
    if (choice === undefined || !Number.isInteger(choice)) return 0;
    return Math.min(plan.maximum, Math.max(0, choice));
}

// Timestamps in SQLite are microseconds. Wake at the minute-state deadline
// or local midnight, with a short fallback for system clock and profile changes.
export function refreshDelay(snapshot: Availability | null, nowMs: number) {
    if (!snapshot) return 30000;
    return Math.max(1, Math.min(30000, Math.ceil(snapshot.refreshAt / 1000 - nowMs)));
}
