// 卧室公主床：床头靠墙的整张大床（猫耳床头 + 皇冠纱帘 + 铺开的被子 + 抱枕玩偶）
// 局部坐标：原点在床头墙根中点，+Z 指向床尾，-X 是猫娘坐的那条长边（x=-HALF_W）
import * as THREE from 'three';
import { UNIT, addBow, addPlush, catBoardGeometry, circlePath, heartGeometry, ruffleGeometry, starGeometry } from './vrm_bedroom_kit.js';

const CREAM = 0xfffaf6;
const PINK = 0xfbcfe1;
const DEEP_PINK = 0xf49dbe;
const LILAC = 0xd9c6fa;
const GOLD = 0xffffff; // gold 材质自带颜色，顶点色保持白

// 尺寸依据：她站直约 1.5m，枕头玩偶占掉床头 0.8m，剩下的空床面也要躺得下
export const BED = { halfW: 0.80, length: 2.42 };
const CROWN = { y: 1.98, z: 0.34, r: 0.32 };
const WALL_GAP = 0.05;
const DRAPE_HALF_ANGLE = 2.25;

/** 纱帘曲面上一点：s∈[-1,1] 左前→后→右前，v∈[0,1] 上→下 */
function drapePoint(s, v) {
  const a = s * DRAPE_HALF_ANGLE;
  const topX = Math.sin(a) * CROWN.r;
  const topZ = CROWN.z - Math.cos(a) * CROWN.r;
  const e = Math.sign(s) * Math.pow(Math.abs(Math.sin(s * Math.PI * 0.5)), 0.72);
  const footX = e * (BED.halfW + 0.14);
  const footZ = WALL_GAP + 0.46 * Math.pow(Math.abs(s), 3.2);
  const spread = Math.pow(Math.min(1, v * 1.25), 0.82);
  const fold = Math.sin(s * 34) * (0.008 + 0.022 * v);
  const x = topX + (footX - topX) * spread + Math.sin(a) * fold;
  const z = topZ + (footZ - topZ) * spread - Math.cos(a) * fold;
  return new THREE.Vector3(x, CROWN.y + (0.07 - CROWN.y) * v, Math.max(z, WALL_GAP));
}

function drapeGeometry() {
  const nu = 110;
  const nv = 10;
  const position = [];
  const uv = [];
  const index = [];
  for (let i = 0; i <= nu; i++) {
    for (let j = 0; j <= nv; j++) {
      const p = drapePoint((i / nu) * 2 - 1, j / nv);
      position.push(p.x, p.y, p.z);
      uv.push(i / nu, j / nv);
      if (i < nu && j < nv) {
        const a = i * (nv + 1) + j;
        index.push(a, a + nv + 1, a + 1, a + 1, a + nv + 1, a + nv + 2);
      }
    }
  }
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.Float32BufferAttribute(position, 3));
  geo.setAttribute('uv', new THREE.Float32BufferAttribute(uv, 2));
  geo.setIndex(index);
  geo.computeVertexNormals();
  return geo;
}

/** 枕头外侧那只和两只小玩偶单独成组（loose），睡觉时要放平 / 让位 */
export const PILLOW_HOME = { pos: [-0.39, 0.535, 0.285], rotX: -0.62 };

