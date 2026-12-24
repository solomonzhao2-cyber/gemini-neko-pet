// 全屏星空过场：夜空从四周向中间合拢，合上后换场，再向外打开。只在过场那一两秒存在于页面上，平时零开销。
const CLOSE_SEC = 0.55;
const OPEN_SEC = 0.75;
const STAR = 'M0,-10 L2.6,-3.2 9.5,-3.1 4.1,1.3 5.9,8.1 0,4.2 -5.9,8.1 -4.1,1.3 -9.5,-3.1 -2.6,-3.2Z';
const MOON = '<path d="M14,-34 A36,36 0 1,0 34,16 A29,29 0 1,1 14,-34Z" fill="#fff1b8"/>';
const SUN = '<circle r="20" fill="#ffe08a"/>' + Array.from({ length: 8 }, (_, i) => `<rect x="-2.5" y="-38" width="5" height="11" rx="2.5" fill="#ffe08a" transform="rotate(${i * 45})"/>`).join('');

function buildLayer(kind) {
  const el = document.createElement('div');
  el.style.cssText = 'position:fixed;inset:0;pointer-events:none;z-index:5;overflow:hidden;'
    + (kind === 'sleep'
      ? 'background:linear-gradient(180deg,#2a2458 0%,#584794 58%,#b98fce 100%);'
      : 'background:linear-gradient(180deg,#7d86d6 0%,#d9a6d8 55%,#ffd3c4 100%);');
  let dots = '';
  for (let i = 0; i < 34; i++) {
    const r = (n) => Math.abs(Math.sin((i + 1) * n) * 43758.5453) % 1; // 固定散布，每次一样
    const size = 0.25 + r(3.7) * 0.65;
    dots += `<path d="${STAR}" fill="${i % 3 ? '#ffffff' : '#ffe9a8'}" opacity="${(0.45 + r(5.1) * 0.5).toFixed(2)}" transform="translate(${(r(12.9) * 480 - 240).toFixed(0)},${(r(78.2) * 300 - 150).toFixed(0)}) scale(${size.toFixed(2)})"/>`;
  }
  const text = kind === 'sleep'
    ? '<g fill="#ffffff" font-family="ui-rounded,system-ui" font-weight="700"><text x="40" y="-16" font-size="20">z</text><text x="55" y="-32" font-size="15">z</text><text x="67" y="-45" font-size="11">z</text></g>'
    : '';
  el.innerHTML = `<svg width="100%" height="100%" viewBox="-240 -150 480 300" preserveAspectRatio="xMidYMid slice">${dots}<g>${kind === 'sleep' ? MOON : SUN}${text}</g></svg>`;
  return el;
}

export function createSceneWipe() {
  let el = null;
  let k = 0;        // 0 全开，1 全合
  let dir = 0;

  function remove() {
    if (el) el.remove();
    el = null;
    k = 0;
    dir = 0;
  }

  return {
    close(kind) {
      if (el && dir > 0) return;
      const keep = k;
      remove();
      k = keep;
      el = buildLayer(kind);
      document.body.appendChild(el);
      dir = 1;
      this.tick(0);
    },
    open() { if (el) dir = -1; },
    isClosed: () => Boolean(el) && k >= 1,
    remove,
    /** 每帧调用；没有过场时立即返回 */
    tick(dtSec) {
      if (!el) return;
      k = Math.min(1, Math.max(0, k + (dir > 0 ? dtSec / CLOSE_SEC : -dtSec / OPEN_SEC)));
      if (dir < 0 && k <= 0) { remove(); return; }
      const e = k * k * (3 - 2 * k);
      const reach = Math.hypot(window.innerWidth, window.innerHeight) * 0.56;
      const r = (1 - e) * (reach + 60) - 60; // 合到底时圆洞连同羽化边都收干净
      const mask = k >= 1 ? 'none' : `radial-gradient(circle at 50% 54%, transparent ${Math.max(0, r).toFixed(1)}px, #000 ${Math.max(0.1, r + 60).toFixed(1)}px)`;
      el.style.webkitMaskImage = mask;
      el.style.maskImage = mask;
    }
  };
}
