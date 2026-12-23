// Resolve the saved preference before styles load. Storage can be unavailable in private contexts.
(() => {
  const system = matchMedia('(prefers-color-scheme: dark)');
  const key = 'fleet.theme';
  let choice = 'system';
  try { choice = localStorage.getItem(key) || choice; } catch {}
  if (!['white', 'dark', 'system'].includes(choice)) choice = 'system';
  function apply() {
    document.documentElement.classList.toggle('dark', choice === 'dark' || (choice === 'system' && system.matches));
  }
  apply();
  system.addEventListener('change', apply);
  document.addEventListener('DOMContentLoaded', () => {
    const select = document.getElementById('theme');
    select.value = choice;
    select.addEventListener('change', () => {
      choice = select.value;
      apply();
      try { localStorage.setItem(key, choice); } catch {}
    });
  });
})();
