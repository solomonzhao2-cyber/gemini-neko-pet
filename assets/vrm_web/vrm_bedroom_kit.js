// =========================================================================
// 卧室造型工具箱：把几百个小零件按「材质 + 点击热区」合并成少量网格（顶点色上色），
// 让家具可以做得很精细，而绘制批次与阴影批次反而更少。
// =========================================================================
import * as THREE from 'three';
import { mergeGeometries } from 'three/addons/utils/BufferGeometryUtils.js';
import { createNormalExtrudeOutlineMaterial } from './vrm_fx.js';

const TAU = Math.PI * 2;

/** 统一属性布局（position/normal/uv/color + index），否则不同来源的几何体无法合并 */
function normalizeGeometry(src, color, matrix) {
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', src.attributes.position.clone());
  geo.setAttribute('normal', src.attributes.normal.clone());
  const count = src.attributes.position.count;
  geo.setAttribute('uv', src.attributes.uv ? src.attributes.uv.clone() : new THREE.BufferAttribute(new Float32Array(count * 2), 2));
  if (src.index) {
    geo.setIndex(Array.from(src.index.array));
  } else {
    geo.setIndex(Array.from({ length: count }, (_, i) => i));
  }
  const c = new THREE.Color(color);
  const colors = new Float32Array(count * 3);
  for (let i = 0; i < count; i++) c.toArray(colors, i * 3);
  geo.setAttribute('color', new THREE.BufferAttribute(colors, 3));
  geo.applyMatrix4(matrix);
  return geo;
}

/**
 * 合批器。at() 进入子坐标系，add() 登记零件，build() 一次性产出合并网格。
 * materials: { key: { mat, shadow?: 'none' | 'receiverOnly', outline?: 描边宽度 } }
 */
export function createBatcher(materials) {
  const buckets = new Map();
  const stack = [new THREE.Matrix4()];
  let target = null;

  function add(key, geo, color, pos = [0, 0, 0], rot = [0, 0, 0], scale = 1) {
    if (!materials[key]) throw new Error(`[bedroom] 未登记的材质 ${key}`);
    const s = Array.isArray(scale) ? scale : [scale, scale, scale];
    const local = new THREE.Matrix4().compose(
      new THREE.Vector3(...pos),
      new THREE.Quaternion().setFromEuler(new THREE.Euler(...rot)),
      new THREE.Vector3(...s)
    );
    const id = `${key}|${target || ''}`;
    if (!buckets.has(id)) buckets.set(id, { key, target, list: [] });
    buckets.get(id).list.push(normalizeGeometry(geo, color, local.premultiply(stack[stack.length - 1])));
  }

  function at(pos, rot, scale, fn) {
    const m = new THREE.Matrix4().compose(
      new THREE.Vector3(...pos),
      new THREE.Quaternion().setFromEuler(new THREE.Euler(...(rot || [0, 0, 0]))),
      new THREE.Vector3(scale, scale, scale)
    );
    stack.push(stack[stack.length - 1].clone().multiply(m));
    fn();
    stack.pop();
  }

  /** 该段零件归属的点击热区（sofa / desk / lamp / vanity_mirror） */
  function hot(name, fn) {
    const prev = target;
    target = name;
    fn();
    target = prev;
  }

  function build(parent) {
    for (const { key, target: hit, list } of buckets.values()) {
      const spec = materials[key];
      const geo = mergeGeometries(list);
      if (!geo) throw new Error(`[bedroom] 合并失败 ${key}`);
      const mesh = new THREE.Mesh(geo, spec.mat);
      mesh.name = `Bedroom_${key}_${hit || 'decor'}`;
      if (spec.shadow) mesh.userData.shadowRole = spec.shadow;
      if (hit) mesh.userData.interactTarget = hit;
      if (spec.outline) {
        const shell = new THREE.Mesh(geo, createNormalExtrudeOutlineMaterial(0x7d6278, spec.outline, 0.5));
        shell.userData.isOutlineShell = true;
        shell.userData.shadowRole = 'none';
        mesh.add(shell);
      }
      parent.add(mesh);
    }
    buckets.clear();
  }

  return { add, at, hot, build };
}

