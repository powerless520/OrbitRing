const $ = (selector) => document.querySelector(selector);
const nav = $('#nav');
function toggleMenu(open) {
  $('#menu').setAttribute('aria-expanded', String(open));
  nav.classList.toggle('open', open);
}
$('#menu').onclick = () => toggleMenu(!nav.classList.contains('open'));
document.addEventListener('click', (e) => {
  if (!e.target.closest('#menu')) toggleMenu(false);
});
document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape' && nav.classList.contains('open')) {
    toggleMenu(false);
    $('#menu').focus();
  }
});
const links = [...nav.querySelectorAll('a')];
const sections = links.map((link) => $(link.hash));
function currentSection() {
  const active = sections.findLastIndex((section) => section.getBoundingClientRect().top <= 135);
  links.forEach((link, i) => {
    if (i === active && $('#download').getBoundingClientRect().top > 135)
      link.setAttribute('aria-current', 'location');
    else link.removeAttribute('aria-current');
  });
}
addEventListener('scroll', currentSection, { passive: true });
currentSection();

const demo = $('dialog');
$('#play').onclick = (event) => {
  if (!demo.showModal) return;
  event.preventDefault();
  $('#movie').src = $('#play').href;
  demo.showModal();
};
$('#close-demo').onclick = () => demo.close();
demo.onclick = (e) => {
  const box = demo.getBoundingClientRect();
  if (e.clientX < box.left || e.clientX > box.right || e.clientY < box.top || e.clientY > box.bottom)
    demo.close();
};
demo.onclose = () => $('#movie').removeAttribute('src');

const screenImage = $('#screen');
const mac = screenImage.src;
const platforms = [...document.querySelectorAll('[data-platform]')];
platforms.forEach(
  (button) =>
    (button.onclick = () => {
      const windows = button.dataset.platform === 'win';
      screenImage.src = windows ? screenImage.dataset.win : mac;
      screenImage.alt = (windows ? 'Windows' : 'macOS') + ' 轮盘编辑器界面';
      platforms.forEach((b) => b.setAttribute('aria-pressed', String(b === button)));
    }),
);

