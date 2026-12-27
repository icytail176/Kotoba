<script lang="ts">
import PracticeEntry from "../practice/PracticeEntry.svelte";
import { onMount, tick } from "svelte";
import { vocabularyService } from "$lib/services/vocabulary";
import { studyService } from "$lib/services/study";
import type { WordBookSummary } from "$lib/types/vocabulary";
import {productService} from "../product/service.ts";
import type {AppSettings} from "../product/types.ts";
import Forecast from "../product/Forecast.svelte";
import HomeExtras from "../product/HomeExtras.svelte";
import KeyboardHelp from "../product/KeyboardHelp.svelte";
import type { Availability, Mode, Rating, Notice } from "./types.ts";
import { StudySessionController } from "./controller.ts";
import type { ViewState } from "./controller.ts";
import { CompositionGuard, dispatchKey, modifierLabel } from "./keyboard.ts";
import type { Platform, Command } from "./keyboard.ts";
import StudyCard from "./StudyCard.svelte";
import SpellingCard from "./SpellingCard.svelte";
import StudySummary from "./StudySummary.svelte";
import StudyDialog from "./StudyDialog.svelte";
import HomeSearch from "./HomeSearch.svelte";
import type { SearchHandle } from "./HomeSearch.svelte";
let { registerLeaveGuard }: {
    registerLeaveGuard: (guard: ((leave: () => void) => void) | null) => void;
} = $props();
let view = $state<ViewState>({ phase: "idle", card: null, index: 0, total: 0, revealed: false, cardPage: 0, pending: false, error: null, errorCode: null, retryKind: null, exitDialog: false, helpDialog: false, question: null, answer: "", locked: false, feedback: null, hint: false, requeued: false, summary: null, timezone: "", bookName: "" });
let books = $state<WordBookSummary[]>([]);
let bookId = $state("");
let availability = $state<Availability | null>(null);
let homeError = $state<string | null>(null);
let loading = $state(true);
let settings:AppSettings|null=null;
let preferencesPending=$state(false);
let revision=$state(0);
let newLimit = $state(10);
let reviewLimit = $state(20);
let platform = $state<Platform>("windows");
let composing = $state(false);
let availabilityGeneration = 0;
let alive = true;
let searchHandle: SearchHandle | null = null;
const ime = new CompositionGuard();
let paused = $state<Notice | null>(null);
let decision = $state<{ notice: Notice; mode: Mode | null } | null>(null);
let discarding = $state(false);
const controller = new StudySessionController(studyService, next => { view = structuredClone(next); }, undefined, () => { void refreshHome(); });
const home = $derived(["idle", "cancelled", "completed"].includes(view.phase));
async function refreshHome() { const current = ++availabilityGeneration; loading = true; availability = null; homeError = null; try {
    const [result, notice] = await Promise.all([
        bookId ? studyService.availability(bookId) : null, studyService.notice()
    ]);
    if (alive && current === availabilityGeneration)
        { availability = result; paused = notice; revision++; }
}
catch (e) {
    if (alive && current === availabilityGeneration) {
        const error = e as {
            code?: string;
        };
        homeError = error?.code === "timezone" ? "无法读取当前系统时区，请检查时区设置后重试。" : "无法加载当前词书，请重试。";
    }
}
finally {
    if (alive && current === availabilityGeneration)
        loading = false;
} }
async function savePreferences(value:Partial<AppSettings>):Promise<boolean> {
 if(!settings||preferencesPending)return false;
 preferencesPending=true;
 try {settings=await productService.saveSettings({...settings,...value});newLimit=settings.dailyNewWordCount;reviewLimit=settings.dailyReviewWordCount;bookId=settings.selectedBookId??bookId;homeError=null;return true;}
 catch{newLimit=settings.dailyNewWordCount;reviewLimit=settings.dailyReviewWordCount;homeError="学习设置保存失败，请重试。";return false;}
 finally{preferencesPending=false;}
}
async function chooseBook(value:string){if(await savePreferences({selectedBookId:value}))await refreshHome();}
function saveCounts(){void savePreferences({dailyNewWordCount:Number.isFinite(newLimit)?newLimit:10,dailyReviewWordCount:Number.isFinite(reviewLimit)?reviewLimit:20});}

