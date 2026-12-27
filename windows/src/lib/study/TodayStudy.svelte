<script lang="ts">
import { onMount, tick } from "svelte";
import { studyService } from "$lib/services/study";
import HomeDashboard from "./HomeDashboard.svelte";
import KeyboardHelp from "../product/KeyboardHelp.svelte";
import type { Mode, Rating, Ticket } from "./types.ts";
import { StudySessionController } from "./controller.ts";
import type { ViewState } from "./controller.ts";
import { CompositionGuard, dispatchKey, modifierLabel } from "./keyboard.ts";
import type { Platform, Command } from "./keyboard.ts";
import StudyCard from "./StudyCard.svelte";
import SpellingCard from "./SpellingCard.svelte";
import StudySummary from "./StudySummary.svelte";
import StudyDialog from "./StudyDialog.svelte";
let { registerLeaveGuard, manageBooks }: {
    manageBooks: () => void;
    registerLeaveGuard: (guard: ((leave: () => void) => void) | null) => void;
} = $props();
let view = $state<ViewState>({ phase: "idle", card: null, index: 0, total: 0, revealed: false, cardPage: 0, pending: false, error: null, errorCode: null, retryKind: null, exitDialog: false, helpDialog: false, question: null, answer: "", locked: false, feedback: null, hint: false, requeued: false, summary: null, timezone: "", bookName: "" });
let dashboard = $state<HomeDashboard>();
let platform = $state<Platform>("windows");
let composing = $state(false);
const ime = new CompositionGuard();
const controller = new StudySessionController(studyService, next => { view = structuredClone(next); });
const home = $derived(["idle", "cancelled", "completed"].includes(view.phase));

async function start(bookId: string, mode: Mode, newLimit: number, reviewLimit: number, replace: Ticket | null) {
    await controller.start(bookId, mode, newLimit, reviewLimit, replace);
    await tick();
    document.getElementById("study-title")?.focus();
}
async function resume(ticket: Ticket) {
    await controller.resume(ticket);
    await tick();
    if (!view.question || view.locked) document.getElementById("study-title")?.focus();
}
function rate(rating: Rating) { if (view.phase === "flashcard")
    void controller.rateFormal(rating);
else if (view.phase === "flashcardRetry")
    void controller.rateReinforcement(rating); }
