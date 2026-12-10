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
  const python = spawnSync('sh', ['-c', 'command -v python3'], { encoding: 'utf8' }).stdout.trim();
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
    ${options.legacyRelease ? ':' : 'touch "$output/DB_MIGRATIONS"'}
    touch "$TEST_BUILT" ;;
  *) exit 2 ;;
esac
`);
  tool('systemctl', 'echo "service:$*" >> "$TEST_EVENTS"\n');
  tool('systemd-run', 'echo "migration:$*" >> "$TEST_EVENTS"\n[ "$TEST_MIGRATION_FAIL" != 1 ] || exit 1\n');
  tool('python3', '[ "$1" != - ] || echo backup >> "$TEST_EVENTS"\nexec "$TEST_PYTHON" "$@"\n');
  tool('sleep', 'exit 0\n');
  // GNU readlink/mv are used by the production controller. Model their two
  // Linux-only flags so the same behavioral tests also run on macOS.
  tool('readlink', 'if [ "$1" = -f ]; then shift; fi\nexec /usr/bin/readlink "$@"\n');
  tool('mv', 'if [ "$1" = -Tf ]; then [ "$TEST_SWITCH_FAIL" != 1 ] || exit 1; python3 -c \'import os,sys; os.replace(sys.argv[1],sys.argv[2])\' "$2" "$3"; else exec /bin/mv "$@"; fi\n');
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
  const runtime = join(dir, 'runtime.env');
  writeFileSync(runtime, 'OURDOCS_DB=' + join(dir, 'absent.sqlite') + '\n');
  writeFileSync(config, `OURDOCS_SOURCE_REPOSITORY='${dir}/source.git'\nOURDOCS_ROOT='${root}'\nOURDOCS_STATE='${state}'\nOURDOCS_DATABASE='${dir}/absent.sqlite'\n`);
  const env = { ...process.env, PATH: bin + ':' + process.env.PATH, OURDOCS_DEPLOY_CONFIG: config,
    OURDOCS_RUNTIME_CONFIG: runtime,
    TEST_EVENTS: events, TEST_BUILT: join(dir, 'built'), TEST_SUPERSEDED: options.superseded ? '1' : '0',
    TEST_PYTHON: python,
    TEST_BUILD_FAIL: options.buildFail ? '1' : '0', TEST_HEALTH_FAIL: options.healthFail ? '1' : '0',
    TEST_MIGRATION_FAIL: options.migrationFail ? '1' : '0',
    TEST_SWITCH_FAIL: options.switchFail ? '1' : '0' };
  return { root, state, dir, config, run: (...args) => spawnSync('bash', [controller, ...(args.length ? args : ['check'])], { env, encoding: 'utf8' }),
    events: () => existsSync(events) ? readFileSync(events, 'utf8') : '', current: () => readlinkSync(join(root, 'current')) };
}

function configureDatabase(f, database) {
  writeFileSync(f.config, readFileSync(f.config, 'utf8').replace(
    /OURDOCS_DATABASE='[^']+'/,
    `OURDOCS_DATABASE='${database}'`,
  ));
  writeFileSync(join(f.dir, 'runtime.env'), `OURDOCS_DB=${database}\n`);
}

function createSqliteDatabase(database, statements) {
  const result = spawnSync('python3', ['-c', `
import sqlite3, sys
with sqlite3.connect(sys.argv[1]) as db:
    db.executescript(sys.argv[2])