export function addPrincessBed(b, { slab, pillow, loose }) {
  const heart = heartGeometry(0.4, 0.18, 10);
  const star = starGeometry();
  const { halfW, length } = BED;
  const midZ = length * 0.5;

  b.hot('sofa', () => {
    // 床箱 + 床裙（长边外沿停在 halfW-0.01，不碰垂落的小腿）
    b.add('paint', slab(halfW * 2 - 0.13, length - 0.14, 0.16, 0.05), CREAM, [0, 0.08, midZ]);
    const hem = halfW - 0.022;
    const skirt = [[-hem, 0.10], [-hem, length - 0.07], [hem, length - 0.07], [hem, 0.10]];
    b.add('cloth', ruffleGeometry(skirt, 0.265, 0.045, { amp: 0.009, pitch: 0.11, flare: 0.004 }), PINK);

    // 猫耳弧形高床头：奶白外框 + 樱粉软包 + 珍珠扣
    b.add('paint', catBoardGeometry(halfW * 2 + 0.12, 0.76, 0.31, 0.17, 0.05), CREAM, [0, 0.20, 0.075]);
    b.add('fabric', catBoardGeometry(halfW * 2 - 0.04, 0.66, 0.265, 0.15, 0.035, 0.022), PINK, [0, 0.25, 0.115]);
    for (const s of [-1, 1]) {
      b.add('fabric', UNIT.cone, DEEP_PINK, [s * (halfW - 0.105), 1.085, 0.148], [0, 0, -s * 0.12], [0.052, 0.12, 0.012]);
    }
    for (let row = 0; row < 3; row++) {
      const n = row % 2 ? 6 : 5;
      for (let i = 0; i < n; i++) {
        b.add('paint', UNIT.bead, 0xfff3f8, [(i - (n - 1) / 2) * 0.26, 0.64 + row * 0.12, 0.158], [0, 0, 0], [0.013, 0.013, 0.008]);
      }
    }
    b.add('gold', heart, GOLD, [0, 1.135, 0.125], [0, 0, 0], [0.055, 0.05, 0.04]);

    // 低矮床尾板：一眼看出床头床尾，又不挡猫娘
    b.add('paint', catBoardGeometry(halfW * 2 + 0.08, 0.38, 0.12, 0.07, 0.045), CREAM, [0, 0.10, length]);
    b.add('fabric', catBoardGeometry(halfW * 2 - 0.12, 0.25, 0.10, 0.06, 0.02, 0.012), PINK, [0, 0.17, length + 0.028]);
    b.add('gold', heart, GOLD, [0, 0.345, length + 0.052], [0, 0, 0], [0.045, 0.041, 0.03]);
    for (const s of [-1, 1]) b.add('gold', UNIT.ball, GOLD, [s * halfW, 0.055, length], [0, 0, 0], [0.035, 0.05, 0.035]);

    // 床垫 + 铺开的被子（被面顶 0.415m = 猫娘坐高）+ 枕侧翻折边
    b.add('fabric', slab(halfW * 2 - 0.075, length - 0.17, 0.15, 0.06), CREAM, [0, 0.24, midZ + 0.02]);
    // 被子单独成组：睡觉时由盖在身上的那床顶替，床上始终只有一床
    const q = loose.quilt;
    q.hot('sofa', () => {
      q.add('quilt', slab(halfW * 2 - 0.005, length - 0.85, 0.045, 0.05), 0xffffff, [0, 0.37, (length + 0.73) * 0.5]);
      q.add('fabric', slab(halfW * 2 + 0.002, 0.20, 0.052, 0.04), 0xfff4fa, [0, 0.372, 0.80]);
      // 被子两侧垂边（床垫必须比它窄 1cm 以上，否则波浪边会被床垫切成锯齿）
      const side = halfW + 0.002;
      for (const s of [-1, 1]) {
        const path = s < 0 ? [[-side, 0.72], [-side, length - 0.065]] : [[side, length - 0.065], [side, 0.72]];
        q.add('quiltHang', ruffleGeometry(path, 0.41, 0.195, { amp: 0.005, pitch: 0.13, scallop: 0.022, flare: 0.0 }), 0xffffff);
      }
    });

    // 两只并排大枕头 + 爱心、星星抱枕
    loose.pillow.hot('sofa', () => loose.pillow.add('plush', pillow(0.66, 0.40, 0.17), CREAM, [0, 0, 0], [0, 0.05, 0]));
    b.add('plush', pillow(0.66, 0.40, 0.17), LILAC, [0.39, 0.535, 0.285], [-0.62, -0.05, 0]);
    b.add('plush', heart, DEEP_PINK, [0.04, 0.535, 0.44], [-0.45, 0.1, 0.06], [0.135, 0.125, 0.10]);
    b.add('plush', star, 0xffe6a6, [0.34, 0.52, 0.45], [-0.42, -0.1, 0.12], [0.13, 0.13, 0.17]);

    // 玩偶贴着枕头排一行，别往床中间摆，否则床又显短
    loose.pals.hot('sofa', () => {
      addPlush(loose.pals, 'bunny', { fur: 0xfff7ee, inner: 0xffd3e2, bow: 0xb79df2 }, [-0.52, 0.402, 0.50], 0.0, 0.36);
      addPlush(loose.pals, 'cat', { fur: 0xcdbdf2, inner: 0xffd3e2, bow: 0xffb3cc }, [-0.20, 0.402, 0.52], 0.0, 0.25);
    });
    addPlush(b, 'bear', { fur: 0xe9c5a0, inner: 0xfff0dc, bow: DEEP_PINK }, [0.60, 0.402, 0.52], -0.2, 0.38);
  });

  // 皇冠纱帘（不设点击热区，别挡住点床和点猫娘）
  b.add('sheer', drapeGeometry(), 0xffe9f3);
  const ring = new THREE.TorusGeometry(CROWN.r, 0.014, 8, 40);
  b.add('gold', ring, GOLD, [0, CROWN.y + 0.01, CROWN.z], [Math.PI * 0.5, 0, 0]);
  b.at([0, 0, CROWN.z], null, 1, () => {
    b.add('clothSoft', ruffleGeometry(circlePath(CROWN.r + 0.008), CROWN.y + 0.02, CROWN.y - 0.10, { amp: 0.012, pitch: 0.095, scallop: 0.03, flare: 0.018 }), PINK);
    b.add('clothSoft', new THREE.ConeGeometry(CROWN.r, 0.24, 28, 1, true), CREAM, [0, CROWN.y + 0.13, 0]);
    b.add('gold', UNIT.cyl, GOLD, [0, 2.68, 0], [0, 0, 0], [0.005, 0.90, 0.005]);
    b.add('gold', star, GOLD, [0, CROWN.y + 0.30, 0], [0, 0, 0], [0.065, 0.065, 0.06]);
    for (let i = 0; i < 8; i++) {
      const a = (i / 8) * Math.PI * 2;
      b.add('gold', UNIT.cone, GOLD, [Math.sin(a) * CROWN.r, CROWN.y + 0.055, Math.cos(a) * CROWN.r], [0, 0, 0], [0.018, 0.07, 0.018]);
      b.add('paint', UNIT.bead, 0xfff3f8, [Math.sin(a) * CROWN.r, CROWN.y + 0.098, Math.cos(a) * CROWN.r], [0, 0, 0], 0.013);
    }
    addBow(b, 'fabric', DEEP_PINK, 0xffe2a0, [0, CROWN.y - 0.03, CROWN.r + 0.05], null, 0.105);
  });

  // 顺着纱帘褶子垂下的星星灯串
  for (let line = 0; line < 8; line++) {
    const s = -0.98 + (line / 7) * 1.96;
    for (let k = 0; k < 8; k++) {
      const v = 0.10 + k * 0.088 + (line % 2) * 0.044;
      if (Math.abs(s) < 0.75 && v > 0.42) continue; // 床头板后面看不见，不浪费
      const p = drapePoint(s, v);
      b.add((line + k) % 2 ? 'glowA' : 'glowB', k % 3 === 1 ? star : UNIT.bead, 0xffffff,
        [p.x, p.y, p.z + 0.022], [0, 0, 0], k % 3 === 1 ? [0.021, 0.021, 0.02] : 0.0105);
    }
  }
}
