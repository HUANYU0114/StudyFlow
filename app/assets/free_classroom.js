// Evaluated only in the visible top-level service. No requests, credential or storage access.
((query) => {
  if (window !== top || location.origin !== 'https://idle-classroom.nwpu.edu.cn' ||
      location.pathname !== '/ui/leisureClassroom') return null;
  const all = (selector, node=document) => Array.from(node.querySelectorAll(selector));
  const visible = node => node.getClientRects().length && getComputedStyle(node).visibility !== 'hidden';
  const text = node => (node.innerText || '').trim();
  const seen = window.__sfRoomRead ??= {start:performance.now(), previous:'', count:0};
  const elapsed = performance.now() - seen.start;
  const fail = status => ({status});
  const wait = (status, reason) => {
    seen.count = 0;
    return elapsed > 60000 ? {status,reason} : null;
  };
  try {
    const resources = performance.getEntriesByType('resource').filter(entry => {
      const url = new URL(entry.name);
      return url.origin === location.origin && url.pathname.startsWith('/api/idleclassroom/');
    });
    for (const entry of resources) {
      if ([403,412,429].includes(entry.responseStatus)) return fail('restricted');
      if ([401,419].includes(entry.responseStatus)) return fail('expired');
    }
    if (all('input[type=password]').some(visible)) return fail('expired');
    if (/^(403|412|429|访问受限|请求过于频繁)/.test(text(document.body))) return fail('restricted');
    if (document.readyState !== 'complete' ||
        all('.el-loading-mask,.ant-spin-spinning,[aria-busy=true]').some(visible))
      return wait('timeout','loading');

    const tables = resources.filter(e => new URL(e.name).pathname === '/api/idleclassroom/table')
      .sort((a,b)=>a.responseEnd-b.responseEnd);
    const table = tables.at(-1);
    if (!table) return wait('invalid','table');
    if (table.responseStatus && table.responseStatus !== 200) return fail('network');
    if (tables.some(e=>e.startTime>table.startTime)) return wait('mismatch','order');
    const params = new URL(table.name).searchParams;
    const dateKey = v => (v || '').replace(/\D/g,'');
    const day = new Date(query.date+'T00:00:00Z');
    const monday = new Date(day);
    monday.setUTCDate(day.getUTCDate()-(day.getUTCDay()+6)%7);
    const sunday = new Date(monday);
    sunday.setUTCDate(monday.getUTCDate()+6);
    const key = d => dateKey(d.toISOString().slice(0,10));
    if (dateKey(params.get('startDateOfWeek')) !== key(monday) ||
        dateKey(params.get('endDateOfWeek')) !== key(sunday) ||
        !params.get('weekOfSemester')) return wait('mismatch','week');
    if (!params.has('building') || params.get('building') !== '')
      return wait('mismatch','building');

    const controls = all('input,select,.el-select__selected-item,.ant-select-selection-item')
      .filter(visible).map(n=>n.tagName==='SELECT'?n.selectedOptions[0]?.text:n.value||text(n));
    const campus = controls.find(v=>['友谊校区','长安校区'].includes(v));
    if (!campus || (query.campus && campus !== query.campus) || ![campus,campus.slice(0,2)].includes(params.get('campus')))
      return wait('mismatch','campus');
    // Require one selected day inside the verified week, never today's wall clock.
    const marked = all('[class*="active"],[class*="select"],[class*="current"],[aria-selected=true]')
      .filter(visible).map(text).filter(t=>t.length<=24);
    const days = new Set();
    for (const label of marked) {
      const match = label.match(/(?:^|\D)(\d{1,2})[月./-](\d{1,2})(?!\d)/);
      if (match) days.add(+match[1]*100 + +match[2]);
    }
    if (days.size!==1 || !days.has((day.getUTCMonth()+1)*100+day.getUTCDate()))
      return wait('mismatch','day');

    const grid = all('.free-classroom').filter(visible);
    const explicit = !grid.length && all('.el-empty,.ant-empty,.no-data').some(n=>
      visible(n) && /^没有相关数据[！!]?$/.test(text(n)));
    if (!grid.length && !explicit) return wait('invalid','grid');
    if (grid.length>1500) return fail('invalid');
    const rows = grid.map(row=>{
      const names=all('.class-name',row);
      const name=names.length===1 ? text(names[0]) : '';
      const cells=all('.class-detail-info',row);
      if (!name || name.length>80 || cells.length!==13) throw Error();
      const mask=cells.map(cell=>{
        if (!visible(cell) || cell.classList.contains('grey-class')) return '0';
        return cell.classList.length===1 && !text(cell) && !cell.children.length ? '1' : '?';
      }).join('');
      return {name,mask};
    });
    if (rows.length && rows.every(row=>!/[01]/.test(row.mask))) return wait('invalid','cells');
    const signature = JSON.stringify([table.startTime,table.responseEnd,rows,explicit]);
    if (seen.previous!==signature) {
      seen.previous=signature;
      seen.count=0;
      return null;
    }
    if (++seen.count<2) return null;
    return {status:explicit?'empty':'ready',generation:query.generation,
      campus,date:query.date,building:'',fresh:true,explicit,rows};
  } catch (_) { return wait('invalid','structure'); }
})(__ROOM_QUERY__)
