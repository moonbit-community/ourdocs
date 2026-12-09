import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { mkdir, mkdtemp, rm } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { createInterface } from 'node:readline';
import { setTimeout as delay } from 'node:timers/promises';
import test from 'node:test';

const root = resolve(import.meta.dirname, '..');
const serverExecutable = join(root, '_build/native/release/build/ourdocs/backend/server/server.exe');
const seedExecutable = join(root, '_build/native/release/build/ourdocs/backend/seed/seed.exe');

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
  const revokeReadToken = await fetch(origin + `/api/account/mcp-tokens/${readTokenRecord.info.id}`, {
    method: 'DELETE',
    headers: { Cookie: cookie, 'X-Ourdocs-Request': '1' },
  });
  assert.equal(revokeReadToken.status, 200);
});