// ---- 可复用单位几何（合并时会克隆，本体不上传显存） ----
export const UNIT = {
  ball: new THREE.SphereGeometry(1, 12, 9),
  bead: new THREE.SphereGeometry(1, 6, 5),
  cyl: new THREE.CylinderGeometry(1, 1, 1, 16),
  cone: new THREE.ConeGeometry(1, 1, 12),
  box: new THREE.BoxGeometry(1, 1, 1),
  bar: new THREE.CylinderGeometry(1, 1, 1, 6), // 细灯条，半径 1 高 1
  tri: new THREE.CylinderGeometry(0, 1, 1, 4).rotateY(Math.PI / 4) // 四棱锥，机械风猫耳
};

function extrude(shape, depth, bevel, curveSegments = 12) {
  const geo = new THREE.ExtrudeGeometry(shape, {
    depth, bevelEnabled: bevel > 0, bevelThickness: bevel, bevelSize: bevel, bevelSegments: 2, curveSegments
  });
  geo.translate(0, 0, -depth * 0.5);
  return geo;
}

/** 半径 1 的圆润五角星 */
export function starGeometry(depth = 0.3) {
  const s = new THREE.Shape();
  for (let i = 0; i <= 10; i++) {
    const a = (i / 10) * TAU + Math.PI * 0.5;
    const r = i % 2 ? 0.5 : 0.95;
    if (i) s.lineTo(Math.cos(a) * r, Math.sin(a) * r);
    else s.moveTo(Math.cos(a) * r, Math.sin(a) * r);
  }
  return extrude(s, depth, 0.1);
}

/** 宽约 2 的爱心 */
export function heartGeometry(depth = 0.4, bevel = 0.18, curveSegments = 5) {
  const s = new THREE.Shape();
  s.moveTo(0, -0.85);
  s.bezierCurveTo(-0.35, -0.5, -0.95, -0.1, -0.95, 0.36);
  s.bezierCurveTo(-0.95, 0.9, -0.22, 1.0, 0, 0.48);
  s.bezierCurveTo(0.22, 1.0, 0.95, 0.9, 0.95, 0.36);
  s.bezierCurveTo(0.95, -0.1, 0.35, -0.5, 0, -0.85);
  return extrude(s, depth, bevel, curveSegments);
}

/** 外径 1 的弯月 */
export function crescentGeometry(depth = 0.22) {
  const s = new THREE.Shape();
  s.absarc(0, 0, 1, Math.PI * 0.32, Math.PI * 1.68, false);
  s.absarc(0.42, 0, 0.843, Math.PI * 1.596, Math.PI * 0.404, true);
  return extrude(s, depth, 0.05, 28);
}

/** 圆鼓鼓的软包：各边都倒成大圆角的长方体，中心在原点 */
export function puff(w, h, d, r) {
  const N = 7;
  const geo = new THREE.BoxGeometry(1, 1, 1, N, N, N);
  const half = [w / 2, h / 2, d / 2];
  const pos = geo.attributes.position;
  const nor = geo.attributes.normal;
  const p = new THREE.Vector3();
  const inner = new THREE.Vector3();
  for (let i = 0; i < pos.count; i++) {
    for (let a = 0; a < 3; a++) {
      const k = Math.round((pos.getComponent(i, a) + 0.5) * N);
      const side = k * 2 < N ? -1 : 1;
      const t = 1 - Math.min(k, N - k) / ((N - 1) / 2);
      const rr = Math.min(r, half[a]);
      inner.setComponent(a, side * (half[a] - rr));
      p.setComponent(a, side * t);
    }
    p.normalize();
    nor.setXYZ(i, p.x, p.y, p.z);
    pos.setXYZ(i, ...[0, 1, 2].map((a) => inner.getComponent(a) + p.getComponent(a) * Math.min(r, half[a])));
  }
  return geo;
}

