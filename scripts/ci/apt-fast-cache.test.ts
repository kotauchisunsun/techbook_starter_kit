import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {mkdtempSync, mkdirSync, readFileSync, readdirSync, rmSync, symlinkSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join, resolve} from 'node:path';
import {spawnSync} from 'node:child_process';
import yaml from 'js-yaml';
import type {Workflow, Step} from './workflow-types.ts';

const helper = resolve('scripts/ci/apt-fast-deb-cache.sh');
const sha = (value: string) => createHash('sha256').update(value).digest('hex');

function fixture(t: {after: (callback: () => void) => void}) {
  const root = mkdtempSync(join(tmpdir(), 'apt-fast-deb-cache-'));
  t.after(() => rmSync(root, {recursive: true, force: true}));
  const cache = join(root, 'cache');
  const used = cache + '.used';
  mkdirSync(cache);
  writeFileSync(used, '');
  const plan = join(root, 'plan');
  const invoke = (mode: string, source = plan) =>
    spawnSync('bash', [helper, mode, source, cache], {cwd: root, encoding: 'utf8'});
  const setPlan = (...packages: {name: string; content: string}[]) => {
    const contents = packages.map(p =>
      'https://example.invalid/' + p.name + '\n checksum=sha-256=' + sha(p.content) + '\n out=' + p.name + '\n').join('');
    writeFileSync(plan, contents);
  };
  const put = (content: string) => writeFileSync(join(cache, sha(content) + '.deb'), content);
  return {root, cache, used, invoke, setPlan, put};
}

test('複数のAPT実行でヒットもダウンロードも記録し、必要なSHA-256の和集合だけを保存する', {skip: process.platform === 'win32'}, t => {
  const {root, cache, used, invoke, setPlan, put} = fixture(t);
  put('old');
  put('unchanged');
  setPlan({name: 'a.deb', content: 'unchanged'}, {name: 'b.deb', content: 'new'});
  const restore = invoke('restore');
  assert.equal(restore.status, 0, restore.stderr);
  assert.match(restore.stderr, /1 hit, 1 to download/);
  assert.equal(readFileSync(join(root, 'a.deb'), 'utf8'), 'unchanged');
  assert.match(restore.stdout, /out=b\.deb/);
  assert.doesNotMatch(restore.stdout, /out=a\.deb/);
  const misses = join(root, 'misses');
  writeFileSync(misses, restore.stdout);
  writeFileSync(join(root, 'b.deb'), 'new');
  assert.equal(invoke('save', misses).status, 0);
  setPlan({name: 'b.deb', content: 'new'}, {name: 'c.deb', content: 'third'});
  const second = invoke('restore');
  assert.equal(second.status, 0, second.stderr);
  assert.match(second.stderr, /1 hit, 1 to download/);
  writeFileSync(misses, second.stdout);
  writeFileSync(join(root, 'c.deb'), 'third');
  assert.equal(invoke('save', misses).status, 0);
  const expected = ['unchanged', 'new', 'third'].map(sha).sort();
  const result = invoke('finalize', used);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout.trim(), sha(expected.join('\n') + '\n'));
  assert.deepEqual(readdirSync(cache).sort(), expected.map(v => v + '.deb'));
  // Order and repeats of install invocations don't change the key.
  writeFileSync(used, [...expected].reverse().concat(expected[0]).join('\n') + '\n');
  assert.equal(invoke('finalize', used).stdout, result.stdout);
});

test('APTがdebを要求しなかった場合、空キャッシュを作らず前回のファイルを残す', {skip: process.platform === 'win32'}, t => {
  const {cache, used, invoke, put} = fixture(t);
  put('old');
  const result = invoke('finalize', used);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout, '');
  assert.deepEqual(readdirSync(cache), [sha('old') + '.deb']);
});

test('要求済みファイルの検証が失敗するとキーを出力せず旧版の削除も行わない', {skip: process.platform === 'win32'}, t => {
  const {cache, used, invoke, put} = fixture(t);
  put('old');
  const digest = sha('required');
  writeFileSync(used, digest + '\n');
  assert.notEqual(invoke('finalize', used).status, 0);
  const path = join(cache, digest + '.deb');
  writeFileSync(path, 'wrong content');
  const corrupt = invoke('finalize', used);
  assert.notEqual(corrupt.status, 0);
  assert.equal(corrupt.stdout, '');
  rmSync(path);
  const target = join(cache, sha('old') + '.deb');
  symlinkSync(target, path);
  const symlink = invoke('finalize', used);
  assert.notEqual(symlink.status, 0);
  assert.equal(symlink.stdout, '');
  assert.equal(readFileSync(target, 'utf8'), 'old');
});

