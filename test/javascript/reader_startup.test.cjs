const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const { JSDOM } = require('jsdom');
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

test('tap zones use the visible spread even with an offset chapter frame', async t => {
  const { context, events } = open();
  await context.displayPromise;
  const dom = new JSDOM('<div id="viewer"><iframe></iframe></div>');
  t.after(() => dom.window.close());
  context.document = dom.window.document;
  const frame = context.document.querySelector('iframe');
  frame.getBoundingClientRect = () => ({ left: -1980 });
  frame.parentNode.getBoundingClientRect = () => ({ left: 20, width: 1000 });
  const win = frame.contentWindow;
  const turns = [];
  context.prevPage = () => turns.push('prev');
  context.nextPage = () => turns.push('next');
  context.injectTouchHandlers({ window: win, document: win.document });
  const click = clientX => win.document.dispatchEvent(new win.MouseEvent('click', { clientX }));
  click(2500);
  assert.equal(events.at(-1).channel, 'ToggleUI');
  assert.deepEqual(turns, []);
  click(2100);
  click(2900);
  assert.deepEqual(turns, ['prev', 'next']);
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

test('selection menu moves away from the lower lines and follows the dragged end', async t => {
  const { context, callbacks, rendition } = open();
  await context.displayPromise;
  const dom = new JSDOM('<div id="selection-bar"></div><iframe></iframe>');
  t.after(() => dom.window.close());
  context.document = dom.window.document;
  context.window.innerHeight = 720;
  context.twoColumns = false;
  const frame = context.document.querySelector('iframe');
  frame.getBoundingClientRect = () => ({ top: 60 });
  const bar = context.document.getElementById('selection-bar');
  Object.defineProperty(bar, 'offsetHeight', { value: 164 });
  const win = frame.contentWindow;
  const doc = win.document;
  doc.body.textContent = 'A selected phrase';
  const text = doc.body.firstChild;
  const contents = { window: win, document: doc };
  rendition.getContents = () => [contents];
  context.injectTouchHandlers(contents);
  const selection = win.getSelection();
  let rect = { top: 425, bottom: 450 };
  win.Range.prototype.getBoundingClientRect = () => rect;
  selection.setBaseAndExtent(text, 0, text, 4);
  callbacks.selected('first', contents);
  assert.ok(bar.classList.contains('at-top'));
  rect = { top: 10, bottom: 40 };
  doc.dispatchEvent(new win.Event('selectionchange'));
  assert.ok(!bar.classList.contains('at-top'));
  rect = { top: 10, bottom: 635 };
  selection.setBaseAndExtent(text, 0, text, text.length);
  doc.dispatchEvent(new win.Event('selectionchange'));
  assert.ok(bar.classList.contains('at-top'));
  selection.setBaseAndExtent(text, text.length, text, 0);
  doc.dispatchEvent(new win.Event('selectionchange'));
  assert.ok(!bar.classList.contains('at-top'));
  context.dismissSelection();
  assert.equal(bar.style.display, 'none');
});

test('touch selection in a single column stays on the visible page in both directions', async t => {
  const { context, rendition, events } = open();
  await context.displayPromise;
  const dom = new JSDOM('<div id="selection-bar"></div><iframe></iframe>');
  t.after(() => dom.window.close());
  const frame = dom.window.document.querySelector('iframe');
  const doc = frame.contentDocument;
  doc.body.textContent = 'beforeVISIBLEafter';
  const text = doc.body.firstChild;
  const selection = frame.contentWindow.getSelection();
  function point(offset) {
    const range = doc.createRange();
    range.setStart(text, offset);
    range.collapse(true);
    return range;
  }
  const container = { scrollLeft: 360, getBoundingClientRect: () => ({ left: 0, right: 360 }) };
  frame.getBoundingClientRect = () => ({ left: -container.scrollLeft });
  frame.contentWindow.Range.prototype.getBoundingClientRect = function() {
    return { left: this.startOffset < 6 ? 150 : 370, right: this.endOffset > 13 ? 800 : 700 };
  };
  const contents = {
    window: frame.contentWindow, document: doc, range: point,
    cfiFromRange: range => [range.startOffset, range.endOffset],
  };
  context.Range = dom.window.Range;
  context.document = dom.window.document;
  rendition.manager = { container };
  rendition.currentLocation = () => ({ start: { cfi: 6 }, end: { cfi: 13 } });
  rendition.getContents = () => [contents];
  context.injectTouchHandlers(contents);
  const touch = () => doc.dispatchEvent(new dom.window.TouchEvent('touchstart', {
    touches: [{ clientX: 410, clientY: 72 }],
  }));
  touch();
  assert.equal(context.selectionPage, null);
  context.twoColumns = false;
  for (const [anchor, focus, expected] of [[6, 18, 'VISIBLE'], [13, 0, 'VISIBLE']]) {
    touch();
    selection.setBaseAndExtent(text, anchor, text, focus);
    container.scrollLeft += 70;
    doc.dispatchEvent(new dom.window.Event('selectionchange'));
    assert.equal(container.scrollLeft, 360);
    assert.equal(selection.toString(), expected);
    assert.equal(selection.anchorOffset, anchor);
    context.askClaudeSelection();
    const payload = JSON.parse(events.at(-1).message);
    assert.deepEqual(payload, { action: 'claude', text: expected, cfiRange: [6, 13] });
    assert.equal(context.selectionPage, null);
  }
});
