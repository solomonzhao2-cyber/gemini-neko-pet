// 客厅大件：转角猫耳沙发、壁炉、猫爬架、书墙（书架 + 影音柜）、茶几、圆凳。全部走合批器，坐高与占地沿用原锚点。
import * as THREE from 'three';
import { UNIT, addBow, addPaw, addPlush, catBoardGeometry, circlePath, heartGeometry, ruffleGeometry, starGeometry, puff
} from './vrm_bedroom_kit.js';

export const CREAM = 0xfff6ea;
export const PEACH = 0xf9d3b4;
export const CARAMEL = 0xe2a878;
export const SAGE = 0xb5d1b0;
export const ROSE = 0xf5b5b0;
export const WOOD = 0xe9c39b;
export const DARK_WOOD = 0xbf8b64;
const W = 0xffffff;
const INK = 0x5b4250;

/** 搭在扶手上的毯子：沿 xy 剖面线铺开、沿 z 拉宽，边缘带轻微波浪 */
function drapeGeometry(profile, z0, z1) {
  const nz = 12;
  const position = [];
  const uv = [];
  const index = [];
  profile.forEach(([x, y], i) => {
    for (let j = 0; j <= nz; j++) {
      const t = j / nz;
      const wave = Math.sin(t * Math.PI * 5) * 0.006 * Math.abs(i / (profile.length - 1) - 0.5) * 2;
      position.push(x + Math.sign(x) * wave, y, z0 + (z1 - z0) * t);
      uv.push(t * 2, i * 0.3);
      if (i < profile.length - 1 && j < nz) {
        const a = i * (nz + 1) + j;
        index.push(a, a + 1, a + nz + 1, a + 1, a + nz + 2, a + nz + 1);
      }
    }
  });
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.Float32BufferAttribute(position, 3));
  geo.setAttribute('uv', new THREE.Float32BufferAttribute(uv, 2));
  geo.setIndex(index);
  geo.computeVertexNormals();
  return geo;
}

function addEars(b, key, fur, inner, x, y, z, r, tilt = 0.22) {
  for (const s of [-1, 1]) {
    b.add(key, UNIT.cone, fur, [s * x, y, z], [0, 0, -s * tilt], [r, r * 1.35, r * 0.6]);
    b.add(key, UNIT.cone, inner, [s * x, y - r * 0.08, z + r * 0.26], [0, 0, -s * tilt], [r * 0.6, r * 0.9, r * 0.4]);
  }
}

/** 猫耳靠垫，正面朝 +Z，带眯眯眼 */
function addCatPillow(b, pillow, fur, inner, pos, rot) {
  b.at(pos, rot, 1, () => {
    b.add('plush', pillow(0.32, 0.27, 0.135), fur);
    addEars(b, 'plush', fur, inner, 0.092, 0.142, 0, 0.052);
    for (const s of [-1, 1]) {
      b.add('paint', new THREE.TorusGeometry(0.022, 0.0042, 5, 10, Math.PI), INK, [s * 0.058, 0.006, 0.064]);
      b.add('paint', UNIT.bead, ROSE, [s * 0.092, -0.03, 0.052], [0, 0, 0], [0.018, 0.011, 0.008]);
    }
    b.add('paint', UNIT.bead, 0xe88a86, [0, -0.018, 0.070], [0, 0, 0], [0.010, 0.007, 0.006]);
  });
}

