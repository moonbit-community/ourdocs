import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readlinkSync, rmSync, statSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

const controller = resolve(import.meta.dirname, '../deploy/deploy.sh');
const oldSha = '1'.repeat(40);
const nextSha = '2'.repeat(40);
const newerSha = '3'.repeat(40);
// A real Bash controller with isolated fake Git/build/service boundaries. No
// deployment credentials, Docker daemon, systemd or live database are involved.
function fixture(t, options = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'ourdocs-deploy-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const root = join(dir, 'app'), state = join(dir, 'state'), bin = join(dir, 'bin');
  mkdirSync(join(root, 'releases'), { recursive: true });
  mkdirSync(state); mkdirSync(bin);
  const events = join(dir, 'events');
  const tool = (name, source) => { const p = join(bin, name); writeFileSync(p, '#!/usr/bin/env bash\nset -eu\n' + source); chmodSync(p, 0o755); };
  tool('flock', 'exit 0\n');
  tool('git', `
case " $* " in
  *" merge-base "*) exit "${options.rewritten ? 1 : 0}" ;;
  *" archive "*) tar -cf - --files-from /dev/null ;;
  *" rev-parse "*)
    if [ -e "$TEST_BUILT" ] && [ "$TEST_SUPERSEDED" = 1 ]; then echo '${newerSha}'; else echo '${nextSha}'; fi ;;
  *) exit 2 ;;
esac
`);
  tool('docker', `
case " $* " in
  *" buildx stop "*) exit 0 ;;
  *" buildx build "*)
    echo build >> "$TEST_EVENTS"
    [ "$TEST_BUILD_FAIL" != 1 ] || exit 1
    for arg in "$@"; do case "$arg" in type=local,dest=*) output="\${arg#type=local,dest=}" ;; esac; done
    mkdir -p "$output/public"
    printf '%s\\n' '${nextSha}' > "$output/REVISION"
    printf 'binary' > "$output/server.exe"; chmod +x "$output/server.exe"
    cp "$output/server.exe" "$output/seed.exe"
    printf 'app' > "$output/public/app.js"
    touch "$TEST_BUILT" ;;
  *) exit 2 ;;
esac
`);
  tool('systemctl', 'echo "service:$*" >> "$TEST_EVENTS"\n');
  tool('sleep', 'exit 0\n');
  // GNU readlink/mv are used by the production controller. Model their two
  // Linux-only flags so the same behavioral tests also run on macOS.
  tool('readlink', 'if [ "$1" = -f ]; then shift; fi\nexec /usr/bin/readlink "$@"\n');
  tool('mv', 'if [ "$1" = -Tf ]; then python3 -c \'import os,sys; os.replace(sys.argv[1],sys.argv[2])\' "$2" "$3"; else exec /bin/mv "$@"; fi\n');
  tool('curl', `
[ "$TEST_HEALTH_FAIL" != 1 ] || exit 22
case " $* " in *version.json*) printf '{"revision":"${nextSha}"}' ;; *) printf '{"status":"ok"}' ;; esac
`);
  const current = join(root, 'releases', oldSha);
  if (options.existing !== false) {
    mkdirSync(current); writeFileSync(join(current, 'REVISION'), oldSha + '\n');
    symlinkSync(current, join(root, 'current'));
  }
  const config = join(dir, 'config');
  writeFileSync(config, `OURDOCS_SOURCE_REPOSITORY='${dir}/source.git'\nOURDOCS_ROOT='${root}'\nOURDOCS_STATE='${state}'\nOURDOCS_DATABASE='${dir}/absent.sqlite'\n`);
  const env = { ...process.env, PATH: bin + ':' + process.env.PATH, OURDOCS_DEPLOY_CONFIG: config,
    TEST_EVENTS: events, TEST_BUILT: join(dir, 'built'), TEST_SUPERSEDED: options.superseded ? '1' : '0',
    TEST_BUILD_FAIL: options.buildFail ? '1' : '0', TEST_HEALTH_FAIL: options.healthFail ? '1' : '0' };
  return { root, state, dir, config, run: (...args) => spawnSync('bash', [controller, ...(args.length ? args : ['check'])], { env, encoding: 'utf8' }),
    events: () => existsSync(events) ? readFileSync(events, 'utf8') : '', current: () => readlinkSync(join(root, 'current')) };
}

test('successful build switches to its exact immutable revision', t => {
  const f = fixture(t); const result = f.run();
  assert.equal(result.status, 0, result.stderr);
  assert.equal(f.current(), join(f.root, 'releases', nextSha));
  assert.match(result.stdout, new RegExp('OURDOCS_DEPLOY_OK:' + nextSha));
  assert.match(f.events(), /service:restart ourdocs.service/);
});

