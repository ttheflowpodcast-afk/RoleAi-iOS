'use strict';
const language = document.getElementById('lang');
language?.addEventListener('change', () => {
  const destination = language.value;
  if (/^\/(?:[a-z]{2}\/)?$/.test(destination)) location.assign(destination + location.hash);
});
const deck = document.querySelector('.deck');
const controls = [...document.querySelectorAll('.segment button')];
const samples = [1, 6, 2, 9, 4, 8, 5, 2, 7];
for (const control of controls) {
  control.addEventListener('click', () => {
    const mode = control.dataset.mode;
    const seed = mode === 'live' ? 1 : 0;
    for (const b of controls) b.setAttribute('aria-pressed', String(b === control));
    if (!deck) return;
    deck.dataset.mode = mode;
    for (const chart of deck.querySelectorAll('[data-wave]')) {
      const track = Number(chart.dataset.wave);
      [...chart.children].forEach((bar, i) => {
        const x = i / 81;
        const shape = Math.sin(x * Math.PI) ** .58;
        const envelope = .45 + .55 * Math.abs(Math.sin(x * (10 + track * 3) + seed * .95));
        const h = 4 + shape * envelope * (samples[(i * 5 + 11 + seed * 17 + track * 23) % 9] / 9) * 91;
        bar.setAttribute('y', (50 - h / 2).toFixed(1));
        bar.setAttribute('height', h.toFixed(1));
      });
    }
  });
}