/** 转角沙发：坐面顶 Y=0.415，全宽 2.12；局部 x=0 是猫娘坐的中间位，贵妃榻在 -x 侧向前伸到 z=1.02 */
export function addSofa(b, { pillow }) {
  const BODY = 0xa9c9a8;
  b.hot('sofa', () => {
    for (const [x, z] of [[-0.94, -0.26], [0.94, -0.26], [0.94, 0.26], [-0.94, 0.90], [-0.46, 0.90]]) {
      b.add('wood', new THREE.CylinderGeometry(0.036, 0.026, 0.11, 12), DARK_WOOD, [x, 0.055, z]);
    }
    b.add('fabric', puff(2.00, 0.24, 0.70, 0.09), BODY, [0, 0.205, 0]);
    b.add('fabric', puff(0.70, 0.24, 1.34, 0.09), BODY, [-0.70, 0.205, 0.33]);
    b.add('fabric', puff(0.62, 0.15, 1.24, 0.068), CREAM, [-0.655, 0.340, 0.34]);
    for (const x of [0, 0.62]) b.add('fabric', puff(0.625, 0.15, 0.64, 0.068), CREAM, [x, 0.340, 0.04]);
    for (const x of [-0.64, 0, 0.64]) {
      b.add('fabric', puff(0.70, 0.52, 0.21, 0.10), BODY, [x, 0.55, -0.285], [-0.06, 0, 0]);
      b.add('fabric', puff(0.58, 0.31, 0.10, 0.05), CREAM, [x, 0.575, x ? -0.205 : -0.225], [-0.12, 0, 0]);
      b.add('gold', UNIT.bead, W, [x, 0.60, x ? -0.155 : -0.176], [0, 0, 0], [0.013, 0.013, 0.007]);
    }
    for (const s of [-1, 1]) {
      b.add('fabric', puff(0.21, 0.40, 0.72, 0.104), BODY, [s * 0.955, 0.365, 0.005]);
      addPaw(b, 'paint', CREAM, [s * 0.955, 0.40, 0.364], null, 0.052);
    }
    addEars(b, 'fabric', BODY, ROSE, 0.80, 0.855, -0.30, 0.125, 0.16);
    addCatPillow(b, pillow, CARAMEL, 0xffe3cc, [-0.74, 0.555, -0.070], [-0.24, 0.30, 0.10]);
    addCatPillow(b, pillow, 0xfff4e6, ROSE, [-0.47, 0.545, -0.040], [-0.28, 0.12, -0.06]);
    addCatPillow(b, pillow, ROSE, 0xfff1ea, [0.66, 0.555, -0.075], [-0.24, -0.30, -0.10]);
    // 贵妃榻尾搭着的格子毯和一本翻开的书
    b.add('cloth', drapeGeometry([[-1.055, 0.20], [-1.050, 0.36], [-0.985, 0.424], [-0.80, 0.427], [-0.55, 0.427], [-0.36, 0.424], [-0.335, 0.36], [-0.335, 0.18]], 0.56, 0.90), 0xf6d9a8);
    for (const z of [0.62, 0.73, 0.84]) b.add('paint', UNIT.box, 0xe8a58c, [-0.67, 0.430, z], [0, 0, 0], [0.56, 0.003, 0.018]);
    b.at([-0.66, 0.424, 0.36], [0, 0.4, 0], 1, () => {
      for (const s of [-1, 1]) b.add('paint', UNIT.box, 0xfffaf0, [s * 0.062, 0.014, 0], [0, 0, s * 0.10], [0.120, 0.012, 0.165]);
      b.add('paint', UNIT.box, 0xd98f6b, [0, 0.004, 0], [0, 0, 0], [0.262, 0.006, 0.178]);
    });
    // 右扶手上的针织毯和流苏
    const cx = 0.955;
    const arc = [[cx - 0.112, 0.40], [cx - 0.112, 0.46]];
    for (let i = 0; i <= 8; i++) {
      const a = Math.PI * (1 - i / 8);
      arc.push([cx + Math.cos(a) * 0.112, 0.461 + Math.sin(a) * 0.112]);
    }
    arc.push([cx + 0.112, 0.40], [cx + 0.114, 0.27]);
    b.add('cloth', drapeGeometry(arc, -0.10, 0.22), 0xfff0cf);
    for (let i = 0; i < 9; i++) b.add('fabric', UNIT.bead, CARAMEL, [cx + 0.116, 0.252, -0.09 + i * 0.0375], [0, 0, 0], [0.007, 0.024, 0.007]);
  });
}

