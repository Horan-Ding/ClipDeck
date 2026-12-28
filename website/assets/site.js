'use strict';
const isEnglish = (document.documentElement.lang || '').toLowerCase().startsWith('en');
for (const group of document.querySelectorAll('[data-demo-tabs]')) {
  const tabs = [...group.querySelectorAll('[role="tab"]')];
  const panel = group.querySelector('[role="tabpanel"]');
  const activate = tab => {
    for (const candidate of tabs) {
      candidate.setAttribute('aria-selected', String(candidate === tab));
      candidate.tabIndex = candidate === tab ? 0 : -1;
    }
    for (const card of group.querySelectorAll('[data-demo-kind]')) {
      card.hidden = tab.dataset.filter !== 'all' && card.dataset.demoKind !== tab.dataset.filter;
    }
    panel.setAttribute('aria-labelledby', tab.id);
    const count = group.querySelectorAll('[data-demo-kind]:not([hidden])').length;
    group.querySelector('[data-demo-count]').textContent = isEnglish
      ? `${count} sample ${count === 1 ? 'item' : 'items'}`
      : `${count} 条演示内容`;
  };
  for (const tab of tabs) {
    tab.addEventListener('click', () => activate(tab));
    tab.addEventListener('keydown', event => {
      let next;
      const index = tabs.indexOf(tab);
      if (event.key === 'ArrowRight') next = tabs[(index + 1) % tabs.length];
      if (event.key === 'ArrowLeft') next = tabs[(index - 1 + tabs.length) % tabs.length];
      if (event.key === 'Home') next = tabs[0];
      if (event.key === 'End') next = tabs[tabs.length - 1];
      if (!next) return;
      event.preventDefault(); next.focus(); activate(next);
    });
  }
}
for (const button of document.querySelectorAll('[data-copy-email]')) {
  button.addEventListener('click', async () => {
    const email = button.dataset.copyEmail;
    const status = document.querySelector('[data-copy-status]');
    try {
      if (!navigator.clipboard) throw new Error('clipboard unavailable');
      await navigator.clipboard.writeText(email);
      status.textContent = isEnglish ? 'Email copied' : '邮箱已复制';
    } catch {
      status.textContent = isEnglish ? `Copy email: ${email}` : `请复制邮箱：${email}`;
    }
  });
}