`, database, statements], { encoding: 'utf8' });
  assert.equal(result.status, 0, result.stderr);
}

test('successful build switches to its exact immutable revision', t => {
  const f = fixture(t); const result = f.run();
  assert.equal(result.status, 0, result.stderr);
  assert.equal(f.current(), join(f.root, 'releases', nextSha));
  assert.match(result.stdout, new RegExp('OURDOCS_DEPLOY_OK:' + nextSha));
  assert.match(f.events(), /service:restart ourdocs.service/);
  assert.match(f.events(), /migration:.*migrate-database/);
  assert.match(f.events(), /--setenv=OURDOCS_EXPECT_DB=/);
  assert.ok(f.events().indexOf('service:stop') < f.events().indexOf('migration:'));
  assert.ok(f.events().indexOf('migration:') < f.events().indexOf('service:restart'));
  assert.doesNotMatch(f.events(), /backup/);
});

test('database migration failure restores the previous service without switching releases', t => {
  const f = fixture(t, { migrationFail: true });
  const database = join(f.dir, 'live.sqlite');
  createSqliteDatabase(database, 'CREATE TABLE edits(value TEXT);');
  configureDatabase(f, database);
  const result = f.run();
  assert.equal(result.status, 1);
  assert.equal(f.current(), join(f.root, 'releases', oldSha));
  assert.match(f.events(), /migration:/);
  assert.match(f.events(), /service:stop ourdocs.service/);
  assert.ok(f.events().indexOf('service:stop') < f.events().indexOf('backup'));
  assert.ok(f.events().indexOf('backup') < f.events().indexOf('migration:'));
  assert.ok(f.events().indexOf('migration:') < f.events().indexOf('service:start'));
  assert.match(f.events(), /service:start ourdocs.service/);
  assert.doesNotMatch(f.events(), /service:restart/);
});

test('updated controller can still deploy releases without a database migration command', t => {
  const f = fixture(t, { legacyRelease: true });
  const database = join(f.dir, 'live.sqlite');
  createSqliteDatabase(database, 'CREATE TABLE edits(value TEXT);');
  configureDatabase(f, database);
  const result = f.run();
  assert.equal(result.status, 0, result.stderr);
  assert.equal(f.current(), join(f.root, 'releases', nextSha));
  assert.match(f.events(), /backup\nservice:restart ourdocs.service/);
  assert.doesNotMatch(f.events(), /migration:|service:stop/);
});

test('failed release activation restarts the previous service after migration', t => {
  const f = fixture(t, { switchFail: true });
  const result = f.run();
  assert.equal(result.status, 1);
  assert.equal(f.current(), join(f.root, 'releases', oldSha));
  assert.ok(f.events().indexOf('migration:') < f.events().indexOf('service:start'));
  assert.match(f.events(), /service:start ourdocs.service/);
  assert.doesNotMatch(f.events(), /service:restart/);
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
  let r = spawnSync('python3', ['-c', `
import sqlite3, sys
with sqlite3.connect(sys.argv[1]) as db:
    db.execute("PRAGMA journal_mode=WAL")
    db.execute("CREATE TABLE edits(value TEXT)")
    db.execute("INSERT INTO edits VALUES (?)", ("preserved",))
`, db], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  writeFileSync(f.config, readFileSync(f.config, 'utf8').replace('absent.sqlite', 'live.sqlite'));
  r = f.run(); assert.equal(r.status, 0, r.stderr);
  r = spawnSync('python3', ['-c', `
from pathlib import Path
import sqlite3, sys
files = list(Path(sys.argv[1], "backups").glob("*.sqlite"))
assert len(files) == 1
with sqlite3.connect(files[0].as_uri() + "?mode=ro", uri=True) as db:
    assert db.execute("PRAGMA journal_mode").fetchone() == ("delete",)
    assert db.execute("SELECT value FROM edits").fetchone() == ("preserved",)
print(files[0])
`, f.root], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  assert.equal(statSync(r.stdout.trim()).mode & 0o777, 0o600);
});

test('deployment stops when the application and backup database modes disagree', t => {
  for (const usesPostgres of [true, false]) {
    const f = fixture(t);
    const runtime = join(f.dir, 'runtime.env');
    writeFileSync(runtime, usesPostgres ? 'OURDOCS_PG_DSN=service=ourdocs\n' : '');
    const backupConfig = usesPostgres ? '' : 'OURDOCS_PG_BACKUP_SERVICE=ourdocs-backup\n';
    writeFileSync(f.config, readFileSync(f.config, 'utf8') +
      `OURDOCS_RUNTIME_CONFIG='${runtime}'\n` + backupConfig);
    const result = f.run();
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, usesPostgres ? /Set OURDOCS_PG_BACKUP_SERVICE/ : /Set OURDOCS_PG_DSN/);
    assert.equal(f.current(), join(f.root, 'releases', oldSha));
    assert.doesNotMatch(f.events(), /service:/);
  }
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

test('database backups include verified private FS attachments and an S3 retention manifest', t => {
  const f = fixture(t);
  const database = join(f.dir, 'live.sqlite');
  const objects = join(f.dir, 'attachment-store');
  mkdirSync(join(objects, 'objects'), { recursive: true });
  const key = 'objects/' + 'a'.repeat(64);
  writeFileSync(join(objects, key), 'attachment bytes');
  const setup = spawnSync('python3', ['-c', `
