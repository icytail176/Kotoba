import type { Card, Enrichment, Mode, Phase, SessionStart, StudyAction, Ticket, Rating, StudyService } from "./types.ts";
import { SpellingSession } from "./spelling.ts";
import type { RoundSummary, WordResult, Question, SpellingCheckpoint } from "./spelling.ts";
export interface Outcome {
    card: Card;
    rating: Rating;
    logId: string;
    mastered: boolean;
    retryCount: number;
    didLapse: boolean;
    spelling: WordResult | null;
}
export interface Summary {
    total: number;
    newCount: number;
    lapseCount: number;
    forgotten: number;
    fuzzy: number;
    known: number;
    mastered: number;
    expression: RoundSummary;
    reading: RoundSummary;
    outcomes: Outcome[];
}
export interface ViewState {
    phase: Phase;
    card: Card | null;
    index: number;
    total: number;
    revealed: boolean;
    cardPage: number;
    pending: boolean;
    error: string | null;
    errorCode: string | null;
    retryKind: "rating" | "spelling" | null;
    exitDialog: boolean;
    helpDialog: boolean;
    question: Question | null;
    answer: string;
    locked: boolean;
    feedback: "correct" | "incorrect" | null;
    hint: boolean;
    requeued: boolean;
    summary: Summary | null;
    timezone: string;
    bookName: string;
}
type Attempt = Extract<StudyAction, {kind:"rate"}>;

export class StudySessionController {
    phase: Phase = "idle";
    cards: Card[] = [];
    index = 0;
    revealed = false;
    cardPage = 0;
    pending = false;
    error: string | null = null;
    errorCode: string | null = null;
    exitDialog = false;
    helpDialog = false;
    timezone = "";
    bookName = "";
    spelling: SpellingSession | null = null;
    readonly outcomes = new Map<string, Outcome>();
    private ticket: Ticket | null = null;
    private expressionOrder: string[] = [];
    private readingOrder: string[] = [];
    private attempt: Attempt | null = null;
    private spellingEntries: Enrichment[] | null = null;
    private didFinish = false;
    private leave: (() => void) | null = null;
    private service: StudyService;
    private changed: (state: ViewState) => void;
    private clock: () => number;
    private completed: () => void;

    constructor(service: StudyService, changed: (state: ViewState) => void,
        clock: () => number = () => Date.now() * 1000, completed: () => void = () => {}) {
        this.service = service;
        this.changed = changed;
        this.clock = clock;
        this.completed = completed;
    }
    get card(): Card | null { return this.cards[this.index] ?? null; }
    snapshot(): ViewState {
        const s = this.spelling;
        return {
            phase: this.phase, card: this.card, index: this.index, total: this.cards.length,
            revealed: this.revealed, cardPage: this.cardPage, pending: this.pending,
            error: this.error, errorCode: this.errorCode,
            retryKind: this.attempt ? "rating" : this.spellingEntries ? "spelling" : null,
            exitDialog: this.exitDialog, helpDialog: this.helpDialog,
            question: s?.current ?? null, answer: s?.answer ?? "", locked: s?.locked ?? false,
            feedback: s?.feedback ?? null, hint: s?.hint ?? false, requeued: s?.requeued ?? false,
            summary: this.phase === "summary" ? this.summary() : null, timezone: this.timezone, bookName: this.bookName
        };
    }
    private emit() { this.changed(this.snapshot()); }
    private get blocked() { return this.pending || this.exitDialog || this.helpDialog; }