/** 猫耳壁炉：局部 z=0 贴墙、朝 +Z，宽 1.40；火苗走 fire 材质单独闪烁 */
export function addFireplace(b, { slab }) {
  const BRICK = [0xfff1e2, 0xfbe3cf, 0xf6d8c2];
  // 炉膛两侧与上方的浅色砖
  const brick = (x, y, w) => b.add('paint', UNIT.box, BRICK[Math.abs(Math.round(x * 17 + y * 31)) % 3], [x, y, 0.150], [0, 0, 0], [w - 0.012, 0.088, 0.300]);
  b.add('paint', UNIT.box, 0xe3c4ae, [0, 0.52, 0.140], [0, 0, 0], [1.22, 1.04, 0.280]);
  for (let r = 0; r < 10; r++) {
    const y = 0.115 + r * 0.100;
    if (r < 6) for (const s of [-1, 1]) {
      if (r % 2) brick(s * 0.505, y, 0.21);
      else { brick(s * 0.4525, y, 0.105); brick(s * 0.5575, y, 0.105); }
    } else for (let i = 0; i < 6 + (r % 2); i++) {
      const w = 1.22 / 6;
      const edge = r % 2 && (i === 0 || i === 6);
      brick(r % 2 ? (edge ? (i ? 1 : -1) * (0.61 - w / 4) : -0.61 + i * w) : -0.61 + (i + 0.5) * w, y, edge ? w / 2 : w);
    }
  }
  // 炉膛：深色内壁盖住中间的砖面，前沿一圈暖木框
  b.add('paint', UNIT.box, 0x5a3b38, [0, 0.35, 0.170], [0, 0, 0], [0.80, 0.58, 0.270]);
  b.add('fire', UNIT.box, 0x8a3a24, [0, 0.33, 0.306], [0, 0, 0], [0.72, 0.50, 0.002]);
  for (const s of [-1, 1]) b.add('wood', UNIT.box, WOOD, [s * 0.405, 0.35, 0.312], [0, 0, 0], [0.045, 0.62, 0.030]);
  b.add('wood', UNIT.box, WOOD, [0, 0.665, 0.312], [0, 0, 0], [0.855, 0.050, 0.030]);
  for (const s of [-1, 1]) {
    b.add('wood', UNIT.cone, WOOD, [s * 0.30, 0.745, 0.312], [0, 0, -s * 0.12], [0.075, 0.125, 0.018]);
    b.add('paint', UNIT.cone, ROSE, [s * 0.30, 0.735, 0.324], [0, 0, -s * 0.12], [0.042, 0.080, 0.012]);
  }
  addPaw(b, 'gold', W, [0, 0.755, 0.306], null, 0.046);
  // 木柴与火苗
  b.add('wood', slab(1.36, 0.52, 0.050, 0.06), 0xd9b08c, [0, 0.0, 0.27]);
  for (const [x, y, z, r] of [[-0.10, 0.105, 0.345, 0.10], [0.12, 0.105, 0.360, -0.14], [0.01, 0.165, 0.350, 0.30]]) {
    b.add('wood', UNIT.cyl, DARK_WOOD, [x, y, z], [0, r, Math.PI * 0.5], [0.036, 0.36, 0.036]);
  }
  const flame = new THREE.LatheGeometry([[0, 0], [0.72, 0.16], [1, 0.42], [0.78, 0.78], [0.38, 1.18], [0, 1.6]].map(([x, y]) => new THREE.Vector2(x, y)), 10);
  for (const [x, h, w] of [[-0.17, 0.110, 0.060], [-0.05, 0.175, 0.078], [0.09, 0.145, 0.070], [0.20, 0.085, 0.048]]) {
    b.add('fire', flame, 0xff8f45, [x, 0.165, 0.335], [0, 0, x * -0.3], [w, h, w * 0.45]);
    b.add('fire', flame, 0xffd673, [x + 0.004, 0.170, 0.352], [0, 0, x * -0.3], [w * 0.56, h * 0.62, w * 0.35]);
  }
  // 壁炉台：蜡烛、小猫、绿植、相框
  b.add('wood', slab(1.44, 0.40, 0.055, 0.03), WOOD, [0, 1.05, 0.185]);
  b.add('wood', UNIT.box, DARK_WOOD, [0, 1.035, 0.175], [0, 0, 0], [1.30, 0.035, 0.33]);
  const Y = 1.106;
  for (const [x, h] of [[-0.58, 0.13], [-0.49, 0.085], [0.40, 0.10]]) {
    b.add('gold', UNIT.cyl, W, [x, Y + 0.006, 0.22], [0, 0, 0], [0.038, 0.012, 0.038]);
    b.add('paint', UNIT.cyl, 0xfff6ea, [x, Y + 0.012 + h / 2, 0.22], [0, 0, 0], [0.024, h, 0.024]);
    b.add('fire', flame, 0xffcf6e, [x, Y + 0.016 + h, 0.22], [0, 0, 0], [0.009, 0.022, 0.009]);
  }
  addPlush(b, 'cat', { fur: 0xfffaf0, inner: 0xffd9cf, bow: 0xe58f86 }, [0.54, Y, 0.19], -0.15, 0.24);
  addPotPlant(b, [-0.34, Y, 0.17], 1.2, SAGE, 0.6);
  // 旁边一筐木柴
  b.at([0.86, 0, 0.24], null, 1, () => {
    b.add('wood', new THREE.CylinderGeometry(0.150, 0.125, 0.22, 18), 0xe6c79f, [0, 0.11, 0]);
    for (const [x, z, r] of [[-0.05, 0.02, 0.10], [0.05, -0.02, -0.12], [0.0, 0.06, 0.02], [0.02, -0.07, 0.16]]) {
      b.add('wood', UNIT.cyl, DARK_WOOD, [x, 0.26, z], [r, 0, r], [0.032, 0.24, 0.032]);
      b.add('paint', UNIT.cyl, 0xf6dcb8, [x - Math.sin(r) * 0.121, 0.26 + Math.cos(r) * 0.119, z + Math.sin(r) * 0.121], [r, 0, r], [0.028, 0.004, 0.028]);
    }
  });
}

/** 蜷着睡觉的小猫，直径约 0.3 */
function addSleepingKitten(b, fur, belly, pos, yaw, scale) {
  b.at(pos, [0, yaw, 0], scale, () => {
    b.add('plush', UNIT.ball, fur, [0, 0.062, -0.01], [0, 0, 0], [0.135, 0.075, 0.110]);
    b.add('plush', UNIT.ball, fur, [0.075, 0.070, 0.070], [0, 0, -0.12], [0.066, 0.056, 0.056]);
    b.add('plush', UNIT.ball, belly, [0.080, 0.056, 0.110], [0, 0, 0], [0.030, 0.021, 0.021]);
    b.at([0.075, 0.118, 0.070], [0, 0.1, -0.12], 1, () => addEars(b, 'plush', fur, ROSE, 0.038, 0.006, 0, 0.024));
    for (const s of [-1, 1]) b.add('paint', new THREE.TorusGeometry(0.011, 0.0026, 5, 8, Math.PI), INK, [0.077 + s * 0.029, 0.070, 0.122], [0, s * 0.25, Math.PI]);
    b.add('paint', UNIT.bead, 0xe88a86, [0.080, 0.066, 0.131], [0, 0, 0], [0.006, 0.0045, 0.004]);
    b.add('plush', new THREE.TorusGeometry(0.115, 0.024, 8, 16, Math.PI * 0.8), fur, [-0.01, 0.028, 0.0], [Math.PI * 0.5, 0, Math.PI * 0.42]);
    for (const x of [-0.05, 0, 0.05]) b.add('plush', UNIT.ball, 0xdf9a5c, [x - 0.02, 0.112, -0.01], [0, 0, 0], [0.011, 0.026, 0.070]);
  });
}

