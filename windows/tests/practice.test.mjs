import {test} from "node:test";
import assert from "node:assert/strict";
import {batch, counts, entries} from "../src/lib/practice/history.ts";
import {act, isRetry, startRound, unresolved} from "../src/lib/practice/session.ts";
import {CompositionGuard} from "../src/lib/study/keyboard.ts";

const bucket = (types, count=1, latest=10) => ({
    meaning:types.includes("m"),spelling:types.includes("s"),reading:types.includes("r"),count,latest
});
const word = (id, evidence=[bucket("msr")], fields={}) => ({
    id, expression:"食べる",reading:"たべる",meaningChinese:"吃",
    exampleJapanese:"食べる。食べる。",exampleChinese:"吃。",evidence,...fields
});
const start = (filter, words=[word("a")]) => startRound(batch(entries(words),filter,0));
const input = (s,value) => act(s,{kind:"input",value});
const enter = s => act(s,{kind:"enter"});

test("mixed practice counts each log once and prefers latest direction with stable ties",()=>{
    const list = entries([
        word("a",[bucket("msr",1,4)]),
        word("b",[bucket("r",5,3),bucket("ms",1,4)]),
        word("c",[bucket("sr",5,4),bucket("m",1,5)])
    ]);
    assert.deepEqual(counts(list),{mixed:3,meaning:3,spelling:3,reading:3});
    assert.equal(list[0].mistakes.mixed.count,1);
    assert.deepEqual(batch(list,"mixed",0).map(q=>[q.entry.word.id,q.direction]),[["c","meaning"],["b","spelling"],["a","reading"]]);
    assert.equal(batch(list,"spelling",0)[0].question.context,"＿＿＿＿。＿＿＿＿。");
});

test("per-direction ranking uses frequency then recency then id, regardless of input order",()=>{
    const list = entries([word("b",[bucket("s",1,5)]), word("a",[bucket("s",1,5)]),
        word("c",[bucket("s",2,3)]),word("d",[bucket("s",1,1),bucket("r",7,20)])]);
    for (const values of [list,[...list].reverse()]) {
        assert.deepEqual(batch(values,"spelling",0).map(q=>q.entry.word.id),["c","a","b","d"]);
        assert.equal(batch(values,"mixed",0)[0].entry.word.id,"d");
    }
});

test("missing text and kana-only words cannot create invalid spelling or reading questions",()=>{
    const data=entries([
        word("a",[bucket("r")],{expression:"カメラ"}),
        word("b",[bucket("r",10,9),bucket("sr",1,7)],{expression:"ゆっくり",reading:"ゆっくり"}),
        word("c",[bucket("msr")],{reading:" "}),
        word("d",undefined,{meaningChinese:"　"}),
        word("e",undefined,{expression:""}),
        word("f",[]),
    ]);
    assert.deepEqual(counts(data),{mixed:2,meaning:1,spelling:1,reading:0});
    assert.equal(data[0].mistakes.mixed.count,1);
    assert.equal(data[0].preferred,"spelling");
    assert.equal(data[1].preferred,"meaning");
});

test("23 words page in batches of 10, 10 and 3 without duplicating high-frequency words",()=>{
    const list = entries(Array.from({length:23},(_,i)=>word(String(i),[bucket("mr",i+1)])));
    const pages = [0,1,2,3].map(page=>batch(list,"mixed",page));
    assert.deepEqual(pages.map(p=>p.length),[10,10,3,0]);
    assert.equal(new Set(pages.flat().map(q=>q.entry.word.id)).size,23);
    assert.deepEqual(batch(list,"mixed",-1),[]);
    assert.deepEqual(batch(list,"mixed",1.5),[]);
    assert.deepEqual(batch(list,"spelling",0),[]);
});

test("meaning requires reveal and optional rounds include only unresolved prompts",()=>{
    let s=start("meaning",[word("a"),word("b")]);
    const recall = (remembered)=>{s=act(act(s,{kind:"reveal"}),{kind:"recall",remembered});};
    assert.equal(act(s,{kind:"recall",remembered:true}),s);
    assert.equal(enter(s),s);
    recall(false);
    assert.equal(s.queue.length,3);
    recall(true);
    assert.equal(s.firstPasses,1);
    assert.ok(isRetry(s));
    recall(false);
    assert.equal(s.index,s.queue.length);
    assert.deepEqual(unresolved(s).map(q=>q.entry.word.id),["a"]);
    s=act(s,{kind:"retry"});
    assert.equal(s.queue.length,1);
    recall(true);
    assert.equal(s.firstPasses,1);
    assert.equal(s.passed.length,2);
    assert.equal(act(s,{kind:"retry"}),s);
});

test("hint does not pass a spelling word, retries are bounded and locks ignore edits",()=>{
    let s=start("spelling");
    assert.equal(enter(s),s);
    s=enter(input(act(s,{kind:"hint"}),"食べる"));
    assert.equal(s.feedback,"hint");
    assert.equal(s.passed.length,0);
    assert.equal(s.queue.length,2);
    assert.equal(input(s,"wrong"),s);
    s=enter(s);
    assert.equal(s.hint,false);
    assert.equal(s.answer,"");
    s=enter(input(s,"食べます"));
    assert.equal(s.feedback,"incorrect");
    assert.equal(s.queue.length,2);
    s=enter(s);
    assert.equal(s.index,2);
    s=act(s,{kind:"retry"});
    s=enter(enter(input(s,"食 べる")));
    assert.equal(s.firstPasses,0);
    assert.deepEqual(s.passed,["a"]);
});

test("reading rejects romaji, normalizes katakana and never offers a hint",()=>{
    let s=start("reading");
    assert.equal(act(s,{kind:"hint"}),s);
    s=enter(input(s,"taberu"));
    assert.equal(s.feedback,"incorrect");
    s=enter(enter(input(enter(s),"タベル")));
    assert.equal(s.firstPasses,0);
    assert.equal(s.passed.length,1);
    assert.equal(s.queue.length,s.index);
});

test("IME composition and its trailing commit event never hint, grade or advance practice",()=>{
    const guard = new CompositionGuard(), callbacks=[];
    guard.start();
    let s=act(start("spelling"),{kind:"input",value:"食べる"},guard.active);
    assert.equal(act(s,{kind:"hint"},guard.active),s);
    assert.equal(act(s,{kind:"enter"},guard.active),s);
    guard.end(fn=>callbacks.push(fn));
    assert.equal(act(s,{kind:"enter"},guard.active),s);
    callbacks[0]();
    s=act(s,{kind:"enter"},guard.active);
    assert.equal(s.feedback,"correct");
    assert.equal(s.firstPasses,1);
    guard.start();
    assert.equal(act(s,{kind:"enter"},guard.active),s);
});
