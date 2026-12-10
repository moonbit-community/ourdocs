import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import { mkdir, mkdtemp, readFile, rm } from 'node:fs/promises';
import { createServer } from 'node:net';
import { backup, DatabaseSync } from 'node:sqlite';
import { join, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { stopChildServer } from './browser-test-cleanup.mjs';

const dsn = process.env.OURDOCS_TEST_PG_DSN;
assert.ok(dsn, 'Set OURDOCS_TEST_PG_DSN to an empty, disposable PostgreSQL database.');
const root = resolve(import.meta.dirname, '..');
const build = resolve(process.env.OURDOCS_TEST_BUILD || join(root, '_build/native/debug/build/ourdocs/backend'));
const seed = join(build, 'seed/seed.exe');
const server = join(build, 'server/server.exe');
const preview = join(root, '.preview');
await mkdir(preview, { recursive: true });
const directory = await mkdtemp(join(preview, 'postgres-migration-'));
const source = join(directory, 'source.sqlite');
const snapshot = join(directory, 'backup.sqlite');
const invalid = join(directory, 'invalid.sqlite');
const env = { ...process.env, OURDOCS_DB: source, OURDOCS_MAIL_TRANSPORT: 'disabled' };
delete env.OURDOCS_PG_DSN;
delete env.OURDOCS_ATTACHMENTS_CONFIG;
const postgres = { ...env, OURDOCS_PG_DSN: dsn };

function command(binary, args, environment, status = 0) {
  const result = spawnSync(binary, args, { env: environment, encoding: 'utf8', timeout: 30_000 });
  if (status === 0) assert.equal(result.status, status, result.stderr);
  else assert.notEqual(result.status, 0, result.stdout);
  return result;
}

async function start(environment) {
  const socket = createServer();
  await new Promise(resolve => socket.listen(0, '127.0.0.1', resolve));
  const port = socket.address().port;
  await new Promise(resolve => socket.close(resolve));
  const origin = 'http://127.0.0.1:' + port;
  const child = spawn(server, [], {
    env: { ...environment, OURDOCS_PORT: String(port), OURDOCS_ORIGIN: origin },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let log = '';
  for (const stream of [child.stdout, child.stderr]) stream.on('data', data => { log += data; });
  for (let attempt = 0; attempt < 100 && child.exitCode === null; attempt++) {
    if (await fetch(origin + '/api/health').then(res => res.ok, () => false)) {
      return { child, origin, log: () => log };
    }
    await delay(50);
  }
  await stopChildServer(child);
  assert.fail(log);
}

async function request(instance, path, { method = 'GET', cookie, body, status = 200 } = {}) {
  const headers = { 'X-Ourdocs-Request': '1' };
  if (cookie) headers.cookie = cookie;
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  const response = await fetch(instance.origin + path, {
    method, headers, body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await response.text();
  assert.equal(response.status, status, `${method} ${path}: ${text}\n${instance.log()}`);
  return { body: text ? JSON.parse(text) : null, cookie: response.headers.get('set-cookie')?.split(';')[0] };
}

function key() {
  return randomBytes(16).toString('hex');
}

async function login(instance, username) {
  const response = await request(instance, '/api/login', {
    method: 'POST', body: { username, password: 'Ourdocs123!' },
  });
  assert.ok(response.cookie);
  return response.cookie;
}

let old, next;
try {
  command(server, ['migrate-database'], postgres);
  command(seed, ['--preview-image', join(root, 'backend/seed/review-flow.png')], env);
  old = await start(env);
  const alice = await login(old, 'alice');
  const bob = await login(old, 'bob');
  const folder = await request(old, '/api/spaces/product/folders', {
    cookie: alice, method: 'POST', status: 201, body: { name: '迁移验收', request_id: key() },
  });
  const creation = { title: '迁移文档', request_id: key(), folder_id: folder.body.id };
  const created = await request(old, '/api/spaces/product/documents', {
    cookie: alice, method: 'POST', status: 201, body: creation,
  });
  const path = '/api/documents/' + created.body.id;
  const comments = '/api/documents/welcome/comments';
  const comment = await request(old, comments, {
    cookie: alice, method: 'POST', status: 201, body: { text: '迁移前的评论', request_id: key() },
  });
  const share = await request(old, path + '/shares', {
    cookie: alice, method: 'POST', status: 201, body: { role: 'viewer' },
  });
  await request(old, '/api/document-shares/claim', {
    cookie: bob, method: 'POST', body: { token: share.body.token },
  });
  const original = await request(old, '/api/documents/welcome', { cookie: alice });
  const originalComments = await request(old, comments, { cookie: alice });
  const originalSpace = await request(old, '/api/spaces/product/documents', { cookie: alice });
  const originalExports = await fetch(old.origin + '/api/documents/design-principles/export', { headers: { cookie: alice } });
  assert.ok(originalExports.ok, `SQLite export status ${originalExports.status}`);
  const oldArchive = Buffer.from(await originalExports.arrayBuffer());
  await stopChildServer(old.child);
  old = undefined;

  const sqlite = new DatabaseSync(source, { readOnly: true });
  try {
    await backup(sqlite, snapshot);
    await backup(sqlite, invalid);
  } finally {
    sqlite.close();
  }
  const orphan = new DatabaseSync(invalid, { enableForeignKeyConstraints: false });
  try {
    orphan.exec("DELETE FROM users WHERE id='alice'");
  } finally {
    orphan.close();
  }
  const digest = () => readFile(snapshot).then(bytes => createHash('sha256').update(bytes).digest('hex'));
  const before = await digest();
  const rejected = command(server, ['migrate-sqlite', invalid, '--apply'], postgres, 1);
  assert.match(rejected.stderr, /23503/);
  const dry = command(server, ['migrate-sqlite', snapshot], postgres);
  const trial = JSON.parse(dry.stdout);
  assert.equal(trial.applied, false);
  assert.equal(Number(trial.tables.documents), originalSpace.body.documents.length + 1);
  assert.ok(Number(trial.tables.document_states) > 0);
  assert.ok(Number(trial.tables.attachment_objects) > 0);
  assert.ok(Number(trial.tables.sessions) >= 2);
  const applied = command(server, ['migrate-sqlite', snapshot, '--apply'], postgres);
  assert.deepEqual(JSON.parse(applied.stdout), { ...trial, applied: true });
  assert.equal(await digest(), before);
  const duplicate = command(server, ['migrate-sqlite', snapshot, '--apply'], postgres, 1);
  assert.match(duplicate.stderr, /destination is not empty/);

  next = await start(postgres);
  assert.ok((await request(next, '/api/me', { cookie: alice })).body);
  const charlie = await login(next, 'charlie');
  assert.ok((await request(next, '/api/me', { cookie: charlie })).body);
  const search = (query, cookie = alice) =>
    request(next, '/api/spaces/product/search?q=' + encodeURIComponent(query), { cookie });
  const titleHits = (await search('迁移文档')).body.results;
  assert.equal(titleHits[0].id, created.body.id);
  assert.equal(titleHits[0].title_match.filter(part => part.matched).map(part => part.text).join(''), '迁移文档');
  const bodyHits = (await search('shared workspace')).body.results;
  assert.ok(bodyHits.find(hit => hit.id === 'welcome')?.blocks
    .some(block => block.block_id && block.snippet.some(part => part.matched)));
  await request(next, '/api/spaces/product/search?q=迁移文档', { cookie: bob, status: 404 });
  await request(next, '/api/spaces/engineering/search?q=迁移文档', { cookie: alice, status: 404 });
  for (let attempt = 0; attempt < 30; attempt++) {
    const response = await request(next, '/api/password/reset', { method: 'POST', body: {}, status: 400 });
    assert.equal(response.body.error, 'account.invalid.fields');
  }
  const limited = await request(next, '/api/password/reset', { method: 'POST', body: {}, status: 429 });
  assert.equal(limited.body.error, 'account.limited');
  assert.equal((await request(next, '/api/documents/welcome', { cookie: alice })).body.content.state,
    original.body.content.state);
  assert.deepEqual((await request(next, comments, { cookie: alice })).body, originalComments.body);
  assert.deepEqual((await request(next, '/api/spaces/product/documents', { cookie: alice })).body, originalSpace.body);
  assert.equal((await request(next, path, { cookie: bob })).body.access.can_edit, false);
  await request(next, '/api/documents/welcome', { cookie: bob, status: 404 });
  const archive = await fetch(next.origin + '/api/documents/design-principles/export', { headers: { cookie: alice } });
  assert.ok(archive.ok);
  assert.deepEqual(Buffer.from(await archive.arrayBuffer()), oldArchive);

  const titleFixture = await request(next, '/api/spaces/product/documents', {
    cookie: alice, method: 'POST', status: 201, body: { title: 'Shared workspace', request_id: key() },
  });
  const commentOnly = await request(next, path + '/comments', {
    cookie: alice, method: 'POST', status: 201, body: { text: 'Shared workspace & review', request_id: key() },
  });
  const sorted = (await search('shared workspace')).body.results;
  const positions = [titleFixture.body.id, 'welcome', created.body.id].map(id => sorted.findIndex(hit => hit.id === id));
  assert.ok(0 <= positions[0] && positions[0] < positions[1] && positions[1] < positions[2]);
  assert.equal(sorted.filter(hit => hit.id === created.body.id).length, 1);
  const commentHit = sorted[positions[2]];
  assert.equal(commentHit.comment_thread, commentOnly.body.id);
  assert.ok(commentHit.snippet.map(part => part.text).join('').includes(' & review'));
  await request(next, path + '/comments/' + commentOnly.body.id, {
    cookie: alice, method: 'PUT', status: 204, body: { resolved: true },
  });
  assert.deepEqual((await search('shared workspace')).body.results, sorted);

  const current = (await request(next, path, { cookie: alice })).body.document;
  const renamed = await request(next, path + '/title', {
    cookie: charlie, method: 'PUT', body: { title: 'Contributor edit', title_revision: current.title_revision },
  });
  const authorComment = await request(next, path + '/comments', {
    cookie: charlie, method: 'POST', status: 201, body: { text: 'A comment for the author', request_id: key() },
  });
  const contributorComment = await request(next, path + '/comments', {
    cookie: alice, method: 'POST', status: 201, body: { text: 'A comment for the contributor', request_id: key() },
  });
  const inbox = async (cookie, thread) => (await request(next, '/api/notifications?comments=1', { cookie })).body.items
    .filter(item => item.thread_id === thread.body.id).map(item => item.comment_kind);
  assert.deepEqual(await inbox(alice, authorComment), ['comment']);
  assert.deepEqual(await inbox(charlie, authorComment), []);
  assert.deepEqual(await inbox(charlie, contributorComment), ['comment']);
  await request(next, path + '/comments/' + authorComment.body.id + '/replies', {
    cookie: alice, method: 'POST', status: 201, body: { text: 'A reply for the commenter', request_id: key() },
  });
  assert.deepEqual(await inbox(charlie, authorComment), ['reply']);

  const replay = await request(next, '/api/spaces/product/documents', { cookie: alice, method: 'POST', body: creation });
  assert.equal(replay.body.id, created.body.id);
  await request(next, path + '/title', {
    cookie: alice, method: 'PUT', body: { title: '已更新', title_revision: renamed.body.title_revision },
  });
  await request(next, path + '/title', {
    cookie: alice, method: 'PUT', status: 409, body: { title: '旧版本', title_revision: created.body.title_revision },
  });
  const reply = await request(next, comments + '/' + comment.body.id + '/replies', {
    cookie: alice, method: 'POST', status: 201, body: { text: '迁移后的回复', request_id: key() },
  });
  assert.ok(reply.body.id);
  const replyHits = (await search('迁移后的回复')).body.results;
  assert.equal(replyHits.find(hit => hit.id === 'welcome')?.comment_thread, comment.body.id);
  await request(next, comments + '/' + comment.body.id, { cookie: alice });
  await request(next, '/api/account/settings', { cookie: alice });
  await request(next, '/api/notifications', { cookie: alice });
  await request(next, '/api/documents/welcome/mention-candidates?q=char', { cookie: alice });
  await request(next, '/api/account/pinned-documents', {
    cookie: alice, method: 'POST', body: { action: 'pin', id: created.body.id },
  });
  await request(next, '/api/account/recent-documents/' + created.body.id, { cookie: alice, method: 'POST' });
  await request(next, path + '/shares/people/bob', { cookie: alice, method: 'DELETE', status: 204 });
  await request(next, path, { cookie: bob, status: 404 });
  await request(next, path, { cookie: alice, method: 'DELETE', status: 204 });
  assert.ok(!(await search('已更新')).body.results.some(hit => hit.id === created.body.id));
  assert.ok(!(await search('shared workspace')).body.results.some(hit => hit.id === created.body.id));
  await request(next, path, { cookie: alice, status: 404 });
  await request(next, path + '/restore', { cookie: alice, method: 'POST' });
  assert.ok((await search('已更新')).body.results.some(hit => hit.id === created.body.id));
  await stopChildServer(next.child);
  next = await start(postgres);
  assert.equal((await request(next, path, { cookie: alice })).body.document.title, '已更新');
  console.log('PostgreSQL import, authorization, writes, attachments, search and restart verified.');
} finally {
  if (old) await stopChildServer(old.child);
  if (next) await stopChildServer(next.child);
  await rm(directory, { recursive: true });
}
