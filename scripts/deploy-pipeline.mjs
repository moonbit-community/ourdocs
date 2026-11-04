import { createHash, createHmac } from 'node:crypto';
import { pathToFileURL } from 'node:url';

const region = 'us-west-2';
const instance = 'i-0deb710f732cea73c';
const document = 'Ourdocs-Deploy';
const endpoint = `https://ssm.${region}.amazonaws.com/`;
const hash = value => createHash('sha256').update(value).digest('hex');
const hmac = (key, value) => createHmac('sha256', key).update(value).digest();

// AWS Signature V4 for SSM's JSON protocol. The endpoint and scope are fixed;
// repository content cannot redirect credentials to another service or host.
export function signedRequest(action, data, credentials, now = new Date()) {
  const body = JSON.stringify(data);
  const timestamp = now.toISOString().replace(/[:-]|\.\d{3}/g, '');
  const day = timestamp.slice(0, 8);
  const headers = {
    'content-type': 'application/x-amz-json-1.1',
    host: new URL(endpoint).host,
    'x-amz-date': timestamp,
    'x-amz-target': `AmazonSSM.${action}`,
  };
  if (credentials.sessionToken) headers['x-amz-security-token'] = credentials.sessionToken;
  const names = Object.keys(headers).sort();
  const canonical = ['POST', '/', '', names.map(name => `${name}:${headers[name].trim()}\n`).join(''), names.join(';'), hash(body)].join('\n');
  const scope = `${day}/${region}/ssm/aws4_request`;
  const key = hmac(hmac(hmac(hmac('AWS4' + credentials.secretAccessKey, day), region), 'ssm'), 'aws4_request');
  const signature = createHmac('sha256', key).update(['AWS4-HMAC-SHA256', timestamp, scope, hash(canonical)].join('\n')).digest('hex');
  headers.authorization = `AWS4-HMAC-SHA256 Credential=${credentials.accessKeyId}/${scope}, SignedHeaders=${names.join(';')}, Signature=${signature}`;
  return { body, headers };
}

export class SsmError extends Error {
  constructor(code) { super(`SSM request failed: ${code}`); this.code = code; }
}

export function ssmClient(credentials, transport = fetch) {
  return async (action, data) => {
    const { body, headers } = signedRequest(action, data, credentials);
    const response = await transport(endpoint, { method: 'POST', headers, body, redirect: 'error', signal: AbortSignal.timeout(30000) });
    const result = await response.json();
    if (!response.ok) {
      // AWS errors may contain request data. Return only a bounded error code.
      const code = String(result.__type || `HTTP${response.status}`).split('#').at(-1).replace(/[^A-Za-z0-9_]/g, '').slice(0, 100);
      throw new SsmError(code);
    }
    return result;
  };
}

export async function deploy({ revision, event, repository, request, log = console.log, sleep = ms => new Promise(resolve => setTimeout(resolve, ms)), now = Date.now }) {
  if (!/^[0-9a-f]{40}$/.test(revision || '')) throw new Error('Expected a full pipeline commit SHA');
  if (repository !== 'compiler/ourdocs' || !['push', 'workflow_dispatch'].includes(event)) throw new Error('Deployment requires a main push or manual pipeline for compiler/ourdocs');
  // SendCommand has no idempotency token. Do not blindly retry an ambiguous
  // submission; a failed pipeline retains its command ID for operator recovery.
  const sent = await request('SendCommand', {
    DocumentName: document, DocumentVersion: '1', InstanceIds: [instance],
    Parameters: { revision: [revision] }, TimeoutSeconds: 120,
    Comment: `Ourdocs MoonHub deployment ${revision}`,
  });
  const command = sent.Command?.CommandId;
  if (!/^[0-9a-f-]{36}$/.test(command || '')) throw new Error('SSM did not return a valid command ID');
  log(`Deploying ${revision} on moonhub-web. SSM command: ${command}`);
  const deadline = now() + 48 * 60 * 1000;
  let lastStatus, polls = 0;
  while (now() < deadline) {
    let invocation;
    try {
      invocation = await request('GetCommandInvocation', { CommandId: command, InstanceId: instance });
    } catch (error) {
      if (error instanceof SsmError && (['ThrottlingException', 'InternalServerError'].includes(error.code) || (error.code === 'InvocationDoesNotExist' && polls < 12))) {
        polls++; await sleep(5000); continue;
      }
      throw error;
    }
    polls++;
    if (invocation.Status !== lastStatus || polls % 12 === 0) {
      log(`SSM ${command}: ${invocation.Status}; waiting for build and health verification`);
      lastStatus = invocation.Status;
    }
    if (['Pending', 'InProgress', 'Delayed', 'Cancelling'].includes(invocation.Status)) {
      await sleep(5000); continue;
    }
    if (invocation.StandardOutputContent) log(invocation.StandardOutputContent);
    if (invocation.StandardErrorContent) log(invocation.StandardErrorContent);
    if (invocation.Status !== 'Success' || invocation.ResponseCode !== 0) throw new Error(`Deployment command ${command} ended with ${invocation.Status}`);
    const output = invocation.StandardOutputContent || '';
    if (output.includes(`OURDOCS_DEPLOY_SUPERSEDED:${revision}`)) {
      log(`Skipped ${revision}: main advanced; its newer pipeline owns deployment.`);
      return 'superseded';
    }
    if (!output.includes(`OURDOCS_DEPLOY_OK:${revision}`)) throw new Error('Missing exact-revision deployment health confirmation');
    log(`Deployment verified: ${revision}. Site: https://ourdocs-dev.mooncakes.io`);
    return 'deployed';
  }
  throw new Error(`Timed out waiting for ${command}; inspect this existing SSM command before retrying`);
}

async function main() {
  let credentials;
  try { credentials = JSON.parse(process.env.OURDOCS_AWS_CREDENTIALS || ''); } catch { throw new Error('Missing or invalid OURDOCS_DEPLOY_AWS repository secret'); }
  if (typeof credentials.accessKeyId !== 'string' || typeof credentials.secretAccessKey !== 'string' || !credentials.accessKeyId || !credentials.secretAccessKey) throw new Error('Incomplete deployment credentials');
  await deploy({ revision: process.env.OURDOCS_REVISION, event: process.env.OURDOCS_EVENT, repository: process.env.OURDOCS_REPOSITORY, request: ssmClient(credentials) });
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch(error => { console.error(error instanceof Error ? error.message : 'Deployment failed'); process.exitCode = 1; });
}
