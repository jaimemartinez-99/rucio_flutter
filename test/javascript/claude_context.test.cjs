const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { JSDOM } = require('jsdom');
const context = require('../../assets/epubjs/claude_context.js');
const epub = fs.readFileSync(path.join(__dirname, '../../assets/epubjs/epub.min.js'), 'utf8');

function fixture(t, chapters, maxCharacters, toc = []) {
  const window = new JSDOM('', { runScripts: 'outside-only' }).window;
  window.eval(epub);
  const CFI = window.ePub.CFI;
  const loaded = [];
  const windows = [];
  const sections = chapters.map((chapter, index) => {
    const chapterWindow = new JSDOM(`<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Future spoiler</title></head><body>${chapter.text || chapter}</body></html>`, { contentType: 'application/xhtml+xml' }).window;
    windows.push(chapterWindow);
    const document = chapterWindow.document;
    return {
      index, document, href: `${index}.xhtml`, linear: chapter.linear !== false,
      load: async () => { loaded.push(index); if (chapter.fail) throw new Error('Load failed'); return document.documentElement; },
      cfiFromRange: range => new CFI(range, `/6/${(index + 1) * 2}`).toString()
    };
  });
  const book = { load() {}, spine: { length: sections.length, get: index =>
    typeof index === 'string' ? sections.find(item => item.href === index) : sections[index] } };
  t.after(() => { window.close(); windows.forEach(window => window.close()); });
  return { reader: context.create({ book, CFI, maxCharacters, toc: () => toc }), sections, loaded, CFI };
}

test('Summary includes exactly chapters 1–10 or 5–8 in a longer book', async t => {
  const chapters = Array.from({ length: 12 }, (_, i) => 'Capítulo ' + (i + 1));
  const toc = chapters.map((label, i) => ({ label, href: i + '.xhtml' }));
  const { reader } = fixture(t, chapters.map(label => '<p>' + label + '</p>'), undefined, toc);
  for (const [first, last] of [[1, 10], [5, 8]]) {
    const range = await reader.summary({ first: first - 1, last: last - 1 });
    assert.deepEqual(range.sections.map(section => section.text), chapters.slice(first - 1, last));
  }
});

test('Summary uses nested EPUB chapter boundaries, including fragments in one XHTML', async t => {
  const toc = [{label:'Parte', subitems:[
    {label:'Cinco', href:'0.xhtml#cinco'},
    {label:'Seis', href:'0.xhtml#seis'},
    {label:'Siete', href:'3.xhtml#siete'}
  ]}];
  const { reader, loaded } = fixture(t, [
    '<p>Cuatro</p><h2 id="cinco">5</h2><p>Texto</p><h2 id="seis">6</h2>',
    '<p>Continuación</p>',
    {text:'<p>Notas</p>', linear:false},
    '<p>Última frase</p><h2 id="siete">7</h2><p>Futuro</p>',
    '<p>Más tarde</p>'
  ], undefined, toc);
  assert.deepEqual((await reader.summary()).labels, ['Cinco','Seis','Siete']);
  assert.deepEqual(loaded, []);
  const five = await reader.summary({first:0,last:0});
  assert.deepEqual(five.sections.map(s=>s.text), ['5\n\nTexto']);
  assert.deepEqual(loaded, [0]);
  const fiveSix = await reader.summary({first:0,last:1});
  assert.deepEqual(fiveSix.sections.map(s=>s.text), ['5\n\nTexto\n\n6','Continuación','Última frase']);
  assert.ok(!loaded.includes(4));
  assert.ok(fiveSix.cutoffCfi.startsWith('epubcfi('));
});

