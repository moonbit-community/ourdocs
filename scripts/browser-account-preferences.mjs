import assert from 'node:assert/strict';

// Simulate a preference saved in another tab without leaving the editor.
export async function changeAccountLanguage(page, language) {
  const response = await page.request.put(new URL('/api/account/preferences', page.url()).href, {
    headers: { 'X-Ourdocs-Request': '1' },
    data: { field: 'language', value: language },
  });
  assert.ok(response.ok(), await response.text());
  const preferences = await response.json();
  await page.evaluate(({ language, timezone, appearance }) => {
    const owner = localStorage.getItem('ourdocs.active-preferences');
    if (!owner) throw new Error('Account preferences have not loaded.');
    const key = 'ourdocs.preferences:' + owner;
    const newValue = JSON.stringify({ owner, language, timezone, appearance });
    localStorage.setItem(key, newValue);
    window.dispatchEvent(new StorageEvent('storage', { key, newValue, storageArea: localStorage }));
  }, preferences);
  await page.waitForFunction(tag => document.documentElement.lang === tag, language === 'zh' ? 'zh-CN' : 'en');
}
