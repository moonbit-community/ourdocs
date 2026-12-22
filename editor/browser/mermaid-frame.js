// This frame has an opaque origin. Give Mermaid a DOM for measuring labels
// while keeping document content and the editor's page in separate contexts.
const stage = document.createElement('div');
document.body.append(stage);

window.addEventListener('message', event => {
  if (event.source !== parent || event.data?.kind !== 'mermaid-connect' || !event.ports[0]) return;
  const port = event.ports[0];
  port.onmessage = event => renderDiagram(event.data, port);
  port.postMessage({ kind: 'mermaid-ready' });
}, { once: true });

async function renderDiagram(data, port) {
  const { request, source, dark } = data;
  let response;
  try {
    window.mermaid.initialize({
      startOnLoad: false,
      securityLevel: 'strict',
      htmlLabels: false,
      dompurifyConfig: {},
      suppressErrorRendering: true,
      maxTextSize: 16000,
      maxEdges: 200,
      theme: dark ? 'dark' : 'default',
      secure: ['secure', 'securityLevel', 'startOnLoad', 'maxTextSize', 'maxEdges',
        'suppressErrorRendering', 'htmlLabels', 'dompurifyConfig', 'themeCSS'],
    });
    const { svg } = await window.mermaid.render('ourdocs-diagram', source, stage);
    if (svg.length > 1024 * 1024) throw new Error('Diagram is too large');
    const image = new DOMParser().parseFromString(svg, 'image/svg+xml').documentElement;
    const [, , width, height] = (image.getAttribute('viewBox') || '').trim().split(/\s+/).map(Number);
    response = {
      svg, width, height,
      title: image.querySelector('title')?.textContent,
      description: image.querySelector('desc')?.textContent,
    };
  } catch {
    response = { error: window.mermaid ? 'invalid' : 'unavailable' };
  } finally {
    stage.replaceChildren();
  }
  port.postMessage({ kind: 'mermaid-result', request, ...response });
}
