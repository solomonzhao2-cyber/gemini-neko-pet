// 只管 Claude 娘的大蓬裙（和服 Gemini 娘也有 SkirtRoot 骨，但她的袖子和窄裙不归这里管）：手快碰到裙面时，把整条手臂轻轻推开。
// WHY-NOT: 不要改成写死的手臂外张角度。站、走、坐时裙面形状都不一样，写死总有姿势会穿。
import * as THREE from 'three';
import { isCool } from './vrm_skirt.js';

const CELL = 0.025; // 裙面取样间距（米）
const REACH = 0.14; // 离裙面超过这个距离就不用管
const MAX_PUSH = 0.6; // 手臂最多推开多少弧度
const SETTLE = 12; // 推开 / 收回的跟手速度
// 手臂上的检查点：骨头 + 该处的粗细
const POINTS = [
  ['Hand', 0.040], ['MiddleProximal', 0.024], ['IndexProximal', 0.022], ['LittleProximal', 0.022],
  ['MiddleIntermediate', 0.016], ['MiddleDistal', 0.020], ['IndexDistal', 0.018], ['LittleDistal', 0.018], ['ThumbDistal', 0.018]
];
// 长裙里迈小步：大腿、小腿的摆幅收小，靴子才不会从裙边穿出来
const STEP_CALM = [['UpperLeg', 0.35], ['LowerLeg', 0.6]];
// 手臂自然垂下时手指微弯的弧度（根节、中节、末节），越靠小指弯得越多；最后一项是并拢
const REST_FINGERS = [
  ['Index', 0.16, 0.24, 0.12, 0.07], ['Middle', 0.22, 0.30, 0.16, 0.01], ['Ring', 0.28, 0.34, 0.18, -0.05], ['Little', 0.32, 0.36, 0.20, -0.11]
];
const cache = new WeakMap();
const _a = new THREE.Vector3();
const _b = new THREE.Vector3();
const _c = new THREE.Vector3();
const _v = new THREE.Vector3();
const _axis = new THREE.Vector3();
const _m = new THREE.Matrix4();
const _toHips = new THREE.Matrix4();
const _euler = new THREE.Euler();
const _q = new THREE.Quaternion();
const _need = new THREE.Quaternion();
const _parent = new THREE.Quaternion();
const _hipsQuat = new THREE.Quaternion();

/** 从模型里挑出裙子最外层的三角面，每个小格留一片 */
function sampleSkirt(vrm) {
  const hips = vrm.humanoid.getRawBoneNode('hips');
  if (!hips || !vrm.scene.getObjectByName('SkirtRoot_L')) return null;
  const legs = ['leftUpperLeg', 'rightUpperLeg'].map((n) => vrm.humanoid.getRawBoneNode(n));
  const keep = new Set([hips, ...legs, vrm.scene.getObjectByName('SkirtRoot_L'), vrm.scene.getObjectByName('SkirtRoot_R')]);
  let best = null;
  vrm.scene.traverse((o) => {
    if (!o.isSkinnedMesh || !/Dress/.test([].concat(o.material)[0].name || '')) return;
    if (!best || o.geometry.index.count > best.geometry.index.count) best = o;
  });
  const hipsIndex = best ? best.skeleton.bones.indexOf(hips) : -1;
  if (hipsIndex < 0) return null;
  const { position, skinIndex, skinWeight } = best.geometry.attributes;
  const index = best.geometry.index;
  const morph = (best.geometry.morphAttributes.position || [])[0] || null;
  const hipsBind = best.skeleton.boneInverses[hipsIndex].clone().invert();
  const center = new THREE.Vector3().setFromMatrixPosition(hipsBind);
  const onSkirt = (i) => {
    let sum = 0;
    for (let k = 0; k < 4; k++) if (keep.has(best.skeleton.bones[skinIndex.getComponent(i, k)])) sum += skinWeight.getComponent(i, k);
    return sum > 0.6;
  };
  const faces = [];
  const rim = new Map(); // 每个高度 × 方位的最大半径
  for (let f = 0; f < index.count; f += 3) {
    const ids = [index.getX(f), index.getX(f + 1), index.getX(f + 2)];
    if (!ids.every(onSkirt)) continue;
    _a.fromBufferAttribute(position, ids[0]);
    _b.fromBufferAttribute(position, ids[1]);
    _c.fromBufferAttribute(position, ids[2]);
    const mid = _a.clone().add(_b).add(_c).divideScalar(3).sub(center);
    if (mid.y > 0.12 || mid.y < -0.55) continue;
    const normal = _b.sub(_a).cross(_c.sub(_a)).clone();
    const area = normal.length();
    if (area < 1e-9) continue;
    normal.divideScalar(area);
    const r = Math.hypot(mid.x, mid.z);
    const key = `${Math.round(mid.y / 0.02)}|${Math.round(Math.atan2(mid.x, mid.z) / 0.26)}`;
    rim.set(key, Math.max(rim.get(key) || 0, r));
    faces.push({ ids, mid, area, r, key, facing: (normal.x * mid.x + normal.z * mid.z) / Math.max(r, 1e-6) });
  }
  const cells = new Map();
  for (const f of faces) {
    if (f.facing < 0.35 || f.r < rim.get(f.key) - 0.02) continue;
    const key = `${Math.round(f.mid.x / CELL)}|${Math.round(f.mid.y / CELL)}|${Math.round(f.mid.z / CELL)}`;
    const old = cells.get(key);
    if (!old || old.area < f.area) cells.set(key, f);
  }
  const verts = [...new Set([...cells.values()].flatMap((f) => f.ids))];
  const slot = new Map(verts.map((id, i) => [id, i]));
  return {
    mesh: best, morph, hipsBind, hips, verts,
    tris: [...cells.values()].map((f) => f.ids.map((id) => slot.get(id))),
    now: verts.map(() => new THREE.Vector3()),
    mats: new Map(), mid: [...cells.values()].map(() => new THREE.Vector3()), normal: [...cells.values()].map(() => new THREE.Vector3()),
    push: { left: new THREE.Quaternion(), right: new THREE.Quaternion() }, fresh: true,
    saved: new Map(), calm: 0
  };
}

