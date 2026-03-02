const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];

// The demonstration: four states, played once, then the visitor drives it.
const demo = $('#demo'), steps = $$('[data-go]', demo), said = $('#said'), clock = $('#clock');
let timers = [], ticking;
const go = n => {
  demo.dataset.step = n;
  steps.forEach((b, i) => i === n ? b.setAttribute('aria-current', 'step') : b.removeAttribute('aria-current'));
  said.textContent = steps[n].querySelector('span').textContent;
  clearInterval(ticking);
  if (n === 2) { let s = 0; clock.textContent = '0:00'; ticking = setInterval(() => { s++; clock.textContent = Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0'); }, 1000); }
};
const halt = () => { timers.forEach(clearTimeout); timers = []; };
steps.forEach((b, i) => b.addEventListener('click', () => { halt(); go(i); }));
$('.w-planner').addEventListener('click', () => { halt(); go(demo.dataset.step === '2' ? 3 : 2); });
const preset = new URLSearchParams(location.search).get('step');
if (preset) go(+preset);
else if (still) go(2); // the finished frame says the most without motion
else {
  go(0);
  const seen = new IntersectionObserver(([e]) => {
    if (!e.isIntersecting) return;
    seen.disconnect();
    [[1, 1700], [2, 3300], [3, 6900]].forEach(([n, t]) => timers.push(setTimeout(go, t, n)));
  }, { threshold: .35 });
  seen.observe($('.screen'));
}

// The recording: loaded when asked for, with chapters.
const film = $('#film'), box = film.parentElement, chapters = $$('[data-t]');
const start = async t => {
  if (t != null) {
    if (film.readyState < 1) { film.load(); await new Promise(r => film.addEventListener('loadedmetadata', r, { once: true })); }
    film.currentTime = t;
  }
  film.controls = true; box.classList.add('playing');
  film.play().catch(() => {});
};
const mark = i => chapters.forEach((b, j) => i === j ? b.setAttribute('aria-current', 'true') : b.removeAttribute('aria-current'));
$('#play').addEventListener('click', () => start());
chapters.forEach((b, i) => b.addEventListener('click', () => { mark(i); start(+b.dataset.t); }));
film.addEventListener('timeupdate', () => mark(Math.max(0, chapters.findLastIndex(b => film.currentTime >= +b.dataset.t - .05))));

// Scenes, with the settings the app ships.
const scenes = [
  [['Window', 'Centred'], ['Desktop', 'Covered, mist'], ['Notes', 'Off'], ['Timer', 'Counts up']],
  [['Window', 'Fills the screen'], ['Desktop', 'Covered, mist'], ['Notes', 'On'], ['Timer', '20 minutes']],
  [['Window', 'Fills the screen'], ['Desktop', 'Covered, paper'], ['Notes', 'On'], ['Timer', '50 minutes']],
  [['Window', 'Largest 16:9 frame'], ['Desktop', 'Covered, ink'], ['Notes', 'Off'], ['Timer', 'Counts up']],
];
const tabs = $$('[role=tab]'), panel = $('#panel'), facts = $('#facts');
const pick = (i, focus) => {
  tabs.forEach((t, j) => { t.setAttribute('aria-selected', i === j); t.tabIndex = i === j ? 0 : -1; });
  panel.dataset.scene = i; panel.setAttribute('aria-labelledby', 't' + i);
  facts.innerHTML = scenes[i].map(([a, b]) => `<div><dt>${a}</dt><dd>${b}</dd></div>`).join('');
  if (focus) tabs[i].focus();
};
tabs.forEach((t, i) => {
  t.addEventListener('click', () => pick(i));
  t.addEventListener('keydown', e => {
    const d = { ArrowDown: 1, ArrowRight: 1, ArrowUp: -1, ArrowLeft: -1 }[e.key];
    if (d) { e.preventDefault(); pick((i + d + tabs.length) % tabs.length, true); }
  });
});
pick(0);