// The demo mirrors the eight default directions. It never dispatches desktop actions.
const tools = [
  ['终端', '打开终端，开始输入命令', 'M4 3h16q2 0 2 2v14q0 2-2 2H4q-2 0-2-2V5q0-2 2-2ZM6 8l4 4-4 4m7 0h5'],
  [
    '选区截图',
    '拖动框选，复制到剪贴板',
    'M2 7V4q0-2 2-2h3m10 0h3q2 0 2 2v3m0 10v3q0 2-2 2h-3M7 22H4q-2 0-2-2v-3M5 10q0-1.5 1.5-1.5H8L9.5 6h5L16 8.5h1.5Q19 8.5 19 10v6q0 1.5-1.5 1.5h-11Q5 17.5 5 16Zm9.5 3a2.5 2.5 0 1 1-5 0 2.5 2.5 0 0 1 5 0',
  ],
  ['浏览器', '打开常用浏览器', 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM16.5 7.5l-3 6-6 3 3-6Z'],
  [
    '屏幕取色',
    '点选颜色，复制 HEX 色值',
    'M14 5l2.5-2.5a3.5 3.5 0 0 1 5 5L19 10m-7-6 8 8m-2-2L7 21H3v-4L14 6M3 21l-1 1',
  ],
  ['超级搜索', '查找应用、文件和常用动作', 'M18 10.5a7.5 7.5 0 1 1-15 0 7.5 7.5 0 1 1 15 0ZM16 16l6 6'],
  ['文件', '打开主目录，浏览文件', 'M2 6a2 2 0 0 1 2-2h5l2 2h9q2 0 2 2v10q0 2-2 2H4q-2 0-2-2ZM2 9h20'],
  [
    '剪贴板',
    '查看已开启的剪贴板历史',
    'M8 5H6a2 2 0 0 0-2 2v13q0 2 2 2h12q2 0 2-2V7q0-2-2-2h-2M9 3h6q1 0 1 1v2H8V4q0-1 1-1Zm-1 8h8m-8 4h8m-8 4h4',
  ],
  [
    '窗口管理',
    '分屏、居中或移动当前窗口',
    'M4 3h16q2 0 2 2v14q0 2-2 2H4q-2 0-2-2V5q0-2 2-2ZM2 9h20M6 6h.1M9 6h.1',
  ],
];

const polar = (r, degrees) => [
  Math.sin((degrees * Math.PI) / 180) * r,
  -Math.cos((degrees * Math.PI) / 180) * r,
];
const ticks = Array.from(
  { length: 144 },
  (_, i) => `<path transform="rotate(${i * 2.5})" d="M0 -244v${i % 6 ? 4 : 9}"/>`,
).join('');
// Round the corners of each sector while keeping the radial gaps even.
const wedge =
  'M-74.9 -209.0 A222 222 0 0 1 74.9 -209 Q84.4 -205.6 80.6 -196.4 L31.5 -78 Q28.1 -69.7 19.1 -72.5 A75 75 0 0 0 -19.1 -72.5 Q-28.1 -69.7 -31.5 -78 L-80.6 -196.4 Q-84.4 -205.6 -74.9 -209Z';
const pieces = tools
  .map(([name, , icon], i) => {
    const [x, y] = polar(146, i * 45);
    const [dx, dy] = polar(9, i * 45);
    return `<g class="sector" tabindex="0" role="button" aria-label="${name}" style="--dx:${dx}px;--dy:${dy}px">
    <path class="piece" transform="rotate(${i * 45})" d="${wedge}"/>
    <g class="legend" transform="translate(${x} ${y})">
      <path transform="translate(-16 -30) scale(1.333)" d="${icon}"/>
      <text y="29">${name}</text>
    </g>
  </g>`;
  })
  .join('');
const isWindows = navigator.platform.startsWith('Win');
$('#dial').innerHTML = `
  <svg viewBox="-262 -262 524 524" aria-label="默认轮盘">
    <defs>
      <linearGradient id="lit" x1="0" y1="1" x2="1" y2="0">
        <stop stop-color="#5839fb"/><stop offset=".52" stop-color="#7552ff"/><stop offset="1" stop-color="#a389ff"/>
      </linearGradient>
      <radialGradient id="surface" gradientUnits="userSpaceOnUse" r="224" cx="0" cy="0">
        <stop offset=".3" stop-color="#1d1e33"/><stop offset="1" stop-color="#393951"/>
      </radialGradient>
      <linearGradient id="hub" x2=".25" y2="1">
        <stop stop-color="#41415d"/><stop offset="1" stop-color="#1d1c31"/>
      </linearGradient>
    </defs>
    <g id="ticks">${ticks}</g>
    <path id="arc" d="M-51 -242 A247.3 247.3 0 0 1 51 -242"/>
    <g id="pieces">${pieces}</g>
    <g id="hub-face" aria-hidden="true">
      <circle r="69" fill="url(#hub)"/><circle r="64.5" fill="none" stroke="#ffffff38"/>
      <path d="M21 61Q50 51 61 21" stroke="#9577ff" stroke-width="3" fill="none"/>
      ${isWindows ? '<text y="4" class="alt">Alt</text>' : '<path d="M-18 -21h10L5 3h12M5 -21h12" stroke="white" stroke-width="4" stroke-linejoin="round" stroke-linecap="round" fill="none"/>'}
      <text class="key" y="30">${isWindows ? 'LEFT ALT' : 'OPTION'}</text>
    </g>
    <g id="cursor" aria-hidden="true"><path fill="#171729" stroke="white" stroke-width="2.4" stroke-linejoin="round" d="m0 0 4 33 7-8 7 12 6-3-7-12 11-1Z"/></g>
  </svg>
  <button id="hub-key" aria-label="回到圆心取消"></button>`;

const buttons = [...document.querySelectorAll('.sector')];
const hub = $('#hub-key');
const hint = $('#hint');
const idle = matchMedia('(hover: none)').matches ? '从圆心划出，试试轮盘' : '移动鼠标，试试轮盘';
function select(i, label) {
  buttons.forEach((el, j) => {
    el.classList.toggle('active', i === j);
    el.setAttribute('aria-pressed', String(i === j));
  });
  $('#arc').style.transform = 'rotate(' + i * 45 + 'deg)';
  $('#arc').style.opacity = i < 0 ? '0' : '1';
  $('#cursor').style.opacity = label === idle ? '1' : '0';
  hint.textContent = label || (i < 0 ? '回到圆心，取消操作' : tools[i][1]);
}
const reset = () => select(1, idle);
reset();
[...buttons, hub].forEach((el, index) => {
  const show = () => select(el === hub ? -1 : index);
  el.addEventListener('pointerenter', (e) => {
    if (e.pointerType === 'mouse') show();
  });
  el.addEventListener('click', show);
  el.addEventListener('focus', show);
  el.addEventListener('keydown', (e) => {
    if (['Enter', ' '].includes(e.key)) {
      e.preventDefault();
      show();
    }
    if (e.key === 'Escape') {
      hub.focus();
      return;
    }
    const step = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[e.key];
    if (step) {
      e.preventDefault();
      buttons[(index + step + 8) % 8].focus();
    }
  });
});
$('#dial').addEventListener('pointerleave', (e) => {
  if (e.pointerType === 'mouse' && pointer === null) reset();
});
$('#dial').addEventListener('focusout', (e) => {
  if (!$('#dial').contains(e.relatedTarget)) reset();
});

// Only drags that begin in the hub take over from normal page scrolling.
const dial = $('#dial');
let pointer = null;
hub.addEventListener('pointerdown', (e) => {
  if (e.button !== 0 || pointer !== null) return;
  pointer = e.pointerId;
  dial.setPointerCapture(pointer);
  select(-1);
});
dial.addEventListener('pointermove', (e) => {
  if (e.pointerId !== pointer) return;
  const box = dial.getBoundingClientRect();
  const x = e.clientX - box.left - box.width / 2;
  const y = e.clientY - box.top - box.height / 2;
  const direction = Math.round((Math.atan2(x, -y) * 4) / Math.PI);
  select(Math.hypot(x, y) < box.width * 0.14 ? -1 : (direction + 8) % 8);
});
dial.addEventListener('lostpointercapture', (e) => {
  if (e.pointerId === pointer) pointer = null;
});
dial.addEventListener('pointercancel', reset);