function start(mode: Mode) {
    if (!bookId || loading || preferencesPending || discarding || !availability) return;
    if (mode === "newWordsOnly" && !availability.newCount || mode === "dueReviewsOnly" && !availability.dueCount) return;
    if (paused) decision = {notice: paused, mode};
    else void begin(mode, null);
}
async function begin(mode: Mode, replace: Notice | null) {
    decision = null;
    await controller.start(bookId, mode,
        Number.isFinite(newLimit) ? Math.max(1, Math.min(100, Math.trunc(newLimit))) : 10,
        Number.isFinite(reviewLimit) ? Math.max(1, Math.min(200, Math.trunc(reviewLimit))) : 20,
        replace?.ticket ?? null);
    await tick();
    document.getElementById("study-title")?.focus();
}
async function resume(notice: Notice) {
    decision = null;
    await controller.resume(notice.ticket);
    await tick();
    if (!view.question || view.locked) document.getElementById("study-title")?.focus();
}
async function confirmDecision() {
    if (!decision || discarding) return;
    const {notice, mode} = decision;
    if (mode) return begin(mode, notice);
    discarding = true;
    decision = null;
    try {
        await studyService.discard(notice.ticket);
        await refreshHome();
    } catch {
        await refreshHome();
        homeError = "未能放弃本组，请核对最新进度后重试。";
    } finally {
        discarding = false;
    }
}
function rate(rating: Rating) { if (view.phase === "flashcard")
    void controller.rateFormal(rating);
else if (view.phase === "flashcardRetry")
    void controller.rateReinforcement(rating); }
function exit(leave: () => void = () => { void refreshHome(); }) { controller.requestExit(leave); }
function compositionStart() { ime.start(); composing = true; }
function compositionEnd() { ime.end(); composing = false; }
function execute(command: Command) { switch (command.kind) {
    case "help": controller.showHelp(); break;
    case "pagePrevious": controller.page(-1); break;
    case "pageNext": controller.page(1); break;
    case "start":
        start(command.mode);
        break;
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
    case "search":
        searchHandle?.focus();
        break;
    default: searchHandle?.command(command.kind);
} }
function keydown(event: KeyboardEvent) { const target = event.target as HTMLElement | null;
    if (view.phase === "summary" && event.key === "Enter" && target?.closest("button")) return;
    const editing = !!target?.closest("input,textarea,select,[contenteditable=true]"); const command = dispatchKey(event, { phase: view.phase, editing, spellingInput: target?.id === "study-answer", composing: ime.active, dialog: !!document.querySelector("dialog[open]"), pending: view.pending || preferencesPending || !!view.retryKind, revealed: view.revealed, platform, hasSecondaryPage: (view.card?.word.conjugation?.forms.length??0)>1, searchFocused: target?.id === "study-home-search" }); if (command) {
    event.preventDefault();
    execute(command);
} }
onMount(() => { platform = navigator.platform.toLowerCase().includes("mac") ? "mac" : "windows"; registerLeaveGuard(leave => { if (home) {
    leave();
    return;
} exit(leave); }); void Promise.all([vocabularyService.listBooks(),productService.settings()]).then(async ([result,value])=>{if(!alive)return;books=result;settings=value;newLimit=value.dailyNewWordCount;reviewLimit=value.dailyReviewWordCount;bookId=books.find(b=>b.id===value.selectedBookId)?.id??books[0]?.id??"";if(bookId&&bookId!==value.selectedBookId)await savePreferences({selectedBookId:bookId});return refreshHome();}).catch(() => { if (alive) {
    loading = false;
    homeError = "无法加载词书，请重试。";
} }); const timer = setInterval(() => { if (home && !decision && !discarding)
    void refreshHome(); }, 30000); return () => { alive = false; availabilityGeneration++; clearInterval(timer); registerLeaveGuard(null); }; });