/** 猫爬架：底座小屋 → 中层圆台 → 顶层猫窝，高约 1.35，占地 0.56×0.46 */
export function addCatTree(b, { slab }) {
  const post = (x, z, y0, y1) => {
    b.add('wood', UNIT.cyl, 0xe6c79f, [x, (y0 + y1) / 2, z], [0, 0, 0], [0.042, y1 - y0, 0.042]);
    for (let y = y0 + 0.025; y < y1; y += 0.035) b.add('wood', UNIT.cyl, 0xcda276, [x, y, z], [0, 0, 0], [0.0455, 0.013, 0.0455]);
  };
  const tray = (x, y, z, r) => {
    b.add('fabric', UNIT.cyl, PEACH, [x, y, z], [0, 0, 0], [r, 0.05, r]);
    b.add('fabric', new THREE.TorusGeometry(r - 0.012, 0.034, 8, 24), CREAM, [x, y + 0.036, z], [Math.PI * 0.5, 0, 0]);
  };
  b.add('fabric', slab(0.56, 0.46, 0.05, 0.10), PEACH);
  b.add('fabric', puff(0.36, 0.34, 0.34, 0.09), CREAM, [0.07, 0.22, 0]);
  b.add('paint', UNIT.ball, 0x7a5748, [0.07, 0.205, 0.158], [0, 0, 0], [0.105, 0.110, 0.020]);
  b.add('fabric', new THREE.TorusGeometry(0.108, 0.013, 8, 24), CARAMEL, [0.07, 0.205, 0.172]);
  for (const s of [-1, 1]) b.add('glowB', UNIT.bead, 0xfff3b8, [0.07 + s * 0.034, 0.215, 0.178], [0, 0, 0], [0.012, 0.015, 0.004]);
  b.at([0.07, 0, 0.05], null, 1, () => addEars(b, 'fabric', CREAM, ROSE, 0.115, 0.425, 0, 0.058));
  post(-0.19, -0.06, 0.05, 0.68);
  post(0.16, -0.12, 0.39, 1.14);
  tray(-0.12, 0.70, 0.0, 0.18);
  tray(0.09, 1.16, -0.04, 0.215);
  b.add('plush', UNIT.ball, CREAM, [0.09, 1.175, -0.04], [0, 0, 0], [0.185, 0.030, 0.185]);
  addSleepingKitten(b, 0xf6c08a, 0xfff6ea, [0.08, 1.185, -0.03], 0.35, 1.18);
  // 中层小鱼靠枕、垂下来的毛球
  b.add('plush', UNIT.ball, 0x9cc7d8, [-0.13, 0.775, 0.0], [0, 0.4, 0.12], [0.092, 0.050, 0.042]);
  b.add('plush', UNIT.cone, 0x9cc7d8, [-0.228, 0.768, 0.040], [0, 0.4, -Math.PI * 0.5], [0.045, 0.062, 0.018]);
  b.add('paint', UNIT.bead, INK, [-0.066, 0.795, 0.020], [0, 0, 0], 0.008);
  b.add('gold', UNIT.cyl, W, [0.235, 1.03, 0.08], [0, 0, 0], [0.003, 0.24, 0.003]);
  b.add('plush', UNIT.ball, ROSE, [0.235, 0.885, 0.08], [0, 0, 0], 0.036);
}

const BOOKS = [0xd98f6b, 0xf2cf8d, 0x9dbf9a, 0xf0b0a6, 0x8fb4c9, 0xfff0d8, 0xc7a3c9, 0xe6b98a];
export function addBooks(b, x, y, z, n, seed, lean = true) {
  let cx = x;
  for (let i = 0; i < n; i++) {
    const w = 0.024 + ((i * 3 + seed) % 4) * 0.006;
    const h = 0.19 + ((i * 5 + seed * 3) % 5) * 0.022;
    const tilt = lean && i === n - 1 ? 0.20 : 0;
    const px = cx + w / 2 + (tilt ? h * 0.10 : 0);
    b.at([px, y + h / 2, z], [0, 0, tilt], 1, () => {
      b.add('paint', UNIT.box, BOOKS[(i * 3 + seed) % BOOKS.length], [0, 0, 0], [0, 0, 0], [w, h, 0.17]);
      b.add('gold', UNIT.box, W, [0, h * 0.28, 0.0855], [0, 0, 0], [w * 0.92, 0.010, 0.002]);
      if (i % 2) b.add('paint', UNIT.box, CREAM, [0, -h * 0.12, 0.0855], [0, 0, 0], [w * 0.6, h * 0.24, 0.002]);
    });
    cx += w + 0.003;
  }
}
function addBookStack(b, x, y, z, n, seed) {
  for (let i = 0; i < n; i++) {
    b.add('paint', UNIT.box, BOOKS[(i * 2 + seed) % BOOKS.length], [x, y + 0.015 + i * 0.031, z], [0, (i % 3 - 1) * 0.12, 0], [0.20 - i * 0.012, 0.028, 0.15]);
  }
  return y + n * 0.031;
}
export function addPotPlant(b, pos, scale, potColor, seed = 0) {
  b.at(pos, [0, seed, 0], scale, () => {
    b.add('paint', new THREE.CylinderGeometry(0.060, 0.044, 0.085, 16), potColor, [0, 0.0425, 0]);
    b.add('paint', UNIT.cyl, 0x7b5a46, [0, 0.083, 0], [0, 0, 0], [0.052, 0.006, 0.052]);
    for (let i = 0; i < 13; i++) {
      const a = i * 2.4;
      const r = 0.018 + (i % 4) * 0.014;
      b.add('plush', UNIT.ball, i % 2 ? 0x7dba8b : 0x9ccf9c, [Math.cos(a) * r * 1.3, 0.115 + (i % 5) * 0.020, Math.sin(a) * r * 1.3], [Math.sin(a) * 0.7, 0, -Math.cos(a) * 0.7], [0.022, 0.044, 0.012]);
    }
  });
}