test('activation retains immutable assets needed by pages on prior releases', t => {
  const f = fixture(t);
  const previous = join(f.root, 'releases', oldSha, 'public/shell', 'a'.repeat(64));
  mkdirSync(previous, { recursive: true }); writeFileSync(join(previous, 'app.js'), 'old app');
  const result = f.run();
  assert.equal(result.status, 0, result.stderr);
  assert.equal(readFileSync(join(f.current(), 'public/shell', 'a'.repeat(64), 'app.js'), 'utf8'), 'old app');
  assert.equal(readFileSync(join(previous, 'app.js'), 'utf8'), 'old app');
});
test('failed build preserves the running release and backs off repeated failures', t => {
  const f = fixture(t, { buildFail: true });
  assert.equal(f.run().status, 1);
  assert.equal(f.current(), join(f.root, 'releases', oldSha));
  assert.doesNotMatch(f.events(), /service:/);
  assert.equal(f.run().status, 0);
  assert.equal(f.events().match(/build/g).length, 1);
  assert.equal(f.run('retry').status, 1);
  assert.equal(f.events().match(/build/g).length, 2);
});
test('failed health check restores the previous release without deleting its database', t => {
  const f = fixture(t, { healthFail: true }); const result = f.run();
  assert.equal(result.status, 1);
  assert.equal(f.current(), join(f.root, 'releases', oldSha));
  assert.match(result.stderr, /OURDOCS_ROLLED_BACK:/);
  assert.equal(f.events().match(/service:restart/g).length, 2);
});
test('superseded builds cannot replace a newer main deployment', t => {
  const f = fixture(t, { superseded: true }); const result = f.run();
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /OURDOCS_DEPLOY_SUPERSEDED:/);
  assert.equal(f.current(), join(f.root, 'releases', oldSha));
  assert.doesNotMatch(f.events(), /service:/);
});
test('paused deployments and rewritten branch history do not run source builds', t => {
  const f = fixture(t, { rewritten: true });
  assert.equal(f.run().status, 1);
  assert.equal(f.events(), '');
  writeFileSync(join(f.state, 'paused'), '');
  assert.equal(f.run().status, 0);
  assert.equal(f.events(), '');
});
test('the deployed revision is a no-op and fresh failed installs stop their service', t => {
  const f = fixture(t);
  writeFileSync(join(f.root, 'releases', oldSha, 'REVISION'), nextSha + '\n');
  assert.equal(f.run().status, 0);
  assert.equal(f.events(), '');
  const fresh = fixture(t, { existing: false, healthFail: true });
  assert.equal(fresh.run().status, 1);
  assert.equal(existsSync(join(fresh.root, 'current')), false);
  assert.match(fresh.events(), /service:stop ourdocs.service/);
});

test('release switches create a consistent restricted SQLite backup', t => {
  const f = fixture(t);
  const db = join(f.dir, 'live.sqlite');
  let r = spawnSync('python3', ['-c', 'import sqlite3,sys; db=sqlite3.connect(sys.argv[1]); db.execute("CREATE TABLE edits(value TEXT)"); db.execute("INSERT INTO edits VALUES (?)", ("preserved",)); db.commit()', db], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  writeFileSync(f.config, readFileSync(f.config, 'utf8').replace('absent.sqlite', 'live.sqlite'));
  r = f.run(); assert.equal(r.status, 0, r.stderr);
  r = spawnSync('python3', ['-c', 'import glob,sqlite3,sys; files=glob.glob(sys.argv[1]+"/backups/*.sqlite"); assert len(files)==1; db=sqlite3.connect(files[0]); assert db.execute("SELECT value FROM edits").fetchone()==("preserved",); print(files[0])', f.root], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  assert.equal(statSync(r.stdout.trim()).mode & 0o777, 0o600);
});

test('pipeline deploys only its pinned current main commit and retries explicitly', t => {
  const f = fixture(t);
  const stale = f.run('revision', oldSha);
  assert.equal(stale.status, 0);
  assert.match(stale.stdout, /OURDOCS_DEPLOY_SUPERSEDED:/);
  assert.equal(f.events(), '');
  assert.equal(f.run('revision', '$(id)').status, 2);
  writeFileSync(join(f.state, 'paused'), '');
  assert.equal(f.run('revision', nextSha).status, 1);
  rmSync(join(f.state, 'paused'));
  writeFileSync(join(f.state, 'failed'), nextSha + ' ' + Math.floor(Date.now() / 1000));
  const result = f.run('revision', nextSha);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, new RegExp('OURDOCS_DEPLOY_OK:' + nextSha));
  assert.equal(f.current(), join(f.root, 'releases', nextSha));
});