test('Summary without a TOC uses linear sections and rejects reversed, missing or oversized ranges', async t => {
  const {reader} = fixture(t, ['<p>Antes</p>','<p>Ahora</p>','<p>Después</p>'], 10);
  assert.deepEqual((await reader.summary()).labels, ['Sección 1','Sección 2','Sección 3']);
  const last = await reader.summary({first:2,last:2});
  assert.deepEqual(last.sections.map(s=>s.text), ['Después']);
  for (const range of [{first:1,last:0}, {first:-1,last:0}, {first:0,last:3}, {first:0,last:2}]) {
    await assert.rejects(reader.summary(range));
  }
  const broken = fixture(t, ['<p>Antes</p><p>Futuro</p>'], undefined, [
    {label:'Uno',href:'0.xhtml'}, {label:'Dos',href:'0.xhtml#missing'}
  ]);
  await assert.rejects(broken.reader.summary({first:0,last:0}), /límite/);
  const unordered = fixture(t, ['<p id="one">Antes</p><p id="two">Después</p>'], undefined, [
    {label:'Dos',href:'0.xhtml#two'}, {label:'Uno',href:'0.xhtml#one'}
  ]);
  await assert.rejects(unordered.reader.summary({first:0,last:1}), /orden/);
});

function point(section, selector, offset) {
  const range = section.document.createRange();
  range.setStart(section.document.querySelector(selector).firstChild, offset);
  range.collapse(true);
  return section.cfiFromRange(range);
}

test('Explicit complete book includes the last sentence and ignores non-linear endnotes', async t => {
  const { reader, sections } = fixture(t, ['<p>Alba.</p>', '<h2>Capítulo XXXIV</h2><p>El fin.</p>', '<p> </p>', {text:'<p>Notas</p>',linear:false}]);
  const all = await reader.complete();
  assert.equal(all.percentage,100);
  assert.equal(all.chapterNumber,34);
  assert.equal(all.sections.at(-1).text,'Capítulo XXXIV\n\nEl fin.');
  assert.equal((await reader.read(point(sections[0],'p',1))).sections[0].text,'A');
});

test('Only previous sections and the exact current prefix reach the context', async t => {
  const { reader, sections, loaded } = fixture(t, [
    '<p>Earlier events.</p>',
    '<p>Read this. Secret identity revealed afterwards.</p>',
    '<p>Future chapter twist.</p>'
  ]);
  const result = await reader.read(point(sections[1], 'p', 10));
  assert.deepEqual(result.sections.map(s => s.text), ['Earlier events.', 'Read this.']);
  assert.ok(!loaded.includes(2));
  assert.ok(!JSON.stringify(result).includes('Secret identity'));
});

test('Range selections end at the selected text with inline markup and Unicode intact', async t => {
  const { reader, sections } = fixture(t, ['<p>Árbol 🌙 <em>selected</em> spoiler.</p>']);
  const doc = sections[0].document;
  const range = doc.createRange();
  range.setStart(doc.querySelector('p').firstChild, 0);
  range.setEnd(doc.querySelector('em').firstChild, 8);
  const result = await reader.read(sections[0].cfiFromRange(range));
  assert.equal(result.sections[0].text, 'Árbol 🌙 selected');
  assert.ok(!result.cutoffCfi.includes(','));
});

test('Element boundaries and the start of the book never include later text', async t => {
  const { reader, sections } = fixture(t, ['<p>Already read.</p><p>Not read.</p>']);
  assert.equal((await reader.read('epubcfi(/6/2!/4/4)')).sections[0].text, 'Already read.');
  assert.deepEqual((await reader.read(point(sections[0], 'p', 0))).sections, []);
});

test('Unread notes, navigation, hidden content and non-linear sections are excluded', async t => {
  const { reader, sections, loaded } = fixture(t, [
    '<nav>Future chapter names</nav><p>Earlier text.<a epub:type="noteref">1</a></p><aside epub:type="footnote">Later identity</aside><p style="display:none">Hidden spoiler</p><script>Bad</script>',
    { text: '<p>Endnotes with future revelations</p>', linear: false },
    '<p>Current text.</p>'
  ]);
  const result = await reader.read(point(sections[2], 'p', 13));
  assert.deepEqual(result.sections.map(s => s.text), ['Earlier text.', 'Current text.']);
  assert.ok(!loaded.includes(1));
});

