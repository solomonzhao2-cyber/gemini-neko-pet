import * as THREE from 'three';
import { clamp } from './vrm_renderer.js';

// 双腿防互穿：按模型实测的腿 / 鞋粗细，把膝、踝间距补足到不相碰。
// WHY-NOT: 坐姿并腿角度是按纤细素体写死的，换成厚底鞋 / 堆堆袜模型双脚必然互穿；
// 这里只补「不够的那部分」，本来就不碰的模型姿态一丝不变。

const LEG_GAP = 0.020;         // 两腿表面之间保留的空隙（米）
const MAX_OPEN_RAD = 0.34;     // 单侧最多外开角度
const MAX_SAMPLES = 60000;     // 单个网格最多抽样顶点数

const _a = new THREE.Vector3();
const _b = new THREE.Vector3();
const _c = new THREE.Vector3();
const _d = new THREE.Vector3();
const _axis = new THREE.Vector3();
const _v = new THREE.Vector3();
const _m = new THREE.Matrix4();
const _q = new THREE.Quaternion();
const AXIS_Z = new THREE.Vector3(0, 0, 1);

/** 取高分位代替最大值，忽略个别飞出来的装饰顶点 */
function robustMax(list, q = 0.98) {
  if (list.length === 0) return 0;
  list.sort((x, y) => x - y);
  return Math.max(0, list[Math.floor((list.length - 1) * q)]);
}

/** 实测两腿朝内侧的厚度之和，返回 { knee, ankle, thighLen, shinLen, footHeight }；骨骼或蒙皮缺失返回 null */
export function measureLegs(vrm) {
  const h = vrm.humanoid;
  const shinNode = h.getNormalizedBoneNode('leftLowerLeg');
  const footNode = h.getNormalizedBoneNode('leftFoot');
  if (!shinNode || !footNode) return null;
  const thighLen = shinNode.position.length();
  const shinLen = footNode.position.length();
  let footHeight = 0;           // 静止时踝关节离鞋底的高度
  const thighBack = [];         // 大腿后侧离腿骨的厚度，坐下时这一面朝下压在坐垫上
  const inner = { left: { knee: [], ankle: [], shoe: [] }, right: { knee: [], ankle: [], shoe: [] } };

  vrm.scene.traverse((mesh) => {
    if (!mesh.isSkinnedMesh || !mesh.skeleton) return;
    const bones = mesh.skeleton.bones;
    const at = (name) => bones.indexOf(h.getRawBoneNode(name));
    const idx = { left: [at('leftLowerLeg'), at('leftFoot'), at('leftToes')], right: [at('rightLowerLeg'), at('rightFoot'), at('rightToes')] };
    if (idx.left[0] < 0 || idx.left[1] < 0 || idx.right[0] < 0 || idx.right[1] < 0) return;
    const restPos = (i) => new THREE.Vector3().setFromMatrixPosition(_m.copy(mesh.skeleton.boneInverses[i]).invert());
    const joint = {
      left: { knee: restPos(idx.left[0]), ankle: restPos(idx.left[1]) },
      right: { knee: restPos(idx.right[0]), ankle: restPos(idx.right[1]) }
    };
    const hip = { left: at('leftUpperLeg'), right: at('rightUpperLeg') };
    const toRight = joint.right.ankle.clone().sub(joint.left.ankle).normalize();
    const back = joint.left.ankle.clone().sub(joint.left.knee).normalize().cross(toRight).normalize();
    const hipPos = hip.left >= 0 && hip.right >= 0 ? { left: restPos(hip.left), right: restPos(hip.right) } : null;
    const unit = shinLen / Math.max(1e-6, joint.left.knee.distanceTo(joint.left.ankle)); // 绑定空间 → 归一化骨架尺度

    const { position, skinIndex, skinWeight } = mesh.geometry.attributes;
    const stride = Math.max(1, Math.ceil(position.count / MAX_SAMPLES));
    for (let i = 0; i < position.count; i += stride) {
      let best = 0;
      for (let k = 1; k < 4; k++) if (skinWeight.getComponent(i, k) > skinWeight.getComponent(i, best)) best = k;
      const bone = skinIndex.getComponent(i, best);
      if (hipPos && (bone === hip.left || bone === hip.right)) {
        const s = bone === hip.left ? 'left' : 'right';
        _v.fromBufferAttribute(position, i).applyMatrix4(mesh.bindMatrix);
        _a.copy(joint[s].knee).sub(hipPos[s]);
        const t = _b.copy(_v).sub(hipPos[s]).dot(_a) / _a.lengthSq();
        if (t > 0.25 && t < 0.8) thighBack.push(_v.sub(_c.copy(hipPos[s]).addScaledVector(_a, t)).dot(back) * unit);
        continue;
      }
      const side = idx.left.includes(bone) ? 'left' : (idx.right.includes(bone) ? 'right' : null);
      if (!side) continue;
      const { knee, ankle } = joint[side];
      _v.fromBufferAttribute(position, i).applyMatrix4(mesh.bindMatrix);
      // u：0 在膝，1 在踝，大于 1 是鞋
      _a.copy(ankle).sub(knee);
      const u = _b.copy(_v).sub(knee).dot(_a) / _a.lengthSq();
      _c.copy(knee).addScaledVector(_a, clamp(u, 0, 1));
      if (u > 1) footHeight = Math.max(footHeight, (u - 1) * shinLen);
      const depth = _v.sub(_c).dot(toRight) * (side === 'left' ? 1 : -1) * unit;
      if (u < 0.3) inner[side].knee.push(depth);
      else if (u > 0.9) inner[side].shoe.push(depth);
      else if (u > 0.5) inner[side].ankle.push(depth);
    }
  });

  if (inner.left.shoe.length === 0 || inner.right.shoe.length === 0) return null;
  // 鞋单独统计：混进小腿一起取分位会把最宽的鞋头当成离群点丢掉
  const ankleOf = ({ ankle, shoe }) => Math.max(robustMax(ankle), robustMax(shoe, 0.998));
  return {
    knee: robustMax(inner.left.knee) + robustMax(inner.right.knee) + LEG_GAP,
    ankle: ankleOf(inner.left) + ankleOf(inner.right) + LEG_GAP,
    thighLen,
    shinLen,
    footHeight,
    seatDepth: clamp(robustMax(thighBack, 0.95), 0.04, 0.12),
    hipDrop: h.getNormalizedBoneNode('leftUpperLeg').position.y // 腿根相对胯骨的高度（负值）
  };
}

