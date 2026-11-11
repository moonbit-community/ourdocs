// Bound test teardown so a successful suite cannot stall its CI step.
export async function closeBrowser(browser, timeoutMs = 10000) {
  let timer;
  try {
    await Promise.race([
      browser.close(),
      new Promise((_, reject) => { timer = setTimeout(() => reject(new Error('Browser cleanup timed out')), timeoutMs); }),
    ]);
  } finally { clearTimeout(timer); }
}

export async function closeHttpServer(server) {
  if (!server.listening) return;
  await new Promise((resolve, reject) => {
    server.close(error => error ? reject(error) : resolve());
    // Service workers can leave outstanding requests after browser shutdown.
    server.closeAllConnections();
  });
}

export async function stopChildServer(child, graceMs = 5000) {
  if (child.exitCode !== null || child.signalCode !== null) return;
  let terminateTimer, deadline;
  await new Promise((resolve, reject) => {
    const finish = error => {
      clearTimeout(terminateTimer); clearTimeout(deadline);
      child.off('exit', onExit); child.off('error', onError);
      error ? reject(error) : resolve();
    };
    const onExit = () => finish();
    const onError = error => finish(error);
    child.once('exit', onExit); child.once('error', onError);
    child.kill('SIGTERM');
    terminateTimer = setTimeout(() => child.kill('SIGKILL'), graceMs);
    deadline = setTimeout(() => finish(new Error('Test server cleanup timed out')), graceMs * 2);
  });
}
