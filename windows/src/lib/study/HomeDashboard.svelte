<script lang="ts">
    import { onMount, tick } from "svelte";
    import { studyService } from "$lib/services/study";
    import { vocabularyService } from "$lib/services/vocabulary";
    import type { WordBookSummary } from "$lib/types/vocabulary";
    import { practiceHistory } from "../services/practice.ts";
    import PracticeEntry from "../practice/PracticeEntry.svelte";
    import Forecast from "../product/Forecast.svelte";
    import HomeExtras from "../product/HomeExtras.svelte";
    import LearningLimits from "../product/LearningLimits.svelte";
    import { productService } from "../product/service.ts";
    import type { AppSettings } from "../product/types.ts";
    import DailyPlan from "./DailyPlan.svelte";
    import HomeSearch, { type SearchHandle } from "./HomeSearch.svelte";
    import StudyDialog from "./StudyDialog.svelte";
    import { dailyPlan, newCount, refreshDelay } from "./daily.ts";
    import type { Command } from "./keyboard.ts";
    import type { Availability, Mode, Notice, Ticket } from "./types.ts";

    let { start, resume, help, manageBooks, modifier }: {
        modifier: string;
        start: (id: string, mode: Mode, newLimit: number, reviewLimit: number, ticket: Ticket | null) => Promise<void>;
        resume: (ticket: Ticket) => Promise<void>;
        help: () => void;
        manageBooks: () => void;
    } = $props();

    let books = $state.raw<WordBookSummary[]>([]);
    let settings = $state.raw<AppSettings | null>(null);
    let bookId = $derived(settings?.selectedBookId ?? "");
    let title = $derived(books.find(book => book.id === bookId)?.name ?? "当前词书");
    let data = $state.raw<Availability | null>(null);
    let notice = $state.raw<Notice | null>(null);
    let plan = $derived(settings && dailyPlan(data, notice, settings));
    let error = $state("");
    let busy = $state(true);
    let draft = $state<AppSettings | null>(null);
    let choosing = $state(false);
    let quantity = $state(1);
    let summary = $state(false);
    let decision = $state<{notice:Notice; mode:Mode | null; count:number} | null>(null);
    let search: SearchHandle | null = null;
    let timer: ReturnType<typeof setTimeout>;
    let generation = 0;
    let alive = false;

    function schedule() {
        clearTimeout(timer);
        if (alive) timer = setTimeout(wake, refreshDelay(data, Date.now()));
    }
    function wake() {
        if (!alive || busy || !settings || !bookId) return;
        void refresh();
    }
    async function refresh() {
        const current = ++generation;
        clearTimeout(timer);
        try {
            const [result, paused] = await Promise.all([
                bookId ? studyService.availability(bookId) : null, studyService.notice()
            ]);
            if (!alive || current !== generation) return;
            // Never apply a pending quantity or replacement to a different local day.
            if (data && result && data.dayStart !== result.dayStart) {
                decision = null;
                choosing = false;
                summary = false;
            }
            data = result;
            notice = paused;
            error = "";
        } catch (e) {
            if (!alive || current !== generation) return;
            data = null;
            error = (e as {code?:string})?.code === "timezone"
                ? "无法读取当前系统时区，请检查时区设置后重试。" : "无法加载当前词书，请重试。";
        } finally {
            if (current === generation) schedule();
        }
    }
    async function load() {
        busy = true;
        error = "";
        try {
            const [result, value] = await Promise.all([vocabularyService.listBooks(), productService.settings()]);
            if (!alive) return;
            books = result;
            const selectedBookId = books.find(b => b.id === value.selectedBookId)?.id ?? books[0]?.id ?? null;
            settings = selectedBookId && selectedBookId !== value.selectedBookId
                ? await productService.saveSettings({...value, selectedBookId}) : {...value, selectedBookId};
            if (alive) await refresh();
        } catch {
            error = "无法加载词书或学习设置，请重试。";
        } finally { busy = false; }
    }
    onMount(() => {
        alive = true;
        void load();
        window.addEventListener("focus", wake);
        return () => {
            alive = false;
            generation++;
            clearTimeout(timer);
            window.removeEventListener("focus", wake);
        };
    });

    async function save(value: AppSettings) {
        if (busy) return;
        busy = true;
        generation++;
        clearTimeout(timer);
        try {
            const saved = await productService.saveSettings({...value});
            if (!alive) return;
            if (saved.selectedBookId !== bookId) data = null;
            settings = saved;
            draft = null;
            await refresh();
        } catch {
            error = "学习设置保存失败，原设置已保留。";
            schedule();
        } finally { busy = false; }
    }
    function switchBook(select: HTMLSelectElement) {
        const selectedBookId = select.value;
        select.value = bookId;
        if (settings && selectedBookId !== bookId) void save({...settings, selectedBookId});
        select.blur();
    }
    function begin(mode: Mode, count: number, ticket: Ticket | null = null) {
        if (!settings || !plan || !data || busy) return;
        if (mode === "newWordsOnly" ? !count : !plan.reviewGroup) return;
        choosing = false;
        if (!ticket && notice) {
            decision = {notice, mode, count};
            return;
        }
        void start(bookId, mode, count || settings.dailyNewWordCount,
            plan.reviewGroup || settings.dailyReviewWordCount, ticket);
    }
    function learn() {
        if (!settings || !plan?.maximum || busy || !data) return;
        if (!plan.choose) return begin("newWordsOnly", newCount(plan));
        quantity = Math.min(plan.maximum, settings.dailyNewWordCount);
        choosing = true;
        void tick().then(() => {
            const input = document.querySelector<HTMLInputElement>("#new-quantity");
            input?.focus();
            input?.select();
        });
    }
    function review() { begin("dueReviewsOnly", 0); }
    function discard() { if (notice) decision = {notice, mode:null, count:0}; }
    async function confirmDecision() {
        if (!decision || busy) return;
        const {notice: previous, mode, count} = decision;
        decision = null;
        if (mode) return begin(mode, count, previous.ticket);
        busy = true;
        try {
            await studyService.discard(previous.ticket);
            await refresh();
        } catch {
            await refresh();
            error = "未能清除暂停记录，请核对最新进度后重试。";
        } finally { busy = false; }
    }
    function primary() {
        if (busy || !plan || (!data && bookId)) return;
        switch (plan.recommendation) {
            case "resume": if (notice) void resume(notice.ticket); break;
            case "checkGroup": discard(); break;
            case "review": review(); break;
            case "learn": case "chooseCount": learn(); break;
            case "later": case "completed": summary = true; break;
            default: manageBooks();
        }
    }
    export function command(value: Command) {
        if (value.kind === "search") search?.focus();
        else if (value.kind === "start") value.mode === "newWordsOnly" ? learn() : review();
        else if (value.kind === "primary") primary();
        else search?.command(value.kind);
    }
