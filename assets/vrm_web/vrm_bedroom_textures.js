// 卧室手绘贴图：猫爪地毯、绗缝被面、床头装饰画、门牌
import * as THREE from 'three';

function makeCanvas(w, h) {
  const canvas = document.createElement('canvas');
  canvas.width = w;
  canvas.height = h;
  const ctx = canvas.getContext('2d');
  return ctx ? { canvas, ctx } : null;
}

function toTexture(canvas) {
  const tex = new THREE.CanvasTexture(canvas);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.anisotropy = 4;
  return tex;
}

const PAW_TOES = [[94, 214, 58, 74, -0.42], [196, 104, 62, 82, -0.12], [316, 104, 62, 82, 0.12], [418, 214, 58, 74, 0.42]];

/** 整块地毯就是一只大猫爪（四趾朝窗户），带长绒毛边 */
export function createPawRugTexture() {
  const c = makeCanvas(512, 512);
  if (!c) return null;
  const { canvas, ctx } = c;
  const blob = (cx, cy, rx, ry, rot, grow) => {
    ctx.beginPath();
    const n = 90;
    for (let i = 0; i <= n; i++) {
      const a = (i / n) * Math.PI * 2;
      const fluff = grow ? (i % 2 ? 6 : 0) : 0;
      const x = Math.cos(a) * (rx + grow + fluff);
      const y = Math.sin(a) * (ry + grow + fluff);
      const px = cx + x * Math.cos(rot) - y * Math.sin(rot);
      const py = cy + x * Math.sin(rot) + y * Math.cos(rot);
      if (i) ctx.lineTo(px, py); else ctx.moveTo(px, py);
    }
    ctx.closePath();
    ctx.fill();
  };
  // 先铺粉色外缘，再铺奶油绒面，最后放肉垫
  for (const [color, grow] of [['#f3bfd6', 12], ['#fff8f3', 0]]) {
    ctx.fillStyle = color;
    blob(256, 332, 196, 152, 0, grow);
    for (const [x, y, rx, ry, r] of PAW_TOES) blob(x, y, rx + 10, ry + 8, r, grow);
  }
  // 短绒毛笔触
  ctx.strokeStyle = 'rgba(240, 214, 222, 0.30)';
  ctx.lineWidth = 2;
  for (let i = 0; i < 520; i++) {
    const a = i * 2.39996;
    const r = Math.sqrt(i / 520);
    const x = 256 + Math.cos(a) * r * 186;
    const y = 332 + Math.sin(a) * r * 142;
    ctx.beginPath();
    ctx.moveTo(x, y);
    ctx.quadraticCurveTo(x + 3, y + 5, x + 1, y + 10);
    ctx.stroke();
  }
  ctx.fillStyle = '#f8b4ce';
  for (const [x, y, rx, ry, r] of PAW_TOES) blob(x, y + 4, rx * 0.56, ry * 0.56, r, 0);
  // 三瓣大肉垫
  ctx.beginPath();
  ctx.moveTo(256, 238);
  ctx.bezierCurveTo(330, 238, 344, 300, 372, 338);
  ctx.bezierCurveTo(404, 392, 346, 436, 298, 414);
  ctx.quadraticCurveTo(256, 398, 214, 414);
  ctx.bezierCurveTo(166, 436, 108, 392, 140, 338);
  ctx.bezierCurveTo(168, 300, 182, 238, 256, 238);
  ctx.fill();
  ctx.fillStyle = 'rgba(255, 255, 255, 0.34)';
  ctx.beginPath();
  ctx.ellipse(214, 292, 34, 17, -0.6, 0, Math.PI * 2);
  ctx.fill();
  return toTexture(canvas);
}

/** 薰衣草菱格绗缝 + 小爱心与星点 */
export function createQuiltTexture() {
  const c = makeCanvas(256, 256);
  if (!c) return null;
  const { canvas, ctx } = c;
  ctx.fillStyle = '#eadcfb';
  ctx.fillRect(0, 0, 256, 256);
  for (const [dx, style] of [[0, 'rgba(168, 140, 214, 0.42)'], [2, 'rgba(255, 255, 255, 0.55)']]) {
    ctx.strokeStyle = style;
    ctx.lineWidth = 2;
    for (let i = -256; i <= 512; i += 64) {
      ctx.beginPath();
      ctx.moveTo(i + dx, 0);
      ctx.lineTo(i + dx + 256, 256);
      ctx.moveTo(i + dx, 256);
      ctx.lineTo(i + dx + 256, 0);
      ctx.stroke();
    }
  }
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  for (let row = 0; row < 8; row++) {
    for (let col = 0; col < 4; col++) {
      const heart = (row + col) % 2 === 0;
      ctx.fillStyle = heart ? '#f7a8c8' : '#f3cf7c';
      ctx.font = heart ? '20px sans-serif' : '18px sans-serif';
      ctx.fillText(heart ? '♥' : '★', col * 64 + (row % 2 ? 32 : 0) + (row % 2 ? 0 : 0.01), row * 32);
    }
  }
  const tex = toTexture(canvas);
  tex.wrapS = tex.wrapT = THREE.RepeatWrapping;
  tex.repeat.set(2.4, 2.4);
  return tex;
}

