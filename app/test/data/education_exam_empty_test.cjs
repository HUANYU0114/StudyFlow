const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const script = fs.readFileSync(path.resolve(__dirname, '../../assets/education_capture.js'), 'utf8');

function readExam({ cells = [], headers = ['考试时间', '课程名称'], loading = false } = {}) {
  const document = {
    readyState: 'complete',
    defaultView: { getComputedStyle: () => ({ visibility: 'visible' }) },
  };
  const shown = (tagName, innerText) => ({
    ownerDocument: document, getClientRects: () => [1], tagName, innerText,
  });
  const row = cells.length ? {
    ...shown('TR', cells.join(' ')),
    cells: cells.map(label => ({ ...shown('TD', label), querySelector: () => null })),
    querySelector: () => null,
    querySelectorAll: () => [],
  } : null;
  const table = {
    ...shown('TABLE', ''),
    tHead: { rows: [{ cells: headers.map(label => shown('TH', label)), querySelector: () => true }] },
    tBodies: [{ rows: row ? [row] : [] }],
    rows: row ? [row] : [],
    closest: () => loading ? table : null,
    querySelectorAll: () => [],
  };
  document.querySelector = () => null;
  document.querySelectorAll = selector => selector === '#exams' ? [table] : [];
  const window = { document, location: new URL('https://jwxt.nwpu.edu.cn/student/for-std/exam-arrange') };
  return vm.runInNewContext(`(${script})("exams", window, "21")`, { window });
}

test('official exam table shapes distinguish no exams from a broken or loading table', () => {
  assert.equal(readExam().status, 'empty');
  assert.equal(readExam({ cells: ['暂无考试安排信息'] }).status, 'empty');
  const unfinished = readExam({ headers: [], cells: ['暂无"未结束"的考试安排'] });
  assert.equal(unfinished.status, 'empty');
  assert.equal(unfinished.examComplete, true);
  assert.equal(readExam().examComplete, false);
  assert.notEqual(readExam({ loading: true }).examComplete, true);
  assert.equal(unfinished.emptyScope, 'unfinished');
  assert.equal(readExam({ cells: ['broken', ''] }).status, 'parse_error');
  assert.notEqual(readExam({ headers: ['新版未知字段'] }).status, 'empty');
  assert.notEqual(readExam({ loading: true }).status, 'empty');
});
