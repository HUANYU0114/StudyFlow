// Synthetic DOM. Never accesses the network or an authenticated profile.
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const code=fs.readFileSync(require.resolve('../assets/free_classroom.js'),'utf8');
const origin='https://idle-classroom.nwpu.edu.cn';
const node=(innerText,extra={})=>({innerText,click:()=>{},getClientRects:()=>[1],...extra});
function fixture() {
  const scope={campus:'',date:'2026-12-12',generation:1};
  const table={name:origin+'/api/idleclassroom/table?campus=长安校区&building=&weekOfSemester=18&startDateOfWeek=2026-12-07&endDateOfWeek=2026-12-13',responseStatus:200,startTime:12,responseEnd:15};
  const cells=Array.from({length:13},()=>node('',{classList:{length:1,contains:()=>false},children:[]}));
  const grid=[node('',{querySelector:()=>node('A'),querySelectorAll:s=>s==='.class-name'?[node('A')]:cells})];
  const dates=Array.from({length:7},(_,i)=>node('',{
    querySelector:()=>node(String(7+i)), matches:selector=>selector==='.special' && i===5,
  }));
  const controls={
    '.school-select input':[node('',{value:'长安校区'})],
    '.teach-select input':[node('',{value:'教学楼'})],
    '.week-select input':[node('',{value:'第18周'})],
    '.room-select.active':[node('按教室')],
    '.class-room-select-month .week .caption':dates,
  };
  const entries=[table];
  const doc={readyState:'complete',body:node('按教室'),querySelectorAll:s=>{
    if(s==='.free-classroom')return grid;
    return controls[s]||[];
  }};
  let time=50;
  const window={};
  class TestDate extends Date {
    constructor(...args){super(...(args.length?args:['2026-12-12T12:00:00']));}
  }
  const read=()=>vm.runInNewContext(code,{Date:TestDate,URL,window,top:window,document:doc,location:{origin,pathname:'/ui/leisureClassroom'},
    performance:{now:()=>time,getEntriesByType:()=>entries},getComputedStyle:()=>({}),__ROOM_QUERY__:scope});
  const end=()=>{time+=61000;return read();};
  return {read,end,scope,table,cells,grid,controls,entries,dates};
}
let f=fixture();
f.cells[3].classList.length=2;
assert.equal(f.read(),null);
assert.equal(f.read(),null);
assert.equal(f.read().rows[0].mask,'111?111111111');
for (const status of [403,412,429,401]) {
  f=fixture();f.table.responseStatus=status;
  assert.equal(f.read().status,status===401?'expired':'restricted');
}
f=fixture();f.read();f.scope.date='2026-12-13';assert.equal(f.end().status,'mismatch');
f=fixture();f.read();f.scope.campus='友谊校区';assert.equal(f.end().status,'mismatch');
f=fixture();f.read();f.cells.pop();assert.equal(f.end().status,'invalid');
f=fixture();f.read();f.grid.pop();assert.equal(f.end().status,'invalid');
// Reproduce the observed Windows layout without assuming resource timing exists.
f=fixture();f.entries.pop();f.read();f.read();assert.equal(f.read().status,'ready');
f=fixture();f.entries.pop();f.read();f.controls['.school-select input'][0].value='友谊校区';
assert.equal(f.end().reason,'stale');
f=fixture();f.entries.pop();f.read();f.dates[5].matches=()=>false;f.dates[6].matches=s=>s==='.special';
f.scope.date='2026-12-13';assert.equal(f.end().reason,'stale');
f=fixture();f.entries.pop();f.read();f.controls['.teach-select input'][0].value='诚字楼';
assert.equal(f.end().reason,'building');
f=fixture();f.entries.pop();f.read();f.dates.pop();assert.equal(f.end().reason,'week');
f=fixture();f.entries.pop();
for(let i=1;i<75;i++){
  const name=node('Synthetic '+i);
  f.grid.push(node('',{querySelector:()=>name,querySelectorAll:s=>s==='.class-name'?[name]:f.cells}));
}
f.read();f.read();const full=f.read();
assert.equal(full.rows.length,75);
assert.ok(full.rows.every(r=>r.mask==='1111111111111'));
assert.equal(full.campus,'长安校区');
f=fixture();f.entries.pop();f.read();
f.dates[5].matches=()=>false;
f.dates[6].matches=s=>s==='.special';
f.scope.date='2026-12-13';assert.equal(f.read(),null);
f.cells[1].classList.contains=s=>s==='grey-class';
f.read();f.read();assert.equal(f.read().rows[0].mask,'1011111111111');
f=fixture();f.entries.pop();f.scope.both=true;
let clicks=0;
f.controls['.school-select input'][0].click=()=>{
  clicks++;
  f.controls['.el-select-dropdown__item']=[node('友谊校区',{click:()=>{
    clicks++;
    f.controls['.school-select input'][0].value='友谊校区';
  }})];
};
for(let i=0;i<7;i++) assert.equal(f.read(),null);
assert.equal(clicks,2);
f.grid[0]=node('',{querySelector:()=>node('B'),querySelectorAll:s=>s==='.class-name'?[node('B')]:f.cells});
f.read();f.read();const both=f.read();
assert.equal(both.parts.length,2);
assert.equal(both.parts[1].campus,'友谊校区');
assert.equal(both.parts[0].rows[0].name,'A');
assert.equal(both.parts[1].rows[0].name,'B');
f=fixture();f.entries.pop();f.scope.both=true;
f.read();f.read();f.read();const partial=f.end();
assert.equal(partial.parts.length,1);assert.equal(partial.failure,'mismatch');
console.log('PASS synthetic classroom DOM checks, including 75x13 and changed date');
