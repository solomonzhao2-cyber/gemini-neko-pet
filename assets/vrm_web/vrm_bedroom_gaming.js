// 卧室赛博电竞角：1.7m 白色机甲桌 + 曲面主屏 + 竖屏 + RGB 键鼠 + 落地海景房大机箱 + 全息小猫
// 配色约定：外壳珍珠白 / 浅粉与床和衣柜统一；深紫只当霓虹的底（灯槽、桌垫、机箱内部），别大面积用，会和她的头发糊在一起。
// 局部坐标原点在桌心地面，猫娘坐在 -Z 侧朝 +Z；镜头在 (-X, +Z) 方向，所以看到的是屏幕背面和桌子左前侧。
// WHY-NOT: 桌子左侧（x<-0.35 且 z<0.05）正好挡在镜头和猫娘之间，不能放高物件；机箱必须在右侧。桌子只往 +X 加长，左沿和走路路线不变。
import * as THREE from 'three';
import { UNIT, addBow, addPaw, catBoardGeometry, createBatcher, puff } from './vrm_bedroom_kit.js';

const W = 0xffffff;
const SHELL = 0xfffafd;   // 珍珠白外壳
const SHADE = 0xeadff5;   // 外壳暗面 / 接缝
const DARK = 0x43336b;    // 灯槽与桌垫
const DARKER = 0x2c2149;
const PINK = 0xfbcfe1;
const DEEP_PINK = 0xf49dbe;
const LILAC = 0xd9c6fa;

/** 灯条：亮芯 + 一圈半透明光晕，which 为 'A'（粉紫）或 'B'（青蓝） */
export function neonBar(b, which, from, to, r = 0.004) {
  const p = new THREE.Vector3(...from);
  const q = new THREE.Vector3(...to);
  const dir = q.clone().sub(p);
  const len = dir.length();
  const e = new THREE.Euler().setFromQuaternion(new THREE.Quaternion().setFromUnitVectors(new THREE.Vector3(0, 1, 0), dir.normalize()));
  const mid = p.add(q).multiplyScalar(0.5).toArray();
  const rot = [e.x, e.y, e.z];
  b.add(`neon${which}`, UNIT.bar, W, mid, rot, [r, len, r]);
  b.add(`halo${which}`, UNIT.bar, W, mid, rot, [r * 3.2, len, r * 3.2]);
}

export function neonPath(b, which, pts, r) {
  for (let i = 1; i < pts.length; i++) neonBar(b, which, pts[i - 1], pts[i], r);
}

/** 平滑弯曲的灯带：一整根管子，不会像折线那样在接头处叠出亮点 */
function neonCurve(b, which, pts, r) {
  const curve = new THREE.CatmullRomCurve3(pts.map((p) => new THREE.Vector3(...p)));
  b.add(`neon${which}`, new THREE.TubeGeometry(curve, 12, r, 6, false), W);
  b.add(`halo${which}`, new THREE.TubeGeometry(curve, 12, r * 3.2, 6, false), W);
}

export function neonRing(b, which, pos, rot, radius, r = 0.004, scale = 1) {
  b.add(`neon${which}`, new THREE.TorusGeometry(radius, r, 6, 28), W, pos, rot, scale);
  b.add(`halo${which}`, new THREE.TorusGeometry(radius, r * 3, 6, 28), W, pos, rot, scale);
}

/** 水平放置的多边形板，outline 为 [x, z]，顶面在 y=topY */
function plateGeometry(outline, thickness) {
  const s = new THREE.Shape(outline.map(([x, z]) => new THREE.Vector2(x, -z)));
  const bevel = 0.004;
  const geo = new THREE.ExtrudeGeometry(s, { depth: thickness - bevel * 2, bevelEnabled: true, bevelThickness: bevel, bevelSize: bevel, bevelSegments: 1 });
  geo.rotateX(-Math.PI * 0.5);
  geo.translate(0, bevel - thickness, 0);
  return geo;
}

/** 把薄板沿 x 向弯成曲面屏（两侧朝猫娘 -Z 方向收） */
function curved(w, h, d, zOffset = 0) {
  const geo = new THREE.BoxGeometry(w, h, d, 14, 1, 1);
  const pos = geo.attributes.position;
  for (let i = 0; i < pos.count; i++) pos.setZ(i, pos.getZ(i) + zOffset - 0.42 * pos.getX(i) * pos.getX(i));
  geo.computeVertexNormals();
  return geo;
}

function catHeadPath(r) {
  return [[-0.92, 0.1], [-0.86, 1.05], [-0.36, 0.66], [0.36, 0.66], [0.86, 1.05], [0.92, 0.1], [0.62, -0.58], [0, -0.78], [-0.62, -0.58], [-0.92, 0.1]]
    .map(([x, y]) => [x * r, y * r]);
}

/** 霓虹猫头标志，位于朝 +Z 的面上 */
function neonCat(b, which, eye, pos, r, thick) {
  b.at(pos, null, 1, () => {
    neonPath(b, which, catHeadPath(r).map(([x, y]) => [x, y, 0]), thick);
    for (const s of [-1, 1]) neonBar(b, eye, [s * r * 0.38, r * 0.16, 0], [s * r * 0.38, -r * 0.10, 0], thick * 1.2);
  });
}