/** 猫耳书架：1.04 宽、主体高 1.96，五层全部摆满 */
export function addBookcase(b, { slab }) {
  const Wd = 1.04;
  const H = 1.96;
  const D = 0.36;
  const heart = heartGeometry();
  const star = starGeometry();
  for (const s of [-1, 1]) b.add('wood', UNIT.box, WOOD, [s * (Wd / 2 - 0.018), H / 2, 0], [0, 0, 0], [0.036, H, D]);
  b.add('paint', UNIT.box, 0xffe9d2, [0, H / 2, -D / 2 + 0.01], [0, 0, 0], [Wd - 0.02, H - 0.02, 0.018]);
  const shelfY = [0.06, 0.465, 0.87, 1.275, 1.68];
  for (const y of [...shelfY, H]) b.add('wood', UNIT.box, WOOD, [0, y, 0], [0, 0, 0], [Wd, 0.032, D]);
  for (const y of shelfY.slice(1)) b.add('glowA', UNIT.box, 0xffe3ae, [0, y - 0.020, 0.150], [0, 0, 0], [0.94, 0.006, 0.010]);
  b.add('wood', catBoardGeometry(1.06, 0.03, 0.17, 0.09, 0.03), WOOD, [0, H + 0.012, 0.150]);
  b.add('gold', heart, W, [0, H + 0.080, 0.180], [0, 0, 0], [0.030, 0.028, 0.022]);
  for (const s of [-1, 1]) b.add('paint', UNIT.cone, ROSE, [s * 0.435, H + 0.125, 0.172], [0, 0, -s * 0.12], [0.036, 0.085, 0.008]);
  const y = shelfY.map((v) => v + 0.016);
  // 底层：两只带爪印的收纳抽屉
  for (const s of [-1, 1]) {
    b.add('fabric', puff(0.45, 0.31, 0.29, 0.04), s < 0 ? PEACH : SAGE, [s * 0.242, y[0] + 0.157, 0.012]);
    addPaw(b, 'paint', CREAM, [s * 0.242, y[0] + 0.17, 0.158], null, 0.050);
  }
  // 二层：书、小熊、地球仪
  addBooks(b, -0.475, y[1], 0.01, 11, 1);
  addPlush(b, 'bear', { fur: 0xe6b88c, inner: 0xfff1dd, bow: 0xe58f86 }, [0.10, y[1], 0.04], 0.1, 0.29);
  b.add('gold', UNIT.cyl, W, [0.36, y[1] + 0.012, 0.03], [0, 0, 0], [0.055, 0.020, 0.055]);
  b.add('gold', new THREE.TorusGeometry(0.098, 0.006, 6, 20, Math.PI * 1.1), W, [0.36, y[1] + 0.135, 0.03], [0, 0, -1.9]);
  b.add('paint', UNIT.ball, 0x8cc3d6, [0.36, y[1] + 0.135, 0.03], [0, 0, 0], 0.085);
  for (const [dx, dy, r] of [[-0.03, 0.03, 0.040], [0.035, -0.015, 0.034], [-0.01, -0.05, 0.022]]) b.add('paint', UNIT.ball, 0xa9d39a, [0.36 + dx, y[1] + 0.135 + dy, 0.095 - r * 0.35], [0, 0, 0], [r, r * 0.8, 0.014]);
  // 三层：横放书堆上的小猫、相机、绿植、书
  const top = addBookStack(b, -0.34, y[2], 0.03, 4, 2);
  addPlush(b, 'cat', { fur: 0xfffaf0, inner: 0xffd9cf, bow: 0x8fbf98 }, [-0.34, top, 0.03], 0.15, 0.21);
  b.add('paint', puff(0.135, 0.090, 0.060, 0.018), 0xf2a593, [-0.10, y[2] + 0.046, 0.06]);
  b.add('paint', UNIT.cyl, CREAM, [-0.10, y[2] + 0.046, 0.098], [Math.PI * 0.5, 0, 0], [0.033, 0.030, 0.033]);
  b.add('paint', UNIT.cyl, INK, [-0.10, y[2] + 0.046, 0.114], [Math.PI * 0.5, 0, 0], [0.022, 0.004, 0.022]);
  addPotPlant(b, [0.075, y[2], 0.03], 1.35, CREAM, 0.4);
  addBooks(b, 0.19, y[2], 0.01, 8, 5);
  // 四层：书、水晶球、兔子
  addBooks(b, -0.475, y[3], 0.01, 8, 3);
  b.add('paint', UNIT.cyl, DARK_WOOD, [-0.085, y[3] + 0.020, 0.04], [0, 0, 0], [0.062, 0.040, 0.062]);
  b.add('glass', UNIT.ball, 0xdff2ff, [-0.085, y[3] + 0.110, 0.04], [0, 0, 0], 0.078);
  b.add('plush', UNIT.ball, W, [-0.085, y[3] + 0.060, 0.04], [0, 0, 0], [0.056, 0.022, 0.056]);
  b.add('plush', UNIT.cone, 0x7dba8b, [-0.085, y[3] + 0.115, 0.04], [0, 0, 0], [0.030, 0.080, 0.030]);
  addPlush(b, 'bunny', { fur: 0xffe3d6, inner: W, bow: 0x9dbf9a }, [0.12, y[3], 0.04], -0.1, 0.30);
  addBooks(b, 0.27, y[3], 0.01, 6, 6);
  // 五层：星星罐、小奖杯、闹钟、书
  b.add('glass', UNIT.cyl, 0xe6f4ff, [-0.39, y[4] + 0.075, 0.04], [0, 0, 0], [0.056, 0.15, 0.056]);
  b.add('wood', UNIT.cyl, DARK_WOOD, [-0.39, y[4] + 0.160, 0.04], [0, 0, 0], [0.048, 0.024, 0.048]);
  for (let i = 0; i < 9; i++) b.add('glowB', star, [0xffe39a, 0xffc4b0, 0xd7f0c0][i % 3], [-0.39 + Math.cos(i * 2.4) * 0.026, y[4] + 0.022 + i * 0.0125, 0.04 + Math.sin(i * 2.4) * 0.026], [i, i * 2, 0], [0.017, 0.017, 0.012]);
  addBooks(b, -0.29, y[4], 0.01, 7, 0);
  b.add('gold', new THREE.CylinderGeometry(0.044, 0.018, 0.075, 14), W, [0.05, y[4] + 0.110, 0.04]);
  b.add('gold', UNIT.cyl, W, [0.05, y[4] + 0.050, 0.04], [0, 0, 0], [0.008, 0.060, 0.008]);
  b.add('wood', UNIT.box, DARK_WOOD, [0.05, y[4] + 0.013, 0.04], [0, 0, 0], [0.072, 0.026, 0.072]);
  addPaw(b, 'paint', W, [0.05, y[4] + 0.116, 0.080], null, 0.020);
  b.add('paint', UNIT.cyl, ROSE, [0.20, y[4] + 0.068, 0.04], [Math.PI * 0.5, 0, 0], [0.060, 0.044, 0.060]);
  b.add('paint', UNIT.cyl, CREAM, [0.20, y[4] + 0.068, 0.063], [Math.PI * 0.5, 0, 0], [0.048, 0.006, 0.048]);
  b.add('paint', UNIT.box, INK, [0.20, y[4] + 0.082, 0.068], [0, 0, 0], [0.004, 0.030, 0.002]);
  b.add('paint', UNIT.box, INK, [0.211, y[4] + 0.068, 0.068], [0, 0, 0], [0.024, 0.004, 0.002]);
  for (const s of [-1, 1]) b.add('gold', UNIT.ball, W, [0.20 + s * 0.036, y[4] + 0.128, 0.04], [0, 0, 0], [0.021, 0.017, 0.017]);
  addPotPlant(b, [0.37, y[4], 0.03], 1.25, PEACH, 1.2);
  // 柜顶：垂藤盆栽与帽盒
  addPotPlant(b, [-0.20, H + 0.016, -0.03], 1.9, SAGE, 0);
  b.add('paint', UNIT.cyl, PEACH, [0.20, H + 0.091, -0.05], [0, 0, 0], [0.125, 0.15, 0.125]);
  b.add('paint', UNIT.cyl, CREAM, [0.20, H + 0.176, -0.05], [0, 0, 0], [0.132, 0.034, 0.132]);
  addBow(b, 'fabric', 0xe58f86, 0xffe2a0, [0.20, H + 0.215, -0.02], [-0.5, 0, 0], 0.062);
}

