import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync} from 'node:fs';
import {spawnSync} from 'node:child_process';
import {tmpdir} from 'node:os';
import {delimiter, join, resolve} from 'node:path';
import rawConfig from '../../vivliostyle.config.js';
import printConfig from '../../vivliostyle.print.config.js';
import documentProcessor from '../mermaid.ts';
const config = rawConfig as typeof rawConfig & {workspaceDir?: string; vfm?: Parameters<typeof documentProcessor>[0]};

test('プロジェクト内のすべてのJavaScriptは明示的なESMパッケージスコープと.js拡張子を使う', () => {
  const pkg = JSON.parse(readFileSync('package.json', 'utf8'));
  assert.equal(pkg.type, 'module');
  const files = [...readdirSync('.'), ...readdirSync('scripts', {recursive: true}).map(name => `scripts/${name}`)];
  assert.deepEqual(files.filter(name => /\.[cm]js$/.test(name)), []);
});

test('ESMのVivliostyle設定はプロセッサ、判型、印刷版のみの表紙除外を維持する', () => {
  assert.equal(config.size, 'A5');
  assert.equal(config.documentProcessor, documentProcessor);
  assert.equal(typeof documentProcessor, 'function');
  assert.equal(printConfig.size, config.size);
  assert.equal(printConfig.documentProcessor, documentProcessor);
  assert.equal(config.entry.filter(entry => typeof entry === 'object' && entry.rel === 'cover').length, 2);
  assert.equal(printConfig.entry.some(entry => typeof entry === 'object' && entry.rel === 'cover'), false);
  assert.equal(printConfig.cover, undefined);
  assert.deepEqual(printConfig.entry, config.entry.filter(entry => typeof entry !== 'object' || entry.rel !== 'cover'));
  assert.equal(config.output[0].path, 'output/pdf/book.pdf');
  assert.equal(printConfig.output[0].path, 'output/pdf/book_print.pdf');
});

