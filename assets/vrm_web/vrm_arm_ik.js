import * as THREE from 'three';
import { clamp } from './vrm_renderer.js';

// 双骨手臂 IK：按模型实测臂长把手腕放到目标点，适配任意臂长 / 头身比。
// WHY-NOT: 触碰实体（键盘、脸颊、头发）的姿态严禁再写死关节角——角度按某个素体调好后，
// 换成臂长不同的模型就会够不着或插进桌面。

const _s = new THREE.Vector3();
const _e = new THREE.Vector3();
const _dir = new THREE.Vector3();
const _perp = new THREE.Vector3();
const _u = new THREE.Vector3();
const _f = new THREE.Vector3();
const _hinge = new THREE.Vector3();
const _ax = new THREE.Vector3();
const _restHinge = new THREE.Vector3();
const _x = new THREE.Vector3();
const _y = new THREE.Vector3();
const _z = new THREE.Vector3();
const _mA = new THREE.Matrix4();
const _mB = new THREE.Matrix4();
const _qUpper = new THREE.Quaternion();
const _qFore = new THREE.Quaternion();
const _qHand = new THREE.Quaternion();
const _qParent = new THREE.Quaternion();
const _qTmp = new THREE.Quaternion();
const _qTwist = new THREE.Quaternion();
const _restForward = new THREE.Vector3();
const UP = new THREE.Vector3(0, 1, 0);

/** 把静止系正交基 (a, b) 旋到世界系正交基 (ta, tb) 的四元数；b / tb 会先对 a / ta 正交化 */
function basisRotation(a, b, ta, tb, out) {
  _x.copy(a); _y.copy(b).addScaledVector(a, -b.dot(a)).normalize(); _z.crossVectors(_x, _y);
  _mA.makeBasis(_x, _y, _z);
  _x.copy(ta); _y.copy(tb).addScaledVector(ta, -tb.dot(ta)).normalize(); _z.crossVectors(_x, _y);
  _mB.makeBasis(_x, _y, _z);
  return out.setFromRotationMatrix(_mB.multiply(_mA.transpose()));
}

/** 实测单臂长度（上臂、前臂、手腕到中指指尖），任一骨骼缺失返回 null */
export function measureArm(humanoid) {
  const fore = humanoid.getNormalizedBoneNode('leftLowerArm');
  const hand = humanoid.getNormalizedBoneNode('leftHand');
  if (!fore || !hand || !humanoid.getNormalizedBoneNode('leftUpperArm')) return null;
  const upperLen = fore.position.length();
  const foreLen = hand.position.length();
  let handLen = 0;
  for (const seg of ['Proximal', 'Intermediate', 'Distal']) {
    const node = humanoid.getNormalizedBoneNode(`leftMiddle${seg}`);
    if (node) handLen += node.position.length();
  }
  if (handLen <= 0) handLen = foreLen * 0.42;
  return { upperLen, foreLen, armLen: upperLen + foreLen, handLen };
}

/**
 * 求解单臂。所有向量均为世界坐标：
 * wrist 手腕目标点；pole 手肘朝向；fingers 指尖方向；back 手背方向（掌心反向）。
 */
export function solveArm(humanoid, side, { wrist, pole, fingers, back }, weight) {
  if (weight <= 0.001) return;
  const upper = humanoid.getNormalizedBoneNode(`${side}UpperArm`);
  const fore = humanoid.getNormalizedBoneNode(`${side}LowerArm`);
  const hand = humanoid.getNormalizedBoneNode(`${side}Hand`);
  if (!upper || !fore || !hand || !upper.parent) return;

  upper.updateWorldMatrix(true, false);
  upper.getWorldPosition(_s);
  const l1 = fore.position.length();
  const l2 = hand.position.length();
  _dir.copy(wrist).sub(_s);
  // 留 2% 余量避免手臂完全打直时肘部翻转
  const d = clamp(_dir.length(), Math.abs(l1 - l2) + 0.01, (l1 + l2) * 0.98);
  _dir.normalize();
  _perp.copy(pole).addScaledVector(_dir, -pole.dot(_dir));
  if (_perp.lengthSq() < 1e-6) _perp.set(0, -1, 0).addScaledVector(_dir, _dir.y);
  _perp.normalize();
  const along = (l1 * l1 - l2 * l2 + d * d) / (2 * d);
  const height = Math.sqrt(Math.max(0, l1 * l1 - along * along));
  _e.copy(_dir).multiplyScalar(along).addScaledVector(_perp, height); // 肩 → 肘
  _u.copy(_e).normalize();
  _f.copy(_dir).multiplyScalar(d).sub(_e).normalize();
  _hinge.crossVectors(_u, _f).normalize();

  _ax.copy(fore.position).normalize();
  // VRM0 归一化骨架静止时朝 -Z（左臂沿 -X），VRM1 朝 +Z（左臂沿 +X）
  _restForward.set(0, 0, (side === 'left' ? _ax.x : -_ax.x) >= 0 ? 1 : -1);
  _restHinge.crossVectors(_ax, _restForward).normalize();
  basisRotation(_ax, _restHinge, _u, _hinge, _qUpper);
  basisRotation(_ax, _restHinge, _f, _hinge, _qFore);
  basisRotation(_ax, UP, fingers, back, _qHand);

  // 手腕的扭转分一半给前臂，避免腕口拧成麻花
  _qTmp.copy(_qFore).invert().multiply(_qHand);
  const twist = _qTmp.x * _ax.x + _qTmp.y * _ax.y + _qTmp.z * _ax.z;
  _qTwist.set(_ax.x * twist, _ax.y * twist, _ax.z * twist, _qTmp.w);
  if (_qTwist.lengthSq() > 1e-6) {
    _qTwist.normalize();
    if (_qTwist.w < 0) _qTwist.set(-_qTwist.x, -_qTwist.y, -_qTwist.z, -_qTwist.w);
    _qFore.multiply(_qTmp.identity().slerp(_qTwist, 0.5));
  }

  upper.parent.getWorldQuaternion(_qParent);
  const upperLocal = _qParent.invert().multiply(_qUpper);
  upper.quaternion.slerp(upperLocal, weight);
  fore.quaternion.slerp(_qTmp.copy(_qUpper).invert().multiply(_qFore), weight);
  hand.quaternion.slerp(_qTmp.copy(_qFore).invert().multiply(_qHand), weight);
}