export function addTableShell(b, { slab }) {
  b.add('wood', slab(1.00, 0.56, 0.036, 0.25), WOOD, [0, 0.334, 0]);
  b.add('wood', slab(0.88, 0.44, 0.030, 0.20), DARK_WOOD, [0, 0.306, 0]);
  b.add('wood', slab(0.74, 0.36, 0.018, 0.16), WOOD, [0, 0.120, 0]);
  for (const [x, z] of [[-0.32, -0.15], [0.32, -0.15], [-0.32, 0.15], [0.32, 0.15]]) {
    b.add('wood', new THREE.CylinderGeometry(0.030, 0.020, 0.31, 12), WOOD, [x, 0.155, z], [z * 0.7, 0, -x * 0.26]);
  }
  addBookStack(b, -0.12, 0.138, 0, 3, 4);
  // 下层一团毛线
  b.add('plush', UNIT.ball, ROSE, [0.15, 0.190, 0.02], [0, 0, 0], 0.052);
  for (const r of [0, 0.9, 1.8]) b.add('paint', new THREE.TorusGeometry(0.0525, 0.0028, 5, 20), 0xe39590, [0.15, 0.190, 0.02], [r, r * 0.7, 0]);
}

/** 猫爪杯：杯口有猫耳，杯身印爪垫 */
export function addPawMug(b, color, pad, pos, yaw, scale = 1) {
  b.at(pos, [0, yaw, 0], scale, () => {
    b.add('paint', new THREE.CylinderGeometry(0.034, 0.029, 0.066, 18), color, [0, 0.033, 0]);
    b.add('paint', UNIT.cyl, 0x8a5a44, [0, 0.0645, 0], [0, 0, 0], [0.029, 0.004, 0.029]);
    b.add('paint', new THREE.TorusGeometry(0.0325, 0.0032, 6, 20), color, [0, 0.066, 0], [Math.PI * 0.5, 0, 0]);
    addEars(b, 'paint', color, pad, 0.021, 0.076, 0.022, 0.013, 0.15);
    addPaw(b, 'paint', pad, [0, 0.032, 0.032], null, 0.017);
    b.add('paint', new THREE.TorusGeometry(0.018, 0.0055, 7, 14, Math.PI), color, [0.031, 0.034, 0], [0, 0, -Math.PI * 0.5]);
  });
}

