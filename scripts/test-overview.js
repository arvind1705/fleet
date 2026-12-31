const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

async function test() {
  const html = fs.readFileSync('portal/index.html', 'utf8');
  const script = html.split('<script>')[1].split('</script>')[0];
  const summary = {}, message = {};
  const alert = {querySelector: () => message};
  const context = vm.createContext({
    location: {hostname: 'devbox.local'},
    document: {getElementById: id => id === 'summary' ? summary : alert},
    AbortSignal, setTimeout: () => {}, fetch: async () => ({ok: false, status: 503}),
  });
  await vm.runInContext(script, context);
  assert.match(summary.innerHTML, /Retry/);

  context.render = () => {};
  await context.stackAction('devbox', 'langfuse', 'start');
  assert.equal(alert.hidden, false);
  assert.match(message.textContent, /langfuse.*503/);
  context.fetch = async () => { throw new Error('timeout'); };
  await context.stackAction('devbox', 'langfuse', 'start');
  assert.match(message.textContent, /No response/);

  vm.runInContext('state.inv = {nodes: {mini: {}, devbox: {}}}', context);
  const polls = [];
  context.poll = async id => polls.push(id);
  await Promise.all([context.refreshNow(), context.refreshNow()]);
  assert.deepEqual(polls, ['mini', 'devbox']);
}
test().catch(error => { console.error(error); process.exitCode = 1; });