/** 在当前姿态上补足双膝、双踝间距；须在腿部姿态写完之后、vrm.update 之前调用 */
export function openLegs(humanoid, spec, weight) {
  if (weight <= 0.001) return;
  const node = (name) => humanoid.getNormalizedBoneNode(name);
  const thighL = node('leftUpperLeg');
  const thighR = node('rightUpperLeg');
  const shinL = node('leftLowerLeg');
  const shinR = node('rightLowerLeg');
  const footL = node('leftFoot');
  const footR = node('rightFoot');
  if (!thighL || !thighR || !shinL || !shinR || !footL || !footR) return;

  const outward = thighL.position.x >= 0 ? 1 : -1;
  const refresh = () => { thighL.updateWorldMatrix(true, true); thighR.updateWorldMatrix(true, true); };
  const spread = (jointL, jointR, endL, endR, need, len) => {
    refresh();
    _axis.copy(thighR.getWorldPosition(_b)).sub(thighL.getWorldPosition(_a)).normalize();
    const gap = endR.getWorldPosition(_d).sub(endL.getWorldPosition(_c)).dot(_axis);
    if (gap >= need) return;
    const rad = Math.min(MAX_OPEN_RAD, Math.asin(Math.min(1, (need - gap) * 0.5 / len))) * weight * outward;
    jointL.quaternion.multiply(_q.setFromAxisAngle(AXIS_Z, rad));
    jointR.quaternion.multiply(_q.setFromAxisAngle(AXIS_Z, -rad));
  };
  spread(thighL, thighR, shinL, shinR, spec.knee, spec.thighLen);
  spread(shinL, shinR, footL, footR, spec.ankle, spec.shinLen);
}
