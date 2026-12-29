// 和服 Gemini 娘和白龙娘用：自带的长尾巴，和伏案时的大袖子。其他模型没有对应的骨头，不受影响。
//
// 尾巴（Tail_01…，不挂弹簧）：每节朝一个目标方向慢慢转过去，站着时是建模的翘尾，坐下绕到身侧。
// WHY-NOT: 别给它挂弹簧用 vrm_spring_life 的卷腿。她裙摆拖地，卷腿会从裙子里穿出来。
import * as THREE from 'three';
import { isDragon } from './vrm_skirt.js';

// 坐姿各节朝向（x 朝右侧，y 上，z 前），从尾根到尾尖：先横出去，再绕到腿边，尾尖微翘。
// 沙发和床又宽又软，尾巴落到垫子上；书桌椅子窄，要高过椅面
const SEAT_SOFT = [[0.85, -0.22, -0.45], [0.98, -0.20, -0.05], [0.80, -0.04, 0.60], [0.25, 0.06, 0.97], [-0.15, 0.50, 0.80]];
const SEAT_DESK = [[0.85, 0.16, -0.50], [1.0, 0.04, -0.08], [0.80, -0.02, 0.60], [0.25, 0.10, 0.97], [-0.15, 0.55, 0.80]];
const LIE = [[0.30, -0.95, 0.0], [0.15, -1.0, 0.0], [0.0, -1.0, 0.0], [0.0, -1.0, 0.0], [0.0, -1.0, 0.0]];
// 白龙娘的长尾巴：站着照建模的弯法，其余姿势各走一条路线。点是离尾根的米数（x 朝她左手边，y 上，z 前），k 是整条尾巴的缩放。
// WHY-NOT: 别只写几个朝向让各节自己转，长尾巴会硬折成直角、横穿扶手。
const LONG = {
  // 沙发、床边：贴着大腿外侧往前，过了坐垫边垂下来，尾尖翘起
  soft: { k: 0.78, at: [[0, 0, 0], [0.07, -0.02, -0.12], [0.22, -0.03, -0.09], [0.30, -0.04, 0.05], [0.305, -0.05, 0.25], [0.30, -0.09, 0.41], [0.30, -0.24, 0.50], [0.36, -0.33, 0.55], [0.45, -0.27, 0.57]] },
  // 书桌椅：从椅子侧后方落到地上，绕过椅腿
  desk: { k: 0.80, at: [[0, 0, 0], [0.08, 0, -0.10], [0.22, -0.03, -0.12], [0.33, -0.12, -0.08], [0.37, -0.28, -0.02], [0.36, -0.43, 0.06], [0.30, -0.52, 0.17], [0.20, -0.53, 0.28], [0.10, -0.47, 0.33]] },
  // 秋千、月亮：从座板后面垂下去再勾起来
  air: { k: 0.85, at: [[0, 0, 0], [0.05, 0, -0.15], [0.12, -0.10, -0.27], [0.17, -0.28, -0.30], [0.17, -0.46, -0.26], [0.10, -0.60, -0.24], [-0.03, -0.68, -0.25], [-0.16, -0.66, -0.27], [-0.24, -0.56, -0.28]] },
  // 走、跑、跳、被拎起：还是站着的弯法，但整条往后让开裙摆和袖子
  move: { k: 1, at: [[0, 0, 0], [0.03, -0.06, -0.14], [0.14, -0.15, -0.24], [0.24, -0.28, -0.30], [0.25, -0.43, -0.36], [0.16, -0.55, -0.42], [0.02, -0.60, -0.47], [-0.13, -0.58, -0.50], [-0.25, -0.49, -0.50], [-0.31, -0.37, -0.47]] }
};
const LONG_LIE = [[0.80, -0.55, 0.0], [0.45, -0.88, 0.0], [0.10, -1.0, 0.0], [0.30, -0.95, 0.0], [0.85, -0.20, 0.0], [0.60, 0.75, 0.0]];
// 腾空时整条往上飘或往下垂，越靠尾尖越明显
const AIR_LIFT = { jumpAscend: -0.55, jumpFall: 0.75, dragged: -0.45 };
// 伏案时袖子往身侧、往后垂，不往电脑那边铺
const SLEEVE_DESK = [0.70, -0.90, -0.75];
const SLEEVE_POWER = 2.2;