/** 三联装饰画图集（左：猫咪剪影与月亮，中：草莓蛋糕，右：猫爪爱心），每格 256×320 */
export function createArtAtlasTexture() {
  const c = makeCanvas(768, 320);
  if (!c) return null;
  const { canvas, ctx } = c;
  const circle = (x, y, r, color) => {
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.arc(x, y, r, 0, Math.PI * 2);
    ctx.fill();
  };
  // 1. 月亮上的小猫
  let g = ctx.createLinearGradient(0, 0, 0, 320);
  g.addColorStop(0, '#8f86d8');
  g.addColorStop(1, '#f6c3dc');
  ctx.fillStyle = g;
  ctx.fillRect(0, 0, 256, 320);
  for (let i = 0; i < 16; i++) circle((i * 71) % 250, (i * 47) % 200, 1.5 + (i % 3), '#fff4cf');
  circle(128, 168, 84, '#ffe9a8');
  ctx.fillStyle = '#54407c';
  ctx.beginPath();
  ctx.ellipse(128, 212, 38, 50, 0, 0, Math.PI * 2);
  ctx.fill();
  circle(128, 148, 31, '#54407c');
  ctx.beginPath();
  ctx.moveTo(100, 140); ctx.lineTo(102, 98); ctx.lineTo(126, 120);
  ctx.moveTo(156, 140); ctx.lineTo(154, 98); ctx.lineTo(130, 120);
  ctx.fill();
  ctx.strokeStyle = '#54407c';
  ctx.lineWidth = 13;
  ctx.lineCap = 'round';
  ctx.beginPath();
  ctx.moveTo(158, 246);
  ctx.bezierCurveTo(214, 246, 206, 196, 186, 186);
  ctx.stroke();
  // 2. 草莓蛋糕
  ctx.fillStyle = '#fff1e4';
  ctx.fillRect(256, 0, 256, 320);
  for (let y = 0; y < 320; y += 40) for (let x = 0; x < 256; x += 40) circle(276 + x + ((y / 40) % 2) * 20, y + 12, 4, '#fbd3df');
  ctx.fillStyle = '#f7b4ca';
  ctx.fillRect(312, 158, 144, 84);
  ctx.fillStyle = '#fffaf2';
  ctx.fillRect(312, 190, 144, 16);
  for (let i = 0; i < 6; i++) circle(324 + i * 24, 160, 15, '#fffaf2');
  circle(384, 118, 27, '#ee5f7d');
  for (const [x, y] of [[374, 112], [392, 108], [384, 128], [398, 126]]) circle(x, y, 2.6, '#ffe9a8');
  ctx.fillStyle = '#7cc48f';
  ctx.beginPath();
  ctx.ellipse(384, 91, 20, 7, 0, 0, Math.PI * 2);
  ctx.fill();
  ctx.fillStyle = '#d9c3ee';
  ctx.beginPath();
  ctx.ellipse(384, 248, 96, 12, 0, 0, Math.PI * 2);
  ctx.fill();
  // 3. 猫爪
  ctx.fillStyle = '#e4d8fb';
  ctx.fillRect(512, 0, 256, 320);
  circle(640, 162, 98, '#fff8fb');
  ctx.fillStyle = '#f49bbd';
  ctx.beginPath();
  ctx.ellipse(640, 192, 46, 37, 0, 0, Math.PI * 2);
  ctx.fill();
  for (const [x, y] of [[582, 156], [618, 124], [662, 124], [698, 156]]) {
    ctx.beginPath();
    ctx.ellipse(x, y, 16, 21, 0, 0, Math.PI * 2);
    ctx.fill();
  }
  return toTexture(canvas);
}

function createDoorPlaqueVariantTexture(mode) {
  const c = makeCanvas(256, 128);
  if (!c) return null;
  const { canvas, ctx } = c;
  const isUnlocked = mode === 'unlocked';
  const isBack = mode === 'back';

  ctx.fillStyle = isUnlocked ? '#fff7e6' : (isBack ? '#f1f5ff' : '#f7ead8');
  ctx.fillRect(0, 0, 256, 128);
  ctx.strokeStyle = isUnlocked ? '#d8a64c' : (isBack ? '#7c93d6' : '#c69a6b');
  ctx.lineWidth = 8;
  ctx.strokeRect(8, 8, 240, 112);

  ctx.fillStyle = isUnlocked ? '#80521e' : (isBack ? '#3d4f8a' : '#735036');
  ctx.font = 'bold 28px "PingFang SC", "Hiragino Sans GB", sans-serif';
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  ctx.fillText(isUnlocked ? '✨ 我的卧室' : (isBack ? '← 返回客厅' : '🔒 卧室 · 待解锁'), 128, 66);
  return toTexture(canvas);
}

export function createAllDoorPlaqueTextures() {
  return {
    locked: createDoorPlaqueVariantTexture('locked'),
    unlocked: createDoorPlaqueVariantTexture('unlocked'),
    back: createDoorPlaqueVariantTexture('back')
  };
}
