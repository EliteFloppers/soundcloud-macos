// Installed in the local UI and the top-level player document only.
(() => {
  const mac = /Mac/.test(navigator.platform);
  document.addEventListener('keydown', event => {
    if (event.defaultPrevented || event.isComposing || event.shiftKey && event.code !== 'Equal') return;
    if (!(mac ? event.metaKey : event.ctrlKey)) return;
    if (event.target.closest?.('input,textarea,select,[contenteditable="true"]') && event.code !== 'KeyF') return;
    const code = event.code;
    if (event.altKey ? !/^Arrow(Left|Right)$/.test(code)
        : !/^(Key[PFLOJRU]|Digit[0-8]|BracketLeft|BracketRight|Equal|Minus|NumpadAdd|NumpadSubtract|Numpad0|Comma)$/.test(code)) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    window.ipc.postMessage(JSON.stringify({ type: 'shortcut', key: { code, alt: event.altKey } }));
  }, true);
})();