test('GitHubレポーターは両方のインラインステップで実際のESMヘルパーを読み込む', async () => {
  const source = readFileSync('.github/workflows/vrt-report.yml', 'utf8');
  const blocks = source.split('          script: |\n').slice(1).map(block => {
    const lines = block.split('\n');
    const end = lines.findIndex(line => line.trim() && !line.startsWith('            '));
    return lines.slice(0, end < 0 ? lines.length : end).map(line => line.slice(12)).join('\n');
  });
  assert.equal(blocks.length, 2);
  const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
  const outputs: Record<string, unknown> = {};
  const run = {id: 7, run_attempt: 1, event: 'push'};
  const github = {rest: {actions: {getWorkflowRun: async () => ({data: run})}}};
  const context = {repo: {owner: 'owner', repo: 'repo'}, payload: {workflow_run: run}};
  const core = {setOutput: (key: string, value: unknown) => {outputs[key] = value;}};
  const processStub = {env: {GITHUB_WORKSPACE: resolve('.'), VRT_PLAN: JSON.stringify({runId: 7, attempt: 1}), REPORT_DIRECTORY: '/unused'}};
  for (const block of blocks) {
    assert.match(block, /await import\(/);
    await new AsyncFunction('github', 'context', 'core', 'process', block)(github, context, core, processStub);
  }
  assert.deepEqual(outputs, {plan: '', report_id: ''});
});

test('EPUBは両方のPDF出力を変更せず、本文とメタデータを継承する', async () => {
  const { default: epubConfig } = await import('../../vivliostyle.epub.config.js');
  for (const key of ['title', 'author', 'language', 'toc'] as const) {
    assert.deepEqual(epubConfig[key], config[key], key);
  }
  assert.deepEqual(epubConfig.copyAsset.excludes, [...config.copyAsset.excludes, 'tmp/**', 'scripts/**']);
  assert.deepEqual(config.copyAsset.excludes, ['output/**']);
  assert.equal(epubConfig.cover, 'assets/epub-generated/cover-0.png');
  assert.equal(config.cover, 'assets/front-cover.svg');
  assert.equal(epubConfig.entry.length, config.entry.length);
  for (const [index, entry] of config.entry.entries()) {
    assert.deepEqual(epubConfig.entry[index], typeof entry === 'object' && entry.rel === 'cover'
      ? { ...entry, imageSrc: `assets/epub-generated/cover-${index}.png`, theme: './epub-cover.css' }
      : entry);
  }
  assert.deepEqual(config.entry[0], { rel: 'cover' });
  const last = config.entry.at(-1);
  assert.ok(last && typeof last === 'object');
  assert.equal(last.imageSrc, 'assets/back-cover.svg');
  assert.equal(epubConfig.theme, './assets/epub-generated/epub.css');
  assert.equal(epubConfig.workspaceDir, '.vivliostyle/epub');
  assert.notEqual(epubConfig.workspaceDir, config.workspaceDir ?? '.vivliostyle');
  assert.equal(epubConfig.vfm.table.cell, 'align-style');
  assert.deepEqual(epubConfig.output, [{ path: 'output/epub/book.epub', format: 'epub' }]);
  assert.equal(epubConfig.vfm.mathRenderer, 'mathjax');
  assert.equal(epubConfig.vfm.footnote, 'pandoc');
  assert.equal(config.vfm?.mathRenderer, undefined);
  assert.equal(config.output[0].format, 'pdf');
  assert.equal(printConfig.output[0].format, 'pdf');
});

test('EPUBの数式と脚注は実行時JavaScriptやPDFのページ余白を必要としない', async () => {
  const { default: epubConfig } = await import('../../vivliostyle.epub.config.js');
  const html = String(await epubConfig.documentProcessor(epubConfig.vfm, { title: 'EPUB test', lang: 'ja' }).process(
    '# テスト\n\n$x^2=1$ と注釈[^1]。\n\n$$\n\\frac{1}{2}\n$$\n\n[^1]: 注釈本文。'
  ));
  assert.match(html, /<svg[ >]/);
  assert.match(html, /data-mml-node="mfrac"/);
  assert.match(html, /aria-label="x\^2=1"/);
  assert.doesNotMatch(html, /<script|MathJax|data-math-typeset/);
  assert.match(html, /href="#fn1"/);
  assert.match(html, /id="fn1"/);
  assert.match(html, /注釈本文/);
  const css = readFileSync('epub.css', 'utf8');
  assert.doesNotMatch(css, /@page/);
  // Only the generated reader-navigation landmark list may be hidden.
  // Footnotes and all other book content must remain visible.
  for (const [, selector, declarations] of css.replace(/\/\*[\s\S]*?\*\//g, '').matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
    if (/display:\s*none/.test(declarations)) assert.equal(selector.trim(), '#landmarks');
  }
});

test('全形式ビルドとDockerビルドは導入済みツールによるEPUB検証を含む', () => {
  const { scripts } = JSON.parse(readFileSync('package.json', 'utf8'));
  assert.equal(scripts.build, 'vivliostyle build');
  assert.equal(scripts['build:epub'], 'vivliostyle build --config vivliostyle.epub.config.js');
  assert.equal(scripts['build:all'], 'npm run build && npm run build:print && npm run build:epub');
  assert.equal(scripts['check:epub'], 'node --import tsx scripts/epub/check-epub.ts');
  assert.equal(scripts['check:epub:render'], 'node --import tsx scripts/epub/render-epub.ts');
  assert.match(scripts['build:docker'], /npm run build:all && npm run check:pdf -- output\/pdf\/book\.pdf output\/pdf\/book_print\.pdf && npm run check:epub/);
});

test('setup.sh は既定で apt-get を使い、明示指定の場合だけ apt-fast を使う', {skip: process.platform === 'win32'}, () => {
  const bin = mkdtempSync(join(tmpdir(), 'setup-test-'));
  try {
    writeFileSync(join(bin, 'apt-get'), "#!/bin/sh\nif [ \"$1\" = --print-uris ]; then\n  printf \"'http://archive.ubuntu.com/ubuntu/pool/epubcheck.deb' epubcheck.deb 123 SHA256:%064d\\n\" 0\nelse\n  printf 'apt-get %s\\n' \"$*\"\nfi\n", {mode: 0o755});
    writeFileSync(join(bin, 'apt-fast'), "#!/bin/sh\nprintf 'apt-fast %s %s\\n' \"$APT_FAST_EXPECTED\" \"$*\"\n", {mode: 0o755});
    const env = {...process.env, PATH: bin + delimiter + process.env.PATH};
    const normal = spawnSync('sh', ['scripts/setup.sh'], {env: {...env, APT_INSTALLER: ''}, encoding: 'utf8'});
    assert.equal(normal.status, 0, normal.stderr);
    assert.match(normal.stdout, /^apt-get update\napt-get install[^\n]+\bepubcheck\b/m);
    assert.doesNotMatch(normal.stdout, /^apt-fast /m);

    const fast = spawnSync('sh', ['scripts/setup.sh', '--only', 'epubcheck'], {env: {...env, APT_INSTALLER: 'apt-fast'}, encoding: 'utf8'});
    assert.equal(fast.status, 0, fast.stderr);
    assert.match(fast.stdout, /^apt-fast 1 install[^\n]+ epubcheck$/m);
    assert.doesNotMatch(fast.stdout, /apt-get update|fonts-noto-cjk/);
  } finally {
    rmSync(bin, {recursive: true, force: true});
  }
});



test('EPUBの表は規格に準拠したCSSで左揃え・中央揃え・右揃えを維持する', async () => {
  const { default: epubConfig } = await import('../../vivliostyle.epub.config.js');
  const markdown = '| 左 | 中央 | 右 |\n| :--- | :---: | ---: |\n| a | b | c |';
  const html = String(await epubConfig.documentProcessor(epubConfig.vfm).process(markdown));
  assert.doesNotMatch(html, /\salign=/);
  for (const align of ['left', 'center', 'right']) {
    assert.match(html, new RegExp(`<th style="text-align: ${align}">`));
    assert.match(html, new RegExp(`<td style="text-align: ${align}">`));
  }
  const pdfHtml = String(await config.documentProcessor(config.vfm).process(markdown));
  assert.match(pdfHtml, /align="right"/);
});
