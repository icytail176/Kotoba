// Called from Rust against persisted review history with a paused study group.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { batch, entries } from "../src/lib/practice/history.ts";
import { act, startRound, unresolved } from "../src/lib/practice/session.ts";

const prompts = batch(entries(JSON.parse(readFileSync(0,"utf8"))),"mixed",0);
assert.deepEqual(prompts.map(q=>q.direction),["meaning","spelling","reading"]);
let s = startRound(prompts);
const send = (kind, extra={}) => { s=act(s,{kind,...extra}); };
send("reveal");
send("recall",{remembered:false});
send("hint");
send("input",{value:"単語3"});
if (process.argv[2] !== "exit") {
    send("enter");
    send("enter");
    send("input",{value:"タンゴ"});
    send("enter");
    send("enter");
    assert.equal(s.firstPasses,1);
    assert.equal(s.queue.length,5);
    send("reveal");
    send("recall",{remembered:true});
    send("input",{value:"誤答"});
    send("enter");
    send("enter");
    assert.equal(s.index,s.queue.length);
    assert.equal(unresolved(s).length,1);
    send("retry");
    assert.equal(s.queue.length,1);
    if (process.argv[2]==="finish") {
        send("input",{value:"単語3"});
        send("enter");
        send("enter");
        assert.equal(s.passed.length,3);
        assert.equal(s.firstPasses,1);
        assert.deepEqual(unresolved(s),[]);
    }
}
