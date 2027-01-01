// 长裙大小姐（目前是 Claude 娘）专用：裙子和冷淡表情。双子猫娘等其他模型不受影响。
//
// 裙子（模型自带 SkirtRoot_L/R 骨和 skirtSit 形变，没有就不管）：
// 走路时裙面只跟一点腿，坐下才完全贴着大腿并收拢到腿边。
// WHY-NOT: 裙子别直接绑大腿骨。迈步时大腿会把整片裙面撬起来，侧面看像鼓了个球。
import * as THREE from 'three';

const FLEX_FROM = 0.45; // 弧度；走路时总有一条腿在后面，取较小的一侧就不会误判成坐下
const FLEX_TO = 1.15;
const STEP_FOLLOW = 0.3;
const DOWN = new THREE.Vector3(0, -1, 0);
const dir = new THREE.Vector3();
const follow = new THREE.Quaternion();
const cache = new WeakMap();
const foldCache = new WeakMap();
const coolCache = new WeakMap();
const whaleCache = new WeakMap();
const SMILE_MAX = 0.6; // 微笑的最大幅度
const foldQ = new THREE.Quaternion();
const foldQ2 = new THREE.Quaternion();
const foldInv = new THREE.Quaternion();

function skirtBone(vrm, name) {
  const node = vrm.scene.getObjectByName(name);
  if (!node) return null;
  let world = null; // 绑定姿势下的朝向
  vrm.scene.traverse((o) => {
    if (world || !o.isSkinnedMesh) return;
    const i = o.skeleton.bones.indexOf(node);
    if (i >= 0) world = new THREE.Quaternion().setFromRotationMatrix(o.skeleton.boneInverses[i].clone().invert());
  });
  return world && { node, rest: node.quaternion.clone(), world, inv: world.clone().invert() };
}

function thighFlex(node) {
  return node ? dir.copy(DOWN).applyQuaternion(node.quaternion).angleTo(DOWN) : 0;
}

/**
 * 大肥鱼等带 DS_skirtFold_* 前裙折骨的模型：
 * 原模型的 VRMC_node_constraint 因局部 Y 轴倒置且中央两骨级联叠加 1.3 倍，坐下时会把前裙竖成尖帐篷；
 * 改为在 hips 坐标系下平滑跟随大腿前抬，并让膝盖下节顺小腿自然垂落。
 */
function updateWhaleSkirtFold(vrm) {
  if (!vrm || !vrm.humanoid) return;
  if (!foldCache.has(vrm)) {
    const names = [
      'DS_skirtFold_L_Upper', 'DS_skirtFold_R_Upper', 'DS_skirtFold_C_UpperL', 'DS_skirtFold_C_UpperR',
      'DS_skirtFold_L_Lower', 'DS_skirtFold_R_Lower', 'DS_skirtFold_C_LowerL', 'DS_skirtFold_C_LowerR'
    ];
    const hasFold = Boolean(vrm.scene.getObjectByName(names[0]));
    if (!hasFold) {
      foldCache.set(vrm, null);
    } else {
      const map = {};
      for (const nm of names) map[nm] = skirtBone(vrm, nm);
      foldCache.set(vrm, map);
    }
  }
  const bones = foldCache.get(vrm);
  if (!bones) return;
  const qL = vrm.humanoid.getNormalizedBoneNode('leftUpperLeg');
  const qR = vrm.humanoid.getNormalizedBoneNode('rightUpperLeg');
  if (!qL || !qR) return;
  const flexL = thighFlex(qL);
  const flexR = thighFlex(qR);
  const sit = THREE.MathUtils.smoothstep(Math.min(flexL, flexR), FLEX_FROM, FLEX_TO);
  // 坐下时前裙平顺贴合大腿面（0.92），下节按 0.94 反向垂落让膝盖折弯更自然柔顺且防戳书桌
  const upperFollow = THREE.MathUtils.lerp(0.24, 0.92, sit);
  const lowerCounter = 0.94 * sit;
  const applyDelta = (b, delta) => {
    if (!b) return;
    b.node.quaternion.copy(b.rest).multiply(b.inv).multiply(delta).multiply(b.world);
  };
  // 上半前裙：左右各跟对应大腿；中央真正带蒙皮权重的是 C_UpperR/C_LowerR（C_UpperL/C_LowerL 权重为 0 会被 combineSkeletons 剔除）
  // WHY-NOT: 绝不可把 delta 写到零权重的 C_UpperL/C_LowerL 而锁死 C_UpperR/C_LowerR，否则整片中央前裙坐下旋转 0° 导致大腿白丝全穿出
  foldQ.identity().slerp(qL.quaternion, upperFollow);
  applyDelta(bones.DS_skirtFold_L_Upper, foldQ);
  foldInv.copy(foldQ).invert();
  applyDelta(bones.DS_skirtFold_L_Lower, foldQ2.identity().slerp(foldInv, lowerCounter));

  foldQ.identity().slerp(qR.quaternion, upperFollow);
  applyDelta(bones.DS_skirtFold_R_Upper, foldQ);
  foldInv.copy(foldQ).invert();
  applyDelta(bones.DS_skirtFold_R_Lower, foldQ2.identity().slerp(foldInv, lowerCounter));

  foldQ2.copy(qL.quaternion).slerp(qR.quaternion, 0.5);
  foldQ.identity().slerp(foldQ2, upperFollow);
  if (bones.DS_skirtFold_C_UpperL) bones.DS_skirtFold_C_UpperL.node.quaternion.copy(bones.DS_skirtFold_C_UpperL.rest);
  applyDelta(bones.DS_skirtFold_C_UpperR, foldQ);
  foldInv.copy(foldQ).invert();
  if (bones.DS_skirtFold_C_LowerL) bones.DS_skirtFold_C_LowerL.node.quaternion.copy(bones.DS_skirtFold_C_LowerL.rest);
  applyDelta(bones.DS_skirtFold_C_LowerR, foldQ2.identity().slerp(foldInv, lowerCounter));
}