const cache = new WeakMap();
const q = new THREE.Quaternion();
const base = new THREE.Quaternion();
const root = new THREE.Quaternion();
const parent = new THREE.Quaternion();
const swing = new THREE.Quaternion();
const dir = new THREE.Vector3();
const frame = new THREE.Quaternion();
const alt = new THREE.Vector3();
const alt2 = new THREE.Vector3();
const alt3 = new THREE.Vector3();

/** 沿路线按各节长度取朝向 */
function routeDirs({ k, at }, lens) {
  const curve = new THREE.CatmullRomCurve3(at.map((p) => new THREE.Vector3().fromArray(p)), false, 'centripetal');
  const total = curve.getLength();
  let s = 0;
  return lens.map((len) => {
    const a = Math.min(s / total, 0.97);
    s += len * k;
    return curve.getPointAt(Math.min(s / total, 1)).sub(curve.getPointAt(a)).normalize();
  });
}

function bindRotations(vrm) {
  const map = new Map();
  vrm.scene.traverse((o) => {
    if (!o.isSkinnedMesh) return;
    o.skeleton.bones.forEach((b, i) => {
      if (!map.has(b)) map.set(b, new THREE.Matrix4().copy(o.skeleton.boneInverses[i]).invert());
    });
  });
  return map;
}

function bind(vrm) {
  const mgr = vrm.springBoneManager;
  const sprung = new Set(mgr ? [...mgr.joints].map((j) => j.bone) : []);
  const nodes = [];
  vrm.scene.traverse((o) => { if (/^Tail_\d+$/.test(o.name) && !sprung.has(o)) nodes.push(o); });
  if (nodes.length < 3) return null;
  nodes.sort((a, b) => a.name.localeCompare(b.name, 'en', { numeric: true }));
  const rest = bindRotations(vrm);
  const hips = vrm.humanoid.getRawBoneNode('hips');
  if (!rest.has(hips) || nodes.some((n) => !rest.has(n))) return null;
  const pos = nodes.map((n) => new THREE.Vector3().setFromMatrixPosition(rest.get(n)));
  const tail = nodes.map((node, i) => {
    const d = i + 1 < nodes.length ? pos[i + 1].clone().sub(pos[i]) : pos[i].clone().sub(pos[i - 1]);
    return { node, k: i / (nodes.length - 1), dir: d.normalize(), rot: new THREE.Quaternion().setFromRotationMatrix(rest.get(node)), now: d.clone() };
  });
  // 弯得厉害的长尾巴：沿途传递朝向，相邻两节不互相拧
  // WHY-NOT: 别让每节各自从静止方向转过去，2 米的弯尾巴坐下时会拧成麻花，鳞片炸开。
  const long = isDragon(vrm);
  let routes = null;
  if (long) {
    const lens = pos.map((v, i) => (i + 1 < pos.length ? pos[i + 1].distanceTo(v) : v.distanceTo(pos[i - 1])));
    routes = Object.fromEntries(Object.entries(LONG).map(([n, route]) => [n, routeDirs(route, lens)]));
    const f = new THREE.Quaternion();
    tail.forEach((j, i) => {
      if (i > 0) f.premultiply(new THREE.Quaternion().setFromUnitVectors(tail[i - 1].dir, j.dir));
      j.frameInv = f.clone().invert();
    });
  }
  const sleeves = [];
  for (const j of mgr ? mgr.joints : []) {
    const m = /^Sleeve_([LR])_(\d+)$/.exec(j.bone.name);
    if (!m) continue;
    // 只有靠近手腕的两节搭在桌面上，后面几节越过桌沿垂下去
    if (Number(m[2]) > 2) j.colliderGroups = j.colliderGroups.filter((g) => g.name !== 'NekoDeskTop');
    sleeves.push({ s: j.settings, x: m[1] === 'L' ? 1 : -1, dir: j.settings.gravityDir.clone(), power: j.settings.gravityPower });
  }
  return { tail, long, routes, sleeves, hips, hipsInv: new THREE.Quaternion().setFromRotationMatrix(rest.get(hips)).invert(), seat: 0, lie: 0, desk: 0, move: 0, air: 0, float: 0, phase: 0 };
}

function sample(table, k, out) {
  const f = k * (table.length - 1);
  const i = Math.min(table.length - 2, Math.floor(f));
  return out.fromArray(table[i]).lerp(alt.fromArray(table[i + 1]), f - i);
}