/**
 * 猫耳弧顶板：两侧带猫耳、中间微拱（床头板 / 衣柜顶饰共用）。底边 y=0，侧高 sideH。
 */
export function catBoardGeometry(w, sideH, earH, archH, depth, bevel = 0.012) {
  const h = w * 0.5;
  const s = new THREE.Shape();
  s.moveTo(-h, 0);
  s.lineTo(h, 0);
  s.lineTo(h, sideH);
  s.quadraticCurveTo(h * 0.97, sideH + earH * 0.7, h * 0.86, sideH + earH);
  s.quadraticCurveTo(h * 0.70, sideH + earH * 0.80, h * 0.50, sideH + archH * 0.72);
  s.quadraticCurveTo(0, sideH + archH * 1.28, -h * 0.50, sideH + archH * 0.72);
  s.quadraticCurveTo(-h * 0.70, sideH + earH * 0.80, -h * 0.86, sideH + earH);
  s.quadraticCurveTo(-h * 0.97, sideH + earH * 0.7, -h, sideH);
  s.closePath();
  return extrude(s, depth, bevel, 14);
}

/**
 * 荷叶边：沿折线 path([x,z]...) 垂下的褶皱布条，下摆呈扇贝弧。
 * WHY-NOT: path 必须「从外面看由左到右」，反了法线朝里，阴影偏移会让整条布自阴影发黑。
 */
