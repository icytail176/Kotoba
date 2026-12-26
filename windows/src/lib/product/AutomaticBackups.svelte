<script lang="ts">
import { onMount } from 'svelte';
import { productService } from './service.ts';
import { fileMessage } from './actions.ts';
import { timeText, type BackupStatus } from './types.ts';

let { disabled, onrestore }: { disabled: boolean; onrestore: (id: string, date: string) => void } = $props();
let status = $state<BackupStatus | null>(null);
let working = $state(false);
let message = $state('');
let error = $state('');
let unavailable = $state(false);
let busy = $derived(disabled || working || !!status?.busy);
let generation = 0;

async function refresh() {
    const request = ++generation;
    try {
        const next = await productService.backupStatus();
        if (request === generation) {
            status = next;
            unavailable = false;
        }
    } catch {
        if (request === generation) unavailable = true;
    }
}
onMount(() => {
    void refresh();
    const timer = setInterval(() => { if (!working && !disabled) void refresh(); }, 3000);
    return () => { clearInterval(timer); generation++; };
});

async function run(task: () => Promise<string>) {
    if (busy) return;
    working = true;
    message = error = '';
    try {
        message = await task();
    } catch (reason) {
        error = fileMessage(reason);
    } finally {
        await refresh();
        working = false;
    }
}
function saveCopy(id: string) {
    void run(async () => {
        const name = await productService.automaticExport(id);
        return name ? '已另存为 ' + name : '';
    });
}
</script>

<div class="automatic">
    <div class="top">
        <h2>自动备份</h2>
        {#if status}
            <label>
                <input type="checkbox" checked={status.enabled} disabled={busy || unavailable}
                    onchange={event => {
                        const enabled = event.currentTarget.checked;
                        event.currentTarget.checked = !enabled;
                        void run(async () => {
                            await productService.enableBackup(enabled);
                            return enabled ? '已开启自动备份。' : '已暂停自动备份，历史副本已保留。';
                        });
                    }} />
                在本机自动备份
            </label>
        {/if}
    </div>
    <p class="muted">学习或修改词库后空闲 30 秒开始备份，连续修改时最迟 2 分钟发起。每天保留最后一份，最多保留 7 个有备份的日期。</p>
    {#if unavailable}
        <p role="alert">无法读取备份状态，稍后会自动重试。</p>
    {:else if status}
        <div class="overview">
            <div>
                <strong>{status.entries.length ? '最近成功备份' : '还没有自动备份'}</strong>
                {#if status.entries.length}<p>{timeText(status.entries[0].createdAt)}</p>{/if}
                {#if status.busy || status.pending || !status.enabled}
                    <p class="muted">{status.busy ? '正在处理本地数据…' : !status.enabled ? '已暂停自动备份' : '有更改等待备份'}</p>
                {/if}
            </div>
            <button class="primary" disabled={busy} onclick={() => void run(async () => {
                await productService.backupNow();
                return '已生成并校验备份。';
            })}>立即备份</button>
        </div>
        {#if status.error}<p role="alert">{status.error}</p>{/if}
        {#if status.entries.length}
            <h3>备份历史</h3>
            <ul>
            {#each status.entries as entry (entry.id)}
                <li>
                    <div>{timeText(entry.createdAt)} <span class="muted">{(entry.size / 1048576).toFixed(2)} MiB</span></div>
                    <div class="buttons">
                        <button disabled={busy} onclick={() => saveCopy(entry.id)}>另存为…</button>
                        <button disabled={busy} onclick={() => onrestore(entry.id, timeText(entry.createdAt))}>预览恢复…</button>
                    </div>
                </li>
            {/each}
            </ul>
        {/if}
    {:else}
        <p class="muted">正在读取备份状态…</p>
    {/if}
    {#if error && !status?.error}<p role="alert">{error}</p>{/if}
    {#if message}<p role="status">{message}</p>{/if}
</div>

<style>
.automatic { display: grid; gap: 12px; }
.top, .overview, li { display: flex; flex-wrap: wrap; gap: 10px; justify-content: space-between; align-items: center; }
.top h2 { font-size: 17px; }
label, .buttons { display: flex; align-items: center; gap: 8px; }
.overview { padding: 16px; border-radius: 10px; background: var(--surface-secondary); }
.overview p { margin-top: 3px; font-variant-numeric: tabular-nums; }
button.primary { color: var(--surface); background: var(--accent); border-color: var(--accent); font-weight: 600; }
button.primary:hover:not(:disabled) { background: var(--accent); text-decoration: underline; }
h3 { font-size: 14px; margin-top: 6px; }
ul { margin: 0; padding: 0; }
li { border-top: 1px solid var(--border); padding: 10px 0; font-variant-numeric: tabular-nums; }
li span { margin-left: 8px; }
li button { padding: 6px 10px; }
p, li { font-size: 13px; overflow-wrap: anywhere; }
[role=alert] { color: var(--danger); }
</style>