</script>
<svelte:window onkeydown={keydown} />
<header class="page-heading"><div><h1 id="study-title" tabindex="-1">今日学习</h1><p class="muted">{home?"选择当前词书，开始新词学习或到期复习。":view.bookName || "本组学习"}</p></div><div class="header-actions">{#if !home}<button onclick={()=>exit()} disabled={view.pending}>返回首页</button>{/if}<button onclick={()=>controller.showHelp()} disabled={view.pending} aria-label="快捷键帮助">快捷键帮助</button></div></header>
{#if home}
 <div class="dashboard-scroll"><div class="dashboard">
  {#if paused}
   {@const notice = paused}
   <aside class="resume" aria-label="上次学习">
    <div>
     {#if notice.valid}
      <strong>继续上次学习</strong>
      <p class="muted">{notice.bookName} · {notice.phase} · {notice.remaining ? `本轮还剩 ${notice.remaining} 题` : "本轮已答完"}</p>
     {:else}
      <strong>上次的学习进度已失效</strong>
      <p class="muted">词书、单词或学习记录已变化，无法继续本组。你可以清除暂停记录。</p>
     {/if}
    </div>
    <div class="header-actions">
     {#if notice.valid}<button class="continue" disabled={discarding || preferencesPending} onclick={()=>resume(notice)}>继续学习</button>{/if}
     <button disabled={discarding} onclick={()=>decision={notice, mode:null}}>{notice.valid ? "放弃本组" : "清除暂停记录"}</button>
    </div>
   </aside>
  {/if}
  <label for="current-wordbook">当前词书</label><select id="current-wordbook" value={bookId} onchange={e=>chooseBook(e.currentTarget.value)} disabled={!books.length||preferencesPending}>{#each books as book}<option value={book.id}>{book.name}</option>{/each}</select>
  <HomeSearch register={handle=>{searchHandle=handle;}} />
  {#if homeError}<div role="alert"><p>{homeError}</p><button onclick={()=>{void refreshHome();}}>重试</button></div>{/if}
  {#if loading}<p role="status">正在读取当前词书…</p>{:else if availability}<div class="metrics">{#each [["剩余新词",availability.newCount],["当前待复习",availability.dueCount],["词书总词数",availability.totalCount],["复习中",availability.reviewingCount],["已熟练",availability.masteredCount]] as [label,value]}<p><strong>{value}</strong><span>{label}</span></p>{/each}</div>{/if}
  <div class="group-settings"><label>每组新词 <input type="number" min="1" max="100" bind:value={newLimit} onchange={saveCounts} disabled={preferencesPending} aria-label="每组新词数量" /></label><label>每组复习 <input type="number" min="1" max="200" bind:value={reviewLimit} onchange={saveCounts} disabled={preferencesPending} aria-label="每组复习数量" /></label></div>
  <div class="entries"><button onclick={()=>start("newWordsOnly")} disabled={loading||preferencesPending||!availability?.newCount}>学习新词 <kbd>L</kbd></button><button onclick={()=>start("dueReviewsOnly")} disabled={loading||preferencesPending||!availability?.dueCount}>复习旧词 <kbd>R</kbd></button></div>
  {#if bookId}
   <PracticeEntry source={{kind:"book",bookId,period:"lastWeek"}} title={books.find(b=>b.id===bookId)?.name ?? "当前词书"} {revision} />
  {/if}
  <Forecast {bookId} {revision} /><HomeExtras {bookId} {revision} />
 </div></div>
{:else}
 {#if view.error}<div class="error" role="alert"><p>{view.error}</p>{#if view.retryKind==="rating"}<div class="retry"><button onclick={()=>{void controller.retryRating();}} disabled={view.pending}>重试保存</button><button onclick={()=>controller.returnToCard()} disabled={view.pending}>返回卡片</button></div>{:else if view.retryKind==="spelling"}<div class="retry"><button onclick={()=>{void controller.retrySpelling();}} disabled={view.pending}>重试保存</button><button onclick={()=>exit()} disabled={view.pending}>稍后重试</button></div>{:else if view.phase==="error"}<button onclick={()=>exit()} disabled={view.pending}>返回首页</button>{/if}</div>{/if}
 {#if view.phase==="flashcard"||view.phase==="flashcardRetry"}<StudyCard state={view} reveal={()=>controller.reveal()} {rate} favorite={()=>{void controller.toggleFavorite();}} page={direction=>controller.page(direction)} />
 {:else if view.phase==="spellingExpression"||view.phase==="spellingReading"}<SpellingCard state={view} input={value=>controller.input(value)} hint={()=>controller.hint(ime.active)} submit={()=>{void controller.spellingEnter(ime.active);}} compositionstart={compositionStart} compositionend={compositionEnd} {composing} hintKeys={`${modifierLabel(platform)}+Shift+H`} />
 {:else if view.phase==="summary"&&view.summary}<StudySummary summary={view.summary} finish={()=>controller.finishOnce()} />
 {:else if view.phase==="loadingWords"}<p role="status">正在加载本组单词…</p>
 {:else if view.phase==="emptyQueue"}<section class="empty" role="status"><h2>当前没有可学习的单词</h2><p>本词书没有符合当前学习模式的单词。</p><button onclick={()=>exit()}>返回首页</button></section>{/if}
 {#if view.pending}<p class="saving" role="status">正在保存…</p>{/if}
{/if}
<StudyDialog open={!!decision} title={decision?.mode ? "开始新的一组？" : "清除暂停记录？"} onclose={()=>decision=null}>
 {#if decision}
  {@const choice = decision}
  <p>{choice.mode ? "开始新组会替换上次的暂停记录。" : "清除后无法再从上次的位置继续。"}已保存的评价会保留。</p>
  <div class="dialog-actions">
   <button onclick={()=>decision=null}>取消</button>
   {#if choice.mode && choice.notice.valid}<button onclick={()=>resume(choice.notice)}>继续上次学习</button>{/if}
   <button onclick={confirmDecision}>{choice.mode ? "放弃并开始新组" : "确认清除"}</button>
  </div>
 {/if}
</StudyDialog>
<StudyDialog open={view.exitDialog} title="暂停本组学习？" onclose={()=>controller.continueLearning()}><p>下次可从首页继续当前题目。未提交的输入不会保留。</p><div class="dialog-actions"><button onclick={()=>controller.continueLearning()}>继续学习</button><button onclick={()=>controller.confirmExit()}>暂停本组</button></div></StudyDialog>
<StudyDialog open={view.helpDialog} title="快捷键帮助" onclose={()=>controller.closeHelp()}><KeyboardHelp /><div class="dialog-actions"><button onclick={()=>controller.closeHelp()}>关闭</button></div></StudyDialog>
<style>
.resume{display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:14px;padding:16px 18px;border:1px solid var(--border);border-left:4px solid var(--accent);border-radius:var(--radius);background:var(--surface);}
.resume p{margin-top:5px;font-size:13px;overflow-wrap:anywhere;}
.resume .continue{background:var(--accent);color:var(--surface);}
.page-heading{display:flex;justify-content:space-between;gap:14px;align-items:center;margin-bottom:18px;flex-shrink:0;}.page-heading p{font-size:13px;margin-top:4px;}.header-actions{display:flex;gap:8px;flex-wrap:wrap;}.dashboard-scroll{flex:1;min-height:0;overflow:auto;padding:4px;}.dashboard{max-width:900px;display:flex;flex-direction:column;gap:20px;padding-bottom:24px;}label{font-weight:600;}select{font:inherit;color:var(--text-primary);background:var(--surface);border:1px solid var(--border);border-radius:7px;padding:10px;width:100%;}.metrics{display:grid;grid-template-columns:repeat(auto-fit,minmax(110px,1fr));gap:10px;}.metrics p{display:flex;flex-direction:column;padding:16px;background:var(--surface);border:1px solid var(--border);border-radius:8px;}.metrics strong{font-size:26px;}.metrics span{font-size:12px;color:var(--text-secondary);}.group-settings{display:flex;gap:20px;flex-wrap:wrap;}.group-settings label{display:flex;align-items:center;gap:10px;}.group-settings input{width:85px;}.entries{display:grid;grid-template-columns:1fr 1fr;gap:12px;}.entries button{padding:18px;font-weight:600;}.entries button:first-child{background:var(--accent);color:var(--surface);}.error{padding:14px;border:1px solid var(--danger);border-radius:8px;color:var(--danger);margin-bottom:14px;overflow-wrap:anywhere;}.retry,.dialog-actions{display:flex;gap:10px;justify-content:flex-end;margin-top:18px;}.saving{font-size:12px;color:var(--text-secondary);padding-top:8px;}.empty{margin:auto;text-align:center;display:flex;flex-direction:column;gap:18px;}@media(max-width:800px){.page-heading{align-items:flex-start;}.header-actions{max-width:130px;justify-content:flex-end;}.header-actions button{padding:6px 8px;font-size:12px;}.metrics{grid-template-columns:repeat(3,minmax(0,1fr));}.metrics p{padding:10px;}.entries button{padding:14px;}}</style>
