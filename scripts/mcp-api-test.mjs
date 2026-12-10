import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { createInterface } from 'node:readline';
import { setTimeout as delay } from 'node:timers/promises';
import test from 'node:test';

const root = resolve(import.meta.dirname, '..');
const serverExecutable = join(root, '_build/native/release/build/ourdocs/backend/server/server.exe');
const seedExecutable = join(root, '_build/native/release/build/ourdocs/backend/seed/seed.exe');
const cliExecutable = join(root, '_build/native/release/build/ourdocs/backend/cli/cli.exe');

async function freePort() {
  const server = createServer();
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const port = server.address().port;
  await new Promise(resolve => server.close(resolve));
  return port;
}

function rpcRequest(method, params, id = 1) {
  return {
    jsonrpc: '2.0',
    id,
    method,
    params: {
      ...params,
      _meta: {
        'io.modelcontextprotocol/protocolVersion': '2026-07-28',
        'io.modelcontextprotocol/clientCapabilities': {},
      },
    },
  };
}

function payload(response) {
  if (response.result?.structuredContent) return response.result.structuredContent;
  const text = response.result?.content?.find(item => item.type === 'text')?.text;
  assert.ok(text, 'tool result must contain text or structured content');
  return JSON.parse(text);
}

const postgresDsn = process.env.OURDOCS_TEST_PG_DSN;

