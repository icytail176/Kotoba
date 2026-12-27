<script lang="ts">
    import type { AppSettings } from "./types.ts";
    let { values = $bindable(), disabled = false }: { values: AppSettings; disabled?: boolean } = $props();
</script>

<div class="limits">
    <label class="switch"><input type="checkbox" bind:checked={values.dailyGoalEnabled} {disabled} />启用每日新词目标</label>
    {#if values.dailyGoalEnabled}
        <label>每日新词目标<input type="number" min="1" max="999" required bind:value={values.dailyNewWordGoal} {disabled} /></label>
        <p class="muted">所有词书共用此目标，进度分开计算。达标后仍可加学。</p>
    {:else}
        <p class="muted">学习新词时自选数量，不改变每组的默认值。</p>
    {/if}
    <label>每组新词数量<input type="number" min="1" max="100" required bind:value={values.dailyNewWordCount} {disabled} /></label>
    <label>每组复习数量<input type="number" min="1" max="200" required bind:value={values.dailyReviewWordCount} {disabled} /></label>
</div>

<style>
    .limits{display:grid;gap:12px;}
    label{display:flex;align-items:center;justify-content:space-between;gap:10px;}
    .switch{justify-content:flex-start;}
    input[type=number]{width:85px;}
    p{font-size:13px;}
</style>
