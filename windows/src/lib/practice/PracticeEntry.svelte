<script lang="ts">
    import { onDestroy } from "svelte";
    import { practiceHistory } from "../services/practice.ts";
    import { LatestRead, type ReadState } from "../vocabulary/state.ts";
    import { counts, type Entry, type Period, type Source } from "./history.ts";
    import PracticeDialog from "./PracticeDialog.svelte";

    let { source, title, revision = 0 }: {
        source: Source; title: string; revision?: number;
    } = $props();
    let period = $state<Period | null>(null);
    let open = $state(false);
    let result = $state.raw<ReadState<Entry[]>>({status:"loading",data:null});
    const read = new LatestRead<Entry[]>(value => { result = value; });
    const totals = $derived(counts(result.data ?? []));
    const selected = $derived(period ?? (source.kind === "book" ? source.period : "lastWeek"));
    const periodName = $derived(selected === "today" ? "今天" : "近 7 天");
    const request = $derived(source.kind === "book" ? {...source, period:selected} : source);

    function load() {
        const value = request;
        return read.run(() => practiceHistory(value));
    }
    $effect(() => {
        // The home timer must never replace the snapshot of an active round.
        if (open || source.kind === "word") return;
        void revision;
        void load();
    });
    onDestroy(() => read.dispose());
    function show() {
        open = true;
        void load();
    }
</script>

{#if source.kind === "book"}
    <section aria-label="错词强化">
        <div class="row">
            <h2>错词强化</h2>
            <div class="period" role="group" aria-label="错词范围">
                <button aria-pressed={selected==="lastWeek"} onclick={()=>period="lastWeek"}>近 7 天</button>
                <button aria-pressed={selected==="today"} onclick={()=>period="today"}>今天</button>
            </div>
        </div>
        <div class="row">
            {#if result.status === "error"}
                <p role="alert">无法读取错词记录。</p><button onclick={load}>重试</button>
            {:else if result.status === "loading"}
                <p role="status">正在读取错词…</p>
            {:else if totals.mixed}
                <div>
                    <strong>{periodName}有 {totals.mixed} 个词可练</strong>
                    <p class="muted">词义 {totals.meaning}　单词拼写 {totals.spelling}　假名 {totals.reading}</p>
                </div>
                <button class="practice" onclick={show}>练习错词</button>
            {:else}
                <p class="muted">这本词书{periodName}没有可练的错词。</p>
            {/if}
        </div>
    </section>
{:else if source.kind === "group"}
    {#if result.status === "error"}
        <button onclick={load}>重新读取本组错词</button>
    {:else if totals.mixed}
        <button onclick={show}>练习本组错词（{totals.mixed}）</button>
    {/if}
{:else}
    <button aria-label={"练习" + title} onclick={show}>练习</button>
{/if}

{#if open}
    <PracticeDialog title={source.kind === "book" ? title + " · " + periodName + "错词" : title}
        {result} retry={load} close={()=>open=false} />
{/if}

<style>
    section { padding:16px 18px; display:grid; gap:14px; border:1px solid var(--border); border-radius:var(--radius); background:var(--surface); }
    .row { display:flex; align-items:center; justify-content:space-between; flex-wrap:wrap; gap:10px; }
    h2 { font-size:17px; }
    p { font-size:13px; margin-top:3px; }
    .period { display:flex; gap:4px; }
    .period button { padding:5px 10px; font-size:13px; border-color:transparent; }
    [aria-pressed="true"] { background:var(--surface-secondary); color:var(--accent); font-weight:650; }
    button.practice,button.practice:hover { color:var(--surface); background:var(--accent); }
</style>
