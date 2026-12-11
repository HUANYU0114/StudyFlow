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