</script>

<div class="scroll">
    <div class="dashboard">
        <header>
            <h1 id="study-title" tabindex="-1">今日学习</h1>
            <select aria-label="当前词书" id="current-wordbook" value={bookId}
                onchange={e=>switchBook(e.currentTarget)} disabled={!books.length || busy}>
                {#each books as book}<option value={book.id}>{book.name}</option>{/each}
            </select>
            <HomeSearch {modifier} register={handle=>search=handle} />
            <button class="help" onclick={help} title="快捷键帮助" aria-label="快捷键帮助">?</button>
        </header>
        {#if error && !draft}
            <div role="alert">{error} <button onclick={load} disabled={busy}>重试</button></div>
        {/if}
        {#if data && plan}
            <DailyPlan {data} {plan} {notice} {learn} {review} {discard} {primary} disabled={busy}
                configure={()=>{ if (settings) { error = ""; draft = {...settings}; } }} />
            <PracticeEntry source={{kind:"book",bookId,period:"lastWeek"}} {title} revision={data.dayStart} />
            <div class="extras">
                {#key data.dayStart}<HomeExtras {bookId} />{/key}
                <Forecast {bookId} revision={data.dayStart} />
                <section class="overview">
                    <h2>词书概览</h2>
                    <dl>
                        {#each [["总词数",data.totalCount],["剩余新词",data.newCount],["复习中",data.reviewingCount],["已熟练",data.masteredCount]] as [label,value]}
                            <div><dt class="muted">{label}</dt><dd>{value}</dd></div>
                        {/each}
                    </dl>
                </section>
            </div>
        {:else if busy}
            <p role="status">正在读取当前词书…</p>
        {:else if !error}
            <section><h2>请先选择词书</h2><button onclick={manageBooks}>管理词书 <kbd>Enter</kbd></button></section>
        {/if}
    </div>
</div>

<StudyDialog open={!!draft} title="调整学习计划" onclose={()=>{if (!busy) { draft=null; error=""; }}}>
    {#if draft}
        <form onsubmit={event=>{event.preventDefault(); if(draft) void save(draft);}}>
            <LearningLimits bind:values={draft} disabled={busy} />
            {#if error}<p role="alert">{error}</p>{/if}
            <div class="actions">
                <button type="button" onclick={()=>{draft=null; error="";}} disabled={busy}>取消</button>
                <button type="submit" disabled={busy}>保存学习计划</button>
            </div>
        </form>
    {/if}
</StudyDialog>
<StudyDialog open={choosing} title={plan?.goal === null ? "自选新词数量" : "加学新词"} onclose={()=>choosing=false}>
    {#if plan && choosing}
        <form onsubmit={event=>{event.preventDefault(); if(plan) begin("newWordsOnly", newCount(plan, quantity));}}>
            <label>本组学习 <input id="new-quantity" type="number" min="1" max={plan.maximum} required bind:value={quantity} /> 个新词</label>
            <p class="muted">本组最多 {plan.maximum} 个，不改变学习计划。</p>
            <div class="actions">
                <button type="button" onclick={()=>choosing=false}>取消</button>
                <button type="submit" disabled={!newCount(plan, quantity)}>开始学习</button>
            </div>
        </form>
    {/if}
</StudyDialog>
<StudyDialog open={!!decision} title={decision?.mode ? "开始新的一组？" : "清除暂停记录？"} onclose={()=>decision=null}>
    {#if decision}
        {@const choice = decision}
        <p>{choice.notice.bookName} · {choice.notice.phase}</p>
        <p>{choice.mode ? "开始新组会替换上次的暂停记录。" : "清除后无法再从上次的位置继续。"}已保存的评价会保留。</p>
        <div class="actions">
            <button onclick={()=>decision=null}>取消</button>
            {#if choice.mode && choice.notice.valid}<button onclick={()=>resume(choice.notice.ticket)}>继续上次学习</button>{/if}
            <button onclick={confirmDecision}>{choice.mode ? "放弃并开始新组" : "确认清除"}</button>
        </div>
    {/if}
</StudyDialog>
<StudyDialog open={summary} title="今日小结" onclose={()=>summary=false}>
    {#if data && plan}
        <h3>{title}</h3>
        <p>新学 {data.learned} 个词{plan.extra ? "，其中加学 " + plan.extra + " 个" : ""}，正式复习 {data.reviews} 次。</p>
        <p>今天评为「忘记」{data.forgotten} 次，连续学习 {data.streak} 天（所有词书）。</p>
        {#if summary}
            {#await practiceHistory({kind:"book",bookId,period:"today"})}
                <p role="status">正在读取今日错词…</p>
            {:then entries}
                <p>今日可练错词 {entries.length} 个。</p>
            {:catch}
                <p role="alert">无法读取今日错词，请稍后再试。</p>
            {/await}
        {/if}
        <div class="actions"><button onclick={()=>summary=false}>关闭</button></div>
    {/if}
</StudyDialog>

<style>
    .scroll{flex:1;min-height:0;overflow:auto;padding:5px;}
    .dashboard{max-width:1160px;margin:0 auto;display:grid;grid-template-columns:minmax(0,1fr);gap:16px;padding-bottom:18px;}
    header{display:grid;grid-template-columns:auto minmax(110px,1fr) minmax(145px,220px) auto;gap:10px;align-items:center;}
    select{width:100%;max-width:250px;min-width:0;height:38px;font:inherit;color:var(--text-primary);background:var(--surface);border:1px solid var(--border);border-radius:7px;padding:8px;}
    .help{width:36px;height:36px;font-weight:650;color:var(--text-secondary);padding:0;}
    .extras{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:16px;}
    .overview{grid-column:1/-1;border-radius:var(--radius);border:1px solid var(--border);background:var(--surface);padding:18px;}
    .overview h2{font-size:17px;}
    dl{display:grid;grid-template-columns:repeat(4,1fr);gap:10px;margin:12px 0 0;}
    dt{font-size:13px;}dd{margin:2px 0 0;font-size:20px;font-weight:650;}
    [role=alert]{color:var(--danger);}
    .actions{display:flex;flex-wrap:wrap;gap:10px;justify-content:flex-end;margin-top:20px;}
    form p,h3+p,p+p{margin-top:10px;}
    input{width:82px;}
    @media(min-width:1320px){
        .extras{grid-template-columns:1fr 1.1fr .7fr;}.overview{grid-column:auto;}dl{grid-template-columns:repeat(2,1fr);gap:18px;}
    }
    @media(max-width:965px){
        .extras{grid-template-columns:minmax(0,1fr);}
        .dashboard{gap:12px;}header{grid-template-columns:auto minmax(100px,1fr) 145px auto;gap:8px;}
    }
</style>