async function verifyRestAndCli({ origin, cookie, token, readToken, documentId, createArgs, appendArgs, directory }) {
  const api = origin + '/api/v1';
  const noAuth = await fetch(api + '/spaces', { headers: { Cookie: cookie } });
  assert.equal(noAuth.status, 401, 'web sessions do not authenticate the public API');
  assert.match(noAuth.headers.get('www-authenticate'), /^Bearer\b/);
  assert.equal(noAuth.headers.get('cache-control'), 'no-store');

  const openapi = await (await fetch(api + '/openapi.json')).json();
  assert.equal(openapi.info.version, '1.0.0');
  assert.equal(openapi.components.securitySchemes.OurdocsBearer.scheme, 'bearer');
  const operations = Object.values(openapi.paths).flatMap(path => Object.values(path));
  assert.deepEqual(operations.map(operation => operation.operationId).sort(), [
    'appendDocument', 'createDocument', 'listSpaces', 'readDocument', 'searchDocuments',
  ]);
  assert.ok(operations.every(operation => JSON.stringify(operation.security) === '[{"OurdocsBearer":[]}]'));
  const append = openapi.paths['/api/v1/documents/{document_id}/append'].post;
  assert.ok(append.requestBody.content['application/json'].schema.required.includes('expected_revision'));
  assert.ok(append.responses['409']);
  const docs = await fetch(api + '/docs');
  assert.equal(docs.status, 200);
  assert.match(docs.headers.get('content-type'), /text\/html/);
  const html = await docs.text();
  assert.match(html, /Ourdocs REST API v1/);
  assert.match(html, /POST \/api\/v1\/documents\/\{document_id\}\/append/);

  const request = async (path, status, { body, bearer = token } = {}) => {
    const headers = { Authorization: 'Bearer ' + bearer };
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    const res = await fetch(api + path, {
      method: body === undefined ? 'GET' : 'POST',
      headers,
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await res.text();
    assert.equal(res.status, status, path + ': ' + text);
    return JSON.parse(text);
  };
  const spaces = await request('/spaces', 200, { bearer: readToken });
  assert.deepEqual(spaces.spaces.map(choice => choice.space.id), ['product']);
  const outside = await fetch(origin + '/api/spaces', {
    method: 'POST',
    headers: { Cookie: cookie, 'X-Ourdocs-Request': '1', 'Content-Type': 'application/json' },
    body: JSON.stringify({
      request_id: '2'.repeat(32), name: 'Other token scope', description: 'Scope fixture',
    }),
  });
  assert.equal(outside.status, 201);
  const outsideSpace = (await outside.json()).id;
  assert.ok(outsideSpace);
  assert.equal(
    (await request('/spaces/' + outsideSpace + '/documents?query=scope', 403)).error.code,
    'space_scope',
  );

  const { space_id, ...createInput } = createArgs;
  const searchPath = '/spaces/' + space_id + '/documents';
  const docPath = '/documents/' + documentId;
  const crossTransport = await request(searchPath, 200, { body: createInput });
  assert.equal(crossTransport.document.id, documentId);
  assert.equal(crossTransport.created, false);
  assert.equal((await request(searchPath, 409, {
    body: { ...createInput, title: 'Different input' },
  })).error.code, 'idempotency_conflict');
  assert.equal((await request(searchPath, 403, { body: createInput, bearer: readToken })).error.code, 'read_only');
  assert.equal((await request(searchPath + '?query=violet&limit=0', 400)).error.code, 'invalid_request');
  const results = await request(searchPath + '?query=violet%20marker', 200);
  assert.ok(results.results.some(hit => hit.document_id === documentId));

  const { document_id, ...appendInput } = appendArgs;
  const applied = await request(docPath + '/append', 200, { body: appendInput });
  assert.equal(applied.body_revision, 2, 'REST retries the existing MCP write');
  const differentInput = await request(docPath + '/append', 409, {
    body: { ...appendInput, markdown: 'A different append.' },
  });
  assert.equal(differentInput.error.code, 'idempotency_conflict');
  const conflict = await request(docPath + '/append', 409, {
    body: { ...appendInput, request_id: '3'.repeat(32) },
  });
  assert.equal(conflict.error.code, 'revision_conflict');
  assert.equal(conflict.error.body_revision, 2);
  assert.equal((await request('/documents/nonexistent', 404)).error.code, 'not_found');

  const mediaError = await fetch(api + searchPath, {
    method: 'POST', headers: { Authorization: 'Bearer ' + token }, body: '{}',
  });
  assert.equal(mediaError.status, 415);

  const oversized = await fetch(api + searchPath, {
    method: 'POST', headers: { Authorization: 'Bearer ' + token, 'Content-Type': 'application/json' },
    body: JSON.stringify({ ...createInput, markdown: 'x'.repeat(4 * 1024 * 1024) }),
  });
  assert.equal(oversized.status, 413);

  async function cli(args, { input = '', bearer = token, status = 0 } = {}) {
    const child = spawn(cliExecutable, args, {
      cwd: directory,
      env: { ...process.env, OURDOCS_URL: origin, OURDOCS_TOKEN: bearer },
      stdio: ['pipe', 'pipe', 'pipe'],
    });
    let stdout = '';
    let stderr = '';
    child.stdout.setEncoding('utf8').on('data', data => { stdout += data; });
    child.stderr.setEncoding('utf8').on('data', data => { stderr += data; });
    child.stdin.end(input);
    const [code] = await once(child, 'close');
    assert.equal(code, status, stderr);
    return { stdout, stderr };
  }

  const sample = 'A REST CLI fixture with 中文 + # &.';
  const cliArgs = ['create', 'product', '--title', 'CLI fixture', '--request-id', '4'.repeat(32)];
  const cliCreated = JSON.parse((await cli(cliArgs, { input: sample })).stdout);
  assert.equal(cliCreated.created, true);
  const cliID = cliCreated.document.id;
  assert.equal(JSON.parse((await cli(cliArgs, { input: sample })).stdout).document.id, cliID);
  const cliSearch = JSON.parse((await cli(['search', 'product', '中文 + # &'])).stdout);
  assert.ok(cliSearch.results.some(hit => hit.document_id === cliID));
  const cliRead = await cli(['read', cliID, '--markdown'], { bearer: readToken });
  assert.match(cliRead.stdout, /中文/);
  const file = join(directory, 'append.md');
  await writeFile(file, 'Added by the CLI.');
  const cliAppend = ['append', cliID, '--revision', '1', '--request-id', '5'.repeat(32), '--file', file];
  const cliDenied = await cli(cliAppend, { bearer: readToken, status: 1 });
  assert.equal(cliDenied.stdout, '');
  assert.equal(JSON.parse(cliDenied.stderr).error.code, 'read_only');
  assert.equal(JSON.parse((await cli(cliAppend)).stdout).body_revision, 2);
  const readBack = await request('/documents/' + cliID, 200);
  assert.match(readBack.markdown, /Added by the CLI/);
  assert.deepEqual(
    JSON.parse((await cli(['spaces', '--url', origin + '/'], { bearer: readToken })).stdout).spaces
      .map(choice => choice.space.id),
    ['product'],
  );
}


test(`Ourdocs MCP enforces transport and token scopes with ${postgresDsn ? 'PostgreSQL' : 'SQLite'}`, async t => {
  await mkdir(join(root, '.preview'), { recursive: true });
  const directory = await mkdtemp(join(root, '.preview/mcp-api-'));
  const port = await freePort();
  const origin = `http://127.0.0.1:${port}`;
  const env = {
    ...process.env,
    OURDOCS_DB: join(directory, 'data.sqlite'),
    OURDOCS_ASSETS: join(directory, 'assets'),
    OURDOCS_PORT: String(port),
    OURDOCS_ORIGIN: origin,
    OURDOCS_PREVIEW: '1',
    OURDOCS_MAIL_TRANSPORT: 'disabled',
  };
  delete env.OURDOCS_ATTACHMENTS_CONFIG;
  delete env.OURDOCS_PG_DSN;
  if (postgresDsn) env.OURDOCS_PG_DSN = postgresDsn;
  const migrated = spawnSync(serverExecutable, ['migrate-database'], { cwd: root, env, encoding: 'utf8' });
  assert.equal(migrated.status, 0, migrated.stderr);
  const seeded = spawnSync(seedExecutable, [], { cwd: root, env, encoding: 'utf8' });
  assert.equal(seeded.status, 0, seeded.stderr);
  const child = spawn(serverExecutable, [], { cwd: root, env, stdio: ['ignore', 'pipe', 'pipe'] });
  let logs = '';
  child.stdout.on('data', chunk => { logs += chunk; });
  child.stderr.on('data', chunk => { logs += chunk; });
  t.after(async () => {
    if (child.exitCode === null && child.signalCode === null) {
      const exited = once(child, 'exit');
      child.kill('SIGTERM');
      const timeout = setTimeout(() => child.kill('SIGKILL'), 3000);
      try { await exited; } finally { clearTimeout(timeout); }
    }
    await rm(directory, { recursive: true, force: true });
  });

  for (let attempt = 0; attempt < 100; attempt++) {
    if (child.exitCode !== null) throw new Error(`Server exited early. ${logs}`);
    try {
      if ((await fetch(origin + '/api/health')).ok) break;
    } catch {}
    await delay(30);
  }
  assert.equal((await fetch(origin + '/api/health')).status, 200, logs);

  const login = await fetch(origin + '/api/login', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'X-Ourdocs-Request': '1' },
    body: JSON.stringify({ username: 'alice', password: 'Ourdocs123!' }),
  });
  assert.equal(login.status, 200, await login.clone().text());
  const cookie = login.headers.get('set-cookie').split(';')[0];
  const createdToken = await fetch(origin + '/api/account/mcp-tokens', {
    method: 'POST',
    headers: { Cookie: cookie, 'Content-Type': 'application/json', 'X-Ourdocs-Request': '1' },
    body: JSON.stringify({ label: 'MCP test', write: true, space_ids: ['product'] }),
  });
  assert.equal(createdToken.status, 201, await createdToken.clone().text());
  const malformedToken = await fetch(origin + '/api/account/mcp-tokens', {
    method: 'POST',
    headers: { Cookie: cookie, 'Content-Type': 'application/json', 'X-Ourdocs-Request': '1' },
    body: JSON.stringify({ label: 'Invalid token', space_ids: 'product' }),
  });
  assert.equal(malformedToken.status, 400);
  const tokenRecord = await createdToken.json();
  const token = tokenRecord.token;
  const tokenId = tokenRecord.info.id;
  assert.deepEqual(tokenRecord.info.space_ids, ['product']);
  const auth = `Bearer ${token}`;

  const post = (message, named, headers = {}, bearer = token) => fetch(origin + '/mcp', {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${bearer}`,
      'Content-Type': 'application/json',
      Accept: 'application/json, text/event-stream',
      Origin: origin,
      Host: new URL(origin).host,
      'MCP-Protocol-Version': '2026-07-28',
      'Mcp-Method': message.method,
      ...(named ? { 'Mcp-Name': named } : {}),
      ...headers,
    },
    body: JSON.stringify(message),
  });

  const noToken = await fetch(origin + '/mcp', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Accept: 'application/json, text/event-stream',
      Origin: origin,
      Host: new URL(origin).host,
      'MCP-Protocol-Version': '2026-07-28',
      'Mcp-Method': 'tools/list',
    },
    body: JSON.stringify(rpcRequest('tools/list', {})),
  });
  assert.equal(noToken.status, 401);

  const badOrigin = await fetch(origin + '/mcp', {
    method: 'POST',
    headers: {
      Authorization: auth,
      'Content-Type': 'application/json',
      Accept: 'application/json, text/event-stream',
      Origin: 'https://attacker.example',
      Host: new URL(origin).host,
      'MCP-Protocol-Version': '2026-07-28',
      'Mcp-Method': 'tools/list',
    },
    body: JSON.stringify(rpcRequest('tools/list', {})),
  });
  assert.equal(badOrigin.status, 403);

  const mismatchedHeader = await post(
    rpcRequest('tools/list', {}),
    undefined,
    { 'Mcp-Method': 'tools/call' },
  );
  assert.equal(mismatchedHeader.status, 400);
  assert.equal((await mismatchedHeader.json()).error.code, -32020);

  const unsupported = rpcRequest('tools/list', {});
  unsupported.params._meta['io.modelcontextprotocol/protocolVersion'] = '2099-01-01';
  const unsupportedResponse = await post(unsupported, undefined, {
    'MCP-Protocol-Version': '2099-01-01',
  });
  assert.equal(unsupportedResponse.status, 400);
  const unsupportedError = (await unsupportedResponse.json()).error;
  assert.equal(unsupportedError.code, -32022);
  assert.deepEqual(unsupportedError.data, {
    supported: ['2026-07-28'], requested: '2099-01-01',
  });

  for (const method of ['GET', 'DELETE']) {
    const response = await fetch(origin + '/mcp', { method });
    assert.equal(response.status, 405);
    assert.equal(response.headers.get('allow'), 'POST');
  }

  const toolList = await post(rpcRequest('tools/list', {}));
  assert.equal(toolList.status, 200, await toolList.clone().text());
  const listed = await toolList.json();
  const discovery = await post(rpcRequest('server/discover', {}));
  assert.equal(discovery.status, 200, await discovery.clone().text());
  const discoveryResult = (await discovery.json()).result;
  assert.deepEqual(discoveryResult.supportedVersions, ['2026-07-28']);
  assert.deepEqual(discoveryResult.capabilities, { tools: {}, resources: {} });
  const toolNames = listed.result.tools.map(tool => tool.name);
  for (const name of ['list_spaces', 'search_documents', 'read_document', 'create_document', 'append_document']) {
    assert.ok(toolNames.includes(name), `missing MCP tool ${name}`);
  }

  const call = async (name, args, id = 2) => {
    const response = await post(rpcRequest('tools/call', { name, arguments: args }, id), name);
    assert.equal(response.status, 200, await response.clone().text());
    return response.json();
  };
  const spacesReply = await call('list_spaces', {});
  const spacesText = spacesReply.result.content[0].text;
  assert.ok(spacesText.includes('product'));

  const requestId = 'd'.repeat(32);
  const createArgs = {
    space_id: 'product',
    title: 'MCP release notes',
    markdown: '# MCP release\n\nA searchable violet marker.',
    request_id: requestId,
  };
  const createdReply = await call('create_document', createArgs, 3);
  const created = payload(createdReply);
  assert.equal(created.created, true);
  const documentId = created.document.id;
  const retriedReply = await call('create_document', createArgs, 4);
  const retried = payload(retriedReply);
  assert.equal(retried.created, false);
  assert.equal(retried.document.id, documentId);

  const readReply = await call('read_document', { document_id: documentId }, 5);
  const read = payload(readReply);
  assert.match(read.markdown, /violet marker/);
  assert.equal(read.body_revision, 1);

  const uri = `ourdocs://documents/${documentId}`;
  const encodedName = `=?base64?${Buffer.from(uri).toString('base64')}?=`;
  const resource = await post(rpcRequest('resources/read', { uri }, 51), encodedName);
  assert.equal(resource.status, 200, await resource.clone().text());
  assert.match((await resource.json()).result.contents[0].text, /violet marker/);

  const searchReply = await call('search_documents', {
    space_id: 'product', query: 'violet marker', limit: 10,
  }, 6);
  const search = payload(searchReply);
  assert.equal(search.results.find(result => result.document_id === documentId).matched_in, 'body');
  assert.ok(search.results.find(result => result.document_id === documentId).block_id);
  const outsideSpace = await call('search_documents', {
    space_id: 'engineering', query: 'architecture', limit: 10,
  }, 60);
  assert.equal(outsideSpace.result.isError, true);

  const appendArgs = {
    document_id: documentId,
    markdown: '## Follow-up\n\nThe append is revision checked.',
    expected_revision: 1,
    request_id: 'e'.repeat(32),
  };
  const appendReply = await call('append_document', appendArgs, 7);
  assert.equal(payload(appendReply).body_revision, 2);
  const appendRetry = await call('append_document', appendArgs, 8);
  assert.equal(payload(appendRetry).body_revision, 2);
  const staleReply = await call('append_document', {
    ...appendArgs,
    markdown: 'This stale append must not land.',
    request_id: 'f'.repeat(32),
  }, 9);
  assert.equal(staleReply.result.isError, true);
  assert.equal(staleReply.result.structuredContent.error, 'revision_conflict');
  assert.equal(staleReply.result.structuredContent.body_revision, 2);

  const readTokenResponse = await fetch(origin + '/api/account/mcp-tokens', {
    method: 'POST',
    headers: { Cookie: cookie, 'Content-Type': 'application/json', 'X-Ourdocs-Request': '1' },
    body: JSON.stringify({ label: 'MCP read-only', write: false }),
  });
  assert.equal(readTokenResponse.status, 201, await readTokenResponse.clone().text());
  const readTokenRecord = await readTokenResponse.json();
  const readToken = readTokenRecord.token;
  assert.deepEqual(readTokenRecord.info.space_ids, ['product']);
  const deniedWriteResponse = await post(rpcRequest('tools/call', {
    name: 'create_document',
    arguments: { ...createArgs, request_id: '1'.repeat(32), title: 'Must not create' },
  }, 70), 'create_document', {}, readToken);
  assert.equal(deniedWriteResponse.status, 200);
  assert.equal((await deniedWriteResponse.json()).result.isError, true);

  await t.test('REST, OpenAPI and native CLI share the MCP permission and write model', async () => {
    await verifyRestAndCli({ origin, cookie, token, readToken, documentId, createArgs, appendArgs, directory });
  });

  const stdio = spawn(serverExecutable, ['mcp-stdio'], {
    cwd: root,
    env: { ...env, OURDOCS_MCP_TOKEN: readToken },
    stdio: ['pipe', 'pipe', 'pipe'],
  });
  const lines = createInterface({ input: stdio.stdout });
  let stdioStderr = '';
  stdio.stderr.on('data', chunk => { stdioStderr += chunk; });
  const nextLine = () => new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`stdio MCP timed out. ${stdioStderr}`)), 3000);
    lines.once('line', line => { clearTimeout(timer); resolve(line); });
    stdio.once('error', error => { clearTimeout(timer); reject(error); });
  });
  try {
    const stdioDiscover = nextLine();
    stdio.stdin.write(JSON.stringify(rpcRequest('server/discover', {})) + '\n');
    const discovered = JSON.parse(await stdioDiscover);
    assert.equal(discovered.result.resultType, 'complete');
    assert.equal(discovered.result.supportedVersions[0], '2026-07-28');
    const stdioSpaces = nextLine();
    stdio.stdin.write(JSON.stringify(rpcRequest('tools/call', {
      name: 'list_spaces', arguments: {},
    }, 71)) + '\n');
    const listedSpaces = JSON.parse(await stdioSpaces);
    assert.equal(listedSpaces.result.structuredContent.spaces.length, 1);
    assert.equal(listedSpaces.result.structuredContent.spaces[0].space.id, 'product');
  } finally {
    lines.close();
    if (stdio.exitCode === null && stdio.signalCode === null) {
      const exited = once(stdio, 'exit');
      stdio.stdin.end();
      const timeout = await Promise.race([exited.then(() => false), delay(3000).then(() => true)]);
      if (timeout && stdio.exitCode === null && stdio.signalCode === null) {
        stdio.kill('SIGTERM');
        const killTimer = setTimeout(() => stdio.kill('SIGKILL'), 3000);
        try { await exited; } finally { clearTimeout(killTimer); }
      }
    }
  }

  const revoke = await fetch(origin + `/api/account/mcp-tokens/${tokenId}`, {
    method: 'DELETE',
    headers: { Cookie: cookie, 'X-Ourdocs-Request': '1' },
  });
  assert.equal(revoke.status, 200);
  const revoked = await post(rpcRequest('tools/list', {}));
  assert.equal(revoked.status, 401);
  const revokedRest = await fetch(origin + '/api/v1/spaces', { headers: { Authorization: auth } });
  assert.equal(revokedRest.status, 401);
  const revokeReadToken = await fetch(origin + `/api/account/mcp-tokens/${readTokenRecord.info.id}`, {
    method: 'DELETE',
    headers: { Cookie: cookie, 'X-Ourdocs-Request': '1' },
  });
  assert.equal(revokeReadToken.status, 200);
});
