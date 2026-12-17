import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';

class Element {
  children = [];
  listeners = {};
  value = '';
  textContent = '';
  disabled = false;
  classList = {add(){},remove(){},toggle(){}};
  constructor(tag = 'div') { this.tag = tag; }
  append(...children) { this.children.push(...children); }
  replaceChildren(...children) { this.children = children; }
  setAttribute() {}
  removeAttribute() {}
  addEventListener(name, listener) { this.listeners[name] = listener; }
  querySelector() { return new Element(); }
  querySelectorAll() { return []; }
  add() {}
}
const elements = new Map();
const get = id => {
  if (!elements.has(id)) elements.set(id,new Element());
  return elements.get(id);
};
const flatten = element => [element,...element.children.flatMap(c=>c instanceof Element ? flatten(c):[])];
const document = {
  getElementById:get,
  createElement:tag=>new Element(tag),
  querySelectorAll:selector=>selector === '.pagination button'
    ? flatten(get('content')).filter(el=>el.tag === 'button') : [],
};
const context = vm.createContext({
  document,Node:Element,Option:Element,console,Date,Number,Set,
  config:{},AdminSession:class {},validateConfig:()=>({ready:true}),
  featureRows:()=>[],voiceRows:()=>[],formatDuration:String,label:String,
});
const source = readFileSync(new URL('app.js',import.meta.url),'utf8').replace(/^import .*;\n/gm,'');
vm.runInContext(source + `
globalThis.ui = {
  selectView, loadData, render,
  setSession(value) { session = value; },
  setDownloads(value) {
    view = 'downloads'; downloads = value; downloadPage = value.page;
    downloadQuery = {from:value.from,to:value.to,search:'',edition:'',sort:'completions',page:value.page,page_size:value.page_size};
  },
  getState() { return {view,loading,downloadPage}; }
};`,context);
const {ui} = context;
const deferred = () => {
  let resolve;
  const promise = new Promise(done=>{resolve=done;});
  return {promise,resolve};
};
const flush = () => new Promise(resolve=>setImmediate(resolve));
const data = page=>({
  from:'2026-12-01',to:'2026-12-12',started_at:'2026-12-01',
  summary:{first_grants:1,confirmed_completions:1},daily:[],books:[],
  page,page_size:25,total_rows:100,
});
let pending = deferred();
const calls = [];
ui.setSession({user:{email:'admin@example.test'},downloadStatistics(filters){calls.push({...filters});return pending.promise;}});
ui.setDownloads(data(1));
ui.render();
const next = flatten(get('content')).find(el=>el.textContent === '下一页');
next.listeners.click();
next.listeners.click();
assert.equal(calls.length,1);
assert.equal(calls[0].page,2);
assert.equal(calls[0].from,'2026-12-01');
assert.equal(calls[0].sort,'completions');
assert.equal(ui.getState().downloadPage,2);
assert.equal(next.disabled,true);
assert.equal(get('content').children.length,0);
pending.resolve(data(2));
await flush();
assert.equal(ui.getState().loading,false);
const nextAgain = flatten(get('content')).find(el=>el.textContent === '下一页');
get('from').value='2026-12-06';
get('to').value='2026-12-09';
get('download-search').value='Unapplied author';
get('download-edition').value='Unapplied edition';
get('download-sort').value='grants';
pending = deferred();
nextAgain.listeners.click();
assert.equal(calls[1].page,3,'next request derives from acknowledged response page');
for (const key of ['from','to','search','edition','sort']) {
  assert.equal(calls[1][key],calls[0][key],`pagination preserves acknowledged ${key}, not unsaved controls`);
}
pending.resolve(data(3));
await flush();

const analytics = deferred();
const summaryCalls = [];
ui.setSession({user:{email:'admin@example.test'},summary(filters){summaryCalls.push({...filters});return analytics.promise;}});
get('from').value='2026-12-05';
get('to').value='2026-12-10';
ui.selectView('overview');
assert.equal(summaryCalls.length,1,'switching back always reloads analytics for selected dates');
assert.equal(summaryCalls[0].from,'2026-12-05');
assert.equal(summaryCalls[0].to,'2026-12-10');
assert.equal(get('updated').textContent,'','old UTC footer disappears during request');
assert.equal(get('content').children.length,0,'old business or cached analytics data not shown during request');
analytics.resolve({from:'2026-12-05',to:'2026-12-10',updated_at:'2026-12-10',filters:{app_versions:[],os_versions:[]},overview:{},daily:[]});
await flush();
assert.match(get('updated').textContent,/2026-12-05 至 2026-12-10/);
assert.doesNotMatch(get('updated').textContent,/UTC/);
assert.equal(ui.getState().view,'overview');
console.log('Admin real-app pagination and cross-tab query state regressions passed');
