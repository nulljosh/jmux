// The hero demo: four pretend workspaces that behave like jmux. Nothing runs, nothing is sent anywhere.
(() => {
  const app = document.querySelector('.app');
  if (!app) return;
  const side = app.querySelector('.side'), log = app.querySelector('.log'), intro = log.querySelector('.intro-pane'),
        form = app.querySelector('.cmd'), input = form.querySelector('input'), bell = app.querySelector('.bell');
  const FACE = { working: ['#3B82F6', '<path d="M54 95h40M126 95h40" stroke="#6FB4FF"/>'],
                 blocked: ['#FFB52E', '<path d="M76 74v40M144 74v40" stroke="#FFC12E"/>'],
                 done:    ['#2FC85A', '<path d="M56 100q18-24 36 0M128 100q18-24 36 0" stroke="#3DF08A"/>'] };
  const face = s => `<svg viewBox="0 0 220 190" width="30" height="26" aria-hidden="true"><rect width="220" height="190" rx="44" fill="${FACE[s][0]}"/><rect x="24" y="34" width="172" height="116" rx="34" fill="#12141C"/><g fill="none" stroke-width="18" stroke-linecap="round">${FACE[s][1]}</g></svg>`;
  const L = (text, cls) => [text, cls];
  const spaces = [
    { name: 'auth refactor', state: 'working', status: 'Fixing expired tokens', lines: [L('acme-api ❯ claude', 'd')],
      next: [L('● Read src/auth/session.ts'), L('● Edit src/auth/refresh.ts   +18 −6', 'c'), L('● Bash npm test -- auth'), L('  ✓ 46 passed', 'g'), L('✻ Running the full suite…', 'y')] },
    { name: 'docs', state: 'blocked', status: 'Needs you: publish?', lines: [L('docs ❯ claude', 'd'), L('● Edit guide.md   +40 −2', 'c'), L('Claude needs your permission to run ./scripts/publish.sh', 'y')], next: [] },
    { name: 'web', state: 'working', status: 'npm run dev', lines: [L('acme-web ❯ npm run dev', 'd'), L('➜ Local: http://localhost:3000/', 'g')],
      next: [L('GET /            200  12ms', 'd'), L('GET /invoices    200  31ms', 'd'), L('hmr update src/Cart.tsx', 'c'), L('GET /checkout    200  18ms', 'd')] },
    { name: 'storybook', state: 'done', status: 'Build finished in 42s', lines: [L('acme-web ❯ npm run build-storybook', 'd'), L('✓ built in 42s', 'g')], next: [] }
  ];
  let at = 0;
  function tabs() {
    side.innerHTML = spaces.map((s, i) => `<button type="button" role="tab" class="tab ${s.state}" aria-selected="${i === at}" data-i="${i}">${face(s.state)}<span>${s.name}</span><small>${s.status.replace(/</g, '&lt;')}</small></button>`).join('');
    const n = spaces.filter(s => s.state === 'blocked').length;
    bell.textContent = n ? `${n} need${n > 1 ? '' : 's'} you` : 'All clear'; bell.classList.toggle('hot', n > 0);
  }
  const line = ([text, cls]) => { const p = document.createElement('p'); p.textContent = text; if (cls) p.className = cls; return p; };
  function show() {
    const s = spaces[at];
    log.replaceChildren(...(at === 0 ? [intro] : []), ...s.lines.map(line));
    if (s.state === 'blocked') {
      const ask = document.createElement('div'); ask.className = 'ask';
      ask.innerHTML = '<button type="button" data-answer="yes">Allow</button><button type="button" data-answer="no">Deny</button>';
      log.append(ask);
    }
    log.scrollTop = at === 0 ? 0 : log.scrollHeight;
  }
  function add(i, l) {
    spaces[i].lines.push(l);
    if (i !== at) return;
    const bottom = log.scrollHeight - log.scrollTop - log.clientHeight < 60;   // don't yank a reader back down
    log.append(line(l));
    if (bottom) log.scrollTop = log.scrollHeight;
  }
  function select(i) { at = i; tabs(); show(); }
  function set(i, state, status) { Object.assign(spaces[i], { state, status }); tabs(); if (i === at) show(); }
  function answer(yes) {
    const i = at;
    if (spaces[i].state !== 'blocked') return;
    add(i, L(yes ? '● Bash ./scripts/publish.sh' : '✗ Denied. Claude will leave it unpublished.', yes ? undefined : 'd'));
    set(i, 'working', yes ? 'Publishing' : 'Wrapping up');
    setTimeout(() => { add(i, L(yes ? '✓ Published' : '✓ Done, nothing published', 'g')); set(i, 'done', 'Done'); }, 1800);
  }
  const run = {
    help: () => 'try: ls · jmux status · new <name> · jump · get jmux · clear',
    ls: () => spaces.map((s, i) => `${i + 1}  ${s.name.padEnd(16)}${s.state}`).join('\n'),
    'jmux status': () => spaces.map(s => `${s.state === 'done' ? '✓' : s.state === 'blocked' ? '!' : '●'} ${s.name}: ${s.status}`).join('\n'),
    'get jmux': () => 'brew tap nulljosh/jmux https://github.com/nulljosh/jmux\nbrew install --cask jmux'
  };
  form.addEventListener('submit', e => {
    e.preventDefault();
    const c = input.value.trim(); input.value = '';
    if (!c) return;
    if (c === 'clear') { spaces[at].lines = []; return show(); }
    if (c === 'jump') { const i = spaces.findIndex(s => s.state === 'blocked'); if (i >= 0) return select(i); }
    add(at, L('❯ ' + c, 'b'));
    const made = c.match(/^new (.{1,16})/);
    if (made && spaces.length < 6) { spaces.push({ name: made[1], state: 'working', status: 'Starting', lines: [L(`${made[1]} ❯ claude`, 'd')], next: [L('✻ Reading the code…', 'y')] }); return select(spaces.length - 1); }
    add(at, L(run[c] ? run[c]() : c === 'jump' ? 'nothing needs you' : `This is a demo. Type help.`, run[c] ? undefined : 'd'));
    log.scrollTop = log.scrollHeight;
  });
  side.addEventListener('click', e => { const b = e.target.closest('[data-i]'); if (b) select(+b.dataset.i); });
  log.addEventListener('click', e => { const b = e.target.closest('[data-answer]'); if (b) answer(b.dataset.answer === 'yes'); });
  bell.addEventListener('click', () => { const i = spaces.findIndex(s => s.state === 'blocked'); if (i >= 0) select(i); });
  // Agents keep working while the demo is on screen; with motion off their lines are all there from the start.
  let seen = true;
  new IntersectionObserver(([e]) => { seen = e.isIntersecting; }).observe(app);
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) spaces.forEach(s => s.lines.push(...s.next.splice(0)));
  else setInterval(() => {
    if (!seen || document.hidden) return;
    spaces.forEach((s, i) => { if (s.state === 'working' && s.next.length) add(i, s.next.shift()); });
  }, 1400);
  tabs(); show();
})();
