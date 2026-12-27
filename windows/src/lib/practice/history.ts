import { makeQuestion, trimText, type PromptWord, type Question } from "../study/spelling.ts";

export type Period = "today" | "lastWeek";
export type Source =
    | {kind: "book"; bookId: string; period: Period}
    | {kind: "group"; logIds: string[]}
    | {kind: "word"; wordId: string};

export const labels = { mixed: "混合", meaning: "词义", spelling: "单词拼写", reading: "假名" };
export const directions = ["meaning", "spelling", "reading"] as const;
export type Direction = typeof directions[number];
export type Filter = Direction | "mixed";
export const groupLimit = 10;

interface Evidence { count: number; latest: number }
export interface HistoryWord extends PromptWord {
    evidence: (Evidence & Record<Direction, boolean>)[];
}
export interface Entry {
    word: PromptWord;
    mistakes: Record<Filter, Evidence>;
    preferred: Direction;
}
export interface Prompt {
    entry: Entry;
    direction: Direction;
    question: Question | null;
}

const empty = (): Evidence => ({ count: 0, latest: -Infinity });
function include(target: Evidence, bucket: Evidence) {
    target.count += bucket.count;
    target.latest = Math.max(target.latest, bucket.latest);
}

export function entries(words: HistoryWord[]): Entry[] {
    return words.flatMap(word => {
        if (!trimText(word.expression) || !trimText(word.meaningChinese)) return [];
        const eligible = {
            meaning: true,
            spelling: !!makeQuestion(word, "meaningToExpression"),
            reading: !!makeQuestion(word, "expressionToReading")
        };
        const mistakes = { mixed: empty(), meaning: empty(), spelling: empty(), reading: empty() };
        for (const bucket of word.evidence) {
            const valid = directions.filter(d => eligible[d] && bucket[d]);
            if (!valid.length) continue;
            include(mistakes.mixed, bucket);
            for (const d of valid) include(mistakes[d], bucket);
        }
        if (!mistakes.mixed.count) return [];
        // Match the Mac tie-break: reading, then spelling, then meaning.
        const preferred = directions.reduce((a, b) => mistakes[b].latest >= mistakes[a].latest ? b : a);
        return [{word, mistakes, preferred}];
    });
}

export function counts(items: Entry[]) {
    const totals = {mixed: items.length, meaning: 0, spelling: 0, reading: 0};
    for (const item of items) {
        for (const d of directions) if (item.mistakes[d].count) totals[d]++;
    }
    return totals;
}

export function batch(items: Entry[], filter: Filter, page: number): Prompt[] {
    if (!Number.isInteger(page) || page < 0 || page * groupLimit >= items.length) return [];
    return items.filter(e => e.mistakes[filter].count > 0).sort((a,b) => {
        const left = a.mistakes[filter], right = b.mistakes[filter];
        return right.count - left.count || right.latest - left.latest ||
            (a.word.id < b.word.id ? -1 : a.word.id > b.word.id ? 1 : 0);
    }).slice(page * groupLimit, (page + 1) * groupLimit).map(entry => {
        const direction = filter === "mixed" ? entry.preferred : filter;
        const question = direction === "meaning" ? null :
            makeQuestion(entry.word, direction === "reading" ? "expressionToReading" : "meaningToExpression");
        return {entry, direction, question};
    });
}
