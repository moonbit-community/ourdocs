import test from 'node:test';
import { testPng, imageHeader, webpFixtures } from './image-test-fixtures.mjs';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
import { createServer, request as httpRequest } from 'node:http';
import { DatabaseSync } from 'node:sqlite';
import { createHash, createHmac, generateKeyPairSync, randomBytes, verify } from 'node:crypto';
import { mkdir, mkdtemp, writeFile, readFile, open } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

const root = resolve(import.meta.dirname, '..');
const executable = join(root, '_build/native/release/build/ourdocs/backend/server/server.exe');
const seed = join(root, '_build/native/release/build/ourdocs/backend/seed/seed.exe');
const sample = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=', 'base64');
const hash = data => createHash('sha256').update(data).digest('hex');
const hmac = (key, value) => createHmac('sha256', key).update(value).digest();
const accessKey = 'OURDOCSTESTKEY';
const secretKey = 'ourdocs-test-secret-never-production';
const originSecret = 'ourdocs-test-origin-secret-1234567890';
const now = () => Math.floor(Date.now() / 1000);
const uri = value => encodeURIComponent(value).replace(/[!'()*]/g, c => '%' + c.charCodeAt(0).toString(16).toUpperCase());
const signingKey = (day, region) => hmac(hmac(hmac(hmac('AWS4' + secretKey, day), region), 's3'), 'aws4_request');

function verifyS3(req, body, origin) {
  const url = new URL(req.url, origin);
  const queryAuth = url.searchParams.has('X-Amz-Signature');
  let signature, scope, stamp, names;
  if (queryAuth) {
    signature = url.searchParams.get('X-Amz-Signature');
    scope = url.searchParams.get('X-Amz-Credential').split('/').slice(1).join('/');
    assert.equal(url.searchParams.get('X-Amz-Credential').split('/')[0], accessKey);
    stamp = url.searchParams.get('X-Amz-Date');
    names = url.searchParams.get('X-Amz-SignedHeaders');
    assert.equal(url.searchParams.get('X-Amz-Algorithm'), 'AWS4-HMAC-SHA256');
    const expiration = Date.parse(stamp.replace(/^(....)(..)(..)T(..)(..)(..)Z$/, '$1-$2-$3T$4:$5:$6Z')) / 1000 + Number(url.searchParams.get('X-Amz-Expires'));
    assert.ok(expiration > now());
    url.searchParams.delete('X-Amz-Signature');
  } else {
    const match = /^AWS4-HMAC-SHA256 Credential=([^/]+)\/(.*), SignedHeaders=(.*), Signature=([a-f0-9]{64})$/.exec(req.headers.authorization || '');
    assert.ok(match, 'S3 request must have a valid Authorization header');
    assert.equal(match[1], accessKey);
    [, , scope, names, signature] = match;
    stamp = req.headers['x-amz-date'];
    assert.equal(req.headers['x-amz-content-sha256'], hash(body));
  }
  assert.equal(names, names.split(';').sort().join(';'), 'S3 signed headers must be in lexical order');
  const headers = names.split(';').map(name => `${name}:${String(req.headers[name]).trim()}\n`).join('');
  // Compare by encoded byte order, as required by SigV4, not locale order.
  const canonicalQuery = [...url.searchParams].map(([k, v]) => `${uri(k)}=${uri(v)}`).sort().join('&');
  const canonical = [req.method, url.pathname, canonicalQuery, headers, names, queryAuth ? 'UNSIGNED-PAYLOAD' : hash(body)].join('\n');
  const expected = hmac(signingKey(scope.slice(0, 8), scope.split('/')[1]), ['AWS4-HMAC-SHA256', stamp, scope, hash(canonical)].join('\n')).toString('hex');
  assert.equal(signature, expected, 'S3 signature must verify independently');
  return url;
}

function signedRequest(url, method = 'PUT', body = Buffer.alloc(0)) {
  const stamp = new Date().toISOString().replace(/[-:]/g, '').replace(/\.\d{3}Z$/, 'Z');
  const scope = `${stamp.slice(0, 8)}/us-east-1/s3/aws4_request`;
  const headers = { host: url.host, 'x-amz-content-sha256': hash(body), 'x-amz-date': stamp };
  const names = Object.keys(headers).sort().join(';');
  const canonical = [method, url.pathname, '', names.split(';').map(name => `${name}:${headers[name]}\n`).join(''), names, hash(body)].join('\n');
  const signature = hmac(signingKey(stamp.slice(0, 8), 'us-east-1'), `AWS4-HMAC-SHA256\n${stamp}\n${scope}\n${hash(canonical)}`).toString('hex');
  headers.authorization = `AWS4-HMAC-SHA256 Credential=${accessKey}/${scope}, SignedHeaders=${names}, Signature=${signature}`;
  return fetch(url, { method, headers, body: method === 'HEAD' ? undefined : body });
}

async function listen(server) {
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  return `http://127.0.0.1:${server.address().port}`;
}
async function closeServer(server) {
  server.closeAllConnections();
  await new Promise(resolve => server.close(resolve));
}
async function freePort() {
  const server = createServer();
  const origin = await listen(server);
  await closeServer(server);
  return new URL(origin).port;
}

async function fixture(t, configure) {
  await mkdir(join(root, '.preview'), { recursive: true });
  const dir = await mkdtemp(join(root, '.preview/attachment-api-'));
  const configFile = join(dir, 'attachments.json');
  const config = { default_store: 'local', temp_root: join(dir, 'tmp'), max_bytes: 10485760, pending_per_user: 32, space_bytes: 1073741824, upload_timeout_seconds: 5, stores: { local: { driver: 'fs', root: join(dir, 'objects') } } };
  await configure?.(config, dir);
  await writeFile(configFile, JSON.stringify(config));
  const port = await freePort();
  const env = { ...process.env, OURDOCS_DB: join(dir, 'db.sqlite'), OURDOCS_PORT: port, OURDOCS_ORIGIN: `http://127.0.0.1:${port}`, OURDOCS_ASSETS: join(dir, 'assets'), OURDOCS_ATTACHMENTS_CONFIG: configFile, AWS_ACCESS_KEY_ID: accessKey, AWS_SECRET_ACCESS_KEY: secretKey, AWS_SESSION_TOKEN: '', AWS_CREDENTIALS_EXPIRES_AT: '', OURDOCS_TEST_CDN_ORIGIN: originSecret };
  for (const [name, executable] of [['OURDOCS_FFMPEG', 'ffmpeg'], ['OURDOCS_FFPROBE', 'ffprobe']]) {
    const found = spawnSync('which', [executable], {encoding:'utf8'});
    if (!env[name] && found.status === 0) env[name] = found.stdout.trim();
  }
  delete env.AWS_SESSION_TOKEN;
  delete env.AWS_CREDENTIALS_EXPIRES_AT;
  const seeded = spawnSync(seed, [], { cwd: root, env, encoding: 'utf8' });
  assert.equal(seeded.status, 0, seeded.stderr);
  const log = await open(join(dir, 'server.log'), 'a');
  let child;
  async function stop() {
    if (!child || child.exitCode !== null) return;
    const exited = once(child, 'exit');
    child.kill('SIGTERM');
    const timeout = setTimeout(() => child.kill('SIGKILL'), 3000);
    try { await exited; } finally { clearTimeout(timeout); }
  }
  t.after(async () => { await stop(); await log.close(); });
  const f = { dir, config, configFile, env, origin: env.OURDOCS_ORIGIN, stop,
    async start() {
      child = spawn(executable, [], { cwd: root, env, stdio: ['ignore', log.fd, log.fd] });
      for (let i = 0; i < 100; i++) {
        if (child.exitCode !== null) throw new Error(`Server exited ${child.exitCode}: ${await readFile(join(dir, 'server.log'), 'utf8')}`);
        try { if ((await fetch(f.origin + '/api/health')).ok) return; } catch {}
        await delay(30);
      }
      throw new Error(`Server startup timed out: ${await readFile(join(dir, 'server.log'), 'utf8')}`);
    },
    async login(username = 'alice') {
      const response = await fetch(f.origin + '/api/login', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Ourdocs-Request': '1' }, body: JSON.stringify({ username, password: 'Ourdocs123!' }) });
      assert.equal(response.status, 200);
      return response.headers.get('set-cookie').split(';')[0];
    },
    request(path, { cookie, method = 'GET', json, body, headers = {}, signal } = {}) {
      return fetch(f.origin + path, { method, signal, headers: { ...(cookie ? { Cookie: cookie } : {}), ...(method !== 'GET' ? { 'X-Ourdocs-Request': '1' } : {}), ...(json ? { 'Content-Type': 'application/json' } : {}), ...headers }, body: json ? JSON.stringify(json) : body });
    },
    async reserve(cookie, bytes = sample, overrides = {}) {
      const response = await f.request('/api/documents/welcome/attachments', { cookie, method: 'POST', json: { request_id: randomBytes(16).toString('hex'), filename: '图 example.png', size: bytes.length, sha256: hash(bytes), content_type: 'image/png', ...overrides } });
      assert.equal(response.status, 201, await response.clone().text());
      return response.json();
    },
    async access(cookie, ids) {
      const response = await f.request('/api/documents/welcome/attachment-access', { cookie, method: 'POST', json: { attachment_ids: ids } });
      assert.equal(response.status, 200, await response.clone().text());
      return (await response.json()).attachments;
    },
  };
  await f.start();
  return f;
}
const contentPath = id => `/api/documents/welcome/attachments/${id}/content`;
const metadataPath = id => `/api/documents/welcome/attachments/${id}`;

test('remote image import requires document editing and rejects internal destinations', async t => {
  const f = await fixture(t);
  const alice = await f.login();
  const importImage = (url, cookie, request_id = randomBytes(16).toString('hex')) =>
    f.request('/api/documents/welcome/attachments/remote-image', { cookie, method: 'POST', json: { url, request_id } });
  assert.equal((await importImage('https://127.0.0.1/image.png')).status, 401);
  for (const url of [
    'http://example.com/image.png',
    'https://127.0.0.1/image.png',
    'https://[::1]/image.png',
    'https://user@example.com/image.png',
    'https://example.com:8443/image.png',
  ]) {
    assert.equal((await importImage(url, alice)).status, 422, url);
  }
  const publicImage = process.env.OURDOCS_TEST_REMOTE_IMAGE_URL;
  if (publicImage) {
    const requestId = randomBytes(16).toString('hex');
    const response = await importImage(publicImage, alice, requestId);
    assert.equal(response.status, 200, await response.clone().text());
    const image = await response.json();
    assert.ok(image.width > 0 && image.height > 0);
    const original = await f.request(contentPath(image.attachment_id), { cookie: alice });
    assert.equal(original.status, 200);
    const prepared = await f.request(metadataPath(image.attachment_id) + '/image', { cookie: alice });
    assert.equal(prepared.status, 200);
    assert.equal(prepared.headers.get('content-type'), 'image/png');
    assert.deepEqual((await importImage(publicImage, alice, requestId)).status, 200);
  }
});

async function upload(f, cookie, attachment, bytes = sample) {
  const response = await f.request(contentPath(attachment.id), { cookie, method: 'PUT', body: bytes });
  assert.equal(response.status, 200, await response.clone().text());
  assert.equal((await response.json()).status, 'ready');
}
async function download(f, cookie, id) {
  const response = await f.request(contentPath(id), { cookie });
  assert.equal(response.status, 200);
  assert.equal(response.headers.get('content-disposition'), 'attachment');
  assert.equal(response.headers.get('content-type'), 'application/octet-stream');
  assert.equal(response.headers.get('x-content-type-options'), 'nosniff');
  assert.equal(response.headers.get('cache-control'), 'no-store');
  assert.deepEqual(Buffer.from(await response.arrayBuffer()), sample);
}

function slowUpload(f, cookie, id, bytes = sample) {
  const request = httpRequest(f.origin + contentPath(id), { method: 'PUT', headers: { Cookie: cookie, 'X-Ourdocs-Request': '1', 'Content-Type': 'application/octet-stream' } });
  const started = new Promise(resolve => request.once('finish', resolve));
  const result = new Promise((resolve, reject) => {
    request.on('error', reject);
    request.on('response', response => { response.resume(); response.once('end', () => resolve(response.statusCode)); });
  });
  request.write(bytes.subarray(0, 8));
  return { request, result, end() { request.end(bytes.subarray(8)); }, started };
}

function sql(f, query) {
  const database = new DatabaseSync(f.env.OURDOCS_DB);
  try {
    database.exec('PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000;');
    return database.prepare(query).all().map(row => Object.values(row));
  } finally { database.close(); }
}

async function waitForLease(f, id) {
  for (let i = 0; i < 100; i++) {
    if (sql(f, `SELECT upload_id FROM document_attachments WHERE id = '${id}'`)[0][0]) return;
    await delay(20);
  }
  throw new Error('Upload never acquired its lease');
}

test('FS attachment API: authorization, retries, corruption, quota, cancellation, restart and store switching', { timeout: 60000 }, async t => {
  const f = await fixture(t);
  const alice = await f.login(), bob = await f.login('bob'), charlie = await f.login('charlie');
  const attachment = await f.reserve(alice);
  const reservation = { request_id: sql(f, `SELECT request_id FROM document_attachments WHERE id = '${attachment.id}'`)[0][0], filename: attachment.filename, size: sample.length, sha256: hash(sample), content_type: 'image/png' };
  let response = await f.request('/api/documents/welcome/attachments', { cookie: alice, method: 'POST', json: reservation });
  assert.equal(response.status, 200); assert.equal((await response.json()).id, attachment.id);
  assert.equal((await f.request('/api/documents/welcome/attachments', { cookie: alice, method: 'POST', json: { ...reservation, filename: 'other.png' } })).status, 409);
  assert.equal((await f.request(metadataPath(attachment.id))).status, 401);
  assert.equal((await f.request(metadataPath(attachment.id), { cookie: bob })).status, 404);
  assert.equal((await f.request(contentPath(attachment.id), { cookie: charlie, method: 'PUT', body: sample })).status, 404);
  assert.equal((await f.request(metadataPath(attachment.id), { cookie: charlie, method: 'DELETE' })).status, 404);
  assert.equal((await f.request(contentPath(attachment.id), { cookie: alice })).status, 409);
  assert.equal((await f.request(contentPath(attachment.id), { cookie: alice, method: 'PUT', body: Buffer.alloc(sample.length) })).status, 422);
  assert.equal((await f.request(contentPath(attachment.id), { cookie: alice, method: 'PUT', body: sample.subarray(0, 8) })).status, 422);
  assert.equal((await f.request(contentPath(attachment.id), { cookie: alice, method: 'PUT', body: sample, headers: { 'X-Ourdocs-Request': '0' } })).status, 403);
  await upload(f, alice, attachment); await upload(f, alice, attachment);
  await download(f, charlie, attachment.id);
  assert.equal(sql(f, 'SELECT COUNT(*) FROM attachment_objects')[0][0], 1);
  assert.equal((await f.request(contentPath(attachment.id).replace('welcome', 'architecture'), { cookie: bob })).status, 404);
  assert.equal((await f.request(metadataPath(attachment.id), { cookie: alice, method: 'DELETE' })).status, 409);
  const access = await f.access(alice, [attachment.id, attachment.id, 'missing']);
  assert.equal(Object.keys(access).length, 2); assert.equal(access.missing.error.status, 404);
  assert.equal(access[attachment.id].access.url, contentPath(attachment.id));
  assert.equal(access[attachment.id].access.expires_at, null);
  assert.equal((await f.request('/api/documents/welcome/attachment-access', { cookie: bob, method: 'POST', json: { attachment_ids: [attachment.id] } })).status, 404);

  const cancelled = await f.reserve(alice);
  const slow = slowUpload(f, alice, cancelled.id);
  await waitForLease(f, cancelled.id);
  assert.equal((await f.request(contentPath(cancelled.id), { cookie: alice, method: 'PUT', body: sample })).status, 409);
  assert.equal((await f.request(metadataPath(cancelled.id), { cookie: alice, method: 'DELETE' })).status, 200);
  slow.end(); assert.equal(await slow.result, 409);
  assert.equal((await (await f.request(metadataPath(cancelled.id), { cookie: alice })).json()).status, 'cancelled');

  const interrupted = await f.reserve(alice);
  const interruptedRequest = slowUpload(f, alice, interrupted.id);
  await waitForLease(f, interrupted.id);
  interruptedRequest.request.destroy();
  await interruptedRequest.result.catch(() => {});
  for (let i = 0; i < 100 && sql(f, `SELECT upload_id FROM document_attachments WHERE id = '${interrupted.id}'`)[0][0]; i++) await delay(20);
  await upload(f, alice, interrupted);

  const revoked = await f.reserve(charlie);
  const revoking = slowUpload(f, charlie, revoked.id);
  await waitForLease(f, revoked.id);
  sql(f, "INSERT INTO space_members VALUES ('engineering', 'charlie')");
  sql(f, "UPDATE users SET main_space_id = 'engineering' WHERE id = 'charlie'");
  sql(f, "DELETE FROM space_members WHERE user_id = 'charlie' AND space_id = 'product'");
  revoking.end(); assert.equal(await revoking.result, 404);
  assert.equal((await f.request(contentPath(attachment.id), { cookie: charlie })).status, 404);
  sql(f, "INSERT INTO space_members VALUES ('product', 'charlie')");

  const logout = await f.reserve(charlie);
  const loggingOut = slowUpload(f, charlie, logout.id);
  await waitForLease(f, logout.id);
  assert.equal((await f.request('/api/logout', { cookie: charlie, method: 'POST' })).status, 204);
  loggingOut.end(); assert.equal(await loggingOut.result, 404);

  const failed = await f.reserve(alice);
  sql(f, "CREATE TRIGGER fail_attachment BEFORE INSERT ON attachment_objects BEGIN SELECT RAISE(ABORT, 'test failure'); END");
  assert.equal((await f.request(contentPath(failed.id), { cookie: alice, method: 'PUT', body: sample })).status, 503);
  assert.equal(sql(f, `SELECT status FROM document_attachments WHERE id = '${failed.id}'`)[0][0], 'pending');
  sql(f, 'DROP TRIGGER fail_attachment'); await upload(f, alice, failed);
  sql(f, 'UPDATE attachment_upload_attempts SET expires_at = 0');
  await f.stop();
  f.config.stores.next = { driver: 'fs', root: join(f.dir, 'next') }; f.config.default_store = 'next';
  await writeFile(f.configFile, JSON.stringify(f.config)); await f.start();
  for (let i = 0; i < 100 && sql(f, 'SELECT COUNT(*) FROM attachment_upload_attempts')[0][0] > 0; i++) await delay(20);
  assert.equal(sql(f, 'SELECT COUNT(*) FROM attachment_upload_attempts')[0][0], 0);
  await download(f, alice, attachment.id);
  const next = await f.reserve(alice); await upload(f, alice, next);
  assert.equal(sql(f, `SELECT o.storage_id FROM attachment_objects o JOIN document_attachments a ON a.object_id = o.id WHERE a.id = '${next.id}'`)[0][0], 'next');
  assert.equal(sql(f, 'PRAGMA foreign_key_check').length, 0);
  await f.stop();
  await writeFile(f.configFile, JSON.stringify({ ...f.config, default_store: 'accidental', stores: { accidental: { driver: 'fs', root: join(f.dir, 'accidental') } } }));
  const rejected = spawnSync(executable, [], { cwd: root, env: f.env, encoding: 'utf8', timeout: 5000 });
  assert.equal(rejected.status, 1, rejected.stderr);
  assert.equal(sql(f, 'SELECT COUNT(*) FROM attachment_stores')[0][0], 2);
  await writeFile(f.configFile, JSON.stringify(f.config)); await f.start();
  await download(f, alice, attachment.id);
  console.log(`FS attachment evidence: ${f.dir}`);
});

async function s3Fixture(t) {
  const objects = new Map();
  const failures = [];
  const counts = { PUT: 0, GET: 0, HEAD: 0, DELETE: 0 };
  const state = { deleteUnavailable: false };
  let origin;
  const server = createServer(async (req, res) => {
    try {
      const chunks = []; for await (const chunk of req) chunks.push(chunk);
      const body = Buffer.concat(chunks);
      const url = verifyS3(req, body, origin);
      counts[req.method]++;
      if (req.method === 'PUT') {
        assert.equal(req.headers['if-none-match'], '*');
        assert.equal(req.headers['x-amz-meta-sha256'], hash(body));
        if (objects.has(url.pathname)) { res.writeHead(412).end(); return; }
        objects.set(url.pathname, body); res.writeHead(200).end();
      } else if (req.method === 'DELETE') {
        if (state.deleteUnavailable) { res.writeHead(503).end(); return; }
        objects.delete(url.pathname); res.writeHead(204).end();
      }
      else if (objects.has(url.pathname)) {
        const bytes = objects.get(url.pathname);
        res.writeHead(200, { 'Content-Length': bytes.length, 'x-amz-meta-sha256': hash(bytes) });
        res.end(req.method === 'HEAD' ? undefined : bytes);
      } else { res.writeHead(404).end(); }
    } catch (error) { failures.push(error); res.writeHead(403).end(); }
  });
  origin = await listen(server);
  t.after(() => closeServer(server));
  return { origin, objects, failures, counts, state };
}

test('S3 API contract verifies signatures, immutable upload, HEAD confirmation, proxy and signed delivery', { timeout: 30000 }, async t => {
  const s3 = await s3Fixture(t);
  const f = await fixture(t, config => {
    config.default_store = 's3';
    config.stores.s3 = { driver: 's3', endpoint: s3.origin, region: 'us-east-1', bucket: 'attachment-tests', prefix: 'private/', delivery: { mode: 's3_signed' } };
  });
  const alice = await f.login();
  const attachment = await f.reserve(alice); await upload(f, alice, attachment);
  await download(f, alice, attachment.id);
  const entry = (await f.access(alice, [attachment.id]))[attachment.id].access;
  assert.ok(entry.expires_at >= now() + 115 && entry.expires_at <= now() + 120);
  assert.ok(entry.refresh_after > entry.server_time && entry.refresh_after < entry.expires_at);
  const signed = await fetch(entry.url);
  assert.equal(signed.status, 200, s3.failures.map(error => error.stack).join("\n"));
  assert.deepEqual(Buffer.from(await signed.arrayBuffer()), sample);
  const tampered = new URL(entry.url); tampered.searchParams.set('X-Amz-Expires', '3600');
  assert.equal((await fetch(tampered)).status, 403);
  assert.equal(s3.failures.length, 1, s3.failures.map(String).join('\n'));
  assert.equal(s3.counts.PUT, 1); assert.equal(s3.counts.HEAD, 1);
  // Every member requesting access passes through document authorization first.
  const bob = await f.login('bob');
  assert.equal((await f.request('/api/documents/welcome/attachment-access', { cookie: bob, method: 'POST', json: { attachment_ids: [attachment.id] } })).status, 404);
  const failed = await f.reserve(alice);
  sql(f, "CREATE TRIGGER fail_attachment BEFORE INSERT ON attachment_objects BEGIN SELECT RAISE(ABORT, 'test failure'); END");
  assert.equal((await f.request(contentPath(failed.id), { cookie: alice, method: 'PUT', body: sample })).status, 503);
  assert.equal(s3.objects.size, 2);
  sql(f, 'DROP TRIGGER fail_attachment');
  sql(f, 'UPDATE attachment_upload_attempts SET expires_at = 0');
  await f.stop(); await f.start();
  for (let i = 0; i < 100 && s3.objects.size > 1; i++) await delay(20);
  assert.equal(s3.objects.size, 1);
  assert.equal(s3.counts.DELETE, 1);
  assert.equal(s3.failures.length, 1, s3.failures.map(String).join('\n'));
  await download(f, alice, attachment.id);
  console.log(`S3 attachment evidence: ${f.dir}`);
});

test('unavailable S3 cleanup cannot starve local cleanup or forget retryable objects', { timeout: 30000 }, async t => {
  const s3 = await s3Fixture(t);
  const f = await fixture(t, config => {
    config.stores.s3 = { driver: 's3', endpoint: s3.origin, region: 'us-east-1', bucket: 'attachment-tests' };
  });
  const alice = await f.login();
  const local = await f.reserve(alice);
  sql(f, "CREATE TRIGGER fail_attachment BEFORE INSERT ON attachment_objects BEGIN SELECT RAISE(ABORT, 'test failure'); END");
  assert.equal((await f.request(contentPath(local.id), { cookie: alice, method: 'PUT', body: sample })).status, 503);
  const [localAttempt, localKey] = sql(f, 'SELECT id, object_key FROM attachment_upload_attempts')[0];
  sql(f, 'DROP TRIGGER fail_attachment');
  for (let i = 0; i < 100; i++) {
    const remoteKey = 'objects/' + i.toString(16).padStart(64, '0');
    sql(f, `INSERT INTO attachment_upload_attempts VALUES ('remote-failed-${i}', 'missing', 's3', '${remoteKey}', 0)`);
  }
  sql(f, `DELETE FROM attachment_upload_attempts WHERE id = '${localAttempt}'`);
  sql(f, `INSERT INTO attachment_upload_attempts VALUES ('${localAttempt}', '${local.id}', 'local', '${localKey}', 0)`);
  s3.state.deleteUnavailable = true;
  await f.stop(); await f.start();
  const localAttempts = () => sql(f, "SELECT COUNT(*) FROM attachment_upload_attempts WHERE storage_id = 'local'")[0][0];
  // The cleaner can visit the local store before S3.
  for (let i = 0; i < 100 && (localAttempts() > 0 || s3.counts.DELETE === 0); i++) await delay(20);
  assert.equal(localAttempts(), 0);
  assert.equal(sql(f, "SELECT COUNT(*) FROM attachment_upload_attempts WHERE storage_id = 's3'")[0][0], 100);
  assert.equal(s3.counts.DELETE, 1);
  const missing = await readFile(join(f.config.stores.local.root, localKey)).then(() => false, error => error.code === 'ENOENT');
  assert.ok(missing, 'Healthy FS object must be collected despite S3 failure');
  s3.state.deleteUnavailable = false;
  await f.stop(); await f.start();
  for (let i = 0; i < 100 && sql(f, 'SELECT COUNT(*) FROM attachment_upload_attempts')[0][0]; i++) await delay(20);
  assert.equal(sql(f, 'SELECT COUNT(*) FROM attachment_upload_attempts')[0][0], 0);
  assert.equal(s3.failures.length, 0, s3.failures.map(String).join('\n'));
});

test('CloudFront signatures and FS origin enforce resource, expiration and independent origin authorization', { timeout: 30000 }, async t => {
  const { publicKey, privateKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
  let f, edgeOrigin;
  const edge = createServer(async (req, res) => {
    const url = new URL(req.url, edgeOrigin);
    const signature = Buffer.from((url.searchParams.get('Signature') || '').replace(/-/g, '+').replace(/_/g, '=').replace(/~/g, '/'), 'base64');
    const expires = Number(url.searchParams.get('Expires'));
    const resource = edgeOrigin + url.pathname;
    const policy = JSON.stringify({ Statement: [{ Resource: resource, Condition: { DateLessThan: { 'AWS:EpochTime': expires } } }] });
    if (expires <= now() || url.searchParams.get('Key-Pair-Id') !== 'TESTKEY' || url.searchParams.get('Hash-Algorithm') !== 'SHA256' || !verify('RSA-SHA256', Buffer.from(policy), publicKey, signature)) { res.writeHead(403).end(); return; }
    const response = await fetch(f.origin + url.pathname, { headers: { 'X-Ourdocs-CDN-Origin': originSecret } });
    res.writeHead(response.status, Object.fromEntries(response.headers)); res.end(Buffer.from(await response.arrayBuffer()));
  });
  edgeOrigin = await listen(edge); t.after(() => closeServer(edge));
  f = await fixture(t, async (config, dir) => {
    const keyFile = join(dir, 'cdn-key.pem');
    await writeFile(keyFile, privateKey.export({ type: 'pkcs8', format: 'pem' }), { mode: 0o600 });
    config.stores.local.delivery = { mode: 'cloudfront', base_url: edgeOrigin + '/api/attachment-origin/local', key_pair_id: 'TESTKEY', private_key_file: keyFile, origin_secret_env: 'OURDOCS_TEST_CDN_ORIGIN' };
  });
  const alice = await f.login(); const attachment = await f.reserve(alice); await upload(f, alice, attachment);
  const entry = (await f.access(alice, [attachment.id]))[attachment.id].access;
  const url = new URL(entry.url);
  assert.equal((await fetch(f.origin + url.pathname)).status, 404);
  assert.equal((await fetch(f.origin + url.pathname, { headers: { 'X-Ourdocs-CDN-Origin': 'wrong' } })).status, 404);
  const delivered = await fetch(entry.url); assert.equal(delivered.status, 200);
  assert.deepEqual(Buffer.from(await delivered.arrayBuffer()), sample);
  url.searchParams.set('Expires', String(now() - 1)); assert.equal((await fetch(url)).status, 403);
  url.searchParams.set('Expires', String(now() + 10000)); assert.equal((await fetch(url)).status, 403);
  const uncommitted = '/api/attachment-origin/local/objects/' + '0'.repeat(64);
  assert.equal((await fetch(f.origin + uncommitted, { headers: { 'X-Ourdocs-CDN-Origin': originSecret } })).status, 404);
  const preparedImage=await f.request(metadataPath(attachment.id)+'/image',{cookie:alice,method:'POST'});
  assert.equal(preparedImage.status,200,await preparedImage.clone().text());
  const imageAccess=await f.request('/api/documents/welcome/attachment-access',{cookie:alice,method:'POST',json:{attachment_ids:[attachment.id],representation:'image'}});
  const signedImage=(await imageAccess.json()).attachments[attachment.id];
  const inline=await fetch(signedImage.access.url);assert.equal(inline.status,200);
  assert.equal(inline.headers.get('content-type'),'image/png');assert.equal(inline.headers.get('content-disposition'),'inline');
  assert.equal(signedImage.image.width,1);
  console.log(`CloudFront attachment evidence: ${f.dir}`);
});

if (process.env.OURDOCS_TEST_MINIO === '1') {
  test('real MinIO: streaming PUT, HEAD, proxy GET and browser presigned GET', { timeout: 60000 }, async t => {
    const name = `ourdocs-attachments-${process.pid}-${randomBytes(4).toString('hex')}`;
    const run = (...args) => {
      const result = spawnSync('docker', args, { encoding: 'utf8' });
      assert.equal(result.status, 0, result.stderr); return result.stdout.trim();
    };
    run('run', '--rm', '--detach', '--pull=never', '--name', name, '-p', '127.0.0.1::9000', '-e', `MINIO_ROOT_USER=${accessKey}`, '-e', `MINIO_ROOT_PASSWORD=${secretKey}`, 'minio/minio:RELEASE.2024-01-05T22-17-24Z', 'server', '/data');
    t.after(() => run('stop', '--time', '3', name));
    const endpoint = 'http://' + run('port', name, '9000/tcp');
    for (let i = 0; i < 100; i++) {
      try { if ((await fetch(endpoint + '/minio/health/ready')).ok) break; } catch {}
      await delay(100);
    }
    assert.equal((await signedRequest(new URL(endpoint + '/attachment-tests'))).status, 200);
    const f = await fixture(t, config => {
      config.default_store = 's3'; config.stores.s3 = { driver: 's3', endpoint, region: 'us-east-1', bucket: 'attachment-tests', prefix: 'private/', delivery: { mode: 's3_signed' } };
    });
    const alice = await f.login(); const attachment = await f.reserve(alice);
    await upload(f, alice, attachment); await download(f, alice, attachment.id);
    const entry = (await f.access(alice, [attachment.id]))[attachment.id].access;
    const response = await fetch(entry.url); assert.equal(response.status, 200, await response.clone().text());
    assert.deepEqual(Buffer.from(await response.arrayBuffer()), sample);
    assert.equal(response.headers.get('content-disposition'), 'attachment');
    const failed = await f.reserve(alice);
    sql(f, "CREATE TRIGGER fail_attachment BEFORE INSERT ON attachment_objects BEGIN SELECT RAISE(ABORT, 'test failure'); END");
    assert.equal((await f.request(contentPath(failed.id), { cookie: alice, method: 'PUT', body: sample })).status, 503);
    const orphanKey = sql(f, 'SELECT object_key FROM attachment_upload_attempts')[0][0];
    const orphan = new URL(endpoint + '/attachment-tests/private/' + orphanKey);
    assert.equal((await signedRequest(orphan, 'HEAD')).status, 200);
    sql(f, 'DROP TRIGGER fail_attachment');
    sql(f, 'UPDATE attachment_upload_attempts SET expires_at = 0');
    await f.stop(); await f.start();
    for (let i = 0; i < 100 && sql(f, 'SELECT COUNT(*) FROM attachment_upload_attempts')[0][0] > 0; i++) await delay(20);
    assert.equal(sql(f, 'SELECT COUNT(*) FROM attachment_upload_attempts')[0][0], 0);
    assert.equal((await signedRequest(orphan, 'HEAD')).status, 404);
    await download(f, alice, attachment.id);
    const preparedImage=await f.request(metadataPath(attachment.id)+'/image',{cookie:alice,method:'POST'});
    assert.equal(preparedImage.status,200,await preparedImage.clone().text());
    const accessImage=await f.request('/api/documents/welcome/attachment-access',{cookie:alice,method:'POST',json:{attachment_ids:[attachment.id],representation:'image'}});
    const inlineImage=await fetch((await accessImage.json()).attachments[attachment.id].access.url);
    assert.equal(inlineImage.status,200,await inlineImage.clone().text());
    assert.equal(inlineImage.headers.get('content-type'),'image/png');
    assert.equal(inlineImage.headers.get('content-disposition'),'inline');
    console.log(`MinIO attachment evidence: ${f.dir}`);
  });
}

test('validated images decode to immutable inline PNG with trusted size, authorization and renewal metadata', { timeout: 30000 }, async t => {
  const f = await fixture(t);
  const alice = await f.login(), bob = await f.login('bob'), charlie = await f.login('charlie');
  const attachment = await f.reserve(alice); await upload(f, alice, attachment);
  const path = metadataPath(attachment.id) + '/image';
  assert.equal((await f.request(path, { cookie: charlie, method: 'POST' })).status, 404);
  let response = await f.request(path, { cookie: alice, method: 'POST' });
  assert.equal(response.status, 200, await response.clone().text());
  assert.deepEqual(await response.json(), { attachment_id: attachment.id, width: 1, height: 1 });
  assert.equal((await f.request(path, { cookie: alice, method: 'POST' })).status, 200);
  assert.equal((await f.request(path, { cookie: charlie, method: 'POST' })).status, 200);
  const document=await(await f.request('/api/documents/welcome',{cookie:charlie})).json();
  assert.deepEqual(document.image_dimensions[attachment.id],{width:1,height:1});
  response = await f.request(path, { cookie: charlie });
  assert.equal(response.status, 200);
  assert.equal(response.headers.get('content-type'), 'image/png');
  assert.equal(response.headers.get('content-disposition'), 'inline');
  assert.equal(response.headers.get('x-content-type-options'), 'nosniff');
  assert.equal(response.headers.get('cache-control'), 'private, no-cache');
  assert.equal(response.headers.get('vary'), 'Cookie');
  const bytes = Buffer.from(await response.arrayBuffer());
  assert.deepEqual(bytes.subarray(0,8), sample.subarray(0,8));
  const etag = response.headers.get('etag');
  assert.equal(etag, '"' + hash(bytes) + '"');
  const headers = { 'If-None-Match': '"stale", W/' + etag };
  const unchanged = await f.request(path, { cookie: charlie, headers });
  assert.equal(unchanged.status, 304);
  assert.equal(unchanged.headers.get('etag'), etag);
  assert.equal(unchanged.headers.get('cache-control'), 'private, no-cache');
  assert.equal((await unchanged.arrayBuffer()).byteLength, 0);
  assert.equal((await f.request(path, { cookie: charlie, headers: { 'If-None-Match': '"stale"' } })).status, 200);
  assert.equal((await f.request(path, { cookie: bob, headers })).status, 404);
  assert.equal((await f.request(path, { headers })).status, 401);
  assert.equal((await f.request(path, { cookie: bob })).status, 404);
  const access = await f.request('/api/documents/welcome/attachment-access', { cookie: alice, method: 'POST', json: {attachment_ids:[attachment.id],representation:'image'} });
  const item = (await access.json()).attachments[attachment.id];
  assert.equal(item.access.url, path);
  assert.equal(item.image.width, 1); assert.equal(item.image.height, 1);
  assert.equal(sql(f, 'SELECT COUNT(*) FROM attachment_objects')[0][0], 2);
  await download(f, alice, attachment.id);
  const corruptBytes = Buffer.from('\x89PNG\r\n\x1a\ninvalid payload', 'binary');
  const corrupt = await f.reserve(alice, corruptBytes); await upload(f, alice, corrupt, corruptBytes);
  assert.equal((await f.request(metadataPath(corrupt.id) + '/image', { cookie: alice, method:'POST' })).status, 422);
  assert.equal((await f.request(metadataPath(corrupt.id) + '/image', { cookie: alice })).status, 409);
  assert.equal(sql(f, 'SELECT COUNT(*) FROM attachment_images')[0][0], 1);
  await f.stop(); await f.start();
  assert.equal((await f.request(path, { cookie: alice })).status, 200);
  console.log(`Validated image evidence: ${f.dir}`);
});


test('image decoder handles JPEG and lossy/lossless WebP, strips metadata and rejects oversize pixels', {timeout:45000}, async t => {
  const f=await fixture(t);const alice=await f.login();
  const input=join(f.dir,'source.png');await writeFile(input,testPng());
  const jpeg=join(f.dir,'source.jpg');
  const encoded=spawnSync(f.env.OURDOCS_FFMPEG,['-nostdin','-v','error','-i',input,'-frames:v','1','-c:v','mjpeg','-y',jpeg],{encoding:'utf8',timeout:15000,env:{...process.env,LD_LIBRARY_PATH:f.env.OURDOCS_IMAGE_LIBRARY_PATH||process.env.LD_LIBRARY_PATH||''}});
  assert.equal(encoded.status,0,encoded.stderr);
  const fixtures=[{bytes:await readFile(input),name:'source.png',type:'image/png',width:600,height:240},{bytes:await readFile(jpeg),name:'photo.jpg',type:'image/jpeg',width:600,height:240},
    ...webpFixtures.map((bytes,index)=>({bytes,name:'pixel-'+index+'.webp',type:'image/webp',width:1,height:1}))];
  for(const fixture of fixtures){
    const attachment=await f.reserve(alice,fixture.bytes,{filename:fixture.name,content_type:fixture.type});await upload(f,alice,attachment,fixture.bytes);
    const path=metadataPath(attachment.id)+'/image';const prepared=await f.request(path,{cookie:alice,method:'POST'});
    assert.equal(prepared.status,200,await prepared.clone().text());
    assert.deepEqual(await prepared.json(),{attachment_id:attachment.id,width:fixture.width,height:fixture.height});
    const result=Buffer.from(await(await f.request(path,{cookie:alice})).arrayBuffer());
    assert.ok(!result.includes(Buffer.from('Fixture metadata')));
  }
  for(const [bytes,type]of [[(await readFile(input)).subarray(0,(await readFile(input)).length-12),'image/png'],[(await readFile(jpeg)).subarray(0,(await readFile(jpeg)).length-2),'image/jpeg'],[webpFixtures[0].subarray(0,webpFixtures[0].length-2),'image/webp']]){
    const incomplete=await f.reserve(alice,bytes,{content_type:type});await upload(f,alice,incomplete,bytes);
    assert.equal((await f.request(metadataPath(incomplete.id)+'/image',{cookie:alice,method:'POST'})).status,422);
  }
  const small=testPng(1,1);
  const tooLarge=Buffer.concat([small.subarray(0,8),imageHeader(20000,20000),small.subarray(33)]);
  const attachment=await f.reserve(alice,tooLarge);await upload(f,alice,attachment,tooLarge);
  assert.equal((await f.request(metadataPath(attachment.id)+'/image',{cookie:alice,method:'POST'})).status,422);
  assert.equal(sql(f,'SELECT COUNT(*) FROM attachment_images')[0][0],4);
});

test('Office previews are private, bounded, type checked, and keep the original downloadable', async t => {
  const f = await fixture(t);
  const alice = await f.login();
  const reader = await f.login('charlie');
  const { wordFixture, excelFixture, powerpointFixture } = await import('./office-attachment-fixtures.mjs');
  for (const [filename, bytes] of [
    ['brief.docx', wordFixture()],
    ['flow.docx', wordFixture({ flow: true })],
    ['budget.xlsx', excelFixture()],
    ['talk.pptx', powerpointFixture()],
  ]) {
    const file = await f.reserve(alice, bytes, { filename, content_type: 'application/octet-stream' });
    const preview = metadataPath(file.id) + '/office-preview';
    assert.equal((await f.request(preview, { cookie: reader })).status, 409);
    await upload(f, alice, file, bytes);
    assert.equal((await f.request(preview)).status, 401);
    assert.equal((await f.request(`/api/documents/another/attachments/${file.id}/office-preview`, { cookie: reader })).status, 404);
    const response = await f.request(preview, { cookie: reader });
    assert.equal(response.status, 200, await response.clone().text());
    assert.equal(response.headers.get('cache-control'), 'no-store');
    assert.equal(response.headers.get('content-type'), 'application/octet-stream');
    assert.deepEqual(Buffer.from(await response.arrayBuffer()), bytes);
    const download = await f.request(contentPath(file.id), { cookie: reader });
    assert.deepEqual(Buffer.from(await download.arrayBuffer()), bytes);
  }
  const disguised = await f.reserve(alice, sample, { filename: 'image.bin', content_type: 'application/octet-stream' });
  assert.equal((await f.request(contentPath(disguised.id), { cookie: alice, method: 'PUT', body: sample })).status, 422);
  const invalid = await f.reserve(alice, excelFixture(), { filename: 'mismatched.docx', content_type: 'application/octet-stream' });
  await upload(f, alice, invalid, excelFixture());
  assert.equal((await f.request(metadataPath(invalid.id) + '/office-preview', { cookie: reader })).status, 422);
});


if (process.env.OURDOCS_LEGACY_OFFICE_FIXTURES) {
  test('legacy Word, Excel, and PowerPoint preview through the isolated converter', async t => {
    const f = await fixture(t);
    const alice = await f.login();
    const directory = process.env.OURDOCS_LEGACY_OFFICE_FIXTURES;
    for (const ext of ['doc', 'xls', 'ppt']) {
      const filename = `legacy.${ext}`;
      const bytes = await readFile(join(directory, filename));
      const attachment = await f.reserve(alice, bytes, { filename, content_type: 'application/octet-stream' });
      await upload(f, alice, attachment, bytes);
      const response = await f.request(metadataPath(attachment.id) + '/office-preview', { cookie: alice });
      assert.equal(response.status, 200, await response.clone().text());
      assert.equal(response.headers.get('content-type'), 'application/octet-stream');
      assert.equal(Buffer.from(await response.arrayBuffer()).subarray(0, 4).toString('hex'), '504b0304');
      const original = await f.request(contentPath(attachment.id), { cookie: alice });
      assert.deepEqual(Buffer.from(await original.arrayBuffer()), bytes);
    }
  });
}
