import assert from 'node:assert/strict';
import {createServer} from 'node:net';
import {spawn,spawnSync} from 'node:child_process';
import {mkdtemp} from 'node:fs/promises';
import {join,resolve} from 'node:path';
import {DatabaseSync} from 'node:sqlite';
import {stopChildServer} from './browser-test-cleanup.mjs';
const root=resolve(import.meta.dirname,'..'),directory=await mkdtemp(join(root,'.preview/account-smtp-')),messages=[],sockets=new Set();
const smtp=createServer(socket=>{
 sockets.add(socket);socket.on('close',()=>sockets.delete(socket));socket.setEncoding('utf8');socket.write('220 localhost ESMTP\r\n');let buffer='',data=false,body=[];
 socket.on('data',chunk=>{buffer+=chunk;for(;;){const at=buffer.indexOf('\r\n');if(at<0)break;const line=buffer.slice(0,at);buffer=buffer.slice(at+2);if(data){if(line==='.'){messages.push(body.join('\n'));body=[];data=false;socket.write('250 queued\r\n');}else body.push(line);continue;}const command=line.split(' ')[0].toUpperCase();if(command==='EHLO'||command==='HELO')socket.write('250-localhost\r\n250 8BITMIME\r\n');else if(command==='MAIL'||command==='RCPT'||command==='RSET'||command==='NOOP')socket.write('250 OK\r\n');else if(command==='DATA'){data=true;socket.write('354 End with a dot\r\n');}else if(command==='QUIT'){socket.end('221 Bye\r\n');}else socket.write('500 Unsupported\r\n');}});
});
await new Promise(done=>smtp.listen(0,'127.0.0.1',done));
const port=Number(process.env.OURDOCS_SMTP_TEST_PORT||4547),base='http://127.0.0.1:'+port,env={...process.env,OURDOCS_DB:join(directory,'data.sqlite'),OURDOCS_ASSETS:join(root,'.preview/public'),OURDOCS_PORT:String(port),OURDOCS_ORIGIN:base,OURDOCS_MAIL_TRANSPORT:'smtp',OURDOCS_SMTP_HOST:'127.0.0.1',OURDOCS_SMTP_PORT:String(smtp.address().port),OURDOCS_SMTP_SECURITY:'plain',OURDOCS_MAIL_FROM:'ourdocs@example.com'};
assert.equal(spawnSync(join(root,'_build/native/release/build/ourdocs/backend/seed/seed.exe'),[],{env,encoding:'utf8'}).status,0);
const fixture=new DatabaseSync(env.OURDOCS_DB);
try {
 fixture.exec(`
  INSERT INTO account_profiles(user_id,email,verified_at) VALUES('charlie','digest@example.test',unixepoch());
  INSERT INTO mention_email_preferences(user_id,enabled_at) VALUES('charlie',unixepoch()-8000);
  INSERT INTO account_profiles(user_id,email,verified_at) VALUES('bob','no-access@example.test',unixepoch());
  INSERT INTO mention_email_preferences(user_id,enabled_at) VALUES('bob',unixepoch()-8000);
  INSERT INTO document_mentions(document_id,mention_id,recipient_id,actor_id,deliver_at,todo_preview) VALUES
    ('welcome','digest-1','charlie','alice',unixepoch()-4000,''),
    ('welcome','digest-2','charlie','alice',unixepoch()-3800,'Review the release notes'),
    ('welcome','inaccessible','bob','alice',unixepoch()-4000,'No access to this task');
 `);
} finally { fixture.close(); }
let process_,log='';
async function api(path,data){return fetch(base+path,{method:'POST',headers:{'Content-Type':'application/json','X-Ourdocs-Request':'1'},body:JSON.stringify(data)});}
async function mail(pattern){for(let i=0;i<100;i++){const body=messages.find(body=>pattern.test(body));if(body)return body;await new Promise(done=>setTimeout(done,100));}throw Error('Expected SMTP message was not delivered.');}
try{
 process_=spawn(join(root,'_build/native/release/build/ourdocs/backend/server/server.exe'),[],{env,stdio:['ignore','pipe','pipe']});for(const stream of [process_.stdout,process_.stderr])stream.on('data',chunk=>log+=chunk);
 for(let i=0;i<100;i++){if(process_.exitCode!==null)throw Error(log);try{if((await fetch(base+'/api/health')).ok)break;}catch{}await new Promise(done=>setTimeout(done,100));}
 const digest=await mail(/Subject: Unread mentions in Ourdocs/);
 assert.match(digest,/digest@example\.test/);
 assert.match(digest,/Alice Lin mentioned you in .*Welcome to our shared space/);
 assert.match(digest,/To-do: Review the release notes/);
 assert.ok(digest.includes(base+'/documents/welcome#mention-digest-1'));
 assert.ok(digest.includes(base+'/documents/welcome#mention-digest-2'));
 assert.equal(messages.filter(body=>body.includes('Subject: Unread mentions in Ourdocs')).length,1);
 const started=await api('/api/register',{username:'smtp-person',display_name:'SMTP Person',email:'person@example.com',password:'SmtpPassword123!'});assert.equal(started.status,202);assert.deepEqual(await started.json(),{sent:true});
 const registration=await mail(/Subject: Verify your Ourdocs account/);assert.match(registration,/person@example.com/);const code=registration.match(/code is: ([a-f0-9]{32})/)[1];
 const verified=await api('/api/register/verify',{email:'person@example.com',code});assert.equal(verified.status,200);assert.ok((await verified.json()).main_space_id.startsWith('personal-'));
 assert.equal((await api('/api/password/forgot',{email:'person@example.com'})).status,202);const recovery=await mail(/Subject: Reset your Ourdocs password/);const reset=recovery.match(/code is: ([a-f0-9]{32})/)[1];
 assert.equal((await api('/api/password/reset',{email:'person@example.com',code:reset,password:'NewSmtpPassword123!'})).status,200);
 await mail(/Subject: Your Ourdocs password was changed/);assert.equal((await api('/api/login',{username:'person@example.com',password:'NewSmtpPassword123!'})).status,200);
 assert.equal(messages.some(body=>body.includes('no-access@example.test')),false);
 console.log('SMTP delivery passed: missed mention digest, verification, recovery, password-change notice, and email sign-in.');
}finally{if(process_)await stopChildServer(process_);for(const socket of sockets)socket.destroy();await new Promise(done=>smtp.close(done));}
