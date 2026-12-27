<script lang="ts">
    import type { Availability, Notice } from "./types.ts";
    import type { Plan } from "./daily.ts";

    let { data, plan, notice, primary, learn, review, configure, discard, disabled }: {
        data: Availability; plan: Plan; notice: Notice | null; disabled: boolean;
        primary: () => void; learn: () => void; review: () => void;
        configure: () => void; discard: () => void;
    } = $props();

    const date = $derived(new Date(data.now / 1000).toLocaleDateString("zh-CN", {
        month:"long", day:"numeric", weekday:"long"
    }));
    const next = $derived(data.nextStep === null ? "" : new Date(data.nextStep / 1000)
        .toLocaleTimeString("zh-CN", {hour:"2-digit",minute:"2-digit",hour12:false}));
    const action = $derived.by(() => {
        switch (plan.recommendation) {
            case "checkGroup": return ["上次的学习进度已失效", "词书、单词或学习记录已变化。已保存的评价会保留。", "检查暂停记录"];
            case "resume": return ["继续上次学习", [notice?.bookName, notice?.phase,
                notice?.remaining ? "本轮还剩 " + notice.remaining + " 题" : "本轮已答完"].join(" · "), "继续学习"];
            case "review": return ["先复习 " + plan.reviewGroup + " 个词",
                "共有 " + data.dueCount + " 个词到期，今天已复习 " + data.reviews + " 次。", "开始复习"];
            case "learn": return ["离今日目标还差 " + ((plan.goal ?? 0) - data.learned) + " 个新词",
                "本组学习 " + plan.newGroup + " 个新词" + (next ? "，下次重学在 " + next + "。" : "，当前没有到期词。"), "学习新词"];
            case "later": return ["下次重学在 " + next, "目前没有到期词，到时首页会自动更新。", "查看今日小结"];
            case "completed": return [plan.goal === null ? "今天的学习记录" : "今日计划已完成",
                "已学 " + data.learned + " 个新词，复习了 " + data.reviews + " 次。", "查看今日小结"];
            case "chooseCount": return ["今天想学几个新词？", "已关闭每日目标，当前词书还有 " + data.newCount + " 个新词。", "自选数量"];
            default: return ["当前暂无可学的词", data.totalCount ? "可以换一本词书，或稍后再来复习。" : "可以切换词书，或在词书管理中添加单词。", "管理词书"];
        }
    });
</script>

<section class="hero" aria-label="学习建议">
    <div>
        <p class="day">{date}<span>连续学习 {data.streak} 天</span></p>
        <h2 aria-live="polite">{action[0]}</h2>
        <p class="muted">{action[1]}</p>
    </div>
    <div class="actions">
        <button class="primary" {disabled} onclick={primary}>{action[2]} <kbd>Enter</kbd></button>
        {#if notice?.valid}<button class="link" {disabled} onclick={discard}>放弃本组</button>{/if}
    </div>
</section>

<section class="progress" aria-label="今日进度">
    <div class="head">
        <h2>今日进度</h2>
        <button class="link" {disabled} onclick={configure}>调整学习计划</button>
    </div>
    <button class="row" onclick={review} disabled={disabled || !data.dueCount}>
        <svg aria-hidden="true" viewBox="0 0 24 24"><path d="M3 10a9 9 0 1 1 2 8M3 4v6h6M12 7v5l3 2"/></svg>
        <strong>复习旧词</strong>
        <span class="stats">已复习 {data.reviews} 次 · 到期 {data.dueCount} 词</span>
        <kbd>R</kbd>
        <span class="bar" aria-hidden="true"><span style:width={(100 * data.reviews / (plan.reviewTotal || 1)) + "%"}></span></span>
    </button>
    <button class="row" onclick={learn} disabled={disabled || !data.newCount}>
        <svg aria-hidden="true" viewBox="0 0 24 24"><path d="m10 4 2.3 6.7L19 13l-6.7 2.3L10 22l-2.3-6.7L1 13l6.7-2.3ZM19 2v6m-3-3h6"/></svg>
        <strong>{plan.goal !== null && plan.choose && data.newCount ? "加学新词" : "学习新词"}</strong>
        <span class="stats">
            {#if plan.goal === null}已学 {data.learned} 个 · 自选数量
            {:else if !plan.goal}暂无新词
            {:else}{plan.planned} / {plan.goal} 个{plan.extra ? " · 加学 " + plan.extra + " 个" : ""}{/if}
        </span>
        <kbd>L</kbd>
        {#if plan.goal}<span class="bar" aria-hidden="true"><span style:width={100 * plan.planned / plan.goal + "%"}></span></span>{/if}
    </button>
</section>

<style>
    .hero,.head,.day{display:flex;align-items:center;justify-content:space-between;gap:12px;}
    .hero{padding:10px 2px 12px;overflow-wrap:anywhere;}
    .hero h2{font-size:clamp(22px,2.6vw,30px);margin:7px 0 4px;letter-spacing:-.5px;}
    .day{justify-content:flex-start;font-size:13px;color:var(--text-secondary);flex-wrap:wrap;gap:4px 14px;}
    .day span,.link,svg{color:var(--accent);}
    .actions{display:grid;justify-items:center;gap:4px;flex-shrink:0;}
    .primary{border:none;background:var(--accent);color:var(--surface);font-weight:650;padding:13px 20px;border-radius:10px;font-size:16px;}
    .primary:hover:not(:disabled){background:var(--accent);filter:brightness(1.1);}
    kbd{border:1px solid var(--border);border-radius:5px;padding:1px 6px;font:500 12px/1.5 system-ui;}
    .primary kbd{margin-left:8px;vertical-align:1px;opacity:.9;border-color:currentColor;}
    .progress{background:var(--surface);border:1px solid var(--border);border-radius:var(--radius);padding:12px 8px 6px;}
    .head{padding:0 4px 2px 10px;}
    .head h2{font-size:17px;}
    .link{border-color:transparent;background:transparent;font-size:13px;padding:5px 8px;}
    .row{display:grid;grid-template-columns:24px auto 1fr auto;align-items:center;text-align:left;gap:8px 12px;width:100%;border:none;padding:12px 10px;}
    .row:disabled{opacity:1;}
    .row:disabled strong,.row:disabled svg,.row:disabled kbd,.stats{color:var(--text-secondary);}
    svg{width:22px;fill:none;stroke:currentColor;stroke-width:1.7;stroke-linejoin:round;stroke-linecap:round;}
    .stats{text-align:right;font-size:13px;font-variant-numeric:tabular-nums;}
    .bar{grid-column:2/4;height:5px;background:var(--surface-secondary);border-radius:6px;}
    .bar span{display:block;height:100%;border-radius:inherit;background:var(--accent);}
    @media(max-width:900px){
        .hero{padding:4px 0;}.hero .muted{font-size:13px;}.primary{font-size:14px;padding:10px 12px;}
        .row{gap:7px;padding:10px;}.hero h2{font-size:21px;}
    }
</style>