/** 必须在姿势写完之后、vrm.update() 之前调用 */
export function updateSkirtSit(vrm) {
  updateWhaleSkirtFold(vrm);
  const mgr = vrm && vrm.expressionManager;
  if (!mgr || !vrm.humanoid || !mgr.getExpression('skirtSit')) return;
  if (!cache.has(vrm)) cache.set(vrm, { left: skirtBone(vrm, 'SkirtRoot_L'), right: skirtBone(vrm, 'SkirtRoot_R') });
  const bones = cache.get(vrm);
  const thigh = {
    left: vrm.humanoid.getNormalizedBoneNode('leftUpperLeg'),
    right: vrm.humanoid.getNormalizedBoneNode('rightUpperLeg')
  };
  const sit = THREE.MathUtils.smoothstep(Math.min(thighFlex(thigh.left), thighFlex(thigh.right)), FLEX_FROM, FLEX_TO);
  mgr.setValue('skirtSit', sit);
  for (const side of ['left', 'right']) {
    const b = bones[side];
    if (!b || !thigh[side]) continue;
    follow.identity().slerp(thigh[side].quaternion, THREE.MathUtils.lerp(STEP_FOLLOW, 1, sit));
    b.node.quaternion.copy(b.rest).multiply(b.inv).multiply(follow).multiply(b.world);
  }
}

/** 是不是冷淡系角色（Claude 娘和 GPT 娘，模型带 NoCatParts 标记） */
export function isCool(vrm) {
  if (!vrm) return false;
  if (!coolCache.has(vrm)) coolCache.set(vrm, Boolean(vrm.scene.getObjectByName('NoCatParts')));
  return coolCache.get(vrm);
}

const dragonCache = new WeakMap();
/** 是不是龙娘（GPT 娘，模型带翅膀骨骼） */
export function isDragon(vrm) {
  if (!vrm) return false;
  if (!dragonCache.has(vrm)) dragonCache.set(vrm, Boolean(vrm.scene.getObjectByName('Wing_L')));
  return dragonCache.get(vrm);
}

/** 是不是大肥鱼（鲸鱼娘，模型带大鲸鱼尾骨骼） */
export function isWhale(vrm) {
  if (!vrm) return false;
  if (!whaleCache.has(vrm)) whaleCache.set(vrm, Boolean(vrm.scene.getObjectByName('DS_whale_tail_01')));
  return whaleCache.get(vrm);
}

/**
 * 冷淡系最多微微一笑：不弯笑眼、不咧嘴。就地修改两组目标值，返回该闭眼的程度（0~1）。
 * shutEyes：打哈欠、犯困、伸懒腰、抹眼泪这类动作借用了笑眼来闭眼，换成普通闭眼。
 * WHY-NOT: 别把笑眼或 happy 表情加回来，用户说她大笑很诡异、不合人设。
 */
export function crispSmile(vrm, targets, micro, shutEyes) {
  if (!isCool(vrm)) return 0;
  const { smoothstep } = THREE.MathUtils;
  const shut = shutEyes ? smoothstep(micro.Fcl_EYE_Joy, 0.15, 0.45) : 0;
  const glad = targets.happy > 0.3 ? 0.62 : 0;
  micro.Fcl_EYE_Joy = 0;
  micro.Fcl_EYE_Fun *= 0.3;
  // 平时那点甜笑和扬眉不要，真正开心（数值高）时才微微笑
  micro.Fcl_MTH_Fun = SMILE_MAX * smoothstep(Math.max(micro.Fcl_MTH_Fun, glad), 0.48, 0.62);
  micro.Fcl_MTH_Joy = 0;
  micro.Fcl_MTH_Up = 0;
  micro.Fcl_MTH_SkinFung = 0;
  micro.Fcl_BRW_Fun *= smoothstep(micro.Fcl_BRW_Fun, 0.30, 0.50);
  micro.Fcl_BRW_Joy = 0;
  targets.happy = 0;
  return shut;
}
