// Synthetic DOM. Never accesses the network or an authenticated profile.
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const code=fs.readFileSync(require.resolve('../assets/free_classroom.js'),'utf8');
const origin='https://idle-classroom.nwpu.edu.cn';
const node=(innerText,extra={})=>({innerText,getClientRects:()=>[1],...extra});
function fixture() {
  const scope={campus:'',date:'2026-12-12',generation:1};
  const table={name:origin+'/api/idleclassroom/table?campus=长安校区&building=&weekOfSemester=18&startDateOfWeek=2026-12-07&endDateOfWeek=2026-12-13',responseStatus:200,startTime:12,responseEnd:15};
  const cells=Array.from({length:13},()=>node('',{classList:{length:1,contains:()=>false},children:[]}));
  const grid=[node('',{querySelectorAll:s=>s==='.class-name'?[node('A')]:cells})];
  const doc={readyState:'complete',body:node('按教室'),querySelectorAll:s=>{
    if(s==='.free-classroom')return grid;
    if(s.startsWith('input,select'))return [node('长安校区')];
    if(s.startsWith('[class*='))return [node('12/12')];
    return [];
  }};
  let time=50;
  const window={};
  const read=()=>vm.runInNewContext(code,{URL,window,top:window,document:doc,location:{origin,pathname:'/ui/leisureClassroom'},
    performance:{now:()=>time,getEntriesByType:()=>[table]},getComputedStyle:()=>({}),__ROOM_QUERY__:scope});
  const end=()=>{time+=61000;return read();};
  return {read,end,scope,table,cells,grid};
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
console.log('PASS synthetic classroom DOM checks');
