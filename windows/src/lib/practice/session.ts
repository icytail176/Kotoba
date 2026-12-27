// Practice owns value snapshots and never receives a study service or a ticket.
import { answerCorrect } from "../study/spelling.ts";
import { groupLimit, type Prompt } from "./history.ts";

export interface Round {
    original: Prompt[];
    queue: Prompt[];
    initialSize: number;
    optionalRound: boolean;
    index: number;
    passed: string[];
    firstPasses: number;
    revealed: boolean;
    hint: boolean;
    answer: string;
    feedback: "correct" | "incorrect" | "hint" | null;
}
export type Action =
    | {kind: "reveal" | "hint" | "enter" | "retry"}
    | {kind: "recall"; remembered: boolean}
    | {kind: "input"; value: string};

const cleared = { revealed: false, hint: false, answer: "", feedback: null };
export function startRound(prompts: Prompt[]): Round {
    const original = prompts.slice(0, groupLimit);
    return {
        original, queue: original, initialSize: original.length, optionalRound: false, index: 0,
        passed: [], firstPasses: 0, ...cleared
    };
}
export const unresolved = (s: Round) => s.original.filter(q => !s.passed.includes(q.entry.word.id));
export const isRetry = (s: Round) => s.index >= s.initialSize;
function record(s: Round, question: Prompt, independent: boolean): Round {
    if (!independent) return isRetry(s) ? s : {...s, queue: [...s.queue, question]};
    // In an optional round only previously missed words are eligible.
    const first = !isRetry(s) && !s.optionalRound;
    return {...s, passed: [...s.passed, question.entry.word.id], firstPasses: s.firstPasses + Number(first)};
}
const advance = (s: Round): Round => ({...s, ...cleared, index: s.index + 1});

export function act(s: Round, action: Action, composing = false): Round {
    if (action.kind === "input") {
        return !s.feedback && s.queue[s.index]?.question ? {...s, answer: action.value} : s;
    }
    if (composing) return s;
    const current = s.queue[s.index];
    if (!current) {
        if (action.kind !== "retry") return s;
        const queue = unresolved(s);
        return queue.length ? {...s, queue, initialSize: queue.length, optionalRound: true, index: 0, ...cleared} : s;
    }
    if (current.direction === "meaning") {
        if (action.kind === "reveal") return {...s, revealed: true};
        if (s.revealed && action.kind === "recall") return advance(record(s, current, action.remembered));
        return s;
    }
    if (s.feedback) return action.kind === "enter" ? advance(s) : s;
    if (action.kind === "hint" && current.direction === "spelling") return {...s, hint: true};
    if (action.kind !== "enter" || !s.answer.trim() || !current.question) return s;
    const correct = answerCorrect(s.answer, current.question.expected, current.question.direction);
    const feedback = !correct ? "incorrect" : s.hint ? "hint" : "correct";
    return {...record(s, current, feedback === "correct"), feedback};
}
