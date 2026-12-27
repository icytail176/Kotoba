import type { VocabularyWordDetail } from "../types/vocabulary.ts";
export type Rating = "again" | "hard" | "good" | "easy";
export type PersistedState = "new" | "learning" | "relearning" | "review" | "suspended";
export interface Progress {
    id: string;
    wordId: string;
    state: PersistedState;
    dueAt: number;
    intervalDays: number;
    reviewCount: number;
    lapseCount: number;
    lastReviewedAt: number | null;
    createdAt: number;
    updatedAt: number;
}
export interface Card {
    word: VocabularyWordDetail;
    kind: "newWord" | "dueReview";
    expectedProgress: Progress | null;
    isFavorite: boolean;
}
export type Mode = "mixed" | "newWordsOnly" | "dueReviewsOnly";
export type Phase = "idle" | "loadingWords" | "flashcard" | "flashcardRetry" | "spellingExpression" | "spellingReading" | "emptyQueue" | "summary" | "cancelled" | "error" | "completed";
export interface Availability {
    now: number;
    dayStart: number;
    refreshAt: number;
    nextStep: number | null;
    learned: number;
    reviews: number;
    forgotten: number;
    streak: number;
    newCount: number;
    dueCount: number;
    totalCount: number;
    reviewingCount: number;
    masteredCount: number;
    timezone: string;
}
export interface FormalCommit {
    progress: Progress;
    logId: string;
    automaticMastery: boolean;
    didLapse: boolean;
}
export interface Ticket {
    id: string;
    sequence: number;
}
export interface Notice {
    ticket: Ticket;
    valid: boolean;
    bookName: string;
    phase: string;
    remaining: number;
}
export interface SessionStart {
    cards: Card[];
    ticket: Ticket | null;
    group: {
        bookName: string;
        timezone: string;
        items: {
            id: string;
            log: { id: string; rating: Rating } | null;
            didLapse: boolean;
            retryCount: number;
        }[];
        queue: number[];
        index: number;
        revealed: boolean;
        cardPage: number;
        expressionOrder: string[];
        readingOrder: string[];
        spelling: import("./spelling.ts").SpellingCheckpoint | null;
    } | null;
}
export interface Enrichment {
    wordId: string;
    logId: string;
    typedAnswer: string | null;
    expectedAnswer: string | null;
    questionDirectionRawValue: Direction | null;
    readingWrongCount: number;
    spellingWrongCount: number;
}
export type Direction = "meaningToExpression" | "expressionToReading";
export type StudyAction =
    | { kind: "reveal"; wordId: string }
    | { kind: "page"; wordId: string; page: number }
    | { kind: "rate"; wordId: string; rating: Rating; now: number; retry: boolean }
    | { kind: "favorite"; wordId: string; expected: boolean }
    | { kind: "spell"; state: import("./spelling.ts").SpellingCheckpoint }
    | { kind: "complete"; entries: Enrichment[] };
export interface Change {
    ticket: Ticket | null;
    formal: FormalCommit | null;
    mastery: Progress | null;
    favorite: boolean | null;
}
export interface StudyService {
    availability(bookId: string): Promise<Availability>;
    start(bookId: string, mode: Mode, newLimit: number, reviewLimit: number, replace: Ticket | null): Promise<SessionStart>;
    notice(): Promise<Notice | null>;
    resume(ticket: Ticket): Promise<SessionStart>;
    discard(ticket: Ticket): Promise<void>;
    step(ticket: Ticket, action: StudyAction): Promise<Change>;
    favorite(wordId: string, expected: boolean): Promise<boolean>;
}
