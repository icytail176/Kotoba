<script lang="ts">
    import { untrack, tick } from "svelte";
    import { labels, type Prompt } from "./history.ts";
    import { act, isRetry, startRound, unresolved, type Action } from "./session.ts";
    import { dispatchKey, isSafeReferenceKey, modifierLabel, type CompositionGuard, type Platform } from "../study/keyboard.ts";
    import SpellingCard from "../study/SpellingCard.svelte";

    let { questions, ime, returnToList, close }: {
        questions: Prompt[]; ime: CompositionGuard; returnToList: () => void; close: () => void;
    } = $props();
    const platform: Platform = navigator.platform.toLowerCase().includes("mac") ? "mac" : "windows";
    let round = $state.raw(startRound(untrack(() => questions)));
    let composing = $state(false);
    let heading = $state<HTMLHeadingElement>();
    const current = $derived(round.queue[round.index]);
    const remaining = $derived(unresolved(round));
    const phase = $derived(current?.direction === "reading" ? "spellingReading" : "spellingExpression");
    function send(action: Action) { round = act(round, action, ime.active); }

    // Return keyboard focus to the new meaning card or results. SpellingCard
    // manages its own input so Japanese composition is never interrupted.
    $effect(() => {
        if (!current?.question) {
            void round.index;
            void tick().then(() => heading?.focus());
        }
    });
    function keydown(event: KeyboardEvent) {
        const target = event.target as HTMLElement | null;
        if (!current || event.defaultPrevented || ime.active || event.isComposing || event.keyCode === 229) return;
        if (event.repeat && ["Enter", " "].includes(event.key)) {
            if (event.key === "Enter" || target?.closest("button")) event.preventDefault();
            return;
        }
        if (target?.closest("button") && ["Enter", " "].includes(event.key)) return;
        if (current.direction === "meaning") {
            if (!isSafeReferenceKey(event)) return;
            if (event.key === " " || event.key === "Enter") send({kind:"reveal"});
            else if (event.key === "1" || event.key === "3") send({kind:"recall", remembered:event.key === "3"});
            else return;
        } else {
            const command = dispatchKey(event, {
                phase, editing: target?.tagName === "INPUT", spellingInput: target?.id === "study-answer",
                composing: ime.active, dialog:false, pending:false, revealed:false, platform
            });
            if (command?.kind === "spellingEnter") send({kind:"enter"});
            else if (command?.kind === "hint") send({kind:"hint"});
            else return;
        }
        event.preventDefault();
    }
</script>

<svelte:window onkeydown={keydown} />
{#if current}
    <div class="progress" role="status">
        <strong>{labels[current.direction]}{isRetry(round) || round.optionalRound ? " · 重练" : ""}</strong>
        <span>已通过 {round.passed.length} / {round.original.length}</span>
    </div>
    {#if current.direction === "meaning"}
        <div class="meaning">
            <p class="muted">回想这个词的中文意思</p>
            <h3 bind:this={heading} lang="ja" tabindex="-1">{current.entry.word.expression}</h3>
            {#if round.revealed}
                <p lang="ja">{current.entry.word.reading}</p>
                <p class="translation">{current.entry.word.meaningChinese}</p>
                <div class="actions">
                    <button onclick={()=>send({kind:"recall", remembered:false})}>再练 <kbd>1</kbd></button>
                    <button class="primary" onclick={()=>send({kind:"recall", remembered:true})}>记得 <kbd>3</kbd></button>
                </div>
            {:else}
                <button class="primary" onclick={()=>send({kind:"reveal"})}>显示释义 <kbd>Space</kbd></button>
            {/if}
        </div>
    {:else}
        <SpellingCard practice state={{
            phase, question: current.question, answer:round.answer, hint:round.hint, pending:false,
            locked:!!round.feedback, feedback:round.feedback==="hint" ? "correct" : round.feedback,
            requeued: !isRetry(round) && (round.feedback==="incorrect" || round.feedback==="hint")
        }}
            input={value=>send({kind:"input", value})}
            hint={()=>send({kind:"hint"})} submit={()=>send({kind:"enter"})}
            compositionstart={()=>{ime.start(); composing=true;}} compositionend={()=>{ime.end(); composing=false;}}
            {composing} hintKeys={modifierLabel(platform)+"+Shift+H"} />
    {/if}
{:else}
    <div class="results">
        <h3 tabindex="-1" bind:this={heading}>本次练习完成</h3>
        <p>一次通过 {round.firstPasses}　重练通过 {round.passed.length-round.firstPasses}　仍需练习 {remaining.length}</p>
        {#if remaining.length}
            <ul>
                {#each remaining as {entry, direction}}<li><span lang="ja">{entry.word.expression} · {entry.word.reading}</span>　{labels[direction]}</li>{/each}
            </ul>
        {/if}
        <div class="actions">
            <button onclick={returnToList}>返回词单</button>
            {#if remaining.length}
                <button class="primary" onclick={()=>send({kind:"retry"})}>只练未通过的词</button>
            {/if}
            <button onclick={close}>完成</button>
        </div>
    </div>
{/if}
<style>
    .progress,.actions { display:flex; align-items:center; gap:10px; flex-wrap:wrap; }
    .progress { justify-content:space-between; margin:16px 4px; }
    .progress strong { color:var(--accent); }
    .meaning,.results { display:flex; flex-direction:column; align-items:center; gap:17px; padding:24px 12px; overflow-wrap:anywhere; }
    .meaning h3 { font-size:32px; }
    .translation,.results h3 { font-size:19px; }
    .primary,.primary:hover { color:var(--surface); background:var(--accent); }
    ul { padding-left:20px; line-height:1.9; }
    kbd { font-size:12px; margin-left:8px; }
</style>
