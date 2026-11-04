import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { deploy, signedRequest, ssmClient, SsmError } from './deploy-pipeline.mjs';
const revision = 'a'.repeat(40), command = '12345678-1234-1234-1234-123456789abc';
const credentials = { accessKeyId: 'AKIDEXAMPLE', secretAccessKey: 'test-only-secret' };
const base = { revision, event: 'push', repository: 'compiler/ourdocs', log: () => {}, sleep: async () => {} };
const success = { Status: 'Success', ResponseCode: 0, StandardOutputContent: `OURDOCS_DEPLOY_OK:${revision}` };

test('signing binds payload, service, region, timestamp and session token', () => {
  const now = new Date('2026-11-04T00:00:00Z');
  const a = signedRequest('SendCommand', { x: 1 }, credentials, now);
  assert.equal(a.headers['x-amz-date'], '20261104T000000Z');
  assert.match(a.headers.authorization, /20261104\/us-west-2\/ssm\/aws4_request/);
  assert.equal(a.headers.host, 'ssm.us-west-2.amazonaws.com');
  assert.notEqual(a.headers.authorization, signedRequest('SendCommand', { x: 2 }, credentials, now).headers.authorization);
  assert.notEqual(a.headers.authorization, signedRequest('GetCommandInvocation', { x: 1 }, credentials, now).headers.authorization);
  const token = signedRequest('SendCommand', { x: 1 }, { ...credentials, sessionToken: 'test-token' }, now);
  assert.equal(token.headers['x-amz-security-token'], 'test-token');
  assert.match(token.headers.authorization, /SignedHeaders=.*x-amz-security-token/);
});
test('client rejects redirect following and redacts AWS error message details', async () => {
  const client = ssmClient(credentials, async (url, options) => {
    assert.equal(url, 'https://ssm.us-west-2.amazonaws.com/');
    assert.equal(options.redirect, 'error');
    return { ok: false, status: 403, json: async () => ({ __type: 'aws#AccessDeniedException', Message: 'sensitive body' }) };
  });
  await assert.rejects(client('SendCommand', {}), { message: 'SSM request failed: AccessDeniedException' });
});
test('pipeline submits a pinned document version and requires exact health confirmation', async () => {
  const calls = [];
  const result = await deploy({ ...base, request: async (action, input) => {
    calls.push([action, input]);
    return action === 'SendCommand' ? { Command: { CommandId: command } } : success;
  } });
  assert.equal(result, 'deployed');
  assert.deepEqual(calls[0][1].Parameters, { revision: [revision] });
  assert.equal(calls[0][1].DocumentName, 'Ourdocs-Deploy');
  assert.equal(calls[0][1].DocumentVersion, '1');
  assert.deepEqual(calls[0][1].InstanceIds, ['i-0deb710f732cea73c']);
});
test('eventual invocation consistency and progress never resubmit a command', async () => {
  let sends = 0, polls = 0;
  const result = await deploy({ ...base, request: async action => {
    if (action === 'SendCommand') { sends++; return { Command: { CommandId: command } }; }
    polls++;
    if (polls === 1) throw new SsmError('InvocationDoesNotExist');
    return polls === 2 ? { Status: 'InProgress' } : success;
  } });
  assert.equal(result, 'deployed'); assert.equal(sends, 1); assert.equal(polls, 3);
});
test('failed, unconfirmed and wrong-revision commands fail the pipeline', async () => {
  for (const result of [{ Status: 'Failed', ResponseCode: 1 }, { Status: 'Success', ResponseCode: 0 }, { ...success, StandardOutputContent: 'OURDOCS_DEPLOY_OK:' + 'b'.repeat(40) }]) {
    await assert.rejects(deploy({ ...base, request: async action => action === 'SendCommand' ? { Command: { CommandId: command } } : result }));
  }
});
test('superseded commits are reported explicitly instead of claiming deployment', async () => {
  assert.equal(await deploy({ ...base, request: async action => action === 'SendCommand' ? { Command: { CommandId: command } } : { ...success, StandardOutputContent: `OURDOCS_DEPLOY_SUPERSEDED:${revision}` } }), 'superseded');
});
test('untrusted revisions and event/repository contexts are rejected before AWS calls', async () => {
  const request = async () => assert.fail('No AWS call is allowed');
  for (const change of [{ revision: '$(id)' }, { repository: 'other/repo' }, { event: 'pull_request' }]) {
    await assert.rejects(deploy({ ...base, ...change, request }));
  }
});
test('timeouts retain the original command and ambiguous submissions are not retried', async () => {
  let time = 0, sends = 0;
  await assert.rejects(deploy({ ...base, now: () => time, sleep: async () => { time += 49 * 60 * 1000; }, request: async action => {
    if (action === 'SendCommand') { sends++; return { Command: { CommandId: command } }; }
    return { Status: 'InProgress' };
  } }), /inspect this existing SSM command/);
  assert.equal(sends, 1);
  sends = 0;
  await assert.rejects(deploy({ ...base, request: async () => { sends++; throw new Error('network failure'); } }), /network failure/);
  assert.equal(sends, 1);
});
test('workflow and IAM restrict deployment to main and the fixed command/host', () => {
  const workflow = readFileSync(new URL('../.github/workflows/deploy.yml', import.meta.url), 'utf8');
  assert.match(workflow, /branches: \[main\]/);
  assert.match(workflow, /OURDOCS_REVISION: \$\{\{ github.sha \}\}/);
  assert.match(workflow, /OURDOCS_AWS_CREDENTIALS: \$\{\{ secrets.OURDOCS_DEPLOY_AWS \}\}/);
  const doc = JSON.parse(readFileSync(new URL('../deploy/ssm-document.json', import.meta.url)));
  assert.equal(doc.parameters.revision.allowedPattern, '^[0-9a-f]{40}$');
  assert.equal(doc.parameters.revision.interpolationType, 'ENV_VAR');
  assert.deepEqual(doc.mainSteps[0].inputs.runCommand, ['/usr/local/sbin/ourdocs-pipeline-deploy "$SSM_revision"']);
  const policy = JSON.parse(readFileSync(new URL('../deploy/pipeline-iam-policy.json', import.meta.url)));
  const send = policy.Statement.find(s => s.Action === 'ssm:SendCommand');
  assert.equal(send.Resource.length, 2);
  assert(send.Resource.every(r => !r.includes('*') && !r.includes('AWS-RunShellScript')));
});