export function ruffleGeometry(path, topY, botY, { amp = 0.012, pitch = 0.09, scallop = 0.018, flare = 0.01 } = {}) {
  const pts = path.map(([x, z]) => new THREE.Vector2(x, z));
  const seg = [0];
  for (let i = 1; i < pts.length; i++) seg.push(seg[i - 1] + pts[i].distanceTo(pts[i - 1]));
  const total = seg[seg.length - 1];
  const nu = Math.max(8, Math.round((total / pitch) * 5));
  const nv = 2;
  const position = [];
  const uv = [];
  const index = [];
  for (let i = 0; i <= nu; i++) {
    const d = (i / nu) * total;
    let k = 1;
    while (k < seg.length - 1 && seg[k] < d) k++;
    const f = (d - seg[k - 1]) / Math.max(1e-6, seg[k] - seg[k - 1]);
    const dir = pts[k].clone().sub(pts[k - 1]).normalize();
    const p = pts[k - 1].clone().lerp(pts[k], f);
    const wave = Math.sin((d / pitch) * TAU);
    const dip = Math.abs(Math.sin((d / pitch) * Math.PI * 0.5)) * scallop;
    for (let j = 0; j <= nv; j++) {
      const v = j / nv;
      const off = wave * amp * (0.25 + 0.75 * v) + flare * v;
      position.push(p.x + dir.y * off * -1, topY + (botY - dip - topY) * v, p.y + dir.x * off);
      uv.push(d * 3, v);
      if (i < nu && j < nv) {
        const a = i * (nv + 1) + j;
        index.push(a, a + 1, a + nv + 1, a + 1, a + nv + 2, a + nv + 1);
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

/** 首尾相接的圆形路径，给圆凳、灯罩、床幔皇冠的荷叶边用 */
export function circlePath(r, n = 32) {
  // 反向绕行让荷叶边朝外鼓
  return Array.from({ length: n + 1 }, (_, i) => [Math.cos(-(i / n) * TAU) * r, Math.sin(-(i / n) * TAU) * r]);
}

/** 蝴蝶结（宽约 2 单位），默认朝 +Z */
export function addBow(b, key, color, knotColor, pos, rot, scale) {
  b.at(pos, rot, scale, () => {
    for (const s of [-1, 1]) {
      b.add(key, UNIT.ball, color, [s * 0.52, 0.06, 0], [0, 0, s * 0.3], [0.5, 0.34, 0.2]);
      b.add(key, UNIT.ball, color, [s * 0.32, -0.52, -0.04], [0, 0, s * 0.42], [0.14, 0.46, 0.08]);
    }
    b.add(key, UNIT.ball, knotColor, [0, 0.02, 0.08], [0, 0, 0], [0.17, 0.19, 0.17]);
  });
}

/** 猫爪印（宽约 2 单位，贴在朝 +Z 的面上） */
export function addPaw(b, key, color, pos, rot, scale) {
  b.at(pos, rot, scale, () => {
    b.add(key, UNIT.ball, color, [0, -0.28, 0], [0, 0, 0], [0.56, 0.44, 0.14]);
    for (const [x, y] of [[-0.72, 0.22], [-0.27, 0.62], [0.27, 0.62], [0.72, 0.22]]) {
      b.add(key, UNIT.ball, color, [x, y, 0], [0, 0, -x * 0.35], [0.2, 0.27, 0.12]);
    }
  });
}

/**
 * 坐姿毛绒玩偶（高约 1 单位），kind: 'bunny' | 'bear' | 'cat'
 */
export function addPlush(b, kind, { fur, inner, bow }, pos, yaw, scale) {
  const K = 'plush';
  b.at(pos, [0, yaw, 0], scale, () => {
    b.add(K, UNIT.ball, fur, [0, 0.27, 0], [0, 0, 0], [0.27, 0.29, 0.25]);
    b.add(K, UNIT.ball, inner, [0, 0.26, 0.09], [0, 0, 0], [0.18, 0.2, 0.18]);
    b.add(K, UNIT.ball, fur, [0, 0.67, 0.02], [0, 0, 0], [0.27, 0.235, 0.235]);
    b.add(K, UNIT.ball, 0xffffff, [0, 0.61, 0.2], [0, 0, 0], [0.105, 0.075, 0.07]);
    b.add(K, UNIT.bead, 0xe58aa6, [0, 0.645, 0.268], [0, 0, 0], [0.026, 0.019, 0.018]);
    for (const s of [-1, 1]) {
      b.add(K, UNIT.bead, 0x3b2d42, [s * 0.105, 0.695, 0.222], [0, 0, 0], [0.027, 0.034, 0.022]);
      b.add(K, UNIT.bead, 0xffffff, [s * 0.105 + 0.009, 0.71, 0.241], [0, 0, 0], 0.009);
      b.add(K, UNIT.bead, 0xffa9c4, [s * 0.172, 0.635, 0.178], [0, s * 0.6, 0], [0.042, 0.024, 0.014]);
      b.add(K, UNIT.ball, fur, [s * 0.235, 0.36, 0.1], [0.5, 0, s * 0.55], [0.082, 0.16, 0.085]);
      b.add(K, UNIT.ball, fur, [s * 0.17, 0.085, 0.21], [0, s * 0.3, 0], [0.095, 0.09, 0.16]);
      b.add(K, UNIT.bead, inner, [s * 0.2, 0.09, 0.362], [0, s * 0.3, 0], [0.05, 0.05, 0.018]);
      if (kind === 'bunny') {
        b.add(K, UNIT.ball, fur, [s * 0.265, 0.66, -0.01], [0, 0, s * 0.22], [0.075, 0.25, 0.055]);
        b.add(K, UNIT.ball, inner, [s * 0.28, 0.63, 0.032], [0, 0, s * 0.22], [0.045, 0.18, 0.025]);
      } else if (kind === 'bear') {
        b.add(K, UNIT.ball, fur, [s * 0.2, 0.86, 0], [0, 0, 0], [0.095, 0.095, 0.06]);
        b.add(K, UNIT.bead, inner, [s * 0.2, 0.86, 0.045], [0, 0, 0], [0.058, 0.058, 0.03]);
      } else {
        b.add(K, UNIT.cone, fur, [s * 0.165, 0.905, 0.01], [0, 0, -s * 0.28], [0.105, 0.19, 0.06]);
        b.add(K, UNIT.cone, inner, [s * 0.165, 0.89, 0.04], [0, 0, -s * 0.28], [0.062, 0.12, 0.04]);
      }
    }
    addBow(b, K, bow, 0xffe2a0, [0, 0.475, 0.225], [0, 0, 0], 0.12);
  });
}