function exit(leave?: () => void) { controller.requestExit(leave); }
function compositionStart() { ime.start(); composing = true; }
function compositionEnd() { ime.end(); composing = false; }
function execute(command: Command) {
    if (home && command.kind !== "help") {
        dashboard?.command(command);
        return;
    }
    switch (command.kind) {
    case "help": controller.showHelp(); break;
    case "pagePrevious": controller.page(-1); break;
    case "pageNext": controller.page(1); break;
    case "reveal":
        controller.reveal();
        break;
    case "formalRating":
        void controller.rateFormal(command.rating);
        break;
    case "reinforcementRating":
        void controller.rateReinforcement(command.rating);
        break;
    case "favorite":
        void controller.toggleFavorite();
        break;
    case "exit":
        exit();
        break;
    case "hint":
        controller.hint(ime.active);
        break;
    case "spellingEnter":
        void controller.spellingEnter(ime.active);
        break;
    case "finish":
        controller.finishOnce();
        break;
} }
function keydown(event: KeyboardEvent) {
    const target = event.target as HTMLElement | null;
    if ((home || view.phase === "summary") && event.key === "Enter" && target?.closest("button,a,summary")) return;
    const command = dispatchKey(event, {
        phase: view.phase, platform, revealed: view.revealed,
        editing: !!target?.closest("input,textarea,select,[contenteditable=true]"),
        spellingInput: target?.id === "study-answer", searchFocused: target?.id === "study-home-search",
        composing: ime.active, dialog: !!document.querySelector("dialog[open]"),
        pending: view.pending || !!view.retryKind,
        hasSecondaryPage: (view.card?.word.conjugation?.forms.length ?? 0) > 1
    });
    if (command) {
        event.preventDefault();
        execute(command);
    }
}
onMount(() => {
    platform = navigator.platform.toLowerCase().includes("mac") ? "mac" : "windows";
    registerLeaveGuard(leave => { if (home) leave(); else exit(leave); });
    return () => registerLeaveGuard(null);
});
</script>
<svelte:window onkeydown={keydown} />
{#if home}
 <HomeDashboard bind:this={dashboard} {start} {resume} {manageBooks} modifier={modifierLabel(platform)} help={()=>controller.showHelp()} />
{:else}
 <header class="page-heading">
    <div><h1 id="study-title" tabindex="-1">今日学习</h1><p class="muted">{view.bookName || "本组学习"}</p></div>
    <div class="header-actions">
        <button onclick={()=>exit()} disabled={view.pending}>返回首页</button>
        <button onclick={()=>controller.showHelp()} disabled={view.pending}>快捷键帮助</button>
    </div>
 </header>
 {#if view.error}<div class="error" role="alert"><p>{view.error}</p>{#if view.retryKind==="rating"}<div class="retry"><button onclick={()=>{void controller.retryRating();}} disabled={view.pending}>重试保存</button><button onclick={()=>controller.returnToCard()} disabled={view.pending}>返回卡片</button></div>{:else if view.retryKind==="spelling"}<div class="retry"><button onclick={()=>{void controller.retrySpelling();}} disabled={view.pending}>重试保存</button><button onclick={()=>exit()} disabled={view.pending}>稍后重试</button></div>{:else if view.phase==="error"}<button onclick={()=>exit()} disabled={view.pending}>返回首页</button>{/if}</div>{/if}
 {#if view.phase==="flashcard"||view.phase==="flashcardRetry"}<StudyCard state={view} reveal={()=>controller.reveal()} {rate} favorite={()=>{void controller.toggleFavorite();}} page={direction=>controller.page(direction)} />
 {:else if view.phase==="spellingExpression"||view.phase==="spellingReading"}<SpellingCard state={view} input={value=>controller.input(value)} hint={()=>controller.hint(ime.active)} submit={()=>{void controller.spellingEnter(ime.active);}} compositionstart={compositionStart} compositionend={compositionEnd} {composing} hintKeys={`${modifierLabel(platform)}+Shift+H`} />
 {:else if view.phase==="summary"&&view.summary}<StudySummary summary={view.summary} finish={()=>controller.finishOnce()} />
 {:else if view.phase==="loadingWords"}<p role="status">正在加载本组单词…</p>
 {:else if view.phase==="emptyQueue"}<section class="empty" role="status"><h2>当前没有可学习的单词</h2><p>本词书没有符合当前学习模式的单词。</p><button onclick={()=>exit()}>返回首页</button></section>{/if}
 {#if view.pending}<p class="saving" role="status">正在保存…</p>{/if}
{/if}
<StudyDialog open={view.exitDialog} title="暂停本组学习？" onclose={()=>controller.continueLearning()}><p>下次可从首页继续当前题目。未提交的输入不会保留。</p><div class="dialog-actions"><button onclick={()=>controller.continueLearning()}>继续学习</button><button onclick={()=>controller.confirmExit()}>暂停本组</button></div></StudyDialog>
<StudyDialog open={view.helpDialog} title="快捷键帮助" onclose={()=>controller.closeHelp()}><KeyboardHelp /><div class="dialog-actions"><button onclick={()=>controller.closeHelp()}>关闭</button></div></StudyDialog>
<style>
.page-heading{display:flex;justify-content:space-between;gap:14px;align-items:center;margin-bottom:18px;flex-shrink:0;}.page-heading p{font-size:13px;margin-top:4px;}.header-actions{display:flex;gap:8px;flex-wrap:wrap;}
.error{padding:14px;border:1px solid var(--danger);border-radius:8px;color:var(--danger);margin-bottom:14px;overflow-wrap:anywhere;}.retry,.dialog-actions{display:flex;gap:10px;justify-content:flex-end;margin-top:18px;}.saving{font-size:12px;color:var(--text-secondary);padding-top:8px;}.empty{margin:auto;text-align:center;display:flex;flex-direction:column;gap:18px;}@media(max-width:800px){.page-heading{align-items:flex-start;}.header-actions{max-width:130px;justify-content:flex-end;}.header-actions button{padding:6px 8px;font-size:12px;}}
</style>