/** 由 vrm_spring_life 在模型没有弹簧尾巴时调用；now 是平滑后的心情参数，flick 是尾尖抽甩 */
export function updateKimono(vrm, dtSec, { now, flick, mood, seated, still, aerial, loco, rootNode, deskY }) {
  if (!cache.has(vrm)) cache.set(vrm, bind(vrm));
  const st = cache.get(vrm);
  if (!st) return;
  const ease = Math.min(1, dtSec * 3.2);
  st.seat += ((seated ? 1 : 0) - st.seat) * ease;
  st.lie += ((mood === 'bed' ? 1 : 0) - st.lie) * ease;
  st.desk += ((deskY === null ? 0 : 1) - st.desk) * ease;
  st.phase += dtSec * now.speed;
  if (st.long) {
    st.air += ((aerial ? 1 : 0) - st.air) * ease;
    // 甩得厉害的心情也要让开裙子
    st.move += ((still && now.amp < 0.8 ? 0 : 1) - st.move) * ease;
    st.float += ((AIR_LIFT[loco] || 0) - st.float) * ease;
    const sit = 1 - (1 - LONG.soft.k) * st.seat;
    st.tail[0].node.scale.setScalar(sit + (LONG.air.k - sit) * st.air);
  }

  rootNode.getWorldQuaternion(root);
  // 站着跟着胯走；坐下时胯会后仰，改跟整个人的朝向，否则尾巴扎进坐垫
  st.hips.getWorldQuaternion(base).multiply(st.hipsInv).slerp(root, Math.max(st.seat, st.air));
  st.hips.getWorldQuaternion(parent);
  const lie = st.long ? LONG_LIE : LIE;
  let prev = null;
  for (let i = 0; i < st.tail.length; i++) {
    const j = st.tail[i];
    dir.copy(j.dir);
    if (st.long) {
      const t = st.routes;
      dir.lerp(t.move[i], st.move).lerp(alt2.copy(t.soft[i]).lerp(t.desk[i], st.desk), st.seat).lerp(t.air[i], st.air);
      dir.y += st.float * j.k;
    } else if (st.seat > 0.001) {
      dir.lerp(sample(SEAT_SOFT, j.k, alt2).lerp(sample(SEAT_DESK, j.k, alt3), st.desk).setX(-alt2.x), st.seat);
    }
    if (st.lie > 0.001) dir.lerp(sample(lie, j.k, alt2), st.lie);
    const calm = 1 - 0.65 * Math.max(st.seat, st.lie, st.air * 0.6);
    const tip = j.k * j.k;
    // 波从尾根传到尾尖
    dir.x += (Math.sin(st.phase - j.k * 2.2) * now.amp * (0.20 + 0.55 * j.k) + flick * 0.45 * tip) * calm;
    dir.y += (Math.sin(st.phase * 0.5 - j.k * 2.6) * now.curl * 0.6 * j.k + (now.lift - 0.3) * 0.35 * j.k) * calm;
    j.now.lerp(dir.normalize(), Math.min(1, dtSec * (9 - 4 * j.k))).normalize();
    if (st.long) {
      if (prev) frame.premultiply(swing.setFromUnitVectors(prev.now, j.now));
      else frame.setFromUnitVectors(j.dir, j.now);
      swing.copy(frame).multiply(j.frameInv);
      prev = j;
    } else {
      swing.setFromUnitVectors(j.dir, j.now);
    }
    if (st.long) {
      // 身体先动，尾巴从根到尖依次跟上；落后太多就拽回来，免得转身时扫过身体
      if (!j.base) j.base = base.clone();
      j.base.slerp(base, Math.min(1, dtSec * (16 - 11 * j.k)));
      const over = j.base.angleTo(base) - (0.06 + 0.45 * j.k);
      if (over > 0) j.base.rotateTowards(base, over);
      q.copy(j.base);
    } else {
      q.copy(base);
    }
    q.multiply(swing).multiply(j.rot); // 这一节的世界朝向
    j.node.quaternion.copy(parent).invert().multiply(q);
    parent.copy(q);
  }
  for (const v of st.sleeves) {
    if (st.desk < 0.01) { v.s.gravityDir.copy(v.dir); v.s.gravityPower = v.power; continue; }
    dir.fromArray(SLEEVE_DESK).setX(SLEEVE_DESK[0] * v.x).normalize().applyQuaternion(root);
    v.s.gravityDir.copy(v.dir).lerp(dir, st.desk).normalize();
    v.s.gravityPower = v.power + (SLEEVE_POWER - v.power) * st.desk;
  }
}
