const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const html = fs.readFileSync(__dirname + '/../../assets/reader.html', 'utf8');
const script = html.slice(html.lastIndexOf('<script>') + 8, html.lastIndexOf('</script>'))
  .replace('{{{EPUB_URL_JSON}}}', '"book.epub"')
  .replace('{{{EPUB_DATA_JSON}}}', 'null')
  .replace('var startup = {};', 'var startup = { cfi: "saved", twoColumns: true };');

function open() {
  const events = [];
  const displays = [];
  const callbacks = {};
  const rendition = {
    hooks: { content: { register() {} } },
    display(cfi) { displays.push(cfi); },
    on(name, fn) { callbacks[name] = fn; },
  };
  const context = {
    window: { chrome: { webview: { postMessage(event) { events.push(event); } } } },
    document: { getElementById() {}, addEventListener() {} },
    RucioFootnotes: { create() {} },
    RucioNavigation: { toc() { return []; } },
    ePub: () => ({
      opened: Promise.resolve(), loaded: {},
      renderTo(_, options) {
        assert.equal(options.spread, 'always');
        return rendition;
      },
    }),
    setTimeout() {},
  };
  vm.runInNewContext(script, context);
  return { context, events, callbacks, displays, rendition };
}

test('first display restores the saved position without reporting false zero progress', async () => {
  const { context, displays, callbacks, events } = open();
  await context.displayPromise;
  assert.deepEqual(displays, ['saved']);
  callbacks.relocated({ start: { cfi: 'saved' } });
  assert.equal(JSON.parse(events.at(-1).message).percentage, null);
});

test('rapid turns are serialized with at most one pending direction', async () => {
  const { context, rendition } = open();
  await context.displayPromise;
  let release;
  const turns = [];
  rendition.next = () => new Promise(resolve => {
    turns.push('next');
    release = resolve;
  });
  rendition.prev = () => turns.push('prev');
  context.nextPage();
  context.nextPage();
  context.prevPage();
  await new Promise(setImmediate);
  assert.deepEqual(turns, ['next']);
  release();
  await new Promise(setImmediate);
  assert.deepEqual(turns, ['next', 'prev']);
});
