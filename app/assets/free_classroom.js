// Top-level service only. Operate visible controls once per target, never send API requests.
((query) => {
  if (window !== top || location.origin !== 'https://idle-classroom.nwpu.edu.cn' ||
      location.pathname !== '/ui/leisureClassroom') return null;
  const all = (selector, node=document) => Array.from(node.querySelectorAll(selector));
  const visible = node => node.getClientRects().length && getComputedStyle(node).visibility !== 'hidden';
  const text = node => (node.innerText || '').trim();
  const seen = window.__sfRoomRead ??= {start:performance.now(), previous:'', count:0};
  const elapsed = performance.now() - seen.start;
  const fail = (status,reason) => seen.first ?
    {status:'batch',parts:[seen.first],failure:status,reason} : {status,reason};
  const wait = (status, reason) => {
    seen.count = 0;
    return elapsed > (seen.first ? 30000 : 60000) ? fail(status,reason) : null;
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
    if (table && table.responseStatus && table.responseStatus !== 200) return fail('network');
    if (tables.some(e=>e.startTime>table.startTime)) return wait('mismatch','order');
    const params = table && new URL(table.name).searchParams;
    const dateKey = v => (v || '').replace(/\D/g,'');
    const day = new Date(query.date+'T00:00:00Z');
    const monday = new Date(day);
    monday.setUTCDate(day.getUTCDate()-(day.getUTCDay()+6)%7);
    const sunday = new Date(monday);
    sunday.setUTCDate(monday.getUTCDate()+6);
    const key = d => dateKey(d.toISOString().slice(0,10));
    if (table && (dateKey(params.get('startDateOfWeek')) !== key(monday) ||
        dateKey(params.get('endDateOfWeek')) !== key(sunday) ||
        !params.get('weekOfSemester'))) return wait('mismatch','week');
    if (table && (!params.has('building') || params.get('building') !== ''))
      return wait('mismatch','building');

    // WebView2 may have a populated weekly grid but no table resource timing.
    // Validate the rendered controls independently; never read a different week
    // from day-of-month numbers alone.
    const shown = selector => all(selector).filter(visible);
    const input = selector => {
      const fields = shown(selector);
      return fields.length === 1 ? fields[0].value.trim() : '';
    };
    const campus = input('.school-select input');
    const building = input('.teach-select input');
    const week = input('.week-select input');
    const tabs = shown('.room-select.active');
    const grid = shown('.free-classroom');
    if (grid.length>1500) return fail('invalid');
    const dates = shown('.class-room-select-month .week .caption');
    const dayNumbers = dates.map(n => Number(text(n.querySelector('.number-date') || n)));
    const index = (day.getUTCDay()+6)%7;
    const matchedWeek = dates.length===7 && dayNumbers.every((num,i)=>
      num===new Date(monday.getTime()+i*86400000).getUTCDate());
    const marked = dates.filter(n=>n.matches('.active,.selected,[aria-selected=true]'));
    const selected = marked.length ? marked : dates.filter(n=>n.matches('.special'));
    const selectedIndex = selected.length===1 ? dates.indexOf(selected[0]) : -1;
    const now = new Date();
    const today = Date.UTC(now.getFullYear(),now.getMonth(),now.getDate());
    const currentWeek = today>=monday.getTime() && today<=sunday.getTime();
    const scope = JSON.stringify([campus,building,week,dayNumbers,selectedIndex]);
    // Remember the earlier grid even when its controls do not match the request.
    // A changed selection alone cannot promote an old grid.
    const fingerprint = grid.map(row=>[text(row.querySelector('.class-name') || row).slice(0,80),
      all('.class-detail-info',row).map(c=>c.classList.contains('grey-class')?'0':'1').join('')]);
    const contents = JSON.stringify(fingerprint);
    if (seen.scope && seen.scope!==scope && seen.contents && seen.contents!=='[]') {
      seen.stale = seen.contents;
    }
    seen.scope=scope;
    seen.contents=contents;
    if (tabs.length!==1 || text(tabs[0])!=='按教室') return wait('mismatch','mode');
    if (!/^第\s*\d+\s*周/.test(week) || (!table && !currentWeek) || !matchedWeek)
      return wait('mismatch','week');
    if (building!=='教学楼') return wait('mismatch','building');
    const campuses=['友谊校区','长安校区'];
    if (!campuses.includes(campus) ||
        (table && ![campus,campus.slice(0,2)].includes(params.get('campus'))))
      return wait('mismatch','campus');
    const target = seen.target || query.campus;
    if (target && campus!==target) {
      if (!campuses.includes(target)) return fail('mismatch');
      // No second switch if the site has already received the selection.
      if (!seen.opened && grid.length) {
        seen.opened=true;
        seen.beforeNames=JSON.stringify(fingerprint.map(f=>f[0]).sort());
        shown('.school-select input')[0].click();
      } else if (seen.opened && !seen.chosen) {
        const options=shown('.el-select-dropdown__item').filter(n=>text(n)===target);
        if (options.length===1) {
          seen.chosen=true;
          options[0].click();
        }
      }
      return wait('mismatch','campus');
    }
    if (seen.beforeNames && grid.length &&
        seen.beforeNames===JSON.stringify(fingerprint.map(f=>f[0]).sort()))
      return wait('mismatch','stale');
    if (selectedIndex!==index) {
      if (grid.length && selectedIndex>=0 && seen.dateCampus!==campus) {
        seen.dateCampus=campus;
        dates[index].click();
      }
      return wait('mismatch','day');
    }
    if (seen.stale===contents) return wait('mismatch','stale');
    const explicit = !!table && !grid.length && shown('.el-empty,.ant-empty,.no-data').some(n=>
      /^没有相关数据[！!]?$/.test(text(n)));
    if (!grid.length && !explicit) return wait('invalid','grid');
    const rows = grid.map(row=>{
      const names=all('.class-name',row);
      const name=names.length===1 ? text(names[0]) : '';
      const cells=all('.class-detail-info',row);
      if (!name || name.length>80 || cells.length!==13) throw Error();
      const mask=cells.map(cell=>{
        if (!visible(cell)) return '?';
        if (cell.classList.contains('grey-class')) return '0';
        return cell.classList.length===1 && !text(cell) && !cell.children.length ? '1' : '?';
      }).join('');
      return {name,mask};
    });
    if (rows.length && rows.every(row=>!/[01]/.test(row.mask))) return wait('invalid','cells');
    const signature = JSON.stringify([scope,table?.startTime,table?.responseEnd,rows,explicit]);
    if (seen.previous!==signature) {
      seen.previous=signature;
      seen.count=0;
      return null;
    }
    if (++seen.count<2) return null;
    const part={status:explicit?'empty':'ready',generation:query.generation,
      campus,date:query.date,building:'',fresh:true,explicit,rows};
    if (!query.both) return part;
    if (!seen.first) {
      seen.first=part;
      seen.target=campuses.find(c=>c!==campus);
      seen.start=performance.now();
      seen.count=0;
      return null;
    }
    return {status:'batch',parts:[seen.first,part]};
  } catch (_) { return wait('invalid','structure'); }
})(__ROOM_QUERY__)