type CacheAction = {runs: {steps: (Step & {with: Record<string, string>})[]}};
const restoreAction = yaml.load(readFileSync('.github/actions/apt-fast-cache/action.yml', 'utf8')) as CacheAction;
const saveAction = yaml.load(readFileSync('.github/actions/apt-fast-cache/save/action.yml', 'utf8')) as CacheAction;
const restorePath = './.github/actions/apt-fast-cache';
const savePath = restorePath + '/save';

test('apt-fastキャッシュは署名済みインデックスやsetup.shのハッシュをキーにせず復元と保存を分離する', () => {
  const steps = restoreAction.runs.steps;
  const restore = steps.find(s => s.uses === 'actions/cache/restore@v5')!;
  assert.ok(restore);
  assert.match(restore.with.key, /probe-/);
  assert.match(restore.with['restore-keys'], /steps\.prepare\.outputs\.prefix/);
  assert.match(restore.with['restore-keys'], /steps\.prepare\.outputs\.legacy-prefix/);
  assert.doesNotMatch(JSON.stringify(steps), /InRelease|hashFiles|actions\/cache\/save/);
  assert.ok(steps.indexOf(restore) < steps.findIndex(s => s.run?.includes('install-apt-fast.sh')));
  const [finalize, save] = saveAction.runs.steps;
  assert.match(finalize.run, /apt-fast-deb-cache\.sh finalize/);
  assert.match(finalize.run, /\$key.*\$RESTORED_KEY/);
  assert.equal(save.uses, 'actions/cache/save@v5');
  assert.equal(save.if, "steps.finalize.outputs.save == 'true'");
  assert.equal(save.with.key, '${{ steps.finalize.outputs.key }}');
});

test('APTを使う全ジョブがOS依存インストール直後、ブラウザー取得やビルドより先に共通Actionで保存する', () => {
  const pr = yaml.load(readFileSync('.github/workflows/pr.yml', 'utf8')) as Workflow;
  const build = yaml.load(readFileSync('.github/workflows/build.yml', 'utf8')) as Workflow;
  for (const job of [pr.jobs.build, pr.jobs['test-vrt'], build.jobs.build]) {
    const s = job.steps;
    assert.equal(s.filter(v => v.uses === restorePath).length, 1);
    assert.equal(s.filter(v => v.uses === savePath).length, 1);
    const restore = s.findIndex(v => v.uses === restorePath);
    const deps = s.findIndex(v => v.run?.includes('install-playwright-deps.sh'));
    const save = s.findIndex(v => v.uses === savePath);
    const browsers = s.findIndex(v => v.run?.includes('playwright install chromium-headless-shell'));
    assert.ok(restore < deps && deps + 1 === save && save < browsers);
    assert.equal(s[save].if, undefined, 'Only run after successful install, not on failure() or always().');
    const inputs = s[save].with as unknown as Record<string, string>;
    for (const key of ['cache-dir', 'cache-prefix', 'restored-key']) {
      assert.equal(inputs[key], '${{ steps.apt-cache.outputs.' + key + ' }}');
    }
  }
});

test('保存キーが復元キーと一致する場合はアップロードせず、新しい集合のときだけ保存する', {skip: process.platform === 'win32'}, t => {
  const {root, cache, used, put} = fixture(t);
  const content = 'current';
  put(content);
  writeFileSync(used, sha(content) + '\n');
  const prefix = 'apt-fast-deb-v2-noble-X64-publication-';
  const key = prefix + sha(sha(content) + '\n');
  const output = join(root, 'github-output');
  const run = (restoredKey: string) => {
    writeFileSync(output, '');
    const result = spawnSync('bash', ['-e', '-c', saveAction.runs.steps[0].run], {
      env: {...process.env, CACHE_DIR: cache, CACHE_PREFIX: prefix, RESTORED_KEY: restoredKey, GITHUB_OUTPUT: output},
      encoding: 'utf8',
    });
    assert.equal(result.status, 0, result.stderr);
    return readFileSync(output, 'utf8');
  };
  assert.equal(run(key), 'key=' + key + '\nsave=false\n');
  assert.equal(run(prefix + sha('previous')), 'key=' + key + '\nsave=true\n');
  assert.equal(run(''), 'key=' + key + '\nsave=true\n');
  writeFileSync(used, '');
  assert.equal(run(key), 'save=false\n');
});
