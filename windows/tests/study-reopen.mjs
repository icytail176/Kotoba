// Invoked by the Rust file-backed checkpoint test, not a mock study service.
import assert from "node:assert/strict";
import {createInterface} from "node:readline";
import {StudySessionController} from "../src/lib/study/controller.ts";

const lines = createInterface({input:process.stdin})[Symbol.asyncIterator]();
async function request(op, fields = {}) {
    console.log(JSON.stringify({op, ...fields}));
    const line = await lines.next();
    assert.equal(line.done,false);
    const reply = JSON.parse(line.value);
    if (reply.code) throw reply;
    return reply;
}
let now = 1_727_971_199_000_000;
function windowSession(checkEight = false) {
    const service = {
        start: () => request("start"),
        resume: () => request("reopen",{checkEight}),
        step: (ticket,action) => request("step",{ticket,action})
    };
    return new StudySessionController(service,()=>{},()=>now);
}
let c = windowSession();
async function reopen(checkEight = false) {
    c = windowSession(checkEight);
    await c.resume();
    assert.equal(c.error,null);
}
async function correct() {
    c.input(c.spelling.current.expected);
    await c.spellingEnter();
    assert.equal(c.snapshot().locked,true);
}
async function next() {
    await correct();
    await c.spellingEnter();
}
try {
    await c.start("book","dueReviewsOnly");
    assert.equal(c.cards.length,20);
    for (let i=0;i<20;i++) {
        const id = c.card.word.id;
        await c.reveal();
        if (i===1) {
            now += 2_000_000; // Cross local midnight without rebuilding today's queue.
            await reopen();
            assert.equal(c.revealed,true);
            assert.equal(c.card.word.id,id);
        }
        await Promise.all([c.rateFormal("good"),c.rateFormal("again")]);
        assert.equal(c.index,i+1);
    }
    const first = c.spelling.current.wordId;
    await reopen();
    assert.equal(c.spelling.current.wordId,first);
    c.input("PRIVATE_DRAFT");
    await c.hint();
    await reopen();
    assert.equal(c.snapshot().answer,"");
    assert.equal(c.snapshot().hint,true);
    c.input("誤答");
    await c.spellingEnter();
    c.input("PRIVATE_DRAFT");
    await reopen();
    assert.equal(c.snapshot().feedback,"incorrect");
    assert.equal(c.snapshot().answer,"");
    await correct();
    await reopen();
    assert.equal(c.snapshot().requeued,true);
    assert.equal(c.snapshot().locked,true);
    await c.spellingEnter();
    for(let i=0;i<20;i++) await next();
    assert.equal(c.phase,"spellingReading");
    const order = c.spelling.queue.map(q => q.wordId);
    assert.equal(order.length,20);
    for(let i=0;i<12;i++) await next();
    await reopen(true);
    assert.deepEqual(c.spelling.queue.map(q => q.wordId),order.slice(12));
    for(let i=12;i<20;i++) {
        assert.equal(c.spelling.current.wordId,order[i]);
        await next();
    }
    // The test host aborts the final transaction after updating the logs.
    assert.equal(c.phase,"error");
    assert.equal(c.snapshot().retryKind,"spelling");
    await reopen();
    assert.equal(c.snapshot().locked,true);
    assert.equal(c.spelling.current.wordId,order[19]);
    await c.spellingEnter();
    assert.equal(c.phase,"summary");
    const summary = c.snapshot().summary;
    assert.equal(summary.total,20);
    assert.equal(summary.newCount,0);
    assert.equal(summary.expression.usedHintCount,1);
    assert.equal(summary.expression.retryCorrectCount,1);
    assert.equal(summary.expression.firstAttemptCorrectCount,19);
    assert.equal(summary.reading.firstAttemptCorrectCount,20);
} finally {
    await lines.return();
    process.stdin.destroy();
}