import hashlib,json,sqlite3,sys
c=sqlite3.connect(sys.argv[1])
c.executescript('CREATE TABLE attachment_stores(id TEXT PRIMARY KEY, identity TEXT); CREATE TABLE attachment_objects(id TEXT PRIMARY KEY, storage_id TEXT, object_key TEXT, size INTEGER, sha256 TEXT);')
c.execute('INSERT INTO attachment_stores VALUES (?, ?)', ('local', json.dumps(['fs', sys.argv[2]])))
c.execute('INSERT INTO attachment_stores VALUES (?, ?)', ('s3', json.dumps(['s3', 'https://s3.example.com', 'us-west-2', 'bucket', '', 'true'])))
c.execute('INSERT INTO attachment_objects VALUES (?, ?, ?, ?, ?)', ('fs-object', 'local', sys.argv[3], len(b'attachment bytes'), hashlib.sha256(b'attachment bytes').hexdigest()))
c.execute('INSERT INTO attachment_objects VALUES (?, ?, ?, ?, ?)', ('s3-object', 's3', sys.argv[3], 12, 'b'*64))
c.commit()
`, database, objects, key], { encoding: 'utf8' });
  assert.equal(setup.status, 0, setup.stderr);
  configureDatabase(f, database);
  const result = f.run();
  assert.equal(result.status, 0, result.stderr);
  const backups = spawnSync('python3', ['-c', 'from pathlib import Path; import sys; print(next(Path(sys.argv[1]).glob("*.sqlite.attachments")))', join(f.root, 'backups')], { encoding: 'utf8' });
  assert.equal(backups.status, 0, backups.stderr);
  const directory = backups.stdout.trim();
  assert.equal(readFileSync(join(directory, 'local', key), 'utf8'), 'attachment bytes');
  assert.equal(statSync(join(directory, 'local', key)).mode & 0o777, 0o600);
  const manifest = JSON.parse(readFileSync(join(directory, 'manifest.json'), 'utf8'));
  assert.equal(manifest.objects.length, 2);
  assert.equal(manifest.objects[0].backup_path, 'local/' + key);
  assert.equal(manifest.objects[1].storage_id, 's3');
  assert.equal(manifest.objects[1].backup_path, undefined);
});

test('missing or corrupt FS attachments prevent backup activation', t => {
  for (const corrupt of [false, true]) {
    const f = fixture(t);
    const database = join(f.dir, 'live.sqlite');
    const store = join(f.dir, 'objects'); mkdirSync(join(store, 'objects'), { recursive: true });
    const key = 'objects/' + 'c'.repeat(64);
    if (corrupt) writeFileSync(join(store, key), 'wrong bytes');
    const setup = spawnSync('python3', ['-c', `
import sqlite3,json,sys
c=sqlite3.connect(sys.argv[1])
c.executescript('CREATE TABLE attachment_stores(id TEXT PRIMARY KEY, identity TEXT); CREATE TABLE attachment_objects(id TEXT PRIMARY KEY, storage_id TEXT, object_key TEXT, size INTEGER, sha256 TEXT);')
c.execute('INSERT INTO attachment_stores VALUES (?, ?)', ('local', json.dumps(['fs',sys.argv[2]])))
c.execute('INSERT INTO attachment_objects VALUES (?, ?, ?, ?, ?)', ('object', 'local', sys.argv[3], 11, '0'*64))
c.commit()
`, database, store, key], { encoding: 'utf8' });
    assert.equal(setup.status, 0, setup.stderr);
    configureDatabase(f, database);
    const result = f.run(); assert.equal(result.status, 1);
    assert.equal(f.current(), join(f.root, 'releases', oldSha));
    assert.doesNotMatch(f.events(), /service:restart/);
    assert.match(f.events(), /service:start ourdocs.service/);
  }
});