/** 把取样点摆到当前裙子形状（以胯骨为参照，与角色走到哪里无关） */
function poseSkirt(s) {
  const { mesh } = s;
  const { bones, boneInverses } = mesh.skeleton;
  const { position, skinIndex, skinWeight } = mesh.geometry.attributes;
  const morphNow = s.morph && mesh.morphTargetInfluences ? mesh.morphTargetInfluences[0] || 0 : 0;
  _toHips.copy(s.hips.matrixWorld).invert().premultiply(s.hipsBind);
  s.mats.clear();
  s.verts.forEach((id, i) => {
    _v.fromBufferAttribute(position, id);
    if (morphNow > 0) _v.addScaledVector(_a.fromBufferAttribute(s.morph, id), morphNow);
    const out = s.now[i].set(0, 0, 0);
    for (let k = 0; k < 4; k++) {
      const w = skinWeight.getComponent(id, k);
      if (w <= 0) continue;
      const b = skinIndex.getComponent(id, k);
      if (!s.mats.has(b)) s.mats.set(b, new THREE.Matrix4().multiplyMatrices(_toHips, _m.multiplyMatrices(bones[b].matrixWorld, boneInverses[b])));
      out.addScaledVector(_a.copy(_v).applyMatrix4(s.mats.get(b)), w);
    }
  });
  s.tris.forEach(([a, b, c], i) => {
    s.mid[i].copy(s.now[a]).add(s.now[b]).add(s.now[c]).divideScalar(3);
    s.normal[i].copy(_b.copy(s.now[b]).sub(s.now[a]).cross(_c.copy(s.now[c]).sub(s.now[a]))).normalize();
  });
}

/** 该点离裙面还差多少（正数 = 陷进去了），并给出往外推的方向 */
function depthAt(s, p, thick, outward) {
  let near = -1;
  let min = REACH * REACH;
  for (let i = 0; i < s.mid.length; i++) {
    const d = s.mid[i].distanceToSquared(p);
    if (d < min) { min = d; near = i; }
  }
  if (near < 0) return 0;
  outward.copy(s.normal[near]);
  return thick - _v.copy(p).sub(s.mid[near]).dot(outward);
}

function tweak(s, node, change) {
  if (!s.saved.has(node)) s.saved.set(node, node.quaternion.clone());
  change(node.quaternion);
}

/** vrm.update() 之后调用：还原骨架，免得推开的量一帧帧累积 */
export function releaseSkirtPose(vrm) {
  const s = vrm && cache.get(vrm);
  if (!s) return;
  for (const [node, quat] of s.saved) node.quaternion.copy(quat);
  s.saved.clear();
}

