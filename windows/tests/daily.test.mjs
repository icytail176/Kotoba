import assert from "node:assert/strict";
import test from "node:test";
import { dailyPlan, newCount, refreshDelay } from "../src/lib/study/daily.ts";
import { dispatchKey } from "../src/lib/study/keyboard.ts";

const defaults = {dailyGoalEnabled:true, dailyNewWordGoal:20, dailyNewWordCount:10, dailyReviewWordCount:20};
const initial = {learned:0, reviews:0, dueCount:0, newCount:200, nextStep:null};
const calculate = (fields = {}, preferences = {}, notice = null) =>
    dailyPlan({...initial, ...fields}, notice, {...defaults, ...preferences});

test("select a book, check or resume a paused group, review, learn, then wait", () => {
    const data = {dueCount:35, nextStep:123};
    const paused = {valid:true, bookName:"Another book", remaining:8};
    assert.equal(dailyPlan(null, paused, defaults).recommendation, "selectBook");
    assert.equal(calculate(data, {}, {valid:false}).recommendation, "checkGroup");
    assert.equal(calculate(data, {}, paused).recommendation, "resume");
    assert.equal(calculate(data).recommendation, "review");
    assert.equal(calculate({...data, dueCount:0}).recommendation, "learn");
    assert.equal(calculate({...data, learned:20, dueCount:0}).recommendation, "later");
});

test("the final planned group is bounded by remaining goal, inventory and group size", () => {
    assert.equal(newCount(calculate()), 10);
    assert.equal(newCount(calculate({learned:15}), 50), 5);
    assert.equal(newCount(calculate({learned:15},{dailyNewWordCount:2})), 2);
    const short = calculate({learned:15,newCount:3});
    assert.equal(short.goal, 18);
    assert.equal(newCount(short), 3);
    assert.equal(calculate({newCount:0}).recommendation,"empty");
    assert.equal(calculate({newCount:0, reviews:1}).recommendation,"completed");
    assert.equal(newCount(calculate({newCount:0}),1), 0);
});

test("extra work needs an explicit choice and never overfills the progress bar", () => {
    const done = calculate({learned:22});
    assert.equal(done.recommendation, "completed");
    assert.equal(done.planned,20);
    assert.equal(done.extra,2);
    assert.equal(newCount(done),0);
    assert.equal(newCount(done,7),7);
    assert.equal(newCount(done,200),100);
    assert.equal(newCount(calculate({learned:20,newCount:2}),7),2);
});

test("turning off the goal allows manual groups but keeps due reviews and pauses first", () => {
    const off = {dailyGoalEnabled:false};
    const free = calculate({}, off);
    assert.equal(free.recommendation,"chooseCount");
    assert.equal(free.goal,null);
    for (const invalid of [undefined,0,-2,2.5,NaN]) assert.equal(newCount(free,invalid),0);
    assert.equal(newCount(free,17),17);
    assert.equal(calculate({dueCount:1},off).recommendation,"review");
    assert.equal(calculate({nextStep:123},off).recommendation,"later");
    assert.equal(calculate({learned:5},off).recommendation,"completed");
    assert.equal(calculate({learned:5},off).choose,true);
    assert.equal(calculate({learned:5},off).extra,0);
});

test("formal reviews count actions, due counts words and the group limit only caps the queue", () => {
    const plan = calculate({reviews:12,dueCount:6}, {dailyReviewWordCount:4});
    assert.equal(plan.reviewTotal,18);
    assert.equal(plan.reviewGroup,4);
    assert.equal(calculate({dueCount:37}).reviewGroup,20);
    assert.equal(calculate({dueCount:0}).reviewGroup,0);
});

test("refresh uses microsecond deadlines and wakes at a due step or midnight", () => {
    const data = {refreshAt:600000000};
    assert.equal(refreshDelay(data,599000),1000);
    assert.equal(refreshDelay(data,600000),1);
    assert.equal(refreshDelay({refreshAt:86400000000},86399999),1);
    assert.equal(refreshDelay(data,0),30000);
    assert.equal(refreshDelay(null,0),30000);
});

test("Enter on home respects dialogs, controls, search, modifiers and IME composition", () => {
    const send = (context = {}, event = {}) => dispatchKey({key:"Enter", ...event}, {platform:"windows",phase:"idle",...context});
    for (const phase of ["idle","completed","cancelled"]) assert.equal(send({phase}).kind,"primary");
    for (const key of ["dialog","pending","editing","composing"]) assert.equal(send({[key]:true}),null);
    for (const key of ["shiftKey","ctrlKey","altKey","metaKey","repeat","isComposing"]) assert.equal(send({}, {[key]:true}),null);
    assert.equal(send({}, {keyCode:229}),null);
    assert.equal(send({searchFocused:true,editing:true}).kind,"searchOpen");
    assert.equal(send({}, {key:"L"}).mode,"newWordsOnly");
    assert.equal(send({}, {key:"r"}).mode,"dueReviewsOnly");
    assert.equal(send({}, {key:"f",ctrlKey:true}).kind,"search");
});
