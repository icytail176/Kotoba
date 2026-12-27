<script lang="ts">
import { onMount, tick } from "svelte";
import { vocabularyService } from "$lib/services/vocabulary";
import type { VocabularyWordListItem, VocabularyWordDetail } from "$lib/types/vocabulary";
import WordDetail from "$lib/vocabulary/WordDetail.svelte";
import StudyDialog from "./StudyDialog.svelte";
export interface SearchHandle {
    focus: () => void;
    command: (kind: string) => void;
}
let { register, modifier }: {
    modifier: string;
    register: (handle: SearchHandle | null) => void;
} = $props();
let field = $state<HTMLInputElement>();
let text = $state("");
let items = $state<VocabularyWordListItem[]>([]);
let selected = $state(0);
let noResults = $state(false);
let detail = $state<VocabularyWordDetail | null>(null);
let error = $state<string | null>(null);
let timer: ReturnType<typeof setTimeout> | null = null;
let generation = 0;
function reset() {
    generation++;
    if (timer) clearTimeout(timer);
    items = [];
    selected = 0;
    noResults = false;
    error = null;
}
function outside(event: Event) {
    if (text && !detail && event.target instanceof Node && !field?.parentElement?.contains(event.target)) {
        reset();
        text = "";
    }
}
function search(value: string) {
    reset();
    text = value;
    const current = generation;
    if (!value.trim()) return;
    timer = setTimeout(async () => {
        try {
            const result = await vocabularyService.searchWords(value, 8);
            if (current !== generation) return;
            items = result.items;
            noResults = !items.length;
        } catch {
            if (current === generation) error = "无法搜索单词，请重试。";
        }
    }, 250);
}
async function open(id: string) { const current = ++generation; try {
    const word = await vocabularyService.getWord(id);
    if (current !== generation)
        return;
    detail = word;
    items = [];
    await tick();
    document.getElementById("detail-heading")?.focus();
}
catch {
    if (current === generation)
        error = "无法加载单词详情，请重试。";
} }
function command(kind: string) {
    if (kind === "searchClose") {
        reset();
        text = "";
        field?.blur();
    } else if (kind === "searchOpen" && items[selected]) {
        void open(items[selected].id);
    } else if (items.length && (kind === "searchUp" || kind === "searchDown")) {
        selected = Math.max(0, Math.min(items.length - 1, selected + (kind === "searchUp" ? -1 : 1)));
        void tick().then(() => field?.parentElement?.querySelector(".highlight")?.scrollIntoView({block:"nearest"}));
    }
}
function close() {
    detail = null;
    field?.focus();
    field?.select();
}
onMount(() => {
    register({ focus: () => field?.focus(), command });
    return () => { reset(); register(null); };
});
</script>
<svelte:window onpointerdown={outside} onfocusin={outside} />
<div class="search">
    <input aria-label="搜索单词" type="search" bind:this={field} id="study-home-search"
        value={text} oninput={e=>search(e.currentTarget.value)}
        placeholder={"搜索单词　" + modifier + "+F"} aria-describedby="search-description" />
    <div class="results" hidden={!items.length && !error && !noResults}>
        <p id="search-description" class="muted">↑ / ↓ 选择，Enter 打开，Escape 关闭</p>
        {#if error}<p role="alert">{error}</p>{/if}
        {#if noResults}<p role="status">没有找到匹配的单词。</p>{/if}
        {#if items.length}
            <ul aria-label="搜索建议">
                {#each items as word,i}
                    <li><button class:highlight={i===selected} onclick={()=>{void open(word.id);}}>
                        <span lang="ja">{word.expression} · {word.reading}</span>
                        <span>{word.meaningChinese}</span><small>{word.bookName}</small>
                    </button></li>
                {/each}
            </ul>
        {/if}
    </div>
</div>
<StudyDialog open={!!detail} title="单词详情" onclose={close}>
    {#if detail}<WordDetail state={{status:"ready",data:detail}} {close} retry={()=>{}} />{/if}
</StudyDialog>
<style>.search{position:relative;min-width:0;}input{width:100%;padding:8px 10px;}.search p{font-size:12px;padding:6px;}
.results{position:absolute;right:0;top:calc(100% + 6px);z-index:2;width:min(330px,45vw);padding:6px;background:var(--surface);border:1px solid var(--border);border-radius:10px;box-shadow:0 8px 24px #15162318;}ul{list-style:none;padding:0;margin:0;border:1px solid var(--border);border-radius:8px;overflow:auto;max-height:48vh;}li button{width:100%;text-align:left;border:0;border-radius:0;display:flex;flex-direction:column;gap:4px;overflow-wrap:anywhere;}li+li{border-top:1px solid var(--border);}button.highlight{background:var(--surface-secondary);}small{color:var(--text-secondary);}</style>
