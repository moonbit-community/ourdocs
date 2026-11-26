import assert from 'node:assert/strict';
import { chromium, webkit } from 'playwright';
import { languageCatalog } from './code-language-catalog.mjs';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium';
const browser=await ({chromium,webkit}[engine]).launch({headless:true,...(engine==='chromium'&&process.env.PLAYWRIGHT_CHANNEL?{channel:process.env.PLAYWRIGHT_CHANNEL}:{})});
const page=await browser.newPage();
try {
  await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');
  const result=await page.evaluate(async catalog=>{
    const cases = {
      moonbit: 'fn main {\n let x = [1].map(value => value + 1)\n println("中文😀")\n}\n',
      javascript: 'const f = x => x + 42; // comment 😀\n',
      typescript: 'interface Item { name: string }\nconst x: Item = {name:"😀"};\n',
      python: 'def f(x):\n    return f"value {x} 中文😀"\n',
      json: '{\n "x": "😀", "number": 42\n}\n',
      bash: 'echo "中文😀"\ncat <<EOF\nvalue\nEOF\n',
      rust: 'pub fn double(value: i32) -> i32 { value * 2 } // 😀\n',
      go: 'package main\nfunc double(n int) int { return n * 2 } // 😀\n',
      java: 'class Example { int doubleValue(int n) { return n * 2; } } // 😀\n',
      c: 'int double_value(int n) { return n * 2; } // 😀\n',
      cpp: 'namespace math { auto twice(int n) { return n * 2; } } // 😀\n',
      csharp: 'class Math { public static int Twice(int n) => n * 2; } // 😀\n',
      ruby: 'def twice(n)\n  n * 2\nend # 😀\n',
      php: 'function twice(int $n): int { return $n * 2; } // 😀\n',
      ocaml: 'let twice n = n * 2 (* 😀 *)\n',
      wat: '(module (func (result i32) i32.const 2)) ;; 😀\n',
      make: 'OUT := result\nall:\n\t@echo $(OUT) # 😀\n',
      asm: 'twice:\n    mov %rax, %rbx\n    ret\n    .ascii "😀"\n',
      commonlisp: '(defun twice (n) (* n 2)) ; 😀\n',
      scheme: '(define (twice n) (* n 2)) ; 😀\n',
      dockerfile: 'FROM scratch\nRUN echo "中文😀"\n',
      kotlin: 'fun twice(n: Int) = n * 2 // 😀\n',
      yaml: 'title: "中文😀"\nitems:\n  - 42\n',
      html: '<script>const text = "中文😀";</script>\n',
      swift: 'func twice(_ n: Int) -> Int { n * 2 } // 😀\n',
    };
    const tokens = {
      rust: ['fn', 3], go: ['func', 3], java: ['return', 3], c: ['return', 3],
      cpp: ['namespace', 3], csharp: ['class', 3], ruby: ['def', 3],
      php: ['return', 3], ocaml: ['let', 3], wat: ['module', 3],
      make: ['# 😀', 1], asm: ['mov', 3], commonlisp: ['defun', 3], scheme: ['define', 3],
      dockerfile: ['FROM', 3], kotlin: ['fun', 3], yaml: ['"中文😀"', 2],
      html: ['"中文😀"', 2], swift: ['func', 3],
    };
    const worker=new Worker('/syntax/v1/worker.js'),pending=new Map();let serial=0;
    worker.onmessage=({data})=>{const p=pending.get(data.request);if(p){pending.delete(data.request);clearTimeout(p.timer);p.resolve(data);}};
    worker.onerror=event=>{for(const p of pending.values()){clearTimeout(p.timer);p.reject(new Error(event.message));}pending.clear();};
    function request(fields){const id=++serial;return new Promise((resolve,reject)=>{const timer=setTimeout(()=>{pending.delete(id);reject(new Error('Worker test timeout '+JSON.stringify(fields)));},8000);pending.set(id,{resolve,reject,timer});worker.postMessage({kind:'query',key:'test',language:'text',revision:1,base:0,source:'',from:0,to:2000000,changes:[],...fields,request:id});});}
    function close(key){worker.postMessage({kind:'close',key,language:'text',revision:0,base:0,source:'',from:0,to:0,changes:[],request:++serial});}
    const checks=[];const check=(value,message)=>{if(!value)throw new Error(message);checks.push(message);};
    try {
      for (const language of catalog) {
        if (language === 'text') continue;
        const result = await request({kind:'open',key:'catalog',language,source:'x = "中文😀"\n'});
        check(!result.error && result.engine === 'pierre' && result.full === 1 && result.length === 11,
          language + ' loads from the complete published catalog: ' + result.error);
        close('catalog');
      }
      const cold=await Promise.all(Object.entries(cases).map(([language,source])=>request({kind:'open',key:'cold-'+language,language,source})));
      for(const [i,language]of Object.keys(cases).entries()){
        check(!cold[i].error,language+' cold concurrent grammar initialization succeeds: '+cold[i].error);
        check(cold[i].full===1&&cold[i].length===cases[language].length,language+' cold concurrent tokenizer retains its source');
        const next=await request({kind:'edit',key:'cold-'+language,language,base:1,revision:2,changes:[{start:0,end:0,text:' '}]});
        check(!next.error&&next.full===1&&next.incremental===1,language+' concurrently opened block retains its tokenizer: '+next.error);
        close('cold-'+language);
      }
      for(const [language,initial] of Object.entries(cases)){
        let source=initial,revision=1;
        const first=await request({kind:'open',key:language,language,source});
        check(!first.error,language+' first tokenization succeeds: '+first.error);
        check(first.full===1&&first.incremental===0,language+' first tokenization counts');
        check(first.length===source.length,language+' UTF-16 length');
        if (tokens[language]) {
          const [token, kind] = tokens[language], start = source.indexOf(token);
          check(first.ranges.some(r => r.kind === kind && r.start <= start &&
            r.end >= start + token.length), language + ' highlights ' + token + ' with category ' + kind);
        }
        const commands=[{start:0,end:0,text:' '},{start:1,end:1,text:'😀'},{start:0,end:3,text:''},{start:0,end:0,text:'/*'},{start:0,end:2,text:''}];
        for(const edit of commands){
          source=source.slice(0,edit.start)+edit.text+source.slice(edit.end);
          const next=await request({kind:'edit',key:language,language,base:revision,revision:++revision,changes:[edit]});
          check(!next.error,language+' incremental update succeeds: '+next.error);
          check(next.full===1&&next.incremental===revision-1,language+' retained its tokenizer');
          const fresh=await request({kind:'open',key:'oracle',language,source,revision});
          check(JSON.stringify(next.ranges)===JSON.stringify(fresh.ranges),language+' incremental highlights equal full recomputation');
          check(next.length===source.length&&next.length===fresh.length,language+' incremental and full offsets agree');
        }
        const query=await request({kind:'query',key:language,language,revision,from:3,to:Math.min(source.length,25)});
        check(query.incremental===revision-1&&query.full===1,language+' viewport query does not retokenize');
        check(query.ranges.every(r=>r.start>=3&&r.end<=Math.min(source.length,25)),language+' query clipped to visible range');
        const stale=await request({kind:'edit',key:language,language,base:1,revision:revision+1,changes:[{start:0,end:0,text:'wrong'}]});
        check(!!stale.error,language+' stale revision rejected');
        const unchanged=await request({key:language,language,revision});
        check(unchanged.length===source.length,language+' rejected edit does not change source');
        const rejected=await request({kind:'edit',key:language,language,base:revision,revision:revision+1,changes:[{start:0,end:0,text:'corruption'},{start:0,end:source.length+100,text:''}]});
        check(!!rejected.error,language+' invalid sequential batch rejected');
        const intact=await request({key:language,language,revision});
        check(intact.length===source.length&&JSON.stringify(intact.ranges)===JSON.stringify(unchanged.ranges),language+' invalid batch rolls back all edits');
        const emoji=source.indexOf('😀');
        const split=await request({kind:'edit',key:language,language,base:revision,revision:revision+1,changes:[{start:emoji+1,end:emoji+1,text:'x'}]});
        check(!!split.error,language+' split surrogate range rejected');
        const edits=[{start:0,end:0,text:'\n中文😀\n'},{start:1,end:5,text:''}];
        for(const edit of edits)source=source.slice(0,edit.start)+edit.text+source.slice(edit.end);
        const batch=await request({kind:'edit',key:language,language,base:revision,revision:++revision,changes:edits});
        const oracle=await request({kind:'open',key:'oracle',language,source,revision});
        check(!batch.error&&batch.full===1&&batch.incremental===revision-1,language+' sequential batch reuses its tokenizer in one edit');
        check(batch.length===source.length&&JSON.stringify(batch.ranges)===JSON.stringify(oracle.ranges),language+' multiline Unicode batch matches full tokenization');
        close(language);
      }
      for (const [language, source, delimiter] of [
        ['moonbit', 'fn say() -> String { "first \\{calc(xs[0] + 42)} end" }', '\\{'],
        ['javascript', 'const text = `first ${calc(xs[0] + `nested ${42}`)} end`;', '${'],
      ]) {
        const result = await request({ kind: 'open', key: 'interpolation', language, source });
        check(!result.error, language + ' tokenizes interpolated strings');
        for (const [token, kind] of [['first', 2], [delimiter, 7], ['calc', 6], ['42', 4], [' end', 2]]) {
          const start = source.indexOf(token);
          check(result.ranges.some(range => range.kind === kind && range.start <= start &&
            range.end >= start + token.length), language + ' colors interpolated token ' + token);
        }
        close('interpolation');
      }
      const bracket = (key, from, revision = 1) => request({ kind: 'bracket', key, from, revision });
      for (const [language, source, pairs, ignored] of [
        ['moonbit', 'fn f() {\n  println("😀 \\{items[0]} [text]")\n  // [comment]\n}', [
          [source => source.indexOf('{'), source => source.lastIndexOf('}')],
          [source => source.indexOf('[0]'), source => source.indexOf('[0]') + 2],
          [source => source.indexOf('\\{') + 1, source => source.indexOf('} [text]')],
        ], ['[text]', '[comment]']],
        ['javascript', 'const x = [\n  /\\[notCode\\]/, "😀{literal}",\n  // (comment)\n  { value: 1 }\n];', [
          [source => source.indexOf('['), source => source.lastIndexOf(']')],
        ], ['{literal}', '(comment)', '[notCode']],
        ['json', '{ "[key]": [1] }', [[source => source.indexOf('[1]'), source => source.indexOf('[1]') + 2]], ['[key]']],
      ]) {
        const key = 'brackets-' + language;
        const opened = await request({ kind: 'open', key, language, source, to: 12 });
        check(!opened.error, language + ' opens a partial syntax viewport for bracket matching');
        for (const [open, closeAt] of pairs) {
          const left = open(source), right = closeAt(source);
          const forward = await bracket(key, left), backward = await bracket(key, right);
          check(forward.offset === left && forward.partner === right, language + ' matches the opening bracket');
          check(backward.offset === right && backward.partner === left, language + ' matches the closing bracket');
        }
        for (const value of ignored) {
          const result = await bracket(key, source.indexOf(value));
          check(result.partner === -1, language + ' skips bracket in ' + value);
        }
        const unchanged = await request({ key, language, to: 12 });
        check(unchanged.full === 1 && unchanged.incremental === 0, language + ' caret lookups reuse syntax state');
        close(key);
      }
      const text = 'x(😀[y])\n([)]\n{}\n';
      const plain = await request({ kind: 'open', key: 'plain-brackets', source: text });
      check(!plain.error && !plain.ranges.length, 'plain text opens without syntax coloring');
      check((await bracket('plain-brackets', 1)).partner === text.indexOf(')'), 'plain text matches around UTF-16 input');
      check((await bracket('plain-brackets', text.indexOf(')') + 1)).partner === 1, 'matching can use the bracket immediately before the caret');
      check((await bracket('plain-brackets', text.indexOf('([)]'))).partner === -1, 'crossed delimiters remain unmatched');
      const edited = await request({ kind: 'edit', key: 'plain-brackets', base: 1, revision: 2,
        changes: [{ start: 0, end: 0, text: 'two ' }] });
      check(!edited.error && !!(await bracket('plain-brackets', 1)).error, 'bracket requests reject stale revisions');
      check((await bracket('plain-brackets', 5, 2)).partner === text.indexOf(')') + 4, 'edits rebuild the pair lookup at new offsets');
      close('plain-brackets');
      for(const language of ['moonbit','javascript']){
        let source=Array.from({length:5000},(_,i)=>language==='moonbit'?`fn f${i}(x : Int) -> Int { x + ${i} }\n`:`function f${i}(x) { return x + ${i}; }\n`).join('');
        const stress=await request({kind:'open',key:'stress',language,source,from:0,to:2000});
        if(stress.error){
          check(/Syntax (parse|query) budget exceeded/.test(stress.error),language+' large-source fallback reports only its documented time budget: '+stress.error);
          check(!stress.ranges,language+' budget cancellation publishes no partial highlights');
        } else {
          check(stress.length===source.length&&stress.ranges.length>0,language+' 5000-line source supplies viewport highlights');
        }
        close('stress');
        // Stress completion is a separate contract from incremental reuse.
        // Use one fresh fixed sample, with no retries or decreasing input sizes.
        source=source.split('\n').slice(0,1000).join('\n');
        const initial=await request({kind:'open',key:'large',language,source,from:0,to:2000});
        check(!initial.error&&initial.ranges.length>0,language+' fixed 1000-line source supplies viewport highlights');
        const tailNumber=source.split('\n').filter(Boolean).length-1;
        const token=String(tailNumber),at=source.lastIndexOf(token);
        const edit={start:at,end:at+token.length,text:String(tailNumber+1)};
        source=source.slice(0,at)+edit.text+source.slice(at+token.length);
        const next=await request({kind:'edit',key:'large',language,base:1,revision:2,changes:[edit],from:source.length-2000,to:source.length});
        check(!next.error&&next.full===1&&next.incremental===1,language+' large-source edit reuses its engine state');
        const oracle=await request({kind:'open',key:'oracle',language,source,revision:2,from:source.length-2000,to:source.length});
        check(next.length===source.length&&JSON.stringify(next.ranges)===JSON.stringify(oracle.ranges),language+' large-source incremental tail matches full tokenization');
        close('large');
      }
    }finally{worker.terminate();}
    return checks;
  }, languageCatalog.map(({ id }) => id));
  assert.ok(result.length>100);
  console.log('Syntax worker acceptance passed ('+result.length+' assertions; '+engine+').');
}finally{await browser.close();}