test('Going backwards produces a smaller context instead of reusing later text', async t => {
  const { reader, sections } = fixture(t, ['<p>First.</p>', '<p>Second.</p>']);
  await reader.read(point(sections[1], 'p', 7));
  const earlier = await reader.read(point(sections[0], 'p', 6));
  assert.deepEqual(earlier.sections.map(s => s.text), ['First.']);
});

test('A page start in chapter XVII reports chapter 17 rather than the beginning of the book', async t => {
  const { reader, sections } = fixture(t, ['<p>Earlier narrative.</p>', '<h2>CAPÍTULO XVII</h2><p>Current chapter.</p><h2>CAPÍTULO XVIII</h2><p>Future.</p>']);
  const result = await reader.read(point(sections[1], 'h2', 0));
  assert.equal(result.chapterNumber, 17);
  assert.equal(result.spineIndex, 1);
  assert.deepEqual(result.sections.map(s => s.text), ['Earlier narrative.']);
});

test('Chapter metadata ignores navigation, hidden headings and later subchapters', async t => {
  const { reader, sections } = fixture(t, ['<h2>Chapter 17</h2><nav><p>Chapter 30</p></nav><p hidden="hidden">Chapter 31</p><aside epub:type="footnote"><p>Chapter 32</p></aside><p id="current">Current.</p><h2>Chapter 18</h2>']);
  const result = await reader.read(point(sections[0], '#current', 0));
  assert.equal(result.chapterNumber, 17);
});

test('Invalid CFIs, failed chapters and oversized prefixes fail without partial context', async t => {
  const { reader, sections } = fixture(t, ['<p>Long text.</p>'], 3);
  for (const cfi of [null, 'not-a-cfi', 'epubcfi(/6/100!/4/2/1:0)', 'epubcfi(/6/2!/4/100/1:0)', 'epubcfi(/6/2!/4/2/1:999)']) {
    await assert.rejects(reader.read(cfi));
  }
  await assert.rejects(reader.read(point(sections[0], 'p', 10)), /demasiado grande/);
  const failed = fixture(t, [{ text: '<p>Missing text.</p>', fail: true }, '<p>Now.</p>']);
  await assert.rejects(failed.reader.read(point(failed.sections[1], 'p', 4)), /Load failed/);
});
test('References reuse only the verified section list for this exact cutoff', async t => {
  const { reader, sections, loaded } = fixture(t, ['<p>Alba.</p>', '<p> </p>', '<p>Otra.</p>', '<p>Fin. Después.</p>']);
  const cfi = point(sections[3], 'p', 4);
  await reader.read(cfi);
  loaded.length = 0;
  const refs = [{section: 1, offset: 0, quote: 'Otra'}, {section: 2, offset: 0, quote: 'Fin'}];
  const result = await reader.read(cfi, refs);
  assert.equal(result.ranges.length, 2);
  assert.deepEqual(loaded, [3, 2]);
  await assert.rejects(reader.read(cfi, [{section: 2, offset: 5, quote: 'Después'}]));
  await assert.rejects(reader.read(point(sections[0], 'p', 4), refs));
  await reader.read(cfi);
  sections[2].document.querySelector('p').textContent = 'Otra frase.';
  await assert.rejects(reader.read(cfi, refs), /ha cambiado/);
});
test('Map references resolve to the original range across markup, whitespace and Unicode', async t => {
  const { reader, sections, CFI } = fixture(t, ['<p>Antes.</p>', '<p>  Luz  🌙 <em>tenía</em>   ojos verdes. Futuro</p>']);
  const s = sections[1];
  const r = s.document.createRange();
  r.setStart(s.document.querySelector('p').lastChild, 15);
  r.collapse(true);
  const cfi = s.cfiFromRange(r);
  const ref = {section: 1, offset: 4, quote: '🌙 tenía ojos verdes'};
  const {ranges} = await reader.read(cfi, [ref]);
  assert.equal(new CFI(ranges[0]).toRange(s.document).toString(), '🌙 tenía   ojos verdes');
  await assert.rejects(reader.read(cfi, [{...ref, quote: ref.quote + '. Futuro'}]));
  await assert.rejects(reader.read(cfi, [{...ref, section: 2}]));
});