    // Only one operation can consume a ticket. The UI advances after SQLite commits.
    private async persist(action: StudyAction) {
        if (!this.ticket) throw { code: "stale" };
        const change = await this.service.step(this.ticket, action);
        this.ticket = change.ticket;
        return change;
    }
    private async run(work: () => Promise<void>, fallback = "保存失败，请重试。") {
        if (this.blocked) return;
        this.pending = true;
        this.error = this.errorCode = null;
        this.emit();
        try {
            await work();
        } catch (e) {
            const code = (e as {code?: string})?.code ?? "save";
            this.errorCode = code;
            this.error = this.spellingEntries ? "评价已保存，拼写结果暂未写入。可立即重试，或稍后从首页继续。" : fallback;
            if (code === "stale" || code === "conflict") {
                this.attempt = this.spellingEntries = null;
                this.phase = "error";
                this.error = code === "stale" ? "学习状态已发生变化，请返回首页查看最新进度。" : "词书、单词或学习记录已变化，无法继续本组。已保存的评价会保留。";
            } else if (code === "timezone") {
                this.error = "无法读取当前系统时区，请检查时区设置后重试。";
            }
            if (this.phase === "loadingWords" || this.spellingEntries) this.phase = "error";
        } finally {
            this.pending = false;
            this.emit();
        }
    }
    start(bookId: string, mode: Mode, newLimit = 10, reviewLimit = 20, replace: Ticket | null = null) {
        return this.open(() => this.service.start(bookId, mode, newLimit, reviewLimit, replace));
    }
    resume(ticket: Ticket) {
        return this.open(() => this.service.resume(ticket));
    }
    private async open(load: () => Promise<SessionStart>) {
        if (this.blocked || !["idle", "cancelled", "completed", "emptyQueue", "error"].includes(this.phase)) return;
        this.reset();
        this.phase = "loadingWords";
        await this.run(async () => {
            const {cards, ticket, group} = await load();
            if (!group || !ticket) {
                this.phase = "emptyQueue";
                return;
            }
            this.ticket = ticket;
            this.timezone = group.timezone;
            this.bookName = group.bookName;
            this.cards = group.queue.map(index => cards[index]);
            this.index = group.index;
            this.revealed = group.revealed;
            this.cardPage = group.cardPage;
            this.expressionOrder = group.expressionOrder;
            this.readingOrder = group.readingOrder;
            group.items.forEach((item, index) => {
                if (!item.log) return;
                const card = cards[index];
                this.outcomes.set(item.id, {
                    card, rating: item.log.rating, logId: item.log.id,
                    mastered: card.expectedProgress?.state === "suspended",
                    retryCount: item.retryCount, didLapse: item.didLapse, spelling: null
                });
            });
            await this.showPosition(group.spelling);
        }, "无法加载学习队列，请重试。");
    }
    private async showPosition(saved: SpellingCheckpoint | null = null) {
        if (this.card) {
            this.phase = this.outcomes.has(this.card.word.id) ? "flashcardRetry" : "flashcard";
            return;
        }
        const candidates = [...this.outcomes.values()].filter(o => !o.mastered).map(o => o.card);
        this.spelling = new SpellingSession(candidates, questions => {
            const order = questions[0]?.direction === "expressionToReading" ? this.readingOrder : this.expressionOrder;
            const positions = new Map(order.map((id, i) => [id, i]));
            return questions.sort((a, b) => (positions.get(a.wordId) ?? 0) - (positions.get(b.wordId) ?? 0));
        });
        if (saved) this.spelling.restore(saved);
        if (this.spelling.phase === "completed" && this.ticket) {
            this.spellingEntries = [];
            await this.finishSpelling();
        } else this.syncSpellingPhase();
    }
    private get activeCard() {
        return !this.blocked && !this.attempt && (this.phase === "flashcard" || this.phase === "flashcardRetry") ? this.card : null;
    }
    async reveal() {
        const card = this.activeCard;
        if (!card || this.revealed) return;
        await this.run(async () => {
            await this.persist({kind: "reveal", wordId: card.word.id});
            this.revealed = true;
        });
    }
    async page(direction: -1 | 1) {
        const card = this.activeCard;
        const page = this.cardPage + direction;
        if (!card || !this.revealed || (card.word.conjugation?.forms.length ?? 0) < 2 || page < 0 || page > 1) return;
        await this.run(async () => {
            await this.persist({kind: "page", wordId: card.word.id, page});
            this.cardPage = page;
        });
    }
    async toggleFavorite() {
        const card = this.activeCard;
        if (!card) return;
        await this.run(async () => {
            const change = await this.persist({kind: "favorite", wordId: card.word.id, expected: card.isFavorite});
            if (change.favorite !== null) card.isFavorite = change.favorite;
        }, "收藏状态保存失败，请重试。");
    }
    rateFormal(rating: Rating) { return this.rate(rating, false); }
    rateReinforcement(rating: Rating) { return this.rate(rating, true); }
    private async rate(rating: Rating, retry: boolean) {
        const card = this.activeCard;
        if (!card || !this.revealed || retry !== (this.phase === "flashcardRetry")) return;
        this.attempt = {kind: "rate", wordId: card.word.id, rating, now: this.clock(), retry};
        await this.retryRating();
    }
    async retryRating() {
        const card = this.card;
        const action = this.attempt;
        if (!card || !action) return;
        await this.run(async () => {
            const {formal, mastery} = await this.persist(action);
            if (formal) {
                card.expectedProgress = formal.progress;
                this.outcomes.set(action.wordId, {
                    card, rating: action.rating, logId: formal.logId, mastered: formal.progress.state === "suspended",
                    retryCount: 0, didLapse: formal.didLapse, spelling: null
                });
            } else {
                const outcome = this.outcomes.get(action.wordId);
                if (!action.retry || !outcome) throw {code: "conflict"};
                outcome.retryCount++;
                if (mastery) {
                    card.expectedProgress = mastery;
                    outcome.mastered = true;
                }
            }
            if (action.rating === "again" && card.expectedProgress?.state !== "suspended") this.cards.push(card);
            this.attempt = null;
            this.index++;
            this.revealed = false;
            this.cardPage = 0;
            await this.showPosition();
        });
    }
    returnToCard() {
        if (this.pending || !this.attempt) return;
        this.attempt = this.error = this.errorCode = null;
        this.emit();
    }
    private syncSpellingPhase() {
        const phase = this.spelling?.phase;
        this.phase = phase === "expression" ? "spellingExpression" : phase === "reading" ? "spellingReading" : "summary";
    }
    input(value: string) {
        if (this.spelling && !this.spelling.locked && !this.blocked) {
            this.spelling.answer = value;
            this.emit();
        }
    }
    hint(composing = false) { return this.spell(true, composing); }
    spellingEnter(composing = false) { return this.spell(false, composing); }
    private async spell(hint: boolean, composing: boolean) {
        const s = this.spelling;
        if (this.blocked || composing || !s || !["spellingExpression", "spellingReading"].includes(this.phase)) return;
        if (hint ? !s.canHint || s.hint : !s.locked && !s.answer.trim()) return;
        await this.run(async () => {
            const before = s.checkpoint();
            const draft = s.answer;
            if (hint) s.revealHint();
            else if (s.enter() === "completed") {
                this.spellingEntries = [...s.results].map(([wordId, r]) => {
                    const outcome = this.outcomes.get(wordId);
                    if (!outcome || outcome.mastered) throw {code: "conflict"};
                    outcome.spelling = r;
                    return {
                        wordId, logId: outcome.logId, typedAnswer: r.lastTypedAnswer,
                        expectedAnswer: r.lastExpectedAnswer, questionDirectionRawValue: r.lastQuestionDirectionRawValue,
                        readingWrongCount: r.reading.wrongCount, spellingWrongCount: r.expression.wrongCount
                    };
                });
                await this.finishSpelling();
                return;
            }
            try {
                await this.persist({kind: "spell", state: s.checkpoint()});
                this.syncSpellingPhase();
            } catch (e) {
                s.restore(before);
                s.answer = draft;
                throw e;
            }
        });
    }
    private async finishSpelling() {
        if (!this.spellingEntries) return;
        await this.persist({kind: "complete", entries: this.spellingEntries});
        this.spellingEntries = null;
        this.phase = "summary";
    }
    async retrySpelling() {
        if (this.spellingEntries) await this.run(() => this.finishSpelling());
    }
    requestExit(leave: () => void = () => {}) {
        if (this.pending) return;
        if (["idle", "cancelled", "completed", "emptyQueue", "summary", "error"].includes(this.phase)) {
            this.cancel();
            leave();
            return;
        }
        this.leave = leave;
        this.exitDialog = true;
        this.emit();
    }
    continueLearning() { this.exitDialog = false; this.leave = null; this.emit(); }
    confirmExit() {
        if (!this.exitDialog || this.pending) return;
        const leave = this.leave;
        this.cancel();
        leave?.();
    }
    showHelp() { if (!this.blocked) { this.helpDialog = true; this.emit(); } }
    closeHelp() { this.helpDialog = false; this.emit(); }
    finishOnce() {
        if (this.phase !== "summary" || this.didFinish || this.blocked) return;
        this.didFinish = true;
        this.phase = "completed";
        this.emit();
        this.completed();
    }
    cancel() {
        if (this.pending) return;
        this.reset();
        this.phase = "cancelled";
        this.emit();
    }
    private reset() {
        this.cards = [];
        this.index = this.cardPage = 0;
        this.timezone = this.bookName = "";
        this.expressionOrder = this.readingOrder = [];
        this.revealed = this.exitDialog = this.helpDialog = this.didFinish = false;
        this.error = this.errorCode = null;
        this.ticket = this.attempt = this.spellingEntries = this.spelling = this.leave = null;
        this.outcomes.clear();
    }
    private summary(): Summary { const list = [...this.outcomes.values()].sort((a, b) => a.card.word.expression.localeCompare(b.card.word.expression, "ja", { numeric: true })); const empty = { totalCount: 0, firstAttemptCorrectCount: 0, retryCorrectCount: 0, usedHintCount: 0 }; return { total: list.length, newCount: list.filter(o => o.card.kind === "newWord").length, lapseCount: list.filter(o => o.didLapse).length, forgotten: list.filter(o => o.rating === "again" && !o.mastered).length, fuzzy: list.filter(o => o.rating === "hard" && !o.mastered).length, known: list.filter(o => o.rating === "good" && !o.mastered).length, mastered: list.filter(o => o.mastered).length, expression: this.spelling?.roundSummary("expression") ?? empty, reading: this.spelling?.roundSummary("reading") ?? empty, outcomes: list }; }
}
