// Debug-only driver for a native Wry window. The test fixture acknowledges
// receiving the preset by changing the like state of its synthetic track.
(async () => {
  const find = selector => document.querySelector(selector);
  const until = async test => {
    while (!test()) await new Promise(resolve => setTimeout(resolve, 75));
  };
  const presets = find('#presets');
  if (presets) {
    await until(() => presets.options.length > 1);
    presets.value = 'Больше баса';
    presets.dispatchEvent(new Event('change'));
    return;
  }
  await until(() => find('.now .title').textContent === 'Track Title'
    && find('#duration').textContent === '3:35' && find('#play').title === 'Пауза');
  find('#play').click();
  await until(() => find('#play').title === 'Воспроизвести');
  find('#eq').click();
  await until(() => find('#eq').getAttribute('aria-pressed') === 'true'
    && find('.now [data-transport=like]').getAttribute('aria-pressed') === 'true');
  window.ipc.postMessage(JSON.stringify({type: 'window', action: 'quit'}));
})();
