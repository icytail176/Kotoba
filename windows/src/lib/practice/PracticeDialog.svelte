<script lang="ts">
    import { tick } from "svelte";
    import type { ReadState } from "../vocabulary/state.ts";
    import StudyDialog from "../study/StudyDialog.svelte";
    import { batch, counts, directions, groupLimit, labels, type Filter, type Entry, type Prompt } from "./history.ts";
    import PracticeRound from "./PracticeRound.svelte";
    import { CompositionGuard } from "../study/keyboard.ts";

    let { title, result, close, retry }: {
        title: string; result: ReadState<Entry[]>; close: () => void; retry: () => void;
    } = $props();
    let filter = $state<Filter>("mixed");
    let page = $state(0);
    let round = $state.raw<Prompt[] | null>(null);
    let startButton = $state<HTMLButtonElement>();
    let list = $state<HTMLOListElement>();
    const ime = new CompositionGuard();
    const totals = $derived(counts(result.data ?? []));
    const pages = $derived(Math.ceil(totals[filter] / groupLimit));
    const prompts = $derived(batch(result.data ?? [], filter, page));
    function select(category: Filter, index: number) {
        filter = category;
        page = index;
        if (list) list.scrollTop = 0;
    }
    async function returnToList() {
        round = null;
        await tick();
        startButton?.focus();
    }
    function dismiss() {
        if (!ime.active) close();
    }
</script>

<StudyDialog open wide {title} onclose={dismiss}>
    <div class="subhead">
        <p class="muted">仅练习，不计入正式学习，也不会改变复习时间。</p>
        <button onclick={dismiss}>{round ? "退出练习" : "关闭"}</button>
    </div>
    {#if result.status === "loading"}
        <p role="status">正在读取错词…</p>
    {:else if result.status === "error"}
        <p role="alert">无法读取错词记录，请重试。</p><button onclick={retry}>重试</button>
    {:else if !totals.mixed}
        <p role="status">暂无可练的错词。已熟练、已重置或归档的词会自动排除。</p>
    {:else if round}
        <PracticeRound questions={round} {ime} {returnToList} {close} />
    {:else}
        <div class="filters" role="group" aria-label="练习类型">
            {#each ["mixed", ...directions] as category}
                {@const key = category as Filter}
                <button aria-pressed={key===filter} disabled={!totals[key]} onclick={()=>select(key,0)}>
                    {labels[key]} {totals[key]}
                </button>
            {/each}
        </div>
        <ol bind:this={list} aria-label="本组词单">
            {#each prompts as {entry, direction} (entry.word.id)}
                <li>
                    <div>
                        <strong lang="ja">{entry.word.expression}</strong>
                        <p class="muted"><span lang="ja">{entry.word.reading}</span> · {entry.word.meaningChinese}</p>
                    </div>
                    <span class="direction">{labels[direction]}</span>
                    <span class="muted">出错 {entry.mistakes[filter].count} 次</span>
                </li>
            {/each}
        </ol>
        <div class="footer">
            {#if pages>1}
                <button disabled={page===0} onclick={()=>select(filter,page-1)}>上一组</button>
                <span role="status">第 {page+1} / {pages} 组</span>
                <button disabled={page+1>=pages} onclick={()=>select(filter,page+1)}>下一组</button>
            {/if}
            <button class="start" bind:this={startButton} onclick={()=>round=prompts}>开始练习（{prompts.length} 词）</button>
        </div>
    {/if}
</StudyDialog>
<style>
    .subhead,.filters,.footer { display:flex; flex-wrap:wrap; align-items:center; gap:8px; }
    .subhead { justify-content:space-between; margin-bottom:18px; }
    .subhead p,.muted { font-size:13px; }
    [aria-pressed="true"] { color:var(--accent); border-color:var(--accent); background:var(--surface-secondary); font-weight:650; }
    ol { max-height: min(42dvh,370px); overflow:auto; padding:0 6px; margin:16px 0; }
    li { display:grid; grid-template-columns:minmax(0,1fr) auto auto; gap:12px; align-items:center; padding:12px 0; border-bottom:1px solid var(--border); overflow-wrap:anywhere; }
    li strong { font-size:17px; }
    .direction { font-size:12px; padding:3px 8px; background:var(--surface-secondary); border-radius:6px; color:var(--accent); }
    button.start,button.start:hover { margin-left:auto; background:var(--accent); color:var(--surface); }
</style>