/** 手臂垂下时：掌心转向身体、手腕放直、手指并拢微弯。抬手做动作时权重自动归零 */
function relaxHangingHand(s, humanoid, side) {
  const fore = humanoid.getNormalizedBoneNode(`${side}LowerArm`);
  const hand = humanoid.getNormalizedBoneNode(`${side}Hand`);
  if (!fore || !hand) return;
  const sx = side === 'left' ? 1 : -1;
  fore.updateWorldMatrix(true, true);
  _a.setFromMatrixPosition(hand.matrixWorld).sub(_b.setFromMatrixPosition(fore.matrixWorld)).normalize();
  const weight = THREE.MathUtils.smoothstep(-_a.y, 0.70, 0.90);
  if (weight < 0.01) return;
  tweak(s, hand, (q) => q.slerp(_q.identity(), 0.7 * weight));
  // 手背该朝外略偏前；只绕前臂转，转量由前臂和手腕各分一半
  _b.set(0, 1, 0).applyQuaternion(hand.getWorldQuaternion(_q)).projectOnPlane(_a).normalize();
  _c.set(sx, 0, 0.45).applyQuaternion(_hipsQuat).projectOnPlane(_a).normalize();
  const turn = Math.atan2(_v.crossVectors(_b, _c).dot(_a), _b.dot(_c)) * weight;
  for (const node of [fore, hand]) {
    node.parent.getWorldQuaternion(_parent);
    _axis.copy(_a).applyQuaternion(_parent.invert());
    tweak(s, node, (q) => q.premultiply(_q.setFromAxisAngle(_axis, turn * 0.5)));
    node.updateWorldMatrix(false, true);
  }
  const bend = (name, x, y, z) => {
    const node = humanoid.getNormalizedBoneNode(side + name);
    if (node) tweak(s, node, (q) => q.slerp(_q.setFromEuler(_euler.set(x, y, z)), weight));
  };
  for (const [name, root, mid, tip, close] of REST_FINGERS) {
    bend(`${name}Proximal`, 0, sx * close, -sx * root);
    bend(`${name}Intermediate`, 0, 0, -sx * mid);
    bend(`${name}Distal`, 0, 0, -sx * tip);
  }
  bend('ThumbMetacarpal', 0.08, sx * 0.34, -sx * 0.10);
  bend('ThumbProximal', 0.04, sx * 0.14, -sx * 0.06);
  bend('ThumbDistal', 0, sx * 0.06, 0);
}

/** 必须在姿势写完之后、vrm.update() 之前调用，之后要配对调用 releaseSkirtPose */
export function keepHandsOffSkirt(vrm, dt, walking) {
  const { humanoid } = vrm || {};
  if (!humanoid || !isCool(vrm)) return;
  if (!cache.has(vrm)) cache.set(vrm, sampleSkirt(vrm));
  const s = cache.get(vrm);
  if (!s || !s.mesh.visible) return;
  s.calm += ((walking ? 1 : 0) - s.calm) * (1 - Math.exp(-6 * dt));
  if (s.calm > 0.01) {
    for (const side of ['left', 'right']) {
      for (const [name, amount] of STEP_CALM) {
        const node = humanoid.getNormalizedBoneNode(side + name);
        if (node) tweak(s, node, (q) => q.slerp(_q.identity(), amount * s.calm));
      }
    }
  }
  const hips = humanoid.getNormalizedBoneNode('hips');
  poseSkirt(s);
  hips.updateWorldMatrix(true, false);
  _toHips.copy(hips.matrixWorld).invert().premultiply(_m.makeTranslation(s.hipsBind.elements[12], s.hipsBind.elements[13], s.hipsBind.elements[14]));
  hips.getWorldQuaternion(_hipsQuat);
  const ease = s.fresh ? 1 : 1 - Math.exp(-SETTLE * dt);
  s.fresh = false;
  for (const side of ['left', 'right']) {
    const upper = humanoid.getNormalizedBoneNode(`${side}UpperArm`);
    if (!upper) continue;
    relaxHangingHand(s, humanoid, side);
    upper.updateWorldMatrix(true, true);
    const shoulder = new THREE.Vector3().setFromMatrixPosition(upper.matrixWorld).applyMatrix4(_toHips);
    const arm = [];
    for (const [name, thick] of POINTS) {
      const node = humanoid.getNormalizedBoneNode(side + name);
      if (node) arm.push([new THREE.Vector3().setFromMatrixPosition(node.matrixWorld).applyMatrix4(_toHips).sub(shoulder), thick]);
    }
    _need.identity();
    const p = new THREE.Vector3();
    const out = new THREE.Vector3();
    const dir = new THREE.Vector3();
    const at = new THREE.Vector3();
    for (let step = 0; step < 6; step++) {
      let worst = 0.0005;
      for (const [offset, thick] of arm) {
        p.copy(offset).applyQuaternion(_need);
        const depth = depthAt(s, _b.copy(p).add(shoulder), thick, out);
        if (depth > worst) { worst = depth; dir.copy(out); at.copy(p); }
      }
      if (worst <= 0.0005) break;
      _axis.crossVectors(at, dir);
      const lever = _axis.length();
      if (lever < 0.02) break;
      _need.premultiply(_q.setFromAxisAngle(_axis.divideScalar(lever), Math.min(worst / lever, 0.25)));
    }
    const angle = 2 * Math.acos(Math.min(1, Math.abs(_need.w)));
    if (angle > MAX_PUSH) _need.slerp(_q.identity(), 1 - MAX_PUSH / angle);
    const push = s.push[side].slerp(_need, ease);
    // 胯骨参照系里的旋转换算回上臂的父级
    upper.parent.getWorldQuaternion(_parent);
    const toParent = _parent.invert().multiply(_hipsQuat);
    tweak(s, upper, (q) => q.premultiply(_q.copy(toParent).multiply(push).multiply(toParent.invert())));
  }
}