/** 茶几桌面：猫爪杯一对、小猫夜灯、点心盘、花瓶（y=桌面） */
export function addTableTop(b, y) {
  addPawMug(b, 0xfff4e6, 0xf09c94, [-0.10, y, 0.075], 0.1, 1.12);
  addPawMug(b, 0xf7bfae, 0xfff4e6, [0.055, y, -0.085], 2.7, 1.12);
  b.hot('lamp', () => {
    b.add('wood', UNIT.cyl, DARK_WOOD, [-0.27, y + 0.009, -0.015], [0, 0, 0], [0.060, 0.018, 0.060]);
    b.at([-0.27, y + 0.018, -0.015], [0, 0.25, 0], 1, () => {
      b.add('shade', UNIT.ball, 0xfff3dc, [0, 0.040, 0], [0, 0, 0], [0.052, 0.045, 0.048]);
      b.add('shade', UNIT.ball, 0xfff3dc, [0, 0.100, 0.004], [0, 0, 0], [0.043, 0.037, 0.038]);
      for (const s of [-1, 1]) {
        b.add('shade', UNIT.cone, 0xfff3dc, [s * 0.024, 0.140, 0.004], [0, 0, -s * 0.22], [0.015, 0.024, 0.010]);
        b.add('paint', UNIT.bead, INK, [s * 0.015, 0.102, 0.041], [0, 0, 0], [0.0042, 0.0055, 0.003]);
        b.add('paint', UNIT.bead, ROSE, [s * 0.026, 0.092, 0.036], [0, 0, 0], [0.006, 0.004, 0.003]);
      }
    });
  });
  b.at([0.205, y, 0.045], null, 1, () => {
    b.add('paint', UNIT.cyl, CREAM, [0, 0.005, 0], [0, 0, 0], [0.088, 0.010, 0.088]);
    b.add('gold', new THREE.TorusGeometry(0.087, 0.0028, 5, 28), W, [0, 0.010, 0], [Math.PI * 0.5, 0, 0]);
    b.add('paint', UNIT.cyl, 0xf8d6a6, [-0.028, 0.030, -0.018], [0, 0, 0], [0.034, 0.040, 0.034]);
    b.add('paint', UNIT.cyl, 0xfffaf2, [-0.028, 0.054, -0.018], [0, 0, 0], [0.036, 0.010, 0.036]);
    b.add('paint', UNIT.ball, 0xe85d68, [-0.028, 0.070, -0.018], [0, 0, 0], [0.013, 0.015, 0.013]);
    [[0.042, -0.026, 0xffc2b8], [0.050, 0.018, 0xf6dc9c], [0.012, 0.046, 0xbcd9b4]].forEach(([x, z, c]) => {
      for (const dy of [0.016, 0.031]) b.add('paint', UNIT.cyl, c, [x, dy, z], [0, 0, 0], [0.020, 0.010, 0.020]);
      b.add('paint', UNIT.cyl, CREAM, [x, 0.0235, z], [0, 0, 0], [0.018, 0.007, 0.018]);
    });
  });
  b.add('paint', new THREE.CylinderGeometry(0.016, 0.030, 0.080, 14), SAGE, [0.335, y + 0.040, -0.050]);
  [[0, 0.135, 0, 0xffd9cf], [-0.026, 0.115, 0.012, 0xffe7a8], [0.024, 0.118, -0.010, 0xf5b5b0]].forEach(([x, h, z, c]) => {
    b.add('paint', UNIT.cyl, 0x7dba8b, [0.335 + x * 0.5, y + h * 0.72, -0.050 + z * 0.5], [0, 0, -x * 6], [0.0026, 0.06, 0.0026]);
    for (let k = 0; k < 5; k++) b.add('paint', UNIT.bead, c, [0.335 + x + Math.cos(k * 1.257) * 0.011, y + h, -0.050 + z + Math.sin(k * 1.257) * 0.011], [0, 0, 0], [0.010, 0.007, 0.010]);
    b.add('paint', UNIT.bead, 0xf7c767, [0.335 + x, y + h + 0.004, -0.050 + z], [0, 0, 0], 0.007);
  });
}

/** 书桌椅：坐面顶 Y=0.475，猫耳木靠背在 -Z 侧，靠背和坐垫之间留空给尾巴 */
export function addDeskChair(b) {
  b.hot('desk', () => {
    b.add('fabric', puff(0.44, 0.11, 0.42, 0.052), CREAM, [0, 0.420, 0]);
    b.add('wood', UNIT.box, WOOD, [0, 0.350, 0], [0, 0, 0], [0.40, 0.035, 0.38]);
    for (const x of [-1, 1]) for (const z of [-1, 1]) {
      b.add('wood', new THREE.CylinderGeometry(0.020, 0.014, 0.35, 10), DARK_WOOD, [x * 0.170, 0.175, z * 0.160]);
    }
    b.at([0, 0.36, -0.215], [-0.13, 0, 0], 1, () => {
      for (const s of [-1, 1]) b.add('wood', UNIT.cyl, DARK_WOOD, [s * 0.165, 0.14, 0], [0, 0, 0], [0.016, 0.30, 0.016]);
      b.add('wood', catBoardGeometry(0.46, 0.38, 0.11, 0.055, 0.032), WOOD, [0, 0.24, -0.016]);
      b.add('fabric', puff(0.33, 0.28, 0.05, 0.024), PEACH, [0, 0.43, 0.026]);
    });
  });
}

