<script lang="ts">
import { onDestroy } from 'svelte';
import StudyDialog from '../study/StudyDialog.svelte';
import AutomaticBackups from './AutomaticBackups.svelte';
import { productService } from './service.ts';
import { FileActions, type FileState } from './actions.ts';
import type { RestorePolicy, RestoreSummary } from './types.ts';

let { onchanged = () => {} }: { onchanged?: () => void } = $props();
let view = $state<FileState>({ pending: false, preview: null, summary: null, exported: null, error: null });
const action = new FileActions(productService, v => { view = v; });
let policy = $state<RestorePolicy | ''>('');
let estimate = $state<RestoreSummary | null>(null);
let checking = $state(false);
let issue = $state('');
let date = $state('');
let busy = $derived(view.pending || checking);

onDestroy(() => action.dispose());

function choose(id?: string, at = '') {
    date = at;
    policy = '';
    estimate = null;
    issue = '';
    if (id) void action.pickAutomatic(id);
    else void action.pick('backup', null);
}

async function inspect(next: RestorePolicy | '') {
    if (!view.preview || busy) return;
    policy = next;
    estimate = null;
    issue = '';
    if (!next) return;
    checking = true;
    try {
        estimate = await productService.restorePreview(view.preview.token, next);
    } catch {
        issue = '无法核对当前词库和备份，请重新选择备份或重试。';
    } finally {
        checking = false;
    }
}
async function confirm() {
    if (!policy || !estimate || busy) return;
    await action.confirm(true, 'skip', policy);
    if (action.state.summary) onchanged();
    else estimate = null;
}
function close() {
    if (!busy) void action.cancel();
}
</script>

<AutomaticBackups disabled={busy || !!view.preview} onrestore={choose} />
<section>
    <h2>Windows 本地备份</h2>
    <p class="muted">保存词书、词条、学习进度和复习记录。每份上限 256 MiB。可读取旧版 Windows 备份，不能恢复 Mac V3 文件。另存的副本不会随自动备份轮换。</p>
    <div class="actions">
        <button onclick={() => void action.export('backup', null)} disabled={busy}>导出本地备份…</button>
        <button onclick={() => choose()} disabled={busy}>选择备份恢复…</button>
    </div>
    {#if view.pending && !view.preview}<p role="status">正在处理备份…</p>{/if}
    {#if view.error && !view.preview}<p role="alert">{view.error}</p>{/if}
    {#if view.exported}<p role="status">已导出 {view.exported}</p>{/if}
    {#if view.summary?.backup}
        {@const s = view.summary.backup}
        <p role="status">恢复完成，新增 {s.inserted} · 更新 {s.updated} · 跳过 {s.skipped} 条记录</p>
    {/if}
</section>
<StudyDialog open={view.preview !== null} title="确认恢复本地备份" onclose={close}>
    {#if view.preview}
        {@const p = view.preview}
        <p>{p.fileName} {date}</p>
        <p class="muted">{p.books} 本词书 · {p.words} 个词条 · {p.progress} 条学习进度 · {p.logs} 条复习记录</p>
        <label>恢复方式
            <select value={policy} disabled={busy} onchange={e => void inspect(e.currentTarget.value as RestorePolicy)}>
                <option value="" disabled>请选择恢复方式</option>
                <option value="merge">合并较新数据及原始词条上的个人修改</option>
                <option value="skipExisting">跳过已存在的记录</option>
                <option value="overwrite">覆盖备份中的同身份记录</option>
            </select>
        </label>
        {#if policy === 'overwrite'}
            <p class="warning">将替换同身份的词条、进度和复习记录，也可能找回本机已删除的内置词。请先另存当前数据。</p>
        {:else if policy === 'merge'}
            <p class="muted">合并时保留本机已删除的词。内置词按固定编号匹配。</p>
        {/if}
        {#if checking}<p role="status">正在核对当前词库…</p>{/if}
        {#if estimate}
            <div class="estimate" role="status">
                <strong>新增 {estimate.inserted} · 更新 {estimate.updated} · 跳过 {estimate.skipped}</strong>
                <p>内容冲突 {estimate.conflicts} 条，已计入以上处理结果。</p>
            </div>
            {#if estimate.removedWords}
                <p class="warning">备份中有删除记录，本次将移除 {estimate.removedWords} 个未改动、未学习的内置词。</p>
            {/if}
        {/if}
        {#if issue || view.error}
            <p role="alert">{issue || view.error}</p>
            {#if policy && !estimate}<button disabled={busy} onclick={() => void inspect(policy)}>重新核对</button>{/if}
        {/if}
        <div class="actions">
            <button onclick={close} disabled={busy}>取消</button>
            <button onclick={() => void confirm()} disabled={busy || !estimate}>
                {view.pending ? '正在恢复…' : policy === 'overwrite' ? '确认覆盖并恢复' : '确认恢复'}
            </button>
        </div>
    {/if}
</StudyDialog>
<style>
section { display: grid; gap: 12px; border-top: 1px solid var(--border); margin-top: 20px; padding-top: 20px; }
h2 { font-size: 17px; }
p { font-size: 13px; overflow-wrap: anywhere; }
.actions { display: flex; flex-wrap: wrap; gap: 10px; margin-top: 12px; }
label { display: flex; flex-direction: column; gap: 5px; margin: 14px 0; }
select { font: inherit; color: var(--text-primary); background: var(--surface); border: 1px solid var(--border); border-radius: 6px; padding: 8px; max-width: 100%; }
.estimate { background: var(--surface-secondary); border-radius: 8px; padding: 14px; margin: 14px 0; }
[role=alert], .warning { color: var(--danger); }
</style>