function createScreenTexture() {
  const canvas = document.createElement('canvas');
  canvas.width = 512;
  canvas.height = 220;
  const ctx = canvas.getContext('2d');
  if (!ctx) return null;
  const g = ctx.createLinearGradient(0, 0, 0, 220);
  g.addColorStop(0, '#241650');
  g.addColorStop(0.6, '#8b3fa8');
  g.addColorStop(1, '#ff8fc0');
  ctx.fillStyle = g;
  ctx.fillRect(0, 0, 512, 220);
  ctx.fillStyle = '#ffd9a0';
  ctx.beginPath();
  ctx.arc(256, 128, 46, 0, Math.PI * 2);
  ctx.fill();
  for (let i = 0; i < 26; i++) {
    const h = 34 + ((i * 53) % 78);
    ctx.fillStyle = i % 2 ? '#1c1240' : '#2a1a5a';
    ctx.fillRect(i * 20, 220 - h, 19, h);
    ctx.fillStyle = i % 3 ? '#66f0ff' : '#ff8ad4';
    for (let y = 226 - h; y < 214; y += 12) if ((y * 7 + i * 3) % 5 > 1) ctx.fillRect(i * 20 + 4 + (y % 3) * 4, y, 4, 4);
  }
  ctx.fillStyle = 'rgba(20, 12, 48, 0.72)';
  ctx.fillRect(18, 16, 176, 96);
  ['#ff9ad5', '#7df3ff', '#d9c6fa', '#7df3ff', '#ffe2a0', '#ff9ad5'].forEach((c, i) => {
    ctx.fillStyle = c;
    ctx.fillRect(28 + (i % 3) * 12, 26 + i * 13, 54 + ((i * 37) % 80), 5);
  });
  const tex = new THREE.CanvasTexture(canvas);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

/** 地面与墙边的柔光：左粉右青 */
function createUnderglowTexture() {
  const canvas = document.createElement('canvas');
  canvas.width = 256;
  canvas.height = 128;
  const ctx = canvas.getContext('2d');
  if (!ctx) return null;
  for (const [x, color] of [[88, '255, 84, 190'], [168, '60, 200, 255']]) {
    const g = ctx.createRadialGradient(x, 64, 4, x, 64, 84);
    g.addColorStop(0, `rgba(${color}, 0.75)`);
    g.addColorStop(0.5, `rgba(${color}, 0.26)`);
    g.addColorStop(1, `rgba(${color}, 0)`);
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, 256, 128);
  }
  // 上下边缘收干净，避免贴片露出直边
  ctx.globalCompositeOperation = 'destination-in';
  const fade = ctx.createLinearGradient(0, 0, 0, 128);
  fade.addColorStop(0, 'rgba(0,0,0,0)');
  fade.addColorStop(0.35, 'rgba(0,0,0,1)');
  fade.addColorStop(0.65, 'rgba(0,0,0,1)');
  fade.addColorStop(1, 'rgba(0,0,0,0)');
  ctx.fillStyle = fade;
  ctx.fillRect(0, 0, 256, 128);
  const tex = new THREE.CanvasTexture(canvas);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

const RIGHT = 1.15; // 桌子右沿；左沿 -0.55
function addDeskFrame(b, topY) {
  const outline = [[-0.55, -0.19], [-0.47, -0.27], [RIGHT - 0.20, -0.27], [RIGHT, -0.10], [RIGHT, 0.18], [RIGHT - 0.10, 0.28], [-0.43, 0.28], [-0.55, 0.16]];
  b.add('paint', plateGeometry(outline, 0.040), SHELL, [0, topY, 0]);
  b.add('paint', plateGeometry(outline.map(([x, z]) => [(x - 0.30) * 0.975 + 0.30, z * 0.93]), 0.022), DARKER, [0, topY - 0.040, 0]);
  // 桌沿灯带嵌在深色灯槽上：左半粉、右半青
  const y = topY - 0.049;
  const rim = (list) => list.map(([x, z]) => [x, y, z]);
  neonPath(b, 'A', rim([[-0.47, -0.262], [-0.542, -0.19], [-0.542, 0.16], [-0.43, 0.272], [0.30, 0.272]]), 0.006);
  neonPath(b, 'B', rim([[0.30, 0.272], [RIGHT - 0.10, 0.272], [RIGHT - 0.008, 0.18], [RIGHT - 0.008, -0.10], [RIGHT - 0.20, -0.262]]), 0.006);
  // 大桌垫与描边
  b.add('paint', plateGeometry([[-0.32, -0.255], [0.52, -0.255], [0.54, -0.235], [0.54, 0.04], [0.52, 0.06], [-0.32, 0.06], [-0.34, 0.04], [-0.34, -0.235]], 0.010), DARK, [0, topY + 0.004, 0]);
  const py = topY + 0.005;
  neonPath(b, 'A', [[0.10, py, 0.063], [-0.321, py, 0.063], [-0.343, py, 0.041], [-0.343, py, -0.236]], 0.0024);
  neonPath(b, 'B', [[0.10, py, 0.063], [0.521, py, 0.063], [0.543, py, 0.041], [0.543, py, -0.236]], 0.0024);
  // 桌面拼接缝，避免一整片白
  for (const [x0, z0, x1, z1] of [[-0.53, 0.02, -0.40, 0.14], [-0.40, 0.14, -0.40, 0.27], [0.66, 0.27, 0.74, 0.17], [0.74, 0.17, 1.13, 0.17]]) {
    b.add('paint', UNIT.box, 0xcdb9e6, [(x0 + x1) / 2, topY + 0.0005, (z0 + z1) / 2], [0, Math.atan2(x1 - x0, z1 - z0), 0], [0.005, 0.002, Math.hypot(x1 - x0, z1 - z0)]);
  }

  // Z 字机甲桌腿：白壳 + 深色灯槽 + 外侧灯条
  for (const [x, side, which] of [[-0.45, -1, 'A'], [RIGHT - 0.12, 1, 'B']]) {
    b.add('paint', UNIT.box, SHELL, [x, 0.026, 0], [0, 0, 0], [0.085, 0.040, 0.52]);
    b.add('paint', UNIT.box, DEEP_PINK, [x, 0.050, 0], [0, 0, 0], [0.050, 0.010, 0.40]);
    b.add('paint', UNIT.box, SHADE, [x, topY - 0.076, 0], [0, 0, 0], [0.07, 0.035, 0.42]);
    b.add('paint', UNIT.box, SHELL, [x, 0.325, 0], [0.42, 0, 0], [0.060, 0.62, 0.100]);
    b.add('paint', UNIT.box, DARKER, [x + side * 0.030, 0.325, 0], [0.42, 0, 0], [0.006, 0.54, 0.050]);
    neonBar(b, which, [x + side * 0.036, 0.09, -0.105], [x + side * 0.036, 0.56, 0.105], 0.0055);
    neonBar(b, which, [x - 0.036, 0.045, 0.262], [x + 0.036, 0.045, 0.262], 0.0055);
  }

  // 朝镜头的挡板：白色斜切外框 + 深色内嵌灯板 + 霓虹猫头
  const plate = (pts, depth, color, z) => b.add('paint', new THREE.ExtrudeGeometry(new THREE.Shape(pts.map(([x, py2]) => new THREE.Vector2(x, py2))), { depth, bevelEnabled: true, bevelThickness: 0.004, bevelSize: 0.004, bevelSegments: 1 }), color, [0, 0, z]);
  plate([[-0.40, 0.61], [1.00, 0.61], [0.93, 0.38], [0.56, 0.38], [0.49, 0.29], [0.11, 0.29], [0.04, 0.38], [-0.33, 0.38]], 0.016, SHELL, 0.195);
  plate([[-0.35, 0.585], [0.95, 0.585], [0.90, 0.41], [0.55, 0.41], [0.475, 0.315], [0.125, 0.315], [0.05, 0.41], [-0.30, 0.41]], 0.006, DARKER, 0.212);
  const pz = 0.226;
  neonPath(b, 'A', [[-0.325, 0.565, pz], [-0.285, 0.43, pz], [0.06, 0.43, pz], [0.135, 0.335, pz], [0.30, 0.335, pz]], 0.004);
  neonPath(b, 'B', [[0.30, 0.335, pz], [0.465, 0.335, pz], [0.54, 0.43, pz], [0.885, 0.43, pz], [0.925, 0.565, pz]], 0.004);
  neonCat(b, 'A', 'B', [0.30, 0.475, pz], 0.088, 0.005);
  for (let i = 0; i < 5; i++) {
    neonBar(b, 'A', [-0.20 + i * 0.055, 0.465, pz], [-0.17 + i * 0.055, 0.55, pz], 0.0035);
    neonBar(b, 'B', [0.54 + i * 0.055, 0.55, pz], [0.57 + i * 0.055, 0.465, pz], 0.0035);
  }
}

/** 屏幕背壳：白外壳 → 深色灯槽 → 白内壳，灯带落在灯槽里才显亮 */
function addMonitor(b, topY) {
  b.at([0.12, topY, 0.165], null, 1.18, () => {
    b.add('paint', plateGeometry([[-0.15, -0.05], [0.15, -0.05], [0.10, 0.07], [-0.10, 0.07]], 0.014), SHELL, [0, 0.014, 0]);
    b.add('paint', UNIT.box, SHELL, [0, 0.13, 0.034], [0.10, 0, 0], [0.060, 0.24, 0.026]);
    b.add('paint', UNIT.box, DARKER, [0, 0.10, 0.047], [0.10, 0, 0], [0.024, 0.16, 0.006]);
    neonBar(b, 'B', [0, 0.03, 0.045], [0, 0.17, 0.059], 0.004);
    b.at([0, 0.270, 0], null, 1, () => {
      b.add('paint', curved(0.66, 0.29, 0.018), SHELL);
      b.add('paint', curved(0.61, 0.245, 0.012, 0.008), DARKER);
      b.add('paint', curved(0.53, 0.180, 0.016, 0.013), SHELL);
      b.add('paint', curved(0.30, 0.105, 0.012, 0.024), DARKER);
      b.add('screen', curved(0.64, 0.27, 0.001, -0.0105), W);
      for (const s of [-1, 1]) {
        b.add('paint', UNIT.tri, SHELL, [s * 0.215, 0.175, -0.020], [0, 0, -s * 0.10], [0.060, 0.085, 0.016]);
        neonPath(b, s < 0 ? 'A' : 'B', [[s * 0.268, 0.146, -0.008], [s * 0.224, 0.214, -0.008], [s * 0.162, 0.146, -0.008]], 0.0035);
      }
      const arc = (y0, which, x0, x1) => {
        const pts = [];
        for (let i = 0; i <= 5; i++) {
          const x = x0 + (x1 - x0) * (i / 5);
          pts.push([x, y0, 0.018 - 0.42 * x * x]);
        }
        neonCurve(b, which, pts, 0.004);
      };
      for (const y0 of [0.106, -0.106]) {
        arc(y0, 'A', -0.285, 0);
        arc(y0, 'B', 0, 0.285);
      }
      neonBar(b, 'A', [-0.285, -0.106, -0.016], [-0.285, 0.106, -0.016], 0.004);
      neonBar(b, 'B', [0.285, -0.106, -0.016], [0.285, 0.106, -0.016], 0.004);
      addPaw(b, 'neonA', W, [0, 0, 0.033], null, 0.040);
    });
  });

  // 右侧竖屏：只略微斜向她，转多了镜头里就只剩一条边
  b.at([0.79, topY, 0.12], [0, 0.10, 0], 1, () => {
    b.add('paint', plateGeometry([[-0.09, -0.06], [0.09, -0.06], [0.07, 0.07], [-0.07, 0.07]], 0.014), SHELL, [0, 0.014, 0]);
    b.add('paint', UNIT.box, SHELL, [0, 0.14, 0.028], [0, 0, 0], [0.045, 0.26, 0.022]);
    b.at([0, 0.315, 0], null, 1, () => {
      b.add('paint', UNIT.box, SHELL, [0, 0, 0], [0, 0, 0], [0.300, 0.500, 0.018]);
      b.add('paint', UNIT.box, DARKER, [0, 0, 0.010], [0, 0, 0], [0.260, 0.460, 0.008]);
      b.add('paint', UNIT.box, SHELL, [0, 0, 0.014], [0, 0, 0], [0.200, 0.400, 0.014]);
      const side = new THREE.PlaneGeometry(0.28, 0.48);
      for (let k = 0; k < 4; k++) side.attributes.uv.setX(k, 0.02 + side.attributes.uv.getX(k) * 0.36);
      b.add('screen', side, W, [0, 0, -0.0095], [0, Math.PI, 0]);
      neonPath(b, 'A', [[-0.116, 0, 0.017], [-0.116, 0.216, 0.017], [0.116, 0.216, 0.017], [0.116, 0, 0.017]], 0.004);
      neonPath(b, 'B', [[0.116, 0, 0.017], [0.116, -0.216, 0.017], [-0.116, -0.216, 0.017], [-0.116, 0, 0.017]], 0.004);
      neonCat(b, 'B', 'A', [0, 0.03, 0.026], 0.046, 0.0035);
    });
  });

  // 猫耳耳机挂架
  b.at([1.00, topY, 0.03], [0, -0.35, 0], 1.25, () => {
    b.add('paint', UNIT.cyl, SHELL, [0, 0.008, 0], [0, 0, 0], [0.055, 0.016, 0.055]);
    neonRing(b, 'B', [0, 0.017, 0], [Math.PI * 0.5, 0, 0], 0.048, 0.0025);
    b.add('paint', UNIT.cyl, SHADE, [0, 0.10, 0], [0, 0, 0], [0.008, 0.18, 0.008]);
    b.add('paint', new THREE.TorusGeometry(0.074, 0.010, 8, 24, Math.PI), SHELL, [0, 0.128, 0]);
    for (const s of [-1, 1]) {
      b.add('paint', UNIT.cyl, SHELL, [s * 0.076, 0.112, 0], [0, 0, Math.PI * 0.5], [0.036, 0.026, 0.036]);
      b.add('paint', UNIT.cyl, DEEP_PINK, [s * 0.060, 0.112, 0], [0, 0, Math.PI * 0.5], [0.032, 0.018, 0.032]);
      neonRing(b, 'A', [s * 0.090, 0.112, 0], [0, Math.PI * 0.5, 0], 0.024, 0.003);
      b.add('paint', UNIT.cone, PINK, [s * 0.045, 0.207, 0], [0, 0, -s * 0.45], [0.021, 0.042, 0.011]);
    }
  });
}

function addKeyboard(b) {
  // 键帽顶面 = 打字动作对准的高度（桌面 +0.0225m）
  b.add('paint', UNIT.box, SHELL, [0, 0.008, 0], [0, 0, 0], [0.322, 0.013, 0.124]);
  b.add('neonA', UNIT.box, W, [-0.078, 0.0135, 0], [0, 0, 0], [0.156, 0.002, 0.112]);
  b.add('neonB', UNIT.box, W, [0.078, 0.0135, 0], [0, 0, 0], [0.156, 0.002, 0.112]);
  b.add('haloA', UNIT.box, W, [0, 0.005, 0], [0, 0, 0], [0.34, 0.008, 0.142]);
  const from = new THREE.Color(0xffb9da);
  const to = new THREE.Color(0xa9e8fb);
  for (let row = 0; row < 5; row++) {
    for (let col = 0; col < 14; col++) {
      if (row === 0 && col > 3 && col < 10) continue; // 空格位
      const c = from.clone().lerp(to, (col + row * 0.6) / 16).getHex();
      b.add('paint', UNIT.box, c, [(col - 6.5) * 0.0218, 0.0175, (row - 2) * 0.0218], [0, 0, 0], [0.0182, 0.010, 0.0182]);
    }
  }
  b.add('paint', UNIT.box, LILAC, [0, 0.0175, -2 * 0.0218], [0, 0, 0], [0.127, 0.010, 0.0182]);
}

function addMouse(b, topY) {
  b.at([0.27, topY + 0.004, -0.10], [0, 0.1, 0], 1, () => {
    b.add('haloB', UNIT.ball, W, [0, 0.004, 0], [0, 0, 0], [0.036, 0.006, 0.050]);
    b.add('paint', UNIT.ball, 0xf3ebff, [0, 0.010, 0], [0, 0, 0], [0.027, 0.019, 0.042]);
    neonBar(b, 'B', [0, 0.027, -0.022], [0, 0.029, -0.004], 0.0028);
    for (const s of [-1, 1]) b.add('paint', UNIT.cone, 0xf3ebff, [s * 0.014, 0.027, -0.026], [-0.3, 0, -s * 0.2], [0.007, 0.014, 0.005]);
  });
}

/** 海景房机箱：局部 -X 面是大玻璃，+X 面装主板，返回三个风扇的转轴位置 */
const CASE = { w: 0.20, h: 0.43, d: 0.38 };
const FAN_Y = [0.090, 0.215, 0.340];
const FAN_Z = 0.118;

function addCase(b) {
  const { w, h, d } = CASE;
  const hw = w * 0.5;
  const hd = d * 0.5;
  // 脚、上下仓、主板背板、立柱
  b.add('paint', UNIT.box, SHADE, [0, 0.012, 0], [0, 0, 0], [w * 0.86, 0.020, d * 0.88]);
  b.add('paint', UNIT.box, SHELL, [0, 0.032, 0], [0, 0, 0], [w, 0.024, d]);
  b.add('paint', UNIT.box, SHELL, [0, h - 0.004, 0], [0, 0, 0], [w, 0.022, d]);
  b.add('paint', UNIT.box, DARKER, [hw - 0.006, h * 0.5, 0], [0, 0, 0], [0.012, h - 0.03, d]);
  b.add('paint', UNIT.box, DARKER, [0, h * 0.5, -hd + 0.005], [0, 0, 0], [w, h - 0.03, 0.010]);
  b.add('paint', UNIT.box, SHELL, [-hw + 0.005, h * 0.5, -hd + 0.006], [0, 0, 0], [0.012, h - 0.03, 0.012]);
  // 外背壳与后立柱用白色包住深色内胆
  b.add('paint', UNIT.box, SHELL, [hw + 0.005, h * 0.5, 0], [0, 0, 0], [0.010, h + 0.014, d + 0.008]);
  b.add('paint', UNIT.box, SHELL, [0, h * 0.5, -hd - 0.004], [0, 0, 0], [w, h + 0.014, 0.010]);
  b.add('paint', UNIT.box, SHELL, [hw - 0.004, h * 0.5, hd - 0.004], [0, 0, 0], [0.014, h - 0.03, 0.014]);
  // 玻璃（正面大侧透 + 右侧弧面）
  b.add('glass', UNIT.box, 0xcfe4ff, [-hw, h * 0.5 + 0.008, 0], [0, 0, 0], [0.004, h - 0.045, d - 0.006]);
  b.add('glass', UNIT.box, 0xffd5f0, [0, h * 0.5 + 0.008, hd], [0, 0, 0], [w - 0.006, h - 0.045, 0.004]);
  // 机箱轮廓灯
  const lo = 0.046;
  const hi = h - 0.018;
  neonPath(b, 'A', [[-hw, lo, hd], [-hw, lo, -hd], [-hw, hi, -hd]], 0.004);
  neonPath(b, 'B', [[-hw, hi, -hd], [-hw, hi, hd], [-hw, lo, hd]], 0.004);
  neonPath(b, 'B', [[-hw, hi, hd], [hw, hi, hd], [hw, lo, hd], [-hw, lo, hd]], 0.003);

  const wall = hw - 0.014;
  // 主板与电路走线
  b.add('paint', UNIT.box, 0x54428a, [wall, 0.245, -0.065], [0, 0, 0], [0.006, 0.30, 0.215]);
  for (const [z0, y0, z1, y1] of [[-0.15, 0.12, -0.15, 0.20], [-0.13, 0.12, -0.10, 0.16], [0.02, 0.36, 0.02, 0.28], [0.0, 0.38, -0.05, 0.385]]) {
    b.add('neonB', UNIT.bar, W, [wall - 0.005, (y0 + y1) / 2, (z0 + z1) / 2], [Math.atan2(z1 - z0, y1 - y0), 0, 0], [0.0016, Math.hypot(y1 - y0, z1 - z0), 0.0016]);
  }
  // 水冷头：猫耳圆屏 + 四根发光内存
  b.add('paint', UNIT.cyl, DARKER, [wall - 0.022, 0.300, -0.095], [0, 0, Math.PI * 0.5], [0.040, 0.036, 0.040]);
  neonRing(b, 'A', [wall - 0.041, 0.300, -0.095], [0, Math.PI * 0.5, 0], 0.036, 0.004);
  b.at([wall - 0.043, 0.297, -0.095], [0, -Math.PI * 0.5, 0], 1, () => {
    neonPath(b, 'B', catHeadPath(0.019).map(([x, y]) => [x, y, 0]), 0.0018);
  });
  for (let i = 0; i < 4; i++) {
    b.add('paint', UNIT.box, 0xf3ebff, [wall - 0.018, 0.300, -0.033 + i * 0.014], [0, 0, 0], [0.028, 0.100, 0.007]);
    b.add(i % 2 ? 'neonA' : 'neonB', UNIT.box, W, [wall - 0.034, 0.300, -0.033 + i * 0.014], [0, 0, 0], [0.006, 0.100, 0.007]);
  }
  // 显卡：白色机甲外壳 + 侧面灯条 + 猫爪
  b.add('paint', UNIT.box, 0xf3ebff, [wall - 0.060, 0.165, -0.062], [0, 0, 0], [0.110, 0.042, 0.225]);
  b.add('paint', UNIT.box, DEEP_PINK, [wall - 0.116, 0.165, -0.115], [0, 0, 0], [0.004, 0.030, 0.090]);
  neonBar(b, 'A', [wall - 0.118, 0.181, -0.165], [wall - 0.118, 0.181, 0.045], 0.0032);
  addPaw(b, 'paint', DARK, [wall - 0.117, 0.163, 0.012], [0, -Math.PI * 0.5, 0], 0.013);
  // 水冷管：一粉一青，从水冷头弯到顶部冷排
  for (const [which, z0, z1] of [['A', -0.112, -0.03], ['B', -0.078, 0.02]]) {
    const curve = new THREE.CatmullRomCurve3([
      new THREE.Vector3(wall - 0.030, 0.332, z0), new THREE.Vector3(wall - 0.075, 0.372, z0 + 0.01),
      new THREE.Vector3(wall - 0.080, 0.392, (z0 + z1) / 2), new THREE.Vector3(wall - 0.050, 0.412, z1)
    ]);
    b.add(`neon${which}`, new THREE.TubeGeometry(curve, 14, 0.0052, 6, false), W);
  }
  // 底仓液体玻璃罐与右侧三联风扇框
  b.add('paint', UNIT.box, 0xf3ebff, [wall - 0.05, 0.082, -0.075], [0, 0, 0], [0.085, 0.060, 0.170]);
  neonBar(b, 'B', [wall - 0.094, 0.082, -0.15], [wall - 0.094, 0.082, 0.0], 0.004);
  FAN_Y.forEach((y, i) => {
    b.add('paint', UNIT.box, DARKER, [wall - 0.012, y, FAN_Z], [0, 0, 0], [0.020, 0.121, 0.121]);
    neonRing(b, i % 2 ? 'B' : 'A', [wall - 0.024, y, FAN_Z], [0, Math.PI * 0.5, 0], 0.053, 0.0042);
    b.add('paint', UNIT.cyl, 0xf3ebff, [wall - 0.026, y, FAN_Z], [0, 0, Math.PI * 0.5], [0.013, 0.012, 0.013]);
  });
  // 顶部猫耳与全息投影座
  for (const s of [-1, 1]) {
    b.add('paint', UNIT.tri, SHELL, [-0.02, h + 0.032, s * 0.130], [0, Math.PI * 0.5, 0], [0.052, 0.062, 0.030]);
    neonPath(b, s < 0 ? 'A' : 'B', [[-0.037, h + 0.010, s * 0.130 - 0.040], [-0.037, h + 0.058, s * 0.130], [-0.037, h + 0.010, s * 0.130 + 0.040]], 0.003);
  }
  b.add('paint', UNIT.cyl, SHELL, [0, h + 0.012, 0], [0, 0, 0], [0.040, 0.012, 0.040]);
  neonRing(b, 'B', [0, h + 0.019, 0], [Math.PI * 0.5, 0, 0], 0.032, 0.003);
  b.add('haloA', new THREE.CylinderGeometry(0.075, 0.028, 0.10, 20, 1, true), W, [0, h + 0.070, 0]);
}

function fanBladeGeometry() {

  const kit = createBatcher({ blade: { mat: null } });
  for (let i = 0; i < 7; i++) {
    const a = (i / 7) * Math.PI * 2;
    kit.add('blade', UNIT.box, i % 2 ? 0xe9dcff : 0xffd9ec, [0, Math.cos(a) * 0.030, Math.sin(a) * 0.030], [a, 0.55, 0], [0.003, 0.040, 0.019]);
  }
  const holder = new THREE.Group();
  kit.build(holder);
  return holder.children[0].geometry;
}

/** 照镜子动作的小镜子，移到桌子左前角（点它仍触发臭美） */
function addMirror(b, topY) {
  b.hot('vanity_mirror', () => {
    b.at([-0.455, topY, 0.185], [0, -0.45, 0], 0.55, () => {
      b.add('paint', new THREE.CylinderGeometry(0.055, 0.068, 0.018, 16), SHELL, [0, 0.009, 0]);
      b.add('paint', UNIT.cyl, SHELL, [0, 0.065, 0], [0, 0, 0], [0.011, 0.11, 0.011]);
      b.add('paint', new THREE.TorusGeometry(0.125, 0.016, 8, 30), PINK, [0, 0.245, 0]);
      b.add('paint', new THREE.CircleGeometry(0.12, 26), DARK, [0, 0.245, 0.006]);
      b.add('mirror', new THREE.CircleGeometry(0.118, 26), W, [0, 0.245, -0.006], [0, Math.PI, 0]);
      neonRing(b, 'A', [0, 0.245, -0.014], [0, 0, 0], 0.112, 0.005);
      addPaw(b, 'neonA', W, [0, 0.245, 0.010], null, 0.046);
      for (const s of [-1, 1]) b.add('paint', UNIT.cone, PINK, [s * 0.082, 0.372, 0], [0, 0, -s * 0.5], [0.034, 0.062, 0.016]);
      addBow(b, 'fabric', DEEP_PINK, 0xffe2a0, [0, 0.382, 0.012], null, 0.034);
    });
  });
}

/** 返回需要单独动的部件；其余全部并入卧室合批 */
export function addGamingDesk(b, { topY, parent, materials, lightBarMat }) {
  b.hot('desk', () => {
    addDeskFrame(b, topY);
    addMonitor(b, topY);
    addMouse(b, topY);
  });
  addMirror(b, topY);

  // 屏幕挂灯：点它开关灯，亮度由房间灯光逻辑渐变
  const lightBar = new THREE.Mesh(new THREE.BoxGeometry(0.34, 0.016, 0.024), lightBarMat);
  lightBar.position.set(0.12, topY + 0.500, 0.146);
  lightBar.userData.shadowRole = 'none';
  lightBar.userData.interactTarget = 'lamp';
  parent.add(lightBar);

  // 键盘要跟随不同模型的臂长前后移动，独立成组
  const keyboard = new THREE.Group();
  keyboard.name = 'GamingKeyboard';
  keyboard.position.set(0.02, topY, -0.083);
  keyboard.rotation.y = -0.14;
  const kb = createBatcher(materials);
  kb.hot('desk', () => addKeyboard(kb));
  kb.build(keyboard);
  parent.add(keyboard);

  // 机箱：落地立在桌子右前方的发光底座上，玻璃斜对镜头
  const baseH = 0.17;
  const casePos = [1.30, baseH, 0.56];
  const caseScale = 1.55;
  const caseYaw = 0.62;
  b.hot('desk', () => b.at([casePos[0], 0, casePos[2]], [0, caseYaw, 0], 1, () => {
    b.add('paint', UNIT.box, SHELL, [0, 0.030, 0], [0, 0, 0], [0.42, 0.060, 0.70]);
    b.add('paint', UNIT.box, DARKER, [0, 0.085, 0], [0, 0, 0], [0.36, 0.056, 0.64]);
    b.add('paint', UNIT.box, SHELL, [0, 0.140, 0], [0, 0, 0], [0.42, 0.054, 0.70]);
    neonPath(b, 'A', [[0.186, 0.085, 0.326], [-0.186, 0.085, 0.326], [-0.186, 0.085, 0]], 0.008);
    neonPath(b, 'B', [[-0.186, 0.085, 0], [-0.186, 0.085, -0.326]], 0.008);
  }));
  b.hot('desk', () => b.at(casePos, [0, caseYaw, 0], caseScale, () => addCase(b)));
  const caseRig = new THREE.Group();
  caseRig.position.set(...casePos);
  caseRig.rotation.y = caseYaw;
  caseRig.scale.setScalar(caseScale);
  parent.add(caseRig);
  const bladeGeo = fanBladeGeometry();
  const fans = FAN_Y.map((y) => {
    const fan = new THREE.Mesh(bladeGeo, materials.paint.mat);
    fan.position.set(CASE.w * 0.5 - 0.038, y, FAN_Z);
    fan.userData.shadowRole = 'none';
    caseRig.add(fan);
    return fan;
  });
  const hologram = new THREE.Group();
  hologram.position.set(0, CASE.h + 0.105, 0);
  const holo = createBatcher(materials);
  neonCat(holo, 'B', 'A', [0, 0, 0], 0.044, 0.0022);
  holo.build(hologram);
  caseRig.add(hologram);

  // 桌下地面柔光
  const glowTex = createUnderglowTexture();
  const underglowMat = new THREE.MeshBasicMaterial({ map: glowTex, transparent: true, opacity: 0.6, depthWrite: false, blending: THREE.AdditiveBlending });
  if (glowTex) {
    const glow = new THREE.Mesh(new THREE.PlaneGeometry(3.3, 1.9), underglowMat);
    glow.rotation.x = -Math.PI * 0.5;
    glow.position.set(0.42, 0.012, 0.15);
    glow.userData.shadowRole = 'none';
    parent.add(glow);
  }

  const pinkA = new THREE.Color(0xff62c8);
  const pinkB = new THREE.Color(0xb56bff);
  const cyanA = new THREE.Color(0x52e8ff);
  const cyanB = new THREE.Color(0x6f9bff);
  /** 灯色在粉↔紫、青↔蓝之间缓慢流动；关灯后保留六成亮度当夜灯 */
  function update(simTime, dtSec, level) {
    const k = 0.6 + 0.4 * level;
    const t = 0.5 + 0.5 * Math.sin(simTime * 0.9);
    materials.neonA.mat.color.lerpColors(pinkA, pinkB, t).multiplyScalar(k);
    materials.neonB.mat.color.lerpColors(cyanA, cyanB, 1 - t).multiplyScalar(k);
    materials.haloA.mat.color.copy(materials.neonA.mat.color);
    materials.haloB.mat.color.copy(materials.neonB.mat.color);
    underglowMat.opacity = 0.42 * k + 0.08 * t;
    for (const fan of fans) fan.rotation.x += dtSec * 7.0;
    hologram.rotation.y = simTime * 0.8;
    hologram.position.y = CASE.h + 0.105 + Math.sin(simTime * 1.6) * 0.006;
  }
  return { keyboard, update };
}

/** 桌后灯墙：蜂窝灯板 + 猫爪灯牌（局部 z=0 为墙面，朝 +Z） */
export function addNeonWall(b) {
  const hex = new THREE.CylinderGeometry(1, 1, 1, 6).rotateX(Math.PI * 0.5);
  const R = 0.150;
  const dx = R * Math.sqrt(3) * 1.04;
  const dy = R * 1.5 * 1.04;
  // [列, 行, 灯色]；错落排布，留出中间的猫爪灯牌
  const cells = [[-1, 0, 'A'], [0, 0, 'A'], [1, 0, 'B'], [2, 0, 'B'], [-1.5, 1, 'A'], [1.5, 1, 'B'], [2.5, 1, 'B'], [-1, 2, 'A'], [2, 2, 'B'], [-2.5, 1, 'A']];
  for (const [cx, cy, which] of cells) {
    const p = [cx * dx, cy * dy];
    b.add(`halo${which}`, hex, W, [p[0], p[1], 0.006], [0, 0, 0], [R * 1.10, R * 1.10, 0.004]);
    b.add(`neon${which}`, hex, W, [p[0], p[1], 0.012], [0, 0, 0], [R * 0.97, R * 0.97, 0.012]);
    b.add('paint', hex, (cx + cy) % 1 ? 0xffe9f4 : SHELL, [p[0], p[1], 0.022], [0, 0, 0], [R * 0.90, R * 0.90, 0.018]);
  }
  b.at([0, dy * 1.32, 0.03], null, 1, () => {
    b.add('paint', UNIT.cyl, DARKER, [0, 0, -0.008], [Math.PI * 0.5, 0, 0], [0.205, 0.022, 0.205]);
    neonRing(b, 'B', [0, 0, 0.006], [0, 0, 0], 0.186, 0.006);
    addPaw(b, 'neonA', W, [0, -0.005, 0.010], null, 0.112);
  });
}

/** 赛博款材质；与卧室合批器共用同一张材质表 */
export function createGamingMaterials() {
  const neon = () => ({ mat: new THREE.MeshBasicMaterial({ vertexColors: true }), shadow: 'none' });
  const halo = () => ({
    mat: new THREE.MeshBasicMaterial({ vertexColors: true, transparent: true, opacity: 0.26, depthWrite: false, blending: THREE.AdditiveBlending, side: THREE.DoubleSide }),
    shadow: 'none'
  });
  return {
    neonA: neon(),
    neonB: neon(),
    haloA: halo(),
    haloB: halo(),
    glass: { mat: new THREE.MeshBasicMaterial({ vertexColors: true, transparent: true, opacity: 0.10, depthWrite: false }), shadow: 'none' },
    screen: { mat: new THREE.MeshBasicMaterial({ map: createScreenTexture() }), shadow: 'none' }
  };
}

/** 电竞椅：坐面顶 Y=0.475，靠背在 -Z 侧。靠背和坐垫之间留空，尾巴从这里伸出去；不做扶手，袖子会穿 */
export function addGamingChair(b) {
  b.hot('desk', () => {
    b.add('fabric', puff(0.44, 0.10, 0.42, 0.045), SHELL, [0, 0.425, 0]);
    b.add('fabric', puff(0.27, 0.03, 0.34, 0.014), DEEP_PINK, [0, 0.463, 0.01]);
    for (const s of [-1, 1]) neonBar(b, s < 0 ? 'A' : 'B', [s * 0.223, 0.415, -0.17], [s * 0.223, 0.415, 0.17]);
    b.at([0, 0.45, -0.235], [-0.13, 0, 0], 1, () => {
      for (const s of [-1, 1]) b.add('paint', UNIT.box, SHADE, [s * 0.13, 0.08, -0.005], [0, 0, 0], [0.034, 0.24, 0.022]);
      b.at([0, 0.14, 0], null, 1, () => {
        b.add('fabric', catBoardGeometry(0.46, 0.44, 0.115, 0.055, 0.05, 0.014), PINK, [0, 0, -0.025]);
        b.add('fabric', puff(0.27, 0.34, 0.05, 0.022), DEEP_PINK, [0, 0.22, 0.022]);
        b.add('fabric', puff(0.24, 0.10, 0.06, 0.028), SHELL, [0, 0.42, 0.030]);
        addPaw(b, 'neonA', W, [0, 0.25, -0.058], [0, Math.PI, 0], 0.07);
        for (const s of [-1, 1]) neonBar(b, s < 0 ? 'A' : 'B', [s * 0.236, 0.03, 0], [s * 0.236, 0.42, 0]);
      });
    });
    b.add('paint', UNIT.cyl, SHADE, [0, 0.24, 0], [0, 0, 0], [0.026, 0.30, 0.026]);
    neonRing(b, 'B', [0, 0.20, 0], [Math.PI * 0.5, 0, 0], 0.030, 0.004);
    for (let i = 0; i < 5; i++) {
      const a = (i / 5) * Math.PI * 2 + 0.3;
      b.add('paint', UNIT.box, SHELL, [Math.cos(a) * 0.11, 0.075, Math.sin(a) * 0.11], [0, -a, -0.12], [0.21, 0.028, 0.040]);
      b.add('paint', UNIT.ball, DEEP_PINK, [Math.cos(a) * 0.205, 0.028, Math.sin(a) * 0.205], [0, 0, 0], 0.028);
    }
  });
}