/** 影音书柜：1.50 宽，与猫耳书架拼成整面书墙；下层抽屉、中层猫耳小电视、上层书。返回画面挂点（局部坐标） */
export function addMediaCabinet(b, { slab }) {
  const Wd = 1.50;
  const H = 1.96;
  const D = 0.36;
  for (const s of [-1, 1]) b.add('wood', UNIT.box, WOOD, [s * (Wd / 2 - 0.018), H / 2, 0], [0, 0, 0], [0.036, H, D]);
  b.add('paint', UNIT.box, 0xffe9d2, [0, H / 2, -D / 2 + 0.01], [0, 0, 0], [Wd - 0.02, H - 0.02, 0.018]);
  for (const y of [0.06, 0.518, 1.20, 1.58, H]) b.add('wood', UNIT.box, WOOD, [0, y, 0], [0, 0, 0], [Wd, 0.032, D]);
  for (const y of [1.20, 1.58]) b.add('glowA', UNIT.box, 0xffe3ae, [0, y - 0.020, 0.150], [0, 0, 0], [1.40, 0.006, 0.010]);
  b.add('wood', catBoardGeometry(1.52, 0.03, 0.17, 0.09, 0.03), WOOD, [0, H + 0.012, 0.150]);
  for (const s of [-1, 1]) b.add('paint', UNIT.cone, ROSE, [s * 0.665, H + 0.125, 0.172], [0, 0, -s * 0.12], [0.036, 0.085, 0.008]);
  for (const x of [-0.48, 0, 0.48]) {
    b.add('paint', slab(0.45, 0.016, 0.40, 0.02), x ? CREAM : SAGE, [x, 0.090, 0.180]);
    addPaw(b, 'gold', W, [x, 0.33, 0.198], null, 0.024);
  }
  addBooks(b, -0.70, 1.216, 0.01, 12, 2);
  addPotPlant(b, [-0.16, 1.216, 0.03], 1.35, PEACH, 0.9);
  addPlush(b, 'bunny', { fur: 0xfffaf0, inner: ROSE, bow: 0x9dbf9a }, [0.05, 1.216, 0.04], 0.1, 0.27);
  addBooks(b, 0.21, 1.216, 0.01, 12, 7);
  addBooks(b, -0.70, 1.596, 0.01, 9, 4);
  addPlush(b, 'cat', { fur: 0x6b6076, inner: 0xf3e3d6, bow: 0xf2cf8d }, [-0.24, 1.596, 0.04], 0.15, 0.27);
  addBooks(b, -0.05, 1.596, 0.01, 11, 0);
  // 唱片：立着露出半张
  for (const [x, c] of [[0.47, 0xe8a58c], [0.60, 0x9cc7d8]]) {
    b.add('paint', UNIT.box, c, [x, 1.726, 0.05], [-0.10, 0, 0], [0.22, 0.22, 0.010]);
    b.add('paint', UNIT.cyl, INK, [x, 1.726, 0.058], [Math.PI * 0.5 - 0.10, 0, 0], [0.080, 0.006, 0.080]);
    b.add('gold', UNIT.cyl, W, [x, 1.726, 0.063], [Math.PI * 0.5 - 0.10, 0, 0], [0.026, 0.004, 0.026]);
  }
  addPotPlant(b, [0.42, H + 0.016, -0.03], 1.9, CREAM, 0.5);
  const Y = 0.534;
  b.add('paint', puff(0.66, 0.47, 0.30, 0.085), PEACH, [-0.12, Y + 0.255, -0.02]);
  b.at([-0.12, 0, -0.02], null, 1, () => addEars(b, 'paint', PEACH, ROSE, 0.215, Y + 0.525, 0, 0.082, 0.18));
  b.add('paint', puff(0.50, 0.37, 0.03, 0.045), INK, [-0.165, Y + 0.260, 0.126]);
  for (const [i, c] of [CARAMEL, SAGE].entries()) b.add('paint', UNIT.cyl, c, [0.148, Y + 0.33 - i * 0.075, 0.132], [Math.PI * 0.5, 0, 0], [0.024, 0.024, 0.024]);
  for (let i = 0; i < 4; i++) b.add('paint', UNIT.box, CARAMEL, [0.148, Y + 0.19 - i * 0.018, 0.130], [0, 0, 0], [0.050, 0.006, 0.006]);
  b.add('paint', puff(0.20, 0.050, 0.14, 0.02), CREAM, [0.40, Y + 0.026, 0.02]);
  b.add('paint', puff(0.095, 0.028, 0.055, 0.014), SAGE, [0.37, Y + 0.015, 0.145], [0, 0.4, 0]);
  addPlush(b, 'cat', { fur: 0xf6c08a, inner: 0xfff1df, bow: 0x8fbf98 }, [0.43, Y + 0.050, -0.03], -0.35, 0.27);
  addBooks(b, -0.70, Y, 0.01, 5, 6, false);
  return { pos: [-0.165, Y + 0.260, 0.1425], size: [0.43, 0.30] };
}
