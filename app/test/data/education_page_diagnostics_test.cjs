const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const app = path.resolve(__dirname, '../..');
const native = fs.readFileSync(path.join(app, 'windows/runner/education_browser.cpp'), 'utf8');
const classifier = native.match(/kEducationPageState\[\] = LR"JS\(([\s\S]+?)\)JS";/)[1];
const page = fs.readFileSync(path.join(app, 'assets/education_page.js'), 'utf8');

function synthetic({ body = '', title = '', heading, login = false, semesters = false } = {}) {
  const location = new URL('https://jwxt.nwpu.edu.cn/student/for-std/course-table');
  const document = {
    readyState: 'complete',
    title,
    body: { innerText: body },
    scripts: semesters ? [{ textContent: 'var semesters = [];' }] : [],
    querySelector: selector => selector === 'h1' && heading ? { innerText: heading } : null,
    querySelectorAll: selector => selector.includes('input[type=password]') && login
      ? [{ getClientRects: () => [1] }] : [],
  };
  const window = { document, location };
  return { document, location, window };
}

test('Windows labels authentication, restriction headings and legitimate notices separately', () => {
  assert.equal(vm.runInNewContext(classifier, synthetic({ login: true })), 'authentication');
  assert.equal(vm.runInNewContext(classifier, synthetic({ heading: '412 Precondition Failed' })), 'restricted');
  const normal = synthetic({ body: '公告：若出现访问受限，请联系教务处。' });
  normal.location.pathname = '/student/home';
  assert.equal(vm.runInNewContext(classifier, normal), 'ready');
});

test('term reader distinguishes official error pages from normal notices', () => {
  const read = context => vm.runInNewContext(`(${page})(() => ({}), "terms", null)`, context);
  const restricted = read(synthetic({ title: 'Too Many Requests', body: 'synthetic-private-data' }));
  assert.equal(restricted.status, 'restricted');
  assert.equal(restricted.reason, 'page');
  assert.equal(JSON.stringify(restricted).includes('synthetic-private-data'), false);
  assert.equal(read(synthetic({ body: '公告：若出现访问受限，请联系教务处。', semesters: true })).status, 'ok');
  assert.equal(read(synthetic()).status, 'awaiting_data');
});

test('runtime semester metadata carries the official current term separately from selection', () => {
  const context = synthetic();
  context.window.semesters = [
    { id: 21, code: '2026-2027-1', startDate: '2026-09-07', endDate: '2027-01-15', isCurrent: true },
    { id: 19, code: '2025-2026-2', startDate: '2026-03-02', endDate: '2026-07-10' },
  ];
  const original = context.document.querySelector;
  context.document.querySelector = selector => selector.startsWith('#allSemesters')
    ? { selectize: { getValue: () => '19' } } : original(selector);
  const result = vm.runInNewContext(`(${page})(() => ({}), "terms", null)`, context);
  assert.equal(result.status, 'ok');
  assert.equal(result.termId, '19');
  assert.equal(result.currentTermId, '21');
  assert.match(result.semesterScript, /"id":21/);
  assert.match(result.semesterScript, /"id":19/);
});

test('term reader opens the official timetable link once and reads its same-origin frame', () => {
  const home = synthetic();
  home.location.pathname = '/student/home';
  const frame = synthetic({ semesters: true });
  let clicks = 0;
  let added = false;
  const link = new URL('https://jwxt.nwpu.edu.cn/student/for-std/course-table');
  link.getClientRects = () => [1];
  link.click = () => clicks++;
  home.document.querySelectorAll = selector => {
    if (selector === 'a[href]') return [link];
    if (added && selector === 'iframe, frame') {
      return [{ getClientRects: () => [1], contentWindow: frame.window }];
    }
    return [];
  };
  const read = () => vm.runInNewContext(`(${page})(() => ({}), 'terms', null)`, home);
  assert.equal(read().status, 'awaiting_route');
  assert.equal(read().status, 'awaiting_route');
  assert.equal(clicks, 1);
  added = true;
  const result = read();
  assert.equal(result.status, 'ok');
  assert.equal(result.diagnosis.frame, 'frame');
});

test('catalogue before timetable stays pending, then reports partial coverage', () => {
  const context = synthetic();
  context.document.querySelector = selector => selector.startsWith('#allSemesters') ? { value: '21' } : null;
  context.collector = operation => operation === 'scheduleResponse'
    ? { status: 'ok', structured: { lessons: [{ nameZh: 'Fixture' }] } }
    : { status: 'unrecognized_page' };
  let now = 20_000;
  context.Date = { now: () => now };
  const read = () => vm.runInNewContext(`(${page})(collector, "schedule", "21")`, context);
  assert.equal(read().status, 'awaiting_data');
  now += 2_000;
  assert.equal(read().status, 'awaiting_data');
  now += 4_000;
  const fallback = read();
  assert.equal(fallback.status, 'partial');
  assert.equal(fallback.structured.lessons.length, 1);
});

test('the official home opens its timetable tab once through the existing link', () => {
  const context = synthetic();
  context.location.pathname = '/student/home';
  let clicks = 0;
  const links = [
    { origin: 'https://example.invalid', pathname: '/student/for-std/course-table',
      getClientRects: () => [1], click: () => assert.fail('Must stay on the official site') },
    { origin: context.location.origin, pathname: '/student/for-std/course-table',
      getClientRects: () => [1], click: () => clicks++ },
  ];
  context.document.querySelectorAll = selector => selector === 'a[href]' ? links : [];
  const read = () => vm.runInNewContext(`(${page})(() => ({}), "schedule", "21")`, context);
  assert.equal(read().status, 'awaiting_route');
  assert.equal(read().status, 'awaiting_route');
  assert.equal(clicks, 1);
});

test('withdrawal evidence requires two stable samples at the official exam route', () => {
  const ctx = synthetic();
  ctx.location.pathname = '/student/for-std/exam-arrange/info/123';
  ctx.document.querySelector = s => s === 'table#exams' ? { closest: () => null } : null;
  ctx.collect = () => ({status:'empty', emptyScope:'unfinished', examComplete:true, records:[]});
  const read = () => vm.runInNewContext('(' + page + ')(collect,"exams","212")',ctx);
  assert.equal(read().status, 'awaiting_data');
  const result = read();
  assert.equal(result.status,'empty');
  assert.equal(result.examComplete,true);
  assert.equal(result.examTermId,'212');
  assert.equal(result.diagnosis.route,'/student/for-std/exam-arrange/:detail');
  ctx.collect = () => ({status:'ok', examComplete:true, records:[{courseName:'sample'}]});
  assert.equal(read().status, 'awaiting_data');
  ctx.collect = () => ({status:'partial', examComplete:true, records:[{courseName:'sample'}]});
  assert.equal(read().examComplete,false);
});
