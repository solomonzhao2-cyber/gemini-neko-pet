import * as THREE from 'three';
import { clamp } from './vrm_renderer.js';
import { measureArm, solveArm } from './vrm_arm_ik.js';
import { createIdleActs, pokeFrame } from './vrm_idle_acts.js';
import { showActFrame } from './vrm_show_acts.js';
import { gameReactFrame } from './vrm_game_react.js';
import { createChatEmotion } from './vrm_chat_emotion.js';
import { createSpringLife } from './vrm_spring_life.js';
import { measureLegs, openLegs } from './vrm_leg_space.js';
import { createDropReaction, legLift } from './vrm_drop.js';

// 临时四元数/向量复用（避免每帧 GC）
const _tmpEuler = new THREE.Euler();
const _tmpQuat = new THREE.Quaternion();
const _tmpVec = new THREE.Vector3();
const _tmpVecA = new THREE.Vector3();
const _tmpVecB = new THREE.Vector3();
const _tmpVecC = new THREE.Vector3();
const _tmpVecD = new THREE.Vector3();

function blendBoneRot(humanoid, name, x, y, z, weight, order = 'XYZ') {
  if (weight <= 0.001) return;
  const node = humanoid.getNormalizedBoneNode(name);
  if (!node) return;
  _tmpEuler.set(x, y, z, order);
  _tmpQuat.setFromEuler(_tmpEuler);
  if (weight >= 0.999) {
    node.quaternion.copy(_tmpQuat);
  } else {
    node.quaternion.slerp(_tmpQuat, weight);
  }
}

// WHY-NOT: addBoneRot 执行四元数累乘（node.quaternion.multiply），仅允许在每帧已由
// humanoid.resetNormalizedPose() 或 VRMA/blendBoneRot 覆写干净基准后调用；
// 若对未驱动轨道的骨骼（如 idle_loop.vrma 缺失的 head）直接累乘，会每帧叠加导致头部原地拧成麻花并甩飞长发。
function addBoneRot(humanoid, name, x, y, z) {
  const node = humanoid.getNormalizedBoneNode(name);
  if (!node) return;
  _tmpEuler.set(x, y, z, 'XYZ');
  _tmpQuat.setFromEuler(_tmpEuler);
  node.quaternion.multiply(_tmpQuat);
}

const smooth01 = (p) => p * p * (3.0 - 2.0 * p);
const rampTo = (value, on, step) => clamp(value + (on ? step : -step), 0.0, 1.0);

/** 打字节拍：连敲 / 停顿的包络、左右腕错拍、四指独立起落（书桌与悬浮键盘共用） */
function typingRhythm(t) {
  const phrase = (t * 0.24) % 1.0;
  const burst = phrase < 0.76
    ? (0.82 + 0.18 * Math.sin(phrase * Math.PI * 3.0))
    : (phrase < 0.88 ? 0.08 : 0.72);
  const finger = (phase) => {
    const s = Math.sin(phase);
    return (s > 0 ? Math.pow(s, 0.85) * 0.48 : s * 0.10) * burst;
  };
  return {
    tapL: Math.sin(t * 8.6 + Math.sin(t * 1.5) * 0.45) * burst,
    tapR: Math.sin(t * 9.3 + 2.35 + Math.cos(t * 1.2) * 0.40) * burst,
    fingers: {
      left: [finger(t * 10.2 + 0.15), finger(t * 10.9 + 1.85), finger(t * 9.3 + 3.45), finger(t * 8.4 + 4.95)],
      right: [finger(t * 10.6 + 1.35), finger(t * 9.8 + 3.10), finger(t * 9.0 + 4.65), finger(t * 8.6 + 0.75)]
    }
  };
}

// 坐姿大腿抬起角度（弧度，约 84°）：再小就像斜靠着，不像坐
const SEAT_THIGH = 1.46;
const DESK_CHAIR_TOP = 0.475; // 两张书桌椅的坐面高度，换椅子要同步改
// 猫耳沙发坐垫承托高度（米，标准身高 1.55m 下）
const LOUNGE_SEAT_TOP = 0.478;
// 坐窗沿时窗口上边缘在画面中的高度（自下往上比例），须与 PetMotionController.currentSitEmbedOffset 的 0.35 一致
const WINDOW_EDGE_FRAC = 0.35;

/** 窗口上边缘对应的世界高度：由相机反推，换模型 / 改缩放都能对齐 */
function windowEdgeWorldY(camera) {
  const depth = 0.12; // 大腿中段离身体中线的前后距离
  _tmpVec.set(0, WINDOW_EDGE_FRAC * 2.0 - 1.0, 0.5).unproject(camera).sub(camera.position);
  if (Math.abs(_tmpVec.z) < 1e-4) return 0.48;
  return clamp(camera.position.y + _tmpVec.y * (depth - camera.position.z) / _tmpVec.z, 0.30, 0.75);
}

// 思考姿态双手落点（约定同 vrm_idle_acts.js）
const THINK_CHIN = { frame: 'face', p: [-0.13, -0.435, 0.25], fingers: [0.55, 1, 0.1], back: [-0.5, 0.1, 1], curl: 1.3 };
const THINK_ELBOW = { frame: 'chest', p: [-0.16, -0.10, 0.44], fingers: [-1, 0.12, 0.05], back: [0.1, -0.35, 1], pole: [0.9, -0.6, 0], curl: 0.8 };

function applyGentleHandCurl(humanoid, curlScale, weight, fingerTapOffsets = null, sides = ['left', 'right']) {
  if (weight <= 0.005) return;
  const c = curlScale;
  const fingers = [
    ['Index', 0.24, 0.26, 0.18],
    ['Middle', 0.30, 0.32, 0.22],
    ['Ring', 0.38, 0.38, 0.24],
    ['Little', 0.46, 0.44, 0.28]
  ];
  for (let i = 0; i < fingers.length; i++) {
    const [name, p, m, d] = fingers[i];
    for (const side of sides) {
      const sign = side === 'left' ? -1 : 1;
      const tap = fingerTapOffsets ? (fingerTapOffsets[side][i] || 0) : 0;
      blendBoneRot(humanoid, `${side}${name}Proximal`, 0, 0, sign * (p * c + tap), weight);
      blendBoneRot(humanoid, `${side}${name}Intermediate`, 0, 0, sign * (m * c + tap * 0.85), weight);
      blendBoneRot(humanoid, `${side}${name}Distal`, 0, 0, sign * (d * c + tap * 0.55), weight);
    }
  }
  // 严格采用 VRM 1.0 规范拇指三节骨名 (Metacarpal / Proximal / Distal)
  for (const side of sides) {
    const sign = side === 'left' ? -1 : 1;
    blendBoneRot(humanoid, `${side}ThumbMetacarpal`, 0.08 * c, sign * 0.14 * c, sign * 0.08 * c, weight);
    blendBoneRot(humanoid, `${side}ThumbProximal`, 0.04 * c, sign * 0.18 * c, sign * 0.10 * c, weight);
    blendBoneRot(humanoid, `${side}ThumbDistal`, 0, sign * 0.12 * c, sign * 0.06 * c, weight);
  }
}

function shouldUseProceduralOverride(state, vrmaCtrl) {
  const hasActiveVrma = vrmaCtrl.hasActiveAction();
  const room = state.roomPose;
  if (room && room.active) {
    if (room.phase === 'walking' || room.isWalking) {
      return !vrmaCtrl.isDrivingLocomotion('walk');
    }
    if (room.phase === 'sit_exit' || room.phase === 'sit_enter') {
      return true;
    }
    const act = room.activity;
    // 站姿伸懒腰若命中清洗后的真动捕 Stretch_Yawn.vrma，100% 交由动捕驱动（零 50/50 折半）
    if (act === 'rug_stretch') {
      return vrmaCtrl.getActiveKey() !== 'Stretch_Yawn.vrma';
    }
    if (act === 'desk_coding' || act === 'desk_thinking' || act === 'bedroom_mirror' || act === 'sofa_sit' || act === 'sofa_nap' || act === 'bed_change' || act === 'bed_sleep' || act === 'apologizing') {
      return true;
    }
    if (act === 'celebrating' && room.celebrateInPlace) {
      return true;
    }
    return !hasActiveVrma;
  }
  const loco = state.locomotionState || 'idle';
  if (state.isGrabbed || loco === 'dragged' || state.isSleepy) return true;
  // 空中幻化坐具（悬浮弦月 / 星月秋千）与窗沿坐姿/口袋沙发优先级高于地面行走，杜绝坐具内原地迈步
  if (state.aerialSeat === 'crescentMoon' || state.aerialSeat === 'starSwing') return true;
  // 地面行走与跳跃/漂浮的优先级高于 coding/thinking/typingPulse：确保移动时永远真迈步或真浮空，绝不直立平移！
  if (loco === 'walk' || loco === 'jog' || loco === 'crouch' || loco === 'crouchWalk') {
    return !vrmaCtrl.isDrivingLocomotion(loco);
  }
  if (loco === 'jumpAnticipation' || loco === 'jumpAscend' || loco === 'jumpFall' || loco === 'jumpLand') {
    return true;
  }
  if (state.activity === 'sitting' || loco === 'sitEnter' || loco === 'sitIdle' || loco === 'sitExit') return true;
  if (loco === 'stretch' || loco === 'loungeSit' || loco === 'loungeNap') return true;
  if (state.activity === 'eating' || state.typingPulse > 0.05) return true;
  if (state.currentMood === 'thinking' || state.currentMood === 'coding' || state.currentMood === 'apologizing') return true;
  if (state.isWalking) {
    return !vrmaCtrl.isDrivingLocomotion('walk');
  }
  if (!hasActiveVrma) return true;
  return false;
}

function targetYawForLocomotion(state) {
  const loco = state.locomotionState || (state.isWalking ? 'walk' : 'idle');
  const dir = state.facingLeft ? -1.0 : 1.0;
  switch (loco) {
    case 'walk':
      return dir * 0.62; // 约 ±35° 3/4 斜侧身行走：左右双腿清晰错开可见交替迈步，避免 75° 纯侧身遮挡后腿
    case 'jog':
      return dir * 0.70; // 约 ±40° 3/4 快步走
    case 'crouchWalk':
      return dir * 0.68;
    case 'crouch':
      return dir * 0.42;
    case 'jumpAnticipation':
    case 'jumpAscend':
    case 'jumpFall':
    case 'jumpLand':
      // 优雅 25° 微侧身（告别 92° 僵硬大侧身，既保留飞行方向感又能看到甜美正脸）
      return dir * 0.44;
    case 'sitEnter':
    case 'sitIdle':
    case 'sitExit':
      return state.facingLeft ? -0.20 : 0.0;
    case 'loungeSit':
    case 'loungeNap':
      // 与口袋星月小沙发保持一致的 3/4 立体微斜角，凸显沙发轮廓与坐躺侧颜
      return state.facingLeft ? -0.26 : 0.26;
    case 'stretch':
      return state.facingLeft ? -0.14 : 0.10;
    case 'dragged':
      return 0.0;
    default:
      return state.facingLeft ? -0.24 : 0.0;
  }
}

const MICRO_MORPH_KEYS = [
  'Fcl_MTH_Fun',
  'Fcl_MTH_Up',
  'Fcl_MTH_Small',
  'Fcl_MTH_Joy',
  'Fcl_MTH_Sorrow',
  'Fcl_MTH_SkinFung',
  'Fcl_EYE_Fun',
  'Fcl_EYE_Joy',
  'Fcl_EYE_Joy_R',
  'Fcl_EYE_Close_R',
  'Fcl_BRW_Angry',
  'Fcl_BRW_Fun',
  'Fcl_BRW_Joy',
  'Fcl_BRW_Sorrow'
];

const MICRO_MORPH_PRESERVE_PREFIX = '__neko_micro_';

function findMicroMorphIndex(dict, dictKeys, key) {
  let idx = dict[key];
  if (typeof idx === 'number') return idx;
  const preservedIdx = dict[`${MICRO_MORPH_PRESERVE_PREFIX}${key}`];
  if (typeof preservedIdx === 'number') return preservedIdx;
  // 通用后缀匹配：兼容 Blender/Unity 导出的 `<Prefix>.<Key>` 等命名，限定分隔符防止误配 `_R`/`_L`
  const matchedName = dictKeys.find((k) => (
    k.endsWith(`.${key}`) || k.endsWith(`/${key}`) || k.endsWith(`:${key}`)
  ));
  return matchedName !== undefined ? dict[matchedName] : undefined;
}

/**
 * 在调用 VRMUtils.combineMorphs(vrm) 之前执行：
 * 通过精准 + 通用后缀匹配将本引擎使用的独立微表情登记为内部保留绑定，
 * 既保留 combineMorphs 压缩冗余 morph 的显存收益，又避免独立 Fcl_* 微表情被一刀清零。
 */
export function preserveMicroMorphsBeforeCombine(vrm, VRMExpression, VRMExpressionMorphTargetBind) {
  if (!vrm || !vrm.scene || !vrm.expressionManager || !VRMExpression || !VRMExpressionMorphTargetBind) return 0;
  const mgr = vrm.expressionManager;
  const keyBinds = new Map(); // key -> Array<{ mesh, index }>

  vrm.scene.traverse((obj) => {
    if (!obj.isMesh || !obj.morphTargetDictionary || !obj.morphTargetInfluences) return;
    const dict = obj.morphTargetDictionary;
    const dictKeys = Object.keys(dict);
    for (const key of MICRO_MORPH_KEYS) {
      const idx = findMicroMorphIndex(dict, dictKeys, key);
      if (typeof idx !== 'number') continue;
      if (!keyBinds.has(key)) keyBinds.set(key, []);
      keyBinds.get(key).push({ mesh: obj, index: idx });
    }
  });

  let registered = 0;
  for (const [key, entries] of keyBinds.entries()) {
    const exprName = `${MICRO_MORPH_PRESERVE_PREFIX}${key}`;
    if (typeof mgr.getExpression === 'function' && mgr.getExpression(exprName)) continue;
    const expr = new VRMExpression(exprName);
    for (const { mesh, index } of entries) {
      expr.addBind(new VRMExpressionMorphTargetBind({ primitives: [mesh], index, weight: 1.0 }));
    }
    mgr.registerExpression(expr);
    registered++;
  }
  return registered;
}

const TRANSITION_BONES = [
  'hips', 'spine', 'chest', 'upperChest',
  'leftShoulder', 'rightShoulder',
  'leftUpperArm', 'rightUpperArm',
  'leftLowerArm', 'rightLowerArm',
  'leftHand', 'rightHand',
  'leftUpperLeg', 'rightUpperLeg',
  'leftLowerLeg', 'rightLowerLeg',
  'leftFoot', 'rightFoot'
];

function easeInOutCubic(t) {
  const x = clamp(t, 0.0, 1.0);
  return x < 0.5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2;
}

function easeOutCubic(t) {
  const x = clamp(t, 0.0, 1.0);
  return 1 - Math.pow(1 - x, 3);
}

export function createPoseController() {
  const exprCurrent = { happy: 0, sad: 0, surprised: 0, relaxed: 0 };
  let catFangCurrent = 0.0;
  const microMorphCurrent = Object.fromEntries(MICRO_MORPH_KEYS.map((k) => [k, 0]));
  let cachedFaceVrm = null;
  let cachedFaceMeshes = [];
  let cachedHasSkinFungMorph = false;

  // 跨姿态短时过渡快照（在程序化活动切换及进出 VRMA 边沿生效 ~0.30s 后释放，绝不常驻糊掉 VRMA 真动捕！）
  let lastPoseSignature = null;
  let lastWantProc = false;
  const lastFrameQuats = new Map();
  let lastFrameHipsPos = null;
  let transitionFromQuats = null;
  let transitionFromHipsPos = null;
  let transitionRemain = 0.0;
  let transitionDuration = 0.30;
  let aerialBaseY = 0.0;
  let lastCodingHandsDebug = null;
  const idleActs = createIdleActs();
  const chatEmotion = createChatEmotion();
  let chatFrame = null;
  let chatHandRamp = 0.0;
  const springLife = createSpringLife();
  const dropReaction = createDropReaction();
  let dropFrame = null;
  let legSpec = null;
  let legOpenBlend = 0.0;
  let thinkBlend = 0.0;
  let armSpec = null;
  let armSpecVrm = null;
  let typingRamp = 0.0;
  let typingHold = null; // 最近一次键盘落点（角色局部坐标），收手过程中继续参照，避免手一帧弹开
  let thinkRamp = 0.0;
  const headAdd = new THREE.Vector3();
  let bodyLifeBlend = 0.0;
  let idleActFrame = null;

  // 手部目标复用向量
  const handGoal = { wrist: new THREE.Vector3(), pole: new THREE.Vector3(), fingers: new THREE.Vector3(), back: new THREE.Vector3() };
  const frameQuat = new THREE.Quaternion();
  const framePos = new THREE.Vector3();
  const rootQuat = new THREE.Quaternion();
  const VRM0_FLIP = new THREE.Quaternion(0, 1, 0, 0);

  /** 键盘面（世界坐标 pos + quat，局部 +Z 指向屏幕、+Y 朝上）上的双手落点 */
  function placeHandsOnKeys(humanoid, pos, quat, halfSpan, rhythm, simTime, weight) {
    for (const side of ['left', 'right']) {
      const sx = side === 'left' ? 1 : -1;
      const tap = side === 'left' ? rhythm.tapL : rhythm.tapR;
      const wander = Math.sin(simTime * 0.9 + sx * 1.3);
      handGoal.fingers.set(-0.16 * sx, -0.16, 1).applyQuaternion(quat).normalize();
      handGoal.back.set(0, 1, 0.16).applyQuaternion(quat).normalize();
      handGoal.pole.set(0.62 * sx, -0.75, -0.25).applyQuaternion(rootQuat).normalize();
      // 指尖落点 → 反推手腕：沿手指后退约八成手长，并抬高到指节能自然下弯触键
      handGoal.wrist.set(sx * halfSpan + wander * 0.010, 0.006 + Math.max(0, -tap) * 0.007, 0.004 + Math.sin(simTime * 0.7 + sx) * 0.010)
        .applyQuaternion(quat).add(pos)
        .addScaledVector(handGoal.fingers, -armSpec.handLen * 0.86)
        .addScaledVector(handGoal.back, armSpec.handLen * 0.40);
      solveArm(humanoid, side, handGoal, weight);
    }
  }

  /** 把小动作里的单手目标换算成世界坐标并求解 */
  function placeActHand(vrm, side, goal, weight) {
    const humanoid = vrm.humanoid;
    const node = humanoid.getNormalizedBoneNode(goal.frame === 'face' ? 'head' : goal.frame);
    if (!node) return;
    node.updateWorldMatrix(true, false);
    node.getWorldPosition(framePos);
    node.getWorldQuaternion(frameQuat);
    if (vrm.meta && vrm.meta.metaVersion === '0') frameQuat.multiply(VRM0_FLIP);
    if (goal.frame === 'face') {
      const eye = humanoid.getNormalizedBoneNode('leftEye');
      _tmpVec.set(0, eye ? eye.position.y : armSpec.armLen * 0.2, eye ? Math.abs(eye.position.z) : 0).applyQuaternion(frameQuat);
      framePos.add(_tmpVec);
    }
    const sx = side === 'left' ? 1 : -1;
    handGoal.wrist.fromArray(goal.p).multiplyScalar(armSpec.armLen).applyQuaternion(frameQuat).add(framePos);
    handGoal.fingers.fromArray(goal.fingers).applyQuaternion(frameQuat).normalize();
    handGoal.back.fromArray(goal.back).applyQuaternion(frameQuat).normalize();
    if (goal.pole) handGoal.pole.fromArray(goal.pole); else handGoal.pole.set(0.55 * sx, -0.85, -0.1);
    handGoal.pole.applyQuaternion(rootQuat).normalize();
    solveArm(humanoid, side, handGoal, weight);
    applyGentleHandCurl(humanoid, goal.curl, weight, null, [side]);
  }

  function resetTransitionSnapshot() {
    idleActs.reset();
    chatEmotion.reset();
    chatFrame = null;
    chatHandRamp = 0.0;
    dropReaction.reset();
    dropFrame = null;
    legOpenBlend = 0.0;
    thinkBlend = 0.0;
    thinkRamp = 0.0;
    typingRamp = 0.0;
    typingHold = null;
    headAdd.set(0, 0, 0);
    bodyLifeBlend = 0.0;
    lastPoseSignature = null;
    lastWantProc = false;
    lastFrameQuats.clear();
    lastFrameHipsPos = null;
    transitionFromQuats = null;
    transitionFromHipsPos = null;
    transitionRemain = 0.0;
    aerialBaseY = 0.0;
    catFangCurrent = 0.0;
    lastCodingHandsDebug = null;
  }

  function snapshotCurrentBones(humanoid, targetMap) {
    targetMap.clear();
    if (!humanoid) return;
    for (const name of TRANSITION_BONES) {
      const node = humanoid.getNormalizedBoneNode(name);
      if (node) {
        targetMap.set(name, node.quaternion.clone());
      }
    }
  }

  function resolveFaceMorphBindings(vrm) {
    if (cachedFaceVrm === vrm) return cachedFaceMeshes;
    cachedFaceVrm = vrm;
    cachedFaceMeshes = [];
    cachedHasSkinFungMorph = false;
    for (const k of MICRO_MORPH_KEYS) {
      microMorphCurrent[k] = 0;
    }
    catFangCurrent = 0.0;
    if (!vrm || !vrm.scene) return cachedFaceMeshes;
    vrm.scene.traverse((obj) => {
      if (!obj.isMesh || !obj.morphTargetDictionary || !obj.morphTargetInfluences) return;
      const dict = obj.morphTargetDictionary;
      const dictKeys = Object.keys(dict);
      const indices = {};
      let foundAny = false;
      for (const key of MICRO_MORPH_KEYS) {
        const idx = findMicroMorphIndex(dict, dictKeys, key);
        if (typeof idx === 'number') {
          indices[key] = idx;
          if (key === 'Fcl_MTH_SkinFung') cachedHasSkinFungMorph = true;
          foundAny = true;
        }
      }
      if (foundAny) {
        cachedFaceMeshes.push({ mesh: obj, indices });
      }
    });
    return cachedFaceMeshes;
  }

  /** 打输红温的动作进度：低头 w、捶桌手掌高度 lift（0 砸到桌面，1 举起）、砸下的震动 jolt。连捶三下就缓过来 */
  function gameLoseFrame(room) {
    const t = room.gameLoseT;
    if (!(t >= 0.0)) return null;
    const START = 0.5;
    const BEAT = 0.5;
    const HITS = 3;
    const w = smooth01(clamp((t - 0.2) / 0.4, 0.0, 1.0)) * smooth01(clamp((4.2 - t) / 1.0, 0.0, 1.0));
    const beat = (t - START) / BEAT;
    const p = beat % 1.0;
    // 慢举快砸：前七成抬手，后三成落下
    const lift = beat > 0.0 && beat < HITS ? (p < 0.68 ? smooth01(p / 0.68) : 1.0 - Math.pow((p - 0.68) / 0.32, 2.0)) : 0.0;
    const sinceHit = beat < 1.0 ? Infinity : (beat < HITS ? p : beat - HITS) * BEAT;
    const jolt = Math.exp(-sinceHit * 9.0) * w;
    return { t, w, lift, jolt, anger: smooth01(clamp(t / 0.4, 0.0, 1.0)) * smooth01(clamp((4.8 - t) / 1.2, 0.0, 1.0)) };
  }

  /**
   * 左手撑在桌面上，右手一下下捶桌子（落点在显示器外侧的空桌面，镜头看得见）。
   * WHY-NOT: 不做握拳：现用模型的手指网格几乎不跟指骨弯曲，弯到底也只是张着手，像抽筋。
   */
  function placeLoseHands(humanoid, room, lose) {
    const { pos, quat, deskY } = room.typingSurface;
    for (const side of ['left', 'right']) {
      const sx = side === 'left' ? 1 : -1;
      const lift = side === 'right' ? lose.lift : 0.0;
      handGoal.fingers.set(side === 'left' ? -0.5 : 0.15, -0.10 + lift * 0.75, 1).applyQuaternion(quat).normalize();
      handGoal.back.set(0, 1, 0.10 - lift * 0.75).applyQuaternion(quat).normalize();
      handGoal.pole.set(0.95 * sx, -0.35, -0.2).applyQuaternion(rootQuat).normalize();
      handGoal.wrist.set(side === 'left' ? 0.0 : -0.30, 0, side === 'left' ? 0.0 : 0.07).applyQuaternion(quat).add(pos);
      handGoal.wrist.y = deskY + 0.040 + lift * 0.25;
      solveArm(humanoid, side, handGoal, lose.w);
      applyGentleHandCurl(humanoid, 0.4, lose.w, null, [side]);
    }
  }

  function applyHandGoals(ctx) {
    const { vrm, dtSec, state, rendererCtx, vrmaCtrl, room, loco, isRoomMode } = ctx;
    const humanoid = vrm.humanoid;
    const root = rendererCtx.avatarRoot;
    root.updateWorldMatrix(true, false);
    root.getWorldQuaternion(rootQuat);
    const busy = state.isGrabbed || state.isSleepy || ctx.isJumpPhase || Boolean(state.specialActionId) || Boolean(dropFrame);

    // 双腿间距：行走 / 动捕驱动下肢时不介入
    legOpenBlend += ((ctx.legsPosed ? 1.0 : 0.0) - legOpenBlend) * Math.min(1.0, dtSec * 9.0);
    if (dropFrame) {
      const { legs, spine, chest } = dropFrame.pose;
      const w = dropFrame.weight;
      blendBoneRot(humanoid, 'hips', 0, 0, 0, w);
      blendBoneRot(humanoid, 'leftUpperLeg', legs.lt, 0.03, -0.03, w);
      blendBoneRot(humanoid, 'rightUpperLeg', legs.rt, -0.03, 0.03, w);
      blendBoneRot(humanoid, 'leftLowerLeg', legs.lk, 0, 0, w);
      blendBoneRot(humanoid, 'rightLowerLeg', legs.rk, 0, 0, w);
      blendBoneRot(humanoid, 'leftFoot', legs.lf, 0, 0, w);
      blendBoneRot(humanoid, 'rightFoot', legs.rf, 0, 0, w);
      blendBoneRot(humanoid, 'spine', spine[0], spine[1], spine[2], w);
      blendBoneRot(humanoid, 'chest', chest[0], chest[1], chest[2], w);
    }
    if (legSpec) openLegs(humanoid, legSpec, dropFrame ? Math.max(legOpenBlend, dropFrame.weight) : legOpenBlend);

    // 悬浮键盘：按肩、胯高度与臂长摆在身前，双手来找键盘
    let kbAnchor = null;
    if (ctx.wantHologramKeyboard && armSpec) {
      const read = (name, out) => {
        const node = humanoid.getNormalizedBoneNode(name);
        node.updateWorldMatrix(true, false);
        return root.worldToLocal(node.getWorldPosition(out));
      };
      const l = read('leftUpperArm', _tmpVecA);
      const r = read('rightUpperArm', _tmpVecB);
      const h = read('hips', _tmpVecC);
      const shoulderY = (l.y + r.y) * 0.5;
      const shoulderZ = (l.z + r.z) * 0.5;
      kbAnchor = {
        x: (l.x + r.x) * 0.5,
        y: h.y + (shoulderY - h.y) * 0.48,
        z: shoulderZ + armSpec.armLen * 0.62 + armSpec.handLen * 0.70,
        scale: clamp(armSpec.armLen / 0.46, 0.78, 1.0)
      };
    }
    const keyboard = rendererCtx.hologramKeyboard;
    keyboard.update(dtSec, ctx.wantHologramKeyboard, state.simTime, kbAnchor);

    const onDesk = ctx.isRoomDeskCoding && room.typingSurface;
    const typing = armSpec && !busy && (onDesk || kbAnchor);
    typingRamp = rampTo(typingRamp, typing, dtSec / 0.40);
    if (typing) {
      if (!typingHold) typingHold = { pos: new THREE.Vector3(), quat: new THREE.Quaternion(), halfSpan: 0.0 };
      if (onDesk) {
        _tmpVecD.copy(room.typingSurface.pos);
        frameQuat.copy(room.typingSurface.quat);
        typingHold.halfSpan = 0.068;
      } else {
        // 键面绕 X 前倾 18°（远端略低），手随键面倾斜
        keyboard.group.updateWorldMatrix(true, false);
        keyboard.group.getWorldPosition(_tmpVecD);
        _tmpQuat.setFromEuler(_tmpEuler.set(Math.PI * 0.10, 0, 0, 'XYZ'));
        frameQuat.copy(rootQuat).multiply(_tmpQuat);
        typingHold.halfSpan = 0.088 * kbAnchor.scale;
      }
      root.worldToLocal(typingHold.pos.copy(_tmpVecD));
      typingHold.quat.copy(rootQuat).invert().multiply(frameQuat);
    }
    if (typingHold && typingRamp > 0.0) {
      root.localToWorld(_tmpVecD.copy(typingHold.pos));
      frameQuat.copy(rootQuat).multiply(typingHold.quat);
      placeHandsOnKeys(humanoid, _tmpVecD, frameQuat, typingHold.halfSpan, typingRhythm(state.simTime), state.simTime, smooth01(typingRamp));
    }

    const lose = ctx.isRoomGaming && armSpec && !busy ? gameLoseFrame(room) : null;
    if (lose && lose.w > 0.001) placeLoseHands(humanoid, room, lose);
    const react = ctx.isRoomGaming && armSpec && !busy ? gameReactFrame(room.gameRound) : null;

    // 待机小动作
    const calm = state.currentMood === 'idle' || (state.currentMood === 'celebrating' && state.celebratingHandDropped);
    const coding = Boolean(typing);
    const placeOk = isRoomMode
      ? (room.phase === 'idle' && (room.activity === 'rug_idle' || room.activity === 'window_gaze' || room.activity === 'sofa_sit'))
      : (loco === 'idle' || loco === 'loungeSit' || loco === 'sitIdle') && !state.isWalking && !ctx.isAerialSeat;
    chatFrame = chatEmotion.update(dtSec, { blocked: busy });
    state.chatEmotionKey = chatEmotion.getKey();
    // 手在忙（敲键盘 / 托腮 / 走路 / 吃东西 / 播整身动作）时只用表情、头和尾巴回应，不抢手
    const wantChatHands = Boolean(chatFrame) && Boolean(armSpec) && !coding && calm && placeOk
      && state.activity !== 'eating' && vrmaCtrl.getOneShotUntil() <= state.simTime;
    chatHandRamp = rampTo(chatHandRamp, wantChatHands, dtSec / 0.40);
    const handsFree = Boolean(armSpec) && !busy && !chatFrame && !lose && !react && state.activity !== 'eating' && state.typingPulse <= 0.05
      && vrmaCtrl.getOneShotUntil() <= state.simTime;
    const allowed = handsFree && (idleActs.isRequested()
      ? placeOk && (calm || state.currentMood === 'celebrating')
      : (coding ? !ctx.isRoomGaming : (calm && placeOk)) && state.pettingGlow < 0.1 && state.simTime >= state.pokeExprUntil
        && !state.microIdleKind && !vrmaCtrl.getActiveIdleVarietyKey());
    const seated = ctx.isRoomSeated || ctx.isLounge || state.activity === 'sitting' || loco === 'sitIdle';
    const act = idleActs.update(dtSec, { allowed, seated, coding });
    state.idleActKey = act ? act.key : null;
    state.idleActWeight = act ? act.weight : 0.0;

    // 站立待机时缓慢换重心：胯先动，胸和头依次慢半拍，避免整个人像一块板
    const wantLife = !isRoomMode && calm && loco === 'idle' && !busy && !state.isWalking && vrmaCtrl.getActiveKey() === 'idle_loop.vrma';
    bodyLifeBlend += ((wantLife ? 1.0 : 0.0) - bodyLifeBlend) * Math.min(1.0, dtSec * 2.5);
    if (bodyLifeBlend > 0.01) {
      const wave = (lag) => Math.sin(state.simTime * 0.66 - lag) * 0.74 + Math.sin((state.simTime * 0.66 - lag) * 0.43 + 1.1) * 0.26;
      const w = bodyLifeBlend;
      addBoneRot(humanoid, 'hips', 0, wave(0) * 0.05 * w, -wave(0) * 0.030 * w);
      addBoneRot(humanoid, 'spine', 0, wave(0.45) * 0.03 * w, wave(0.45) * 0.038 * w);
      addBoneRot(humanoid, 'chest', 0, wave(0.9) * 0.05 * w, wave(0.9) * 0.034 * w);
      addBoneRot(humanoid, 'neck', wave(2.1) * 0.02 * w, wave(1.5) * 0.05 * w, -wave(1.5) * 0.045 * w);
    }

    // 思考：指背托住下巴；站立时另一只手横在身前托肘
    const wantThink = armSpec && !busy && state.currentMood === 'thinking' && state.activity !== 'eating'
      && (isRoomMode ? ctx.isRoomDeskThinking : (loco === 'idle' || loco === 'sitIdle' || loco === 'loungeSit') && !state.isWalking);
    thinkRamp = rampTo(thinkRamp, wantThink, dtSec / 0.45);
    thinkBlend = smooth01(thinkRamp);
    if (armSpec && thinkBlend > 0.01) {
      placeActHand(vrm, 'right', THINK_CHIN, thinkBlend);
      if (!seated && !isRoomMode) placeActHand(vrm, 'left', THINK_ELBOW, thinkBlend);
    }

    if (dropFrame) {
      const w = dropFrame.weight;
      const [hx, hy, hz] = dropFrame.pose.head;
      addBoneRot(humanoid, 'head', hx * w, hy * w, hz * w);
      if (armSpec) {
        placeActHand(vrm, 'left', dropFrame.pose.left, w);
        placeActHand(vrm, 'right', dropFrame.pose.right, w);
      }
    }

    if (react && !chatFrame) {
      const { weight: w, pose } = react;
      const hips = humanoid.getNormalizedBoneNode('hips');
      if (hips) hips.position.y += pose.lift * w;
      addBoneRot(humanoid, 'leftLowerLeg', pose.kick * w, 0, 0);
      addBoneRot(humanoid, 'rightLowerLeg', -pose.kick * w, 0, 0);
      for (const bone of ['spine', 'chest', 'head']) {
        const r = pose[bone];
        addBoneRot(humanoid, bone, r[0] * w, r[1] * w, r[2] * w);
      }
      for (const side of ['left', 'right']) {
        for (const [goal, k] of pose[side]) placeActHand(vrm, side, goal, w * k);
      }
    }
    if (act) {
      const w = act.weight;
      for (const bone of ['hips', 'spine', 'chest', 'head']) {
        const r = act.pose[bone];
        if (r) addBoneRot(humanoid, bone, r[0] * w, r[1] * w, r[2] * w);
      }
      if (act.pose.left) placeActHand(vrm, 'left', act.pose.left, w);
      if (act.pose.right) placeActHand(vrm, 'right', act.pose.right, w);
    }
    if (chatFrame) {
      const w = chatFrame.weight;
      const handW = w * smooth01(chatHandRamp);
      for (const bone of ['spine', 'head']) {
        const r = chatFrame.pose[bone];
        // 敲键盘时上身不动、头只动一半，避免趴到桌上
        const k = bone === 'spine' ? handW : (coding ? w * 0.5 : w);
        if (r) addBoneRot(humanoid, bone, r[0] * k, r[1] * k, r[2] * k);
      }
      if (handW > 0.005) {
        if (chatFrame.pose.left) placeActHand(vrm, 'left', chatFrame.pose.left, handW);
        if (chatFrame.pose.right) placeActHand(vrm, 'right', chatFrame.pose.right, handW);
      }
    }

    // 亲密动作：转圈 / 轻舞 / 光环
    const show = armSpec && !dropFrame && !state.isGrabbed
      ? showActFrame(state.specialStage, state.specialActionUntil - state.specialActionStartAt) : null;
    if (show) {
      for (const bone of ['hips', 'spine', 'chest', 'head']) {
        const r = show.pose[bone];
        if (r) addBoneRot(humanoid, bone, r[0] * show.weight, r[1] * show.weight, r[2] * show.weight);
      }
      for (const side of ['left', 'right']) {
        for (const [goal, k] of show.pose[side]) placeActHand(vrm, side, goal, show.weight * k);
      }
    }
    idleActFrame = dropFrame || show || chatFrame || react || act;

    springLife.update(vrm, dtSec, state.simTime, {
      tail: (idleActFrame && idleActFrame.pose.tail) || null,
      mood: isRoomMode && room.activity === 'bed_sleep' && room.lieBlend > 0.5 ? 'bed'
        : (state.isSleepy || (isRoomMode ? room.activity === 'sofa_nap' : loco === 'loungeNap')) ? 'drowsy'
        : (state.pettingGlow > 0.2 ? 'petting'
          : chatFrame ? chatFrame.tailMood
          : isRoomMode && room.phase === 'idle' && (room.activity === 'desk_coding' || room.activity === 'desk_thinking') && (room.isGaming || room.deskSurge > 0.2)
            ? (room.isGaming && room.gameLoseT < 0.0 ? (room.gameRound && room.gameRound.kind === 'cheer' ? 'celebrating' : 'petting') : 'angry')
          : (state.microIdleKind === 'happyWiggle' ? 'celebrating' : state.currentMood)),
      seated,
      rootNode: root,
      deskY: isRoomMode && room.seatedAnchor === 'desk' && room.phase === 'idle' ? room.typingSurface.deskY + 0.012 : null
    });
  }

  function updatePoseAndExpressions({ vrm, dtSec, state, rendererCtx, vrmaCtrl, accessories }) {
    if (!vrm) return;
    state.simTime += dtSec;

    const humanoid = vrm.humanoid;
    const expr = vrm.expressionManager;
    const faceMorphBindings = resolveFaceMorphBindings(vrm);
    const hasFineFaceMorphs = faceMorphBindings.length > 0;

    // 1. 单次 VRMA 回收与庆祝态 2.35s 自动收手
    vrmaCtrl.stepTimersAndUpdate(dtSec, state);

    // 2. 平滑插值输入信号
    state.smoothMouthOpen += (state.targetMouthOpen - state.smoothMouthOpen) * Math.min(1.0, dtSec * 18.0);
    state.grabAngleRad += (state.targetGrabAngleRad - state.grabAngleRad) * Math.min(1.0, dtSec * 11.0);
    state.smoothLookX += (state.targetLookX - state.smoothLookX) * Math.min(1.0, dtSec * 7.5);
    state.smoothLookY += (state.targetLookY - state.smoothLookY) * Math.min(1.0, dtSec * 7.5);
    state.smoothFlightX = (state.smoothFlightX || 0) + ((state.flightVelX || 0) - (state.smoothFlightX || 0)) * Math.min(1.0, dtSec * 7.0);
    state.smoothFlightY = (state.smoothFlightY || 0) + ((state.flightVelY || 0) - (state.smoothFlightY || 0)) * Math.min(1.0, dtSec * 7.0);
    state.pokeBounce *= Math.pow(0.025, dtSec);
    if (state.pokeBounce < 0.002) state.pokeBounce = 0;
    state.pettingGlow *= Math.pow(0.16, dtSec);
    if (state.pettingGlow < 0.002) state.pettingGlow = 0;
    state.typingPulse = (state.typingPulse || 0) * Math.pow(0.015, dtSec);
    if (state.typingPulse < 0.005) state.typingPulse = 0;
    state.landingSquash *= Math.pow(0.006, dtSec);
    if (state.landingSquash < 0.002) state.landingSquash = 0;

    // 日常随机微生态小动作调度（静止待机或已收手庆祝态下每 7~13s 偶发一次轻柔微动/单眼 Wink，打破呆板）
    const loco = state.locomotionState || (state.isWalking ? 'walk' : 'idle');
    const isCalmIdleLike = (state.currentMood === 'idle' || (state.currentMood === 'celebrating' && state.celebratingHandDropped));
    if (isCalmIdleLike && state.activity === 'none' && loco === 'idle' && !state.isGrabbed && !state.isSleepy && !state.isWalking) {
      if (!state.microIdleKind && !state.idleActKey && state.simTime >= state.nextMicroIdleAt) {
        const pool = ['lookAround', 'headTilt', 'happyWiggle', 'wink'];
        state.microIdleKind = pool[Math.floor(Math.random() * pool.length)];
        state.microIdleStartAt = state.simTime;
        state.microIdleDuration = state.microIdleKind === 'wink' ? 1.35 : 2.3;
      } else if (state.microIdleKind && (state.simTime - state.microIdleStartAt) >= state.microIdleDuration) {
        state.microIdleKind = null;
        state.nextMicroIdleAt = state.simTime + 7.0 + Math.random() * 6.0;
      }
    } else {
      state.microIdleKind = null;
    }

    if (armSpecVrm !== vrm) {
      armSpecVrm = vrm;
      armSpec = humanoid ? measureArm(humanoid) : null;
      legSpec = humanoid ? measureLegs(vrm) : null;
    }

    // 3. Layer 0：先重置归一化骨架到干净单位基准，再推进 VRMA 动捕混合器
    // WHY-NOT: idle_loop.vrma 仅含 21 根核心轨道（不含 head 与手指），离线缺 .vrma 时更是全骨骼无轨道；
    // 每帧先 resetNormalizedPose() 既杜绝 addBoneRot 跨帧无限累乘，也防止切动作时残留上一动作末帧或污染 Mixer 初始快照。
    if (humanoid) {
      humanoid.resetNormalizedPose();
    }
    vrmaCtrl.updateMixer(dtSec);

    // 4. 容器朝向、拎起摆锤与触地弹性微蹲
    const room = state.roomPose && state.roomPose.active ? state.roomPose : null;
    const isRoomMode = Boolean(room);
    const roomPhase = isRoomMode ? (room.phase || (room.isWalking ? 'walking' : 'idle')) : 'none';
    const isRoomWalking = isRoomMode && (roomPhase === 'walking' || room.isWalking);
    const isRoomSitTransition = isRoomMode && (roomPhase === 'sit_exit' || roomPhase === 'sit_enter');
    const roomSeatBlend = isRoomMode ? clamp(Number(room.seatBlend ?? 0.0), 0.0, 1.0) : 0.0;
    const roomSeatedAnchor = isRoomMode ? (room.seatedAnchor || null) : null;
    const roomAct = isRoomMode ? room.activity : null;
    const isRoomDeskCoding = isRoomMode && roomPhase === 'idle' && roomAct === 'desk_coding';
    const isRoomDeskThinking = isRoomMode && roomPhase === 'idle' && roomAct === 'desk_thinking';
    const isRoomBedroomMirror = isRoomMode && roomPhase === 'idle' && roomAct === 'bedroom_mirror';
    const isRoomGaming = (isRoomDeskCoding || isRoomDeskThinking) && room.isGaming;
    const isRoomDesk = isRoomDeskCoding || isRoomDeskThinking || isRoomBedroomMirror;
    const isRoomSofaSit = isRoomMode && roomPhase === 'idle' && roomAct === 'sofa_sit';
    const isRoomSofaNap = isRoomMode && roomPhase === 'idle' && roomAct === 'sofa_nap';
    // 卧室躺床睡觉：根节点由 vrm_bedroom_sleep.js 放平，这里只管关节
    const isRoomBedSleep = isRoomMode && roomPhase === 'idle' && roomAct === 'bed_sleep';
    const isRoomStretch = isRoomMode && roomPhase === 'idle' && roomAct === 'rug_stretch';
    const isRoomCelebratingInPlace = isRoomMode && roomPhase === 'idle' && roomAct === 'celebrating' && room.celebrateInPlace;
    const isRoomApologizing = isRoomMode && roomPhase === 'idle' && roomAct === 'apologizing';
    const isRoomSeated = isRoomMode && (
      roomSeatBlend > 0.02
      || isRoomDesk
      || isRoomSofaSit
      || isRoomSofaNap
      || (isRoomCelebratingInPlace && (room.anchor === 'desk' || room.anchor === 'sofa'))
      || (isRoomApologizing && (room.anchor === 'desk' || room.anchor === 'sofa'))
    );
    const effectiveRoomSeatBlend = isRoomMode
      ? (isRoomSitTransition ? roomSeatBlend : (isRoomSeated ? 1.0 : 0.0))
      : 0.0;
    const activeSeatedAnchor = roomSeatedAnchor || (room ? room.anchor : null);

    const aerialSeat = (!isRoomMode && !state.isGrabbed && loco !== 'dragged' && (state.aerialSeat === 'crescentMoon' || state.aerialSeat === 'starSwing')) ? state.aerialSeat : 'none';
    const isAerialSeat = aerialSeat !== 'none';
    const flightX = state.smoothFlightX || 0.0;
    const flightY = state.smoothFlightY || 0.0;
    const flightSpeedNorm = clamp(Math.hypot(flightX, flightY), 0.0, 1.0);

    // 小房间模式下由 avatarNavRoot 控制世界导航朝向，局部 avatarRoot.rotation.y 保持归零杜绝双旋转冲突
    let targetFaceRot = isRoomMode ? 0.0 : targetYawForLocomotion(state);
    if (isAerialSeat) {
      targetFaceRot = state.facingLeft ? -0.16 : 0.16;
    } else if (!isRoomMode && (loco === 'jumpAscend' || loco === 'jumpFall') && Math.abs(flightX) > 0.08) {
      // 主动御风飞行：飞向哪边就优雅朝哪边侧身推进（最大约 ±38°）
      targetFaceRot = clamp(flightX * 0.66, -0.68, 0.68);
    }
    if (state.isFreeFalling || dropFrame) targetFaceRot = 0.0;
    const turnResponsiveness = (loco === 'walk' || loco === 'jog' || loco === 'crouchWalk') ? 11.5 : 8.5;
    rendererCtx.avatarRoot.rotation.y += (targetFaceRot - rendererCtx.avatarRoot.rotation.y) * Math.min(1.0, dtSec * turnResponsiveness);
    if (isRoomMode) {
      rendererCtx.avatarRoot.rotation.z = 0.0;
    } else if (state.isGrabbed || loco === 'dragged') {
      rendererCtx.avatarRoot.rotation.z = state.grabAngleRad;
    } else if (isAerialSeat) {
      // 与秋千/弦月共享完全一致的刚体旋转角 θ（严禁乘 0.85 导致臀部横滑与头部逆摆）
      rendererCtx.avatarRoot.rotation.z = state.aerialSwingAngle || 0.0;
    } else if (loco === 'jumpAscend' || loco === 'jumpFall') {
      // 主动御风侧倾：向右飞时身体顺势向右微倾（-Z），悬停时自动回正为 0
      rendererCtx.avatarRoot.rotation.z = -flightX * 0.16 + state.grabAngleRad;
    } else {
      // WHY-NOT: 松手后严禁把倾角直接归零，单帧跳变会把长发整片甩到脸上；让 grabAngleRad 自然回正
      rendererCtx.avatarRoot.rotation.z = state.grabAngleRad;
    }

    const usingVrmaLocomotion = isRoomMode
      ? (isRoomWalking && vrmaCtrl.isDrivingLocomotion('walk'))
      : (loco !== 'idle' && vrmaCtrl.isDrivingLocomotion(loco));
    const usingVrmaSitting = !isRoomMode && vrmaCtrl.isSittingVrmaActive();
    const isLoungeSit = isRoomMode ? isRoomSofaSit : (loco === 'loungeSit');
    const isLoungeNap = isRoomMode ? isRoomSofaNap : (loco === 'loungeNap');
    const isLounge = isLoungeSit || isLoungeNap;
    const isStretch = isRoomMode ? isRoomStretch : (loco === 'stretch');
    const scaleNorm = clamp((rendererCtx.getBaseModelHeight ? rendererCtx.getBaseModelHeight() : 1.55) / 1.55, 0.78, 1.15);
    const restHipsY = (rendererCtx.getRestHipsY && Number.isFinite(rendererCtx.getRestHipsY()))
      ? rendererCtx.getRestHipsY()
      : (0.9406 * scaleNorm);
    // 通用物理坐姿高度：按模型实测站立 hips 高度与各坐具目标承托面反推下沉量，兼容不同头身比且与标准 VRoid 素体误差 <0.2mm
    // 大腿放平后，按实测「腿根到大腿底面」的厚度贴住承托面，软垫再陷一点
    const liftOnto = (seatTopY, sink, fallbackHipsY) => clamp(
      (legSpec ? seatTopY + legSpec.seatDepth - sink - legSpec.hipDrop : fallbackHipsY) - restHipsY, -0.60, 0.16);
    // 书桌椅坐面 0.475；大腿角度按小腿长度反推，坐实后双脚刚好踩地。WHY-NOT: 不写死角度和坐高，那样会悬在椅面上方、像站着
    const roomSeatLiftY = liftOnto(DESK_CHAIR_TOP, -0.02, 0.612);
    const deskThigh = legSpec
      ? clamp(Math.acos(clamp((DESK_CHAIR_TOP + legSpec.seatDepth + 0.02 - legSpec.footHeight - legSpec.shinLen) / legSpec.thighLen, 0.0, 1.0)), 1.04, SEAT_THIGH)
      : 1.04;
    const roomSofaLiftY = liftOnto(0.415, -0.02, 0.612); // 裙摆和臀部比大腿厚，坐垫又不会凹，要比大腿贴面再高一点
    const loungeSeatLiftY = liftOnto(LOUNGE_SEAT_TOP * scaleNorm, 0.018, 0.6356 * scaleNorm);
    const aerialSeatLiftY = clamp(0.6705 * scaleNorm - restHipsY, -0.52 * scaleNorm, 0.16 * scaleNorm);
    const windowSeatLiftY = liftOnto(windowEdgeWorldY(rendererCtx.camera), 0.0, 0.6806 * scaleNorm);

    const walkPhase = state.simTime * (loco === 'jog' ? 10.2 : 7.2);
    const procWalkAmp = (!usingVrmaLocomotion && (isRoomWalking || (!isRoomMode && (loco === 'walk' || loco === 'jog' || loco === 'crouchWalk' || state.isWalking))) && !state.isGrabbed && !state.isSleepy) ? 1.0 : 0.0;
    // 平滑微幅脚步重心起伏（告别尖点 |sin| 蹦跳感）
    let rootLiftY = procWalkAmp * (0.5 - 0.5 * Math.cos(walkPhase * 2.0)) * 0.012;
    let rootShiftX = 0.0;
    let rootShiftZ = 0.0;
    const isJumpPhase = !isRoomMode && (loco === 'jumpAnticipation' || loco === 'jumpAscend' || loco === 'jumpFall' || loco === 'jumpLand');
    const jumpElapsed = Math.max(0.0, state.simTime - (state.locomotionEnteredAt || 0.0));
    if (!isRoomMode && state.landingSquash > 0.005 && loco !== 'jumpLand') {
      const squashScale = usingVrmaLocomotion ? 0.022 : 0.048;
      rootLiftY -= Math.sin(state.landingSquash * Math.PI) * squashScale * state.landingSquash;
    }
    if (!isRoomMode && (state.isGrabbed || loco === 'dragged')) {
      rootLiftY = 0.04;
    } else if (isRoomMode && effectiveRoomSeatBlend > 0.005) {
      // 小房间进出座平滑下沉：按 seatBlend（0→1 入座 / 1→0 起身）线性贴合软凳或布艺沙发，彻底消除到达瞬间硬下砸穿家具
      if (activeSeatedAnchor === 'desk') {
        rootLiftY = roomSeatLiftY * effectiveRoomSeatBlend;
        rootShiftX = 0.0;
        // 短臂模型往桌边多坐一点，配合笔记本拉近才够得着键盘
        const seatForward = armSpec ? clamp((0.47 - armSpec.armLen) * 0.7, 0.0, 0.06) : 0.0;
        rootShiftZ = (0.015 * scaleNorm + seatForward) * effectiveRoomSeatBlend;
      } else {
        rootLiftY = roomSofaLiftY * effectiveRoomSeatBlend;
        // 沙发打盹时轻移向沙发左扶手与圆软抱枕侧 (-X)，温柔斜靠零穿扶手
        rootShiftX = (isLoungeNap ? -0.11 : 0.0) * scaleNorm * effectiveRoomSeatBlend;
        rootShiftZ = (isLoungeNap ? 0.115 : 0.135) * scaleNorm * effectiveRoomSeatBlend;
      }
    } else if (!isRoomMode && isLoungeNap) {
      rootLiftY = loungeSeatLiftY;
      rootShiftX = (state.facingLeft ? 0.018 : -0.018) * scaleNorm;
      rootShiftZ = 0.105 * scaleNorm;
    } else if (!isRoomMode && isLoungeSit) {
      rootLiftY = loungeSeatLiftY;
      rootShiftX = 0.0;
      rootShiftZ = 0.105 * scaleNorm;
    } else if (isAerialSeat) {
      // 空中幻化弦月 / 星月秋千：基础坐高进 lerp，刚体绕枢轴摆动位移直接零滞后叠加
      rootLiftY = aerialSeatLiftY;
      rootShiftX = 0.0;
      rootShiftZ = 0.04 * scaleNorm;
    } else if (!isRoomMode && (state.activity === 'sitting' || loco === 'sitEnter' || loco === 'sitIdle' || loco === 'sitExit')) {
      // 窗沿坐姿恒定下沉，绝不随 coding/typingPulse 切换高度，彻底杜绝上下闪跳掀头发
      rootLiftY = windowSeatLiftY;
    } else if (!isRoomMode && loco === 'jumpAnticipation') {
      const sat = 1.0 - Math.exp(-jumpElapsed / 0.048);
      rootLiftY = -0.082 * sat;
    } else if (!isRoomMode && (loco === 'jumpAscend' || loco === 'jumpFall')) {
      // 主动御风飞行：移动中稳态推进，悬停时轻盈微浮呼吸
      rootLiftY = 0.062 + Math.sin(state.simTime * 2.2) * (0.018 * (1.0 - flightSpeedNorm * 0.55));
    } else if (!isRoomMode && loco === 'jumpLand') {
      const lp = clamp(jumpElapsed / 0.22, 0.0, 1.0);
      const lEnv = Math.sin(Math.pow(lp, 0.72) * Math.PI);
      rootLiftY = -0.072 * lEnv;
    } else if (!isRoomMode && !usingVrmaLocomotion && (loco === 'crouch' || loco === 'crouchWalk')) {
      rootLiftY = -0.14;
    }
    // 拎起 / 下落 / 落地反应：落地按腿姿反推下沉量，保证脚始终踩在地上
    const falling = !isRoomMode && state.isFreeFalling && (loco === 'jumpAscend' || loco === 'jumpFall');
    dropFrame = isRoomMode ? null : dropReaction.update(dtSec, {
      held: state.isGrabbed, falling, canLand: loco === 'jumpLand' || loco === 'idle', tilt: state.targetGrabAngleRad
    });
    state.dropPhase = dropFrame ? dropFrame.phase : null;
    if (dropFrame && !state.isGrabbed) {
      const lift = (dropFrame.phase === 'fall' || !legSpec) ? 0.0 : legLift(dropFrame.pose.legs, legSpec);
      rootLiftY += (lift - rootLiftY) * dropFrame.weight;
    }
    const posLerp = Math.min(1.0, dtSec * ((isJumpPhase || dropFrame) ? 24.0 : 9.5));
    if (isAerialSeat) {
      // 基础坐高按 posLerp 柔和下沉（杜绝进座首帧瞬移 -0.27m），再零滞后叠加精确刚体摆动位移
      aerialBaseY += (rootLiftY - aerialBaseY) * posLerp;
      const th = state.aerialSwingAngle || 0.0;
      const bobY = state.aerialBobY || 0.0;
      let rigidDx = 0.0;
      let rigidDy = bobY;
      if (aerialSeat === 'starSwing') {
        // 精确刚体绕顶部枢轴 (0, 1.62*scaleNorm) 旋转 θ：根点 (0, aerialBaseY) 的解析位移 (I - R(θ))(P - O)
        const pivotY = 1.62 * scaleNorm;
        const arm = pivotY - aerialBaseY;
        rigidDx = arm * Math.sin(th);
        rigidDy += arm * (1.0 - Math.cos(th));
      } else {
        // 弦月绕原点 (0, 0) 轻荡 θ，根点 (0, aerialBaseY) 同步绕原点旋转
        const arm = -aerialBaseY;
        rigidDx = arm * Math.sin(th);
        rigidDy += arm * (1.0 - Math.cos(th));
      }
      rendererCtx.avatarRoot.position.x = rootShiftX + rigidDx;
      rendererCtx.avatarRoot.position.y = aerialBaseY + rigidDy;
      rendererCtx.avatarRoot.position.z += (rootShiftZ - rendererCtx.avatarRoot.position.z) * posLerp;
    } else {
      rendererCtx.avatarRoot.position.x += (rootShiftX - rendererCtx.avatarRoot.position.x) * posLerp;
      rendererCtx.avatarRoot.position.y += (rootLiftY - rendererCtx.avatarRoot.position.y) * posLerp;
      rendererCtx.avatarRoot.position.z += (rootShiftZ - rendererCtx.avatarRoot.position.z) * posLerp;
      aerialBaseY = rendererCtx.avatarRoot.position.y;
    }

    const shadowScale = clamp(1.0 - Math.max(0, rootLiftY) * 4.5, 0.35, 1.15);
    rendererCtx.contactShadow.scale.set(shadowScale, shadowScale, 1.0);
    const isOnWindowEdge = !isRoomMode && (state.activity === 'sitting' || loco === 'sitEnter' || loco === 'sitIdle');
    const isAirborneOrSitting = !isRoomMode && (state.isGrabbed || loco === 'dragged' || loco === 'jumpAscend' || loco === 'jumpFall' || state.activity === 'sitting' || loco === 'sitIdle' || isAerialSeat);
    rendererCtx.contactShadow.material.opacity = (isLounge || isRoomSeated || isRoomBedSleep || isAerialSeat || isOnWindowEdge) // 坐窗沿时脚下没有地面，留影子会显得整个人飘着
      ? 0.0
      : (isRoomMode
        ? (rendererCtx.isRealtimeShadowActive && rendererCtx.isRealtimeShadowActive() ? 0.12 : 0.56)
        : (isAirborneOrSitting
          ? 0.14
          : clamp(0.84 - Math.max(0, rootLiftY) * 6.0, 0.20, 0.88)));

    // 小房间模式下桌面已有实体笔记本电脑；透明桌宠移动/漂浮/跳跃/空中坐具时隐藏全息悬浮键盘防错位穿模
    const isMovingOrAirborne = !isRoomMode && (isJumpPhase || isAerialSeat || loco === 'walk' || loco === 'jog' || loco === 'crouchWalk');
    const wantHologramKeyboard = !isRoomMode && !isMovingOrAirborne && state.currentMood === 'coding' && !state.isGrabbed && !dropFrame;

    // 5. Layer 1：平滑程序化融合权重（跳跃阶段高速接管防蓄力被慢滤波吞掉）
    const wantProc = shouldUseProceduralOverride(state, vrmaCtrl) ? 1.0 : 0.0;
    const procRate = isJumpPhase ? 28.0 : 10.0;
    state.proceduralBlend += (wantProc - state.proceduralBlend) * Math.min(1.0, dtSec * procRate);

    const breath = Math.sin(state.simTime * 2.05);
    const breathChest = Math.sin(state.simTime * 2.05 - 0.48); // 胸腔滞后腹式呼吸 0.48 rad，消除“一块铁板”呼吸感

    // 检测程序化活动切换（含进出程序化如进入/退出 coding）：在切换边沿快照骨骼做 ~0.30s 平滑过渡，满时立即释放不糊 VRMA
    const currentPoseSignature = isRoomMode
      ? `room:${roomPhase}:${roomAct || 'none'}:${room.celebrateInPlace ? 1 : 0}:${wantProc > 0.5 ? 'P' : 'V'}`
      : `float:${loco}:${state.currentMood}:${state.activity}:${state.isSleepy ? 1 : 0}:${wantProc > 0.5 ? 'P' : 'V'}`;
    if (lastPoseSignature !== null && lastPoseSignature !== currentPoseSignature && lastFrameQuats.size > 0 && (wantProc > 0.5 || lastWantProc)) {
      transitionFromQuats = new Map();
      for (const [k, q] of lastFrameQuats.entries()) {
        transitionFromQuats.set(k, q.clone());
      }
      transitionFromHipsPos = lastFrameHipsPos ? lastFrameHipsPos.clone() : null;
      transitionDuration = isJumpPhase ? 0.075 : (isRoomSitTransition ? 0.22 : 0.32);
      transitionRemain = transitionDuration;
    }
    lastPoseSignature = currentPoseSignature;
    lastWantProc = wantProc > 0.5;
    if (transitionRemain > 0) {
      transitionRemain = Math.max(0.0, transitionRemain - dtSec);
      if (transitionRemain <= 0.001) {
        transitionFromQuats = null;
        transitionFromHipsPos = null;
      }
    }

    let codingGlanceDown = 0.0;
    if (humanoid) {
      if (state.proceduralBlend > 0.01) {
        const w = state.proceduralBlend;
        let lShoulderZ = -0.05, rShoulderZ = 0.05;
        let lShoulderY = 0.0, rShoulderY = 0.0;
        let lArmZ = -1.16 - breath * 0.02;
        let rArmZ = 1.16 + breath * 0.02;
        let lArmX = 0.12, rArmX = 0.14;
        let lArmY = -0.14, rArmY = 0.16;
        let lForeZ = -0.08, rForeZ = 0.10;
        let lForeX = 0.20, rForeX = 0.24;
        let lForeY = -0.28, rForeY = 0.30;
        let lHandX = 0.06, rHandX = 0.06;
        let lHandY = 0.0, rHandY = 0.0;
        let lHandZ = 0.12, rHandZ = -0.12;
        let spineX = 0.025 + breath * 0.018;
        let spineY = 0.03;
        let spineZ = 0.016 + Math.sin(state.simTime * 1.02) * 0.014;
        let chestX = breathChest * 0.022;
        let chestY = -spineY * 0.30;
        let chestZ = -spineZ * 0.30;
        let upperChestX = breathChest * 0.014;
        let fingerCurl = 0.88;
        let codingFingerOffsets = null;
        let lThighX = 0.02, rThighX = -0.02, lKneeX = 0.0, rKneeX = 0.0;

        if (state.isGrabbed) {
          // WHY-NOT: VRM 1.0 归一化骨架手臂默认沿 ±X 伸展，用 'YXZ' 顺序先绕 Y 向胸前收臂（左臂 -Y / 右臂 +Y），
          // 再绕 Z 控制抬起高度，才能自然屈肘收在胸前而非原地自转。
          const kick = Math.sin(state.simTime * 8.5);
          lArmZ = -0.62 + kick * 0.10;
          rArmZ = 0.62 + kick * 0.10;
          lArmY = -0.52; rArmY = 0.52;
          lArmX = 0.18; rArmX = 0.18;
          lForeY = -1.18 + kick * 0.12;
          rForeY = 1.18 - kick * 0.12;
          lForeX = 0.25; rForeX = 0.25;
          lForeZ = -0.22; rForeZ = 0.22;
          spineX = -0.05; spineY = 0; spineZ = -state.grabAngleRad * 0.42;
          lThighX = -0.18 + kick * 0.14;
          rThighX = -0.18 - kick * 0.14;
          lKneeX = 0.46 + Math.max(0, kick) * 0.22;
          rKneeX = 0.46 + Math.max(0, -kick) * 0.22;
          fingerCurl = 0.22;
        } else {
          // 下半身与上半身彻底正交拆解：小房间进出座按 effectiveRoomSeatBlend 平滑屈膝/站直，绝无瞬跳穿家具
          const isSitting = (!isRoomMode && (state.activity === 'sitting' || loco === 'sitEnter' || loco === 'sitIdle' || loco === 'sitExit')) || isLounge || isRoomSeated || isAerialSeat;
          if (isRoomSitTransition) {
            const sb = effectiveRoomSeatBlend;
            const leanForward = Math.sin(sb * Math.PI) * 0.16; // 起身/坐下瞬间自然微前倾借力，告别电梯式直上直下
            spineX = 0.03 + leanForward;
            const onDeskStool = activeSeatedAnchor === 'desk';
            lThighX = -(onDeskStool ? deskThigh : SEAT_THIGH) * sb;
            rThighX = lThighX;
            lKneeX = (onDeskStool ? deskThigh + 0.02 : SEAT_THIGH - 0.04) * sb;
            rKneeX = lKneeX;
            lArmZ = -1.12 + 0.14 * sb;
            rArmZ = 1.12 - 0.14 * sb;
            lArmY = -0.18 - 0.26 * sb;
            rArmY = 0.18 + 0.26 * sb;
            lForeY = -0.34 - 0.44 * sb;
            rForeY = 0.34 + 0.44 * sb;
            fingerCurl = 0.72;
          } else if (isRoomBedSleep) {
            // 躺平：双腿自然放直，一侧膝盖微屈
            lThighX = -0.05;
            rThighX = -0.12;
            lKneeX = 0.08;
            rKneeX = 0.22;
          } else if (isRoomDesk || (isRoomSeated && activeSeatedAnchor === 'desk')) {
            // 书桌端庄坐姿下半身：双脚安稳踏地不晃腿
            lThighX = -deskThigh;
            rThighX = -deskThigh;
            lKneeX = deskThigh + 0.02;
            rKneeX = deskThigh + 0.02;
          } else if (isLoungeNap) {
            // 沙发打盹下半身：唯一权威优雅微斜并膝，紧贴 0.415m 沙发坐垫零陷垫、零走光
            const napSway = Math.sin(state.simTime * 0.95) * 0.014;
            lThighX = -SEAT_THIGH;
            rThighX = -SEAT_THIGH + 0.03;
            lKneeX = SEAT_THIGH + napSway;
            rKneeX = SEAT_THIGH - 0.06 - napSway;
          } else if (isLoungeSit) {
            // 沙发坐姿下半身：优雅微斜并膝紧贴坐垫上缘，左右脚错拍轻晃（带节奏微停顿，自然不机械）
            const swingBurst = 0.55 + 0.45 * Math.sin(state.simTime * 0.52);
            const sofaSwing = Math.sin(state.simTime * 2.15) * 0.095 * swingBurst;
            lThighX = -SEAT_THIGH;
            rThighX = -SEAT_THIGH + 0.01;
            lKneeX = SEAT_THIGH - 0.06 + sofaSwing;
            rKneeX = SEAT_THIGH - 0.08 - sofaSwing * 0.84;
          } else if (isSitting) {
            // WHY-NOT: VRM 1.0 归一化大腿沿 -Y 向下，绕 -X 旋转指向 +Z 前方，小腿绕 +X 回弯指向 -Y 垂落。
            // 窗沿坐姿与空中弦月/星月秋千共用此屈膝晃腿下半身，严禁在此前插入上半身分支短路腿部角度。
            const legSwing = Math.sin(state.simTime * 2.5) * 0.18;
            const thigh = isAerialSeat ? 1.16 : SEAT_THIGH;
            lThighX = -thigh;
            rThighX = -thigh;
            lKneeX = thigh - 0.02 + legSwing;
            rKneeX = thigh - 0.02 - legSwing;
          } else if (isStretch) {
            // 伸大懒腰站姿：略微挺膝舒展重心
            lThighX = -0.04;
            rThighX = 0.04;
            lKneeX = 0.04;
            rKneeX = 0.04;
          } else if (loco === 'crouch' || loco === 'crouchWalk') {
            const crouchBob = loco === 'crouchWalk' ? Math.sin(walkPhase) * 0.22 : 0.0;
            lThighX = -0.78 - crouchBob;
            rThighX = -0.78 + crouchBob;
            lKneeX = 1.25 + Math.max(0, crouchBob) * 0.2;
            rKneeX = 1.25 + Math.max(0, -crouchBob) * 0.2;
          } else if (loco === 'jumpAnticipation') {
            // 可爱淑女轻点蓄力：并膝微内收轻蹲（不撅屁股深蹲）
            const sat = 1.0 - Math.exp(-jumpElapsed / 0.048);
            lThighX = -0.44 * sat;
            rThighX = -0.44 * sat;
            lKneeX = 0.78 * sat;
            rKneeX = 0.78 * sat;
          } else if (loco === 'jumpAscend' || loco === 'jumpFall') {
            // 主动掌控方向的御风飞行腿姿：
            // 推进中（flightSpeedNorm 高）双腿并拢顺风向后优雅轻曳绷脚尖；减速悬停时平滑回到从容错落轻悬姿
            const s = flightSpeedNorm;
            const hover = Math.sin(state.simTime * 2.4) * 0.045 * (1.0 - s * 0.5);
            lThighX = (-0.30 * (1.0 - s)) + (0.24 * s) + hover;
            rThighX = (-0.10 * (1.0 - s)) + (0.34 * s) - hover;
            lKneeX = 0.64 + 0.36 * s + hover * 0.4;
            rKneeX = 0.46 + 0.44 * s - hover * 0.4;
          } else if (loco === 'jumpLand') {
            // 小猫轻点落地回弹：并膝柔和吸震后优雅起身
            const lp = clamp(jumpElapsed / 0.22, 0.0, 1.0);
            const lEnv = Math.sin(Math.pow(lp, 0.72) * Math.PI);
            lThighX = -0.46 * lEnv;
            rThighX = -0.46 * lEnv;
            lKneeX = 0.82 * lEnv;
            rKneeX = 0.82 * lEnv;
          } else if (procWalkAmp > 0.01 && !state.isSleepy && state.activity !== 'eating') {
            const s = Math.sin(walkPhase);
            const c = Math.cos(walkPhase);
            lThighX = -s * 0.42; rThighX = s * 0.42;
            lKneeX = Math.max(0, c) * 0.58;
            rKneeX = Math.max(0, -c) * 0.58;
          }

          if (isRoomSitTransition) {
            // 进出座过渡期上半身已由上方重心前倾曲线驱动，此处不覆写
          } else if (isRoomDeskCoding) {
            // 配合笔记本近移 5.5cm + 上身柔和前倾，双臂适度内收让十指精准落于 27cm 笔记本键盘区正上方（零穿抽屉）
            const rhythm = typingRhythm(state.simTime);
            const { tapL, tapR } = rhythm;
            const sway = Math.sin(state.simTime * 0.62) * 0.72 + Math.sin(state.simTime * 0.27 + 1.1) * 0.28;
            const swayLag = Math.sin(state.simTime * 0.62 - 0.8) * 0.72 + Math.sin(state.simTime * 0.27 + 0.75) * 0.28;
            spineX = 0.15 + breath * 0.016 + 0.035 * Math.sin(state.simTime * 0.41);
            spineY = 0.045 * sway;
            spineZ = 0.035 * sway;
            chestX = 0.08 + breathChest * 0.020;
            chestY = 0.040 * swayLag;
            chestZ = -0.018 * swayLag;
            codingFingerOffsets = rhythm.fingers;
            lShoulderZ = 0.04; rShoulderZ = -0.04;
            lShoulderY = -0.14; rShoulderY = 0.14;
            lArmZ = -0.46 + tapL * 0.015;
            rArmZ = 0.46 + tapR * 0.015;
            lArmY = -1.04; rArmY = 1.04;
            lArmX = 0.10; rArmX = 0.10;
            lForeY = -0.88; rForeY = 0.88;
            lForeX = 0.24 + tapL * 0.06;
            rForeX = 0.24 + tapR * 0.06;
            lForeZ = -0.12; rForeZ = 0.12;
            lHandX = 0.14 + tapL * 0.07;
            rHandX = 0.14 + tapR * 0.07;
            lHandZ = 0.04 + tapL * 0.03;
            rHandZ = -0.04 + tapR * 0.03;
            fingerCurl = 0.34;
          } else if (isRoomDeskThinking) {
            // 书桌托腮思考：左手自然轻搭桌垫，右手托下巴由 6.5 节按臂长求解
            const thinkSway = Math.sin(state.simTime * 1.15);
            spineX = 0.11 + breath * 0.014;
            spineZ = 0.055 + thinkSway * 0.015;
            chestX = 0.04 + breathChest * 0.016;
            lShoulderZ = -0.02; lShoulderY = -0.06;
            lArmZ = -0.82; lArmY = -0.74; lArmX = 0.22;
            lForeY = -0.92; lForeX = 0.22 + Math.max(0, Math.sin(state.simTime * 3.2)) * 0.025;
            fingerCurl = 0.50;
          } else if (isRoomBedroomMirror) {
            // P8.2 卧室猫耳梳妆镜照镜子臭美：微侧向右侧梳妆镜，右手轻抬至右鬓角整理双马尾/发卡
            const preen = Math.sin(state.simTime * 2.4);
            spineX = 0.08 + breath * 0.014;
            spineY = -0.18 + preen * 0.04;
            spineZ = 0.06 + preen * 0.025;
            chestX = 0.03 + breathChest * 0.015;
            rShoulderZ = -0.12; rShoulderY = 0.14;
            lShoulderZ = -0.02; lShoulderY = -0.04;
            rArmZ = 0.16; rArmY = 1.24; rArmX = 0.28;
            rForeY = 1.88; rForeZ = -0.62 + preen * 0.08; rForeX = 0.34;
            rHandZ = -0.15 + preen * 0.08; rHandX = 0.12;
            lArmZ = -0.92; lArmY = -0.64; lArmX = 0.22;
            lForeY = -0.84; lForeX = 0.24;
            fingerCurl = 0.44;
          } else if (isRoomCelebratingInPlace) {
            // 原位甜美欢呼招手：右臂优雅屈肘举于右肩侧上方，手腕滞后小臂灵动轻摇；左手自然搭膝（彻底告别僵直平举）
            const tWave = state.simTime * 7.2;
            const foreWave = Math.sin(tWave) * 0.22;
            const wristLag = Math.sin(tWave - 0.55) * 0.28;
            const bounce = Math.abs(Math.sin(tWave * 0.5)) * 0.022;
            spineX = -0.04 - bounce + breath * 0.015;
            chestX = -0.03 + breathChest * 0.018;
            spineZ = Math.sin(tWave * 0.5) * 0.035;
            rShoulderZ = -0.16; rShoulderY = 0.10;
            lShoulderZ = -0.02;
            rArmZ = -0.28; rArmY = 0.42; rArmX = 0.16;
            rForeY = 0.48; rForeZ = -0.82 + foreWave; rForeX = 0.22;
            rHandZ = -0.16 + wristLag; rHandX = 0.10;
            lArmZ = -1.12; lArmY = -0.30; lArmX = 0.24;
            lForeY = -0.66; lForeX = 0.36; lHandX = 0.10;
            fingerCurl = 0.40;
          } else if (isRoomApologizing) {
            // 报错道歉：低头缩肩 + 双手局促收拢至胸腹前，不靠汗珠也能一眼读出委屈道歉
            const sigh = Math.sin(state.simTime * 1.6);
            spineX = 0.16 + sigh * 0.018;
            chestX = 0.08 + breathChest * 0.015;
            lShoulderZ = 0.10; rShoulderZ = -0.10;
            lArmZ = -0.96; rArmZ = 0.96;
            lArmY = -0.58; rArmY = 0.58;
            lArmX = 0.24; rArmX = 0.24;
            lForeY = -1.24; rForeY = 1.24;
            lForeX = 0.42; rForeX = 0.42;
            lHandX = 0.18; rHandX = 0.18;
            fingerCurl = 0.68;
          } else if (isRoomBedSleep) {
            // 双手放在身侧被子里，胸口随呼吸起伏；枕头垫着，上身略抬
            const b = Math.sin(state.simTime * 1.35);
            spineX = 0.05 + b * 0.010;
            chestX = 0.07 + b * 0.014;
            lArmZ = -1.16; rArmZ = 1.16;
            lArmY = -0.10; rArmY = 0.10;
            lArmX = 0.10; rArmX = 0.10;
            lForeY = -0.55; rForeY = 0.55;
            lForeX = 0.16; rForeX = 0.16;
            fingerCurl = 0.62;
          } else if (isLoungeNap) {
            // 沙发打盹上半身：上身温柔斜靠左扶手与圆软抱枕（-X 侧），双臂自然轻拢抱枕 + 深沉两段胸腹呼吸
            const napBreath = Math.sin(state.simTime * 1.12);
            const napChest = Math.sin(state.simTime * 1.12 - 0.55);
            const nodCycle = (state.simTime * 0.18) % 1.0;
            const nodDip = nodCycle > 0.74 ? Math.sin(((nodCycle - 0.74) / 0.26) * Math.PI) * 0.055 : 0.0;
            const leanSign = isRoomMode ? 1.0 : (state.facingLeft ? -1.0 : 1.0);
            spineX = -0.07 + napBreath * 0.020 + nodDip * 0.35;
            chestX = -0.02 + napChest * 0.024 + nodDip * 0.55;
            upperChestX = napChest * 0.016;
            spineY = -0.08 * leanSign;
            spineZ = 0.19 * leanSign + Math.sin(state.simTime * 0.52) * 0.014;
            chestZ = 0.055 * leanSign;
            lShoulderZ = 0.03; rShoulderZ = -0.05;
            // 双臂温柔收拢轻搭膝前，彻底告别悬空外张
            rArmZ = 1.06; rArmY = 0.38; rArmX = 0.26;
            rForeY = 0.92; rForeX = 0.46 + napChest * 0.02; rForeZ = 0.08;
            lArmZ = -1.06; lArmY = -0.38; lArmX = 0.26;
            lForeY = -0.92; lForeX = 0.46 + napChest * 0.02; lForeZ = -0.08;
            lHandX = 0.14; rHandX = 0.14;
            fingerCurl = 0.66;
          } else if (isStretch) {
            // 四阶段拟人伸大懒腰：0~16% 蓄力微收 → 16~52% 耸锁骨高举后仰张爪 → 52~76% 惬意轻晃舒展 → 76~100% 轻叹回落
            const p = isRoomMode
              ? clamp(room.stretchProgress || 0.0, 0.0, 1.0)
              : clamp((state.simTime - (state.locomotionEnteredAt || 0.0)) / 3.4, 0.0, 1.0);
            let env = 0.0;
            let prep = 0.0;
            let settle = 0.0;
            if (p < 0.16) {
              prep = Math.sin((p / 0.16) * Math.PI);
              env = easeInOutCubic(p / 0.16) * 0.12;
            } else if (p < 0.52) {
              env = 0.12 + 0.88 * easeOutCubic((p - 0.16) / 0.36);
            } else if (p < 0.76) {
              env = 1.0;
            } else {
              const tBack = (p - 0.76) / 0.24;
              env = 1.0 - easeInOutCubic(tBack);
              settle = Math.sin(tBack * Math.PI) * 0.06;
            }
            const sway = (p >= 0.36 && p <= 0.82)
              ? Math.sin(((p - 0.36) / 0.46) * Math.PI * 2.0) * 0.075 * env
              : 0.0;
            const tremble = (p >= 0.45 && p <= 0.74) ? Math.sin(state.simTime * 16.0) * 0.018 * env : 0.0;

            spineX = 0.05 * prep - 0.10 * env + settle;
            chestX = 0.04 * prep - 0.11 * env;
            upperChestX = -0.06 * env;
            spineY = sway * 0.55;
            spineZ = sway;
            chestZ = sway * 0.45;
            // 锁骨随高举自然上提（消除“肩膀钉死、像提线木偶”的僵硬根因！）
            lShoulderZ = -0.05 + 0.28 * env;
            rShoulderZ = 0.05 - 0.28 * env;
            lShoulderY = -0.08 * env;
            rShoulderY = 0.08 * env;
            lArmZ = -1.16 + 1.66 * env + tremble;
            rArmZ = 1.16 - 1.66 * env - tremble;
            lArmY = -0.14 - 0.20 * env - 0.14 * prep;
            rArmY = 0.16 + 0.20 * env + 0.14 * prep;
            lArmX = 0.12 - 0.20 * env;
            rArmX = 0.14 - 0.20 * env;
            lForeZ = -0.08 + 0.44 * env;
            rForeZ = 0.10 - 0.44 * env;
            lForeY = -0.28 - 0.18 * env - 0.24 * prep;
            rForeY = 0.30 + 0.18 * env + 0.24 * prep;
            lHandZ = 0.12 + 0.22 * env;
            rHandZ = -0.12 - 0.22 * env;
            fingerCurl = 0.88 - 0.52 * env + 0.10 * prep;
          } else if (state.isSleepy) {
            const slowBreath = Math.sin(state.simTime * 1.35);
            spineX = 0.10 + slowBreath * 0.025;
            spineY = 0;
            spineZ = Math.sin(state.simTime * 0.7) * 0.03;
            lArmZ = -1.30; rArmZ = 1.30;
            lArmY = -0.10; rArmY = 0.10;
            lForeY = -0.24; rForeY = 0.24;
            fingerCurl = 0.65;
          } else if (state.activity === 'eating') {
            const chew = Math.sin(state.simTime * 8.5);
            spineX = 0.03 + breath * 0.015;
            spineZ = Math.sin(state.simTime * 3.0) * 0.04;
            rArmZ = 0.72; rArmY = 1.15; rArmX = 0.25;
            rForeY = 1.55; rForeZ = -0.58 + chew * 0.08;
            lArmZ = -1.16; lArmY = -0.22; lForeY = -0.45;
            fingerCurl = 0.70;
          } else if (loco === 'jumpAnticipation') {
            // 淑女端庄微倾 + 双手轻收胸侧
            const sat = 1.0 - Math.exp(-jumpElapsed / 0.048);
            spineX = 0.14 * sat;
            lArmZ = -1.02; rArmZ = 1.02;
            lArmY = -0.36; rArmY = 0.36;
            lForeY = -0.62; rForeY = 0.62;
            fingerCurl = 0.42;
          } else if (loco === 'jumpAscend' || loco === 'jumpFall') {
            // 主动掌控方向的御风飞行上身：
            // 推进中明显前倾 + 双臂顺风优雅后收（空气动力学御风感，绝不摊手乱飘）；悬停时平滑回正直立轻收双手
            const s = flightSpeedNorm;
            const floatWave = Math.sin(state.simTime * 2.2) * (1.0 - s * 0.45);
            spineX = 0.06 + 0.24 * s - clamp(flightY * 0.08, -0.06, 0.08);
            spineZ = -flightX * 0.06 + floatWave * 0.02;
            chestX = 0.03 + 0.08 * s;
            lShoulderZ = -0.02 - 0.06 * s; rShoulderZ = 0.02 + 0.06 * s;
            // 推进中双臂顺风轻收于体侧偏后，悬停时柔曲轻收胸侧
            lArmZ = -1.06 - 0.10 * s + floatWave * 0.03;
            rArmZ = 1.06 + 0.10 * s - floatWave * 0.03;
            lArmY = -0.22 + 0.48 * s;
            rArmY = 0.22 - 0.48 * s;
            lArmX = 0.10 + 0.16 * s;
            rArmX = 0.10 + 0.16 * s;
            lForeY = -0.52 * (1.0 - s * 0.55);
            rForeY = 0.52 * (1.0 - s * 0.55);
            lForeX = 0.14 + 0.12 * s;
            rForeX = 0.14 + 0.12 * s;
            lForeZ = -0.04; rForeZ = 0.04;
            fingerCurl = 0.42 - 0.14 * s;
          } else if (loco === 'jumpLand') {
            const lp = clamp(jumpElapsed / 0.22, 0.0, 1.0);
            const lEnv = Math.sin(Math.pow(lp, 0.72) * Math.PI);
            spineX = 0.12 * lEnv;
            lArmZ = -0.94 + 0.16 * lEnv; rArmZ = 0.94 - 0.16 * lEnv;
            lArmY = -0.22; rArmY = 0.22;
            lForeY = -0.45; rForeY = 0.45;
            fingerCurl = 0.38;
          } else if (procWalkAmp > 0.01) {
            const s = Math.sin(walkPhase);
            spineX = 0.06; spineY = -s * 0.08; spineZ = s * 0.03;
            lArmY = -s * 0.36; rArmY = -s * 0.36;
            lArmZ = -1.20; rArmZ = 1.20;
            lForeY = -0.25 - Math.max(0, s) * 0.25;
            rForeY = 0.25 + Math.max(0, -s) * 0.25;
          } else if (state.typingPulse > 0.05 && state.currentMood !== 'celebrating') {
            const p = state.typingPulse;
            const side = state.typingHandSide || 1;
            spineX = 0.05 + p * 0.025;
            lArmZ = -0.84; rArmZ = 0.84;
            lArmY = -0.58; rArmY = 0.58;
            lArmX = 0.22; rArmX = 0.22;
            lForeY = -1.04; rForeY = 1.04;
            lForeX = 0.30 + (side > 0 ? p * 0.26 : -p * 0.05);
            rForeX = 0.30 + (side < 0 ? p * 0.26 : -p * 0.05);
            lHandZ = 0.16 + (side > 0 ? p * 0.18 : 0);
            rHandZ = -0.16 - (side < 0 ? p * 0.18 : 0);
            fingerCurl = 0.40;
          } else if (state.currentMood === 'thinking') {
            spineZ = 0.04;
            // 双手落点由 6.5 节按臂长求解；左手在坐姿下仍轻搭腿面
            lArmZ = -1.08; lArmY = -0.38; lForeY = -0.62;
            fingerCurl = 0.65;
          } else if (state.currentMood === 'coding') {
            // 桌面敲代码：这里只给出抬臂过渡姿态与指节动作，双手最终落点由 6.5 节按臂长求解
            const tCode = state.simTime;
            const rhythm = typingRhythm(tCode);
            const { tapL, tapR } = rhythm;

            spineX = 0.055 + breath * 0.014;
            spineY = Math.sin(tCode * 1.05) * 0.014;
            spineZ = Math.sin(tCode * 0.82) * 0.008;
            chestX = 0.030 + breathChest * 0.015;
            // 收肩 + 大臂前收贴近胸肋 + 前臂显著向内折拢，兼容不同肩宽模型把双手稳收于键面左右两半
            lShoulderZ = 0.05; rShoulderZ = -0.05;
            lShoulderY = -0.22; rShoulderY = 0.22;
            lArmZ = -0.86; rArmZ = 0.86;
            lArmY = -0.66; rArmY = 0.66;
            lArmX = 0.10; rArmX = 0.10;
            lForeY = -1.50; rForeY = 1.50;
            lForeZ = 0.56; rForeZ = -0.56;
            lForeX = 0.22 + tapL * 0.025;
            rForeX = 0.22 + tapR * 0.025;
            // WHY-NOT: VRM 1.0 归一化骨架手部沿 ±X 指向指尖，绕 X 为旋前/旋后（正值将大拇指压平使掌心正对下方键面），
            // 绕 Z 才是手腕真正上下屈伸（左手 -Z / 右手 +Z 下压指尖敲击键盘）
            lHandX = 0.42; rHandX = 0.42;
            lHandY = 0.18; rHandY = -0.18;
            lHandZ = -0.06 - tapL * 0.24;
            rHandZ = 0.06 + tapR * 0.24;
            fingerCurl = 0.34;
            codingFingerOffsets = rhythm.fingers;
          } else if (isRoomApologizing || state.currentMood === 'apologizing') {
            spineX = 0.13; spineY = 0; spineZ = 0;
            lArmZ = -1.06; rArmZ = 1.06;
            lArmY = -0.34; rArmY = 0.34;
            lForeY = -0.78; rForeY = 0.78;
          } else if (isSitting && state.currentMood === 'celebrating') {
            const wave = Math.sin(state.simTime * 9.0) * 0.22;
            spineX = 0.05 + breath * 0.015;
            rArmZ = -0.75; rArmY = 0.25; rForeY = 0.55; rForeZ = -0.45 + wave;
            lArmZ = -1.02; lArmY = -0.46; lArmX = 0.20; lForeY = -0.72;
            fingerCurl = 0.62;
          } else if (isLoungeSit) {
            // 沙发坐姿上半身：惬意轻靠沙发背，双臂自然垂放轻搭大腿与裙膝两侧，手指柔曲放松
            spineX = -0.06 + breath * 0.016;
            spineY = 0.025 * Math.sin(state.simTime * 0.95);
            spineZ = 0.022 * Math.sin(state.simTime * 0.85);
            lArmZ = -1.14; rArmZ = 1.14;
            lArmY = -0.28; rArmY = 0.28;
            lArmX = 0.24; rArmX = 0.24;
            lForeY = -0.62; rForeY = 0.62;
            lForeX = 0.38; rForeX = 0.38;
            lForeZ = -0.05; rForeZ = 0.05;
            lHandX = 0.12; rHandX = 0.12;
            fingerCurl = 0.58;
          } else if (isAerialSeat && aerialSeat === 'starSwing') {
            // 星月秋千坐姿上半身：双手优雅抬起轻扶两侧金色吊绳，随秋千轻柔悠荡
            const sw = state.aerialSwingAngle || 0.0;
            spineX = 0.04 + breath * 0.014;
            spineZ = -sw * 0.35;
            lArmZ = -0.76; rArmZ = 0.76;
            lArmY = -0.34; rArmY = 0.34;
            lArmX = 0.18; rArmX = 0.18;
            lForeY = -0.96; rForeY = 0.96;
            lForeX = 0.28; rForeX = 0.28;
            lForeZ = 0.26; rForeZ = -0.26;
            fingerCurl = 0.78;
          } else if (isAerialSeat && aerialSeat === 'crescentMoon') {
            // 悬浮弦月坐姿上半身：微倚月牙凹弧，一手轻扶月牙内侧、一手自然轻搭裙膝
            spineX = -0.03 + breath * 0.014;
            spineZ = (state.facingLeft ? -0.05 : 0.05) + Math.sin(state.simTime * 1.25) * 0.018;
            lArmZ = -0.92; rArmZ = 0.96;
            lArmY = -0.28; rArmY = 0.36;
            lArmX = 0.16; rArmX = 0.16;
            lForeY = -0.62; rForeY = 0.74;
            lForeX = 0.22; rForeX = 0.20;
            fingerCurl = 0.56;
          } else if (isSitting) {
            spineX = 0.06 + breath * 0.015;
            spineY = 0.02 * Math.sin(state.simTime * 1.2);
            spineZ = 0.022 * Math.sin(state.simTime * 1.1);
            lArmZ = -1.04; lArmY = -0.42; lArmX = 0.18;
            rArmZ = 1.04; rArmY = 0.42; rArmX = 0.18;
            lForeY = -0.68; rForeY = 0.68;
            fingerCurl = 0.62;
          } else if (loco === 'crouch' || loco === 'crouchWalk') {
            spineX = 0.28;
            lArmZ = -0.95; rArmZ = 0.95;
            lArmY = -0.35; rArmY = 0.35;
            lForeY = -0.68; rForeY = 0.68;
          }

          if (isSitting && !isLounge) {
            spineX += 0.02;
          }
        }

        if (state.landingSquash > 0.01 && state.activity !== 'sitting' && loco !== 'jumpLand') {
          const sq = Math.sin(state.landingSquash * Math.PI) * state.landingSquash;
          lThighX -= sq * 0.28;
          rThighX -= sq * 0.28;
          lKneeX += sq * 0.56;
          rKneeX += sq * 0.56;
          spineX += sq * 0.10;
        }

        // 互斥上下身分层：
        // 1) 小房间坐姿纯上半身 VRMA：仅程序化驱动下半身与未驱动骨骼；
        // 2) 桌面全身联动分层（coding 等，后续 typingPulse/thinking/apologizing 可直接复用）：
        //    下半身与躯干继续播放 idle_loop.vrma 基底，程序化层仅叠加肩膀/手臂/手腕/手指，并在躯干上柔和叠加重心左右移与胸滞后半拍。
        const upperVrmaActive = isRoomMode && vrmaCtrl.isUpperBodyClipActive && vrmaCtrl.isUpperBodyClipActive()
          && (isRoomSofaSit || isRoomCelebratingInPlace);
        const upperDriven = upperVrmaActive ? (vrmaCtrl.getActiveDrivenBones ? vrmaCtrl.getActiveDrivenBones() : null) : null;
        const canWriteUpper = (boneName) => !upperDriven || !upperDriven.has(boneName);

        const isAnySitting = isLounge || isRoomSeated || isAerialSeat
          || (!isRoomMode && (state.activity === 'sitting' || loco === 'sitEnter' || loco === 'sitIdle' || loco === 'sitExit'));
        const isDesktopCoding = !isRoomMode && !state.isGrabbed && !isAnySitting && !isJumpPhase
          && !isStretch && !state.isSleepy && procWalkAmp <= 0.01 && state.currentMood === 'coding';
        const isLayeredArmsOnly = isDesktopCoding && vrmaCtrl.hasActiveAction();

        if (upperVrmaActive) {
          // 坐姿纯上半身动捕期间确保 hips 旋转严格归零，防站姿残余偏移
          blendBoneRot(humanoid, 'hips', 0, 0, 0, w);
        }
        if (isLayeredArmsOnly) {
          // 全身联动分层：保留 idle_loop.vrma 驱动的下半身、骨盆与躯干基底，叠加缓慢重心左右移 + 胸比胯慢半拍波浪随动
          const swayPhase = state.simTime * 0.78;
          const hipSway = Math.sin(swayPhase) * 0.74 + Math.sin(swayPhase * 0.43 + 1.1) * 0.26;
          const chestLag = Math.sin(swayPhase - 0.90) * 0.74 + Math.sin((swayPhase - 0.90) * 0.43 + 1.1) * 0.26;
          const hipsNode = humanoid.getNormalizedBoneNode('hips');
          if (hipsNode) {
            hipsNode.position.x += hipSway * 0.022 * w;
          }
          addBoneRot(humanoid, 'hips', 0, hipSway * 0.030 * w, -hipSway * 0.024 * w);
          addBoneRot(humanoid, 'spine', (0.040 + breath * 0.010) * w, hipSway * 0.024 * w, hipSway * 0.018 * w);
          addBoneRot(humanoid, 'chest', (0.024 + breathChest * 0.012) * w, chestLag * 0.036 * w, chestLag * 0.028 * w);
          addBoneRot(humanoid, 'upperChest', (breathChest * 0.008) * w, chestLag * 0.020 * w, chestLag * 0.014 * w);
        } else {
          if (canWriteUpper('spine')) blendBoneRot(humanoid, 'spine', spineX, spineY, spineZ, w);
          if (canWriteUpper('chest')) blendBoneRot(humanoid, 'chest', chestX, chestY, chestZ, w);
          if (canWriteUpper('upperChest')) blendBoneRot(humanoid, 'upperChest', upperChestX, 0, 0, w);
          if (canWriteUpper('neck')) blendBoneRot(humanoid, 'neck', 0, 0, 0, w);
          if (canWriteUpper('head')) blendBoneRot(humanoid, 'head', 0, 0, 0, w);
        }
        if (canWriteUpper('leftShoulder')) blendBoneRot(humanoid, 'leftShoulder', 0, lShoulderY, lShoulderZ, w);
        if (canWriteUpper('rightShoulder')) blendBoneRot(humanoid, 'rightShoulder', 0, rShoulderY, rShoulderZ, w);
        if (canWriteUpper('leftUpperArm')) blendBoneRot(humanoid, 'leftUpperArm', lArmX, lArmY, lArmZ, w, 'YXZ');
        if (canWriteUpper('rightUpperArm')) blendBoneRot(humanoid, 'rightUpperArm', rArmX, rArmY, rArmZ, w, 'YXZ');
        if (canWriteUpper('leftLowerArm')) blendBoneRot(humanoid, 'leftLowerArm', lForeX, lForeY, lForeZ, w, 'YXZ');
        if (canWriteUpper('rightLowerArm')) blendBoneRot(humanoid, 'rightLowerArm', rForeX, rForeY, rForeZ, w, 'YXZ');
        if (canWriteUpper('leftHand')) blendBoneRot(humanoid, 'leftHand', lHandX, lHandY, lHandZ, w);
        if (canWriteUpper('rightHand')) blendBoneRot(humanoid, 'rightHand', rHandX, rHandY, rHandZ, w);

        // 坐姿优雅微斜并膝：双膝紧并略向右侧微斜（防走光三保险核心），站姿自然微收；分层上肢叠加态保留 VRMA 下肢
        if (!isLayeredArmsOnly) {
          let lThighZ = -0.02, rThighZ = 0.02, lThighY = 0.03, rThighY = -0.03;
          let lKneeZ = 0.0, rKneeZ = 0.0;
          if (isLounge || isRoomSeated) {
            if (isLoungeNap || isLoungeSit) {
              // 沙发优雅微斜并膝：双大腿紧密内收并轻微同向偏斜，小腿同步并拢
              lThighZ = -0.17;
              rThighZ = 0.11;
              lThighY = -0.05;
              rThighY = -0.09;
              lKneeZ = 0.05;
              rKneeZ = 0.04;
            } else {
              // 书桌端庄并膝坐姿
              lThighZ = -0.14;
              rThighZ = 0.14;
              lThighY = 0.02;
              rThighY = -0.02;
            }
          } else if (state.activity === 'sitting' || isAerialSeat) {
            lThighZ = -0.11;
            rThighZ = 0.11;
          } else if (isJumpPhase) {
            // 少女并膝微内收：空中与起落全程保持优雅并腿，零劈叉防走光
            lThighZ = -0.09;
            rThighZ = 0.09;
            lThighY = 0.04;
            rThighY = -0.04;
          }
          blendBoneRot(humanoid, 'leftUpperLeg', lThighX, lThighY, lThighZ, w);
          blendBoneRot(humanoid, 'rightUpperLeg', rThighX, rThighY, rThighZ, w);
          blendBoneRot(humanoid, 'leftLowerLeg', lKneeX, 0, lKneeZ, w);
          blendBoneRot(humanoid, 'rightLowerLeg', rKneeX, 0, rKneeZ, w);

          // 脚踝几何贴地与空中绷脚尖：着地期反向补偿保持脚掌贴平，腾空期柔和绷直脚尖
          let lFootX = 0.0, rFootX = 0.0;
          if (loco === 'jumpAscend') {
            lFootX = 0.36;
            rFootX = 0.34;
          } else if (loco === 'jumpFall') {
            lFootX = 0.24;
            rFootX = 0.20;
          } else if (loco === 'jumpAnticipation' || loco === 'jumpLand' || loco === 'crouch' || loco === 'crouchWalk') {
            lFootX = clamp(-(lThighX + lKneeX), -0.58, 0.35);
            rFootX = clamp(-(rThighX + rKneeX), -0.58, 0.35);
          }
          blendBoneRot(humanoid, 'leftFoot', lFootX, 0, 0, w);
          blendBoneRot(humanoid, 'rightFoot', rFootX, 0, 0, w);
        }

        // 按动作自带手指轨道权重门控：仅在无自带手指轨道时施加程序化柔曲与打字错拍点按
        const procFingerGate = vrmaCtrl.getFingerCurlGateWeight ? vrmaCtrl.getFingerCurlGateWeight() : 1.0;
        applyGentleHandCurl(humanoid, fingerCurl, w * procFingerGate, codingFingerOffsets);
      }

      // 跨活动短时过渡混合（含进出程序化态 0.30s 内生效并随即释放，彻底消除进入/退出 coding 手臂瞬移，且绝不糊真动捕）
      if (transitionRemain > 0.001 && transitionFromQuats && (state.proceduralBlend > 0.25 || wantProc < 0.5)) {
        const k = 1.0 - easeOutCubic(1.0 - transitionRemain / Math.max(0.05, transitionDuration));
        for (const [boneName, fromQuat] of transitionFromQuats.entries()) {
          const node = humanoid.getNormalizedBoneNode(boneName);
          if (node) {
            node.quaternion.slerp(fromQuat, k);
          }
        }
        const hipsNode = humanoid.getNormalizedBoneNode('hips');
        if (hipsNode && transitionFromHipsPos) {
          hipsNode.position.lerp(transitionFromHipsPos, k);
        }
      }

      // 记录当前归一化骨架（在 addHead 之前采集，避免与头部叠加反馈打架）
      snapshotCurrentBones(humanoid, lastFrameQuats);
      const curHips = humanoid.getNormalizedBoneNode('hips');
      if (curHips) {
        if (!lastFrameHipsPos) lastFrameHipsPos = curHips.position.clone();
        else lastFrameHipsPos.copy(curHips.position);
      }

      // 全局权重门控自然手指柔曲（位于 mixer.update() 后、vrm.update() 前，自动豁免自带 30 根手指轨道的动捕，绝不掰弯剪刀手）
      if (state.proceduralBlend < 0.99) {
        const fingerGate = vrmaCtrl.getFingerCurlGateWeight ? vrmaCtrl.getFingerCurlGateWeight() : 1.0;
        const curlWeight = (1.0 - state.proceduralBlend) * fingerGate;
        if (curlWeight > 0.01) {
          applyGentleHandCurl(humanoid, 0.72, curlWeight);
        }
      }

      // 6. Additive 头颈双层叠加
      let addHeadX;
      let addHeadY;
      let addHeadZ;
      if (isRoomMode) {
        // 小房间模式：计算角色局部前方与目标注视点（屏幕/窗外/偶发回眸镜头）的限幅夹角（严格 ±55° 防反撇拧头）
        const lt = room.lookTargetWorld || [0.2, 1.0, 1.5];
        const navPos = rendererCtx.avatarNavRoot.position;
        const navYaw = rendererCtx.avatarNavRoot.rotation.y;
        const dxW = lt[0] - navPos.x;
        const dzW = lt[2] - navPos.z;
        const worldAngle = Math.atan2(dxW, dzW);
        let relYaw = worldAngle - navYaw;
        while (relYaw > Math.PI) relYaw -= Math.PI * 2;
        while (relYaw < -Math.PI) relYaw += Math.PI * 2;
        const clampedYaw = (Math.abs(relYaw) > 1.05) ? 0.0 : clamp(relYaw * 0.55, -0.46, 0.46);
        const dyW = (isRoomSeated ? 1.06 : 1.42) - lt[1];
        addHeadX = clamp(dyW * 0.14, -0.10, 0.16);
        addHeadY = clampedYaw;
        addHeadZ = -clampedYaw * 0.12;
        if (isRoomDeskThinking) {
          addHeadZ += 0.13 + Math.sin(state.simTime * 1.5) * 0.03;
        } else if (isRoomApologizing) {
          addHeadX += 0.12;
        }
      } else {
        // 视角绕至侧/背面（|yaw| > 45°）或大角度侧身行走时平滑衰减正面光标追踪，避免头部与眼球扭向背面
        const absYawDeg = Math.abs(rendererCtx.getCameraYawDeg ? rendererCtx.getCameraYawDeg() : 0);
        const camLookWeight = absYawDeg <= 45.0 ? 1.0 : clamp(1.0 - (absYawDeg - 45.0) / 30.0, 0.0, 1.0);
        const locoTurnLookScale = (loco === 'walk' || loco === 'jog' || loco === 'crouchWalk') ? 0.28 : 1.0;
        const lookWeight = camLookWeight * locoTurnLookScale;
        // WHY-NOT: VRM 1.0 归一化骨架绕 +X 轴正向为低头、负向为抬头，而 smoothLookY > 0 代表光标在桌宠下方；
        // 必须正向映射并限制最大仰角（-0.10 rad），避免光标在下时反向仰头+眼珠下睨导致下巴突出、头身比显大畸变。
        addHeadX = clamp(state.smoothLookY * 0.16 * lookWeight, -0.10, 0.18);
        addHeadY = state.smoothLookX * 0.34 * lookWeight;
        addHeadZ = -state.smoothLookX * 0.05 * lookWeight;
      }

      if (isRoomBedSleep) {
        // 脸偏向房间这一侧，镜头能看到睡脸
        addHeadX = 0.16;
        addHeadY = -0.62;
        addHeadZ = 0.06 + Math.sin(state.simTime * 0.7) * 0.012;
      } else if (isLoungeNap) {
        const leanSign = isRoomMode ? 1.0 : (state.facingLeft ? -1.0 : 1.0);
        addHeadX = 0.14 + Math.sin(state.simTime * 1.15) * 0.030;
        addHeadY = -0.10 * leanSign;
        addHeadZ = 0.24 * leanSign + Math.sin(state.simTime * 0.7) * 0.022;
      } else if (isStretch) {
        const p = isRoomMode
          ? clamp(room.stretchProgress || 0.0, 0.0, 1.0)
          : clamp((state.simTime - (state.locomotionEnteredAt || 0.0)) / 3.2, 0.0, 1.0);
        const env = Math.sin(p * Math.PI);
        addHeadX = -0.13 * env;
        addHeadY = Math.sin(p * Math.PI * 2.0) * 0.10 * env;
        addHeadZ = Math.sin(p * Math.PI * 2.0) * 0.12 * env;
      } else if (state.isSleepy) {
        addHeadX = 0.24 + Math.sin(state.simTime * 1.1) * 0.06;
        addHeadY = 0.0;
        addHeadZ = 0.08 * Math.sin(state.simTime * 0.65);
      } else if (state.pettingGlow > 0.1) {
        // 连续轻抚：头部柔顺微仰轻蹭手心
        addHeadX -= 0.06 * state.pettingGlow;
        addHeadZ += Math.sin(state.simTime * 5.2) * 0.14 * state.pettingGlow;
      } else if (loco === 'crouch' || loco === 'crouchWalk' || loco === 'jumpAnticipation') {
        // 伏低蓄力紧盯目标：微微仰头盯住高处逗猫棒，配轻摇专注感
        addHeadX = clamp(addHeadX - 0.14, -0.24, 0.08);
        addHeadZ += Math.sin(state.simTime * 4.5) * 0.04;
      } else if (state.currentMood === 'thinking') {
        addHeadZ += 0.14 + Math.sin(state.simTime * 1.6) * 0.04;
      } else if (state.currentMood === 'apologizing') {
        addHeadX += 0.14;
        addHeadY += Math.sin(state.simTime * 6.0) * 0.04;
      } else if (state.microIdleKind) {
        const p = clamp((state.simTime - state.microIdleStartAt) / Math.max(0.1, state.microIdleDuration), 0, 1);
        const env = Math.sin(p * Math.PI);
        if (state.microIdleKind === 'lookAround') {
          addHeadY += Math.sin(p * Math.PI * 2.0) * 0.22 * env;
          addHeadZ += Math.sin(p * Math.PI * 2.0) * 0.05 * env;
        } else if (state.microIdleKind === 'headTilt') {
          addHeadZ += 0.14 * env;
          addHeadX -= 0.04 * env;
        } else if (state.microIdleKind === 'happyWiggle') {
          addHeadZ += Math.sin(p * Math.PI * 3.0) * 0.09 * env;
        } else if (state.microIdleKind === 'wink') {
          addHeadZ += 0.11 * env;
          addHeadY -= 0.06 * env;
        }
      }

      // 桌面敲代码专属头部全身联动：头比胸再慢半拍随动 + 偶尔柔和低头看键盘再抬头看屏幕
      if (!isRoomMode && state.currentMood === 'coding' && !state.isGrabbed && !state.isSleepy && !isLoungeNap && !isStretch) {
        const swayPhaseHead = state.simTime * 0.78 - 1.65;
        const headLag = Math.sin(swayPhaseHead) * 0.74 + Math.sin(swayPhaseHead * 0.43 + 1.1) * 0.26;
        // 约 6.0s 一个自然周期：中间 ~2.1s 平滑低头看键盘并轻扫，其余时间抬头看屏幕
        const glanceCycle = (state.simTime * 0.165 + 0.18) % 1.0;
        if (glanceCycle > 0.28 && glanceCycle < 0.64) {
          const u = (glanceCycle - 0.28) / 0.36;
          const s = Math.sin(u * Math.PI);
          codingGlanceDown = s * s * (3.0 - 2.0 * s);
        }
        addHeadX += codingGlanceDown * 0.24;
        addHeadY += headLag * 0.060 + codingGlanceDown * Math.sin(state.simTime * 2.5) * 0.045;
        addHeadZ += headLag * 0.052;
      }

      // 桌前情绪动作：打游戏时轻轻左右晃；工作烦躁时低头摇两下
      const gameLose = isRoomGaming ? gameLoseFrame(room) : null;
      if (gameLose) {
        // 上身坐直，只略微侧过来（免得脸被显示器挡住）、低一点头；每捶一下震一下。
        // WHY-NOT: 不趴下去，那样整个人折起来很怪，拳头还会穿进脸里
        const k = gameLose.w;
        addBoneRot(humanoid, 'spine', 0.05 * k + gameLose.jolt * 0.035, -0.20 * k, 0);
        addBoneRot(humanoid, 'chest', 0.03 * k, -0.10 * k, 0);
        addHeadX += 0.17 * k + gameLose.jolt * 0.07;
        addHeadY += -0.10 * k;
      } else if (isRoomGaming) {
        addHeadZ += Math.sin(state.simTime * 1.6) * 0.022;
      } else if ((isRoomDeskCoding || isRoomDeskThinking) && room.deskSurge > 0.0) {
        addHeadX += 0.10 * room.deskSurge;
        addHeadY += Math.sin(state.simTime * 5.2) * 0.13 * room.deskSurge;
      }

      const poked = pokeFrame(state.pokeRegion, state.simTime - state.pokeAt);
      const pokeW = poked ? poked.w : 0.0;
      if (poked) {
        // 手也在回应时，头的幅度让一半给手势动作
        const k = pokeW * (1.0 - 0.5 * (state.idleActWeight || 0.0));
        addHeadX += poked.head[0] * k;
        addHeadY += poked.head[1] * k;
        addHeadZ += poked.head[2] * k;
        addBoneRot(humanoid, 'spine', poked.spine[0] * k, poked.spine[1] * k, poked.spine[2] * k);
      }

      // 切换心情 / 动作时头部目标会跳变，统一低通后再写
      headAdd.lerp(_tmpVec.set(addHeadX, addHeadY, addHeadZ), Math.min(1.0, dtSec * 11.0));
      addHeadX = headAdd.x; addHeadY = headAdd.y; addHeadZ = headAdd.z;
      addBoneRot(humanoid, 'neck', addHeadX * 0.36, addHeadY * 0.36, addHeadZ * 0.36);
      addBoneRot(humanoid, 'head', addHeadX * 0.64, addHeadY * 0.64, addHeadZ * 0.64);

      // 6.5 手部落点：先定键盘位置、再用双骨 IK 把手放上去；随后叠加待机小动作
      applyHandGoals({
        vrm, dtSec, state, rendererCtx, vrmaCtrl, room, loco, wantHologramKeyboard, isRoomDeskCoding, isRoomGaming, isRoomSeated, isRoomMode, isLounge, isAerialSeat, isJumpPhase, isRoomDeskThinking,
        legsPosed: wantProc > 0.5 && !isRoomWalking && loco !== 'walk' && loco !== 'jog' && loco !== 'crouchWalk'
      });

      if (accessories.ahogeMesh) {
        const microAhoge = state.microIdleKind === 'happyWiggle' ? Math.sin(state.simTime * 11.0) * 0.16 : 0;
        accessories.ahogeMesh.rotation.z = Math.sin(state.simTime * 2.6) * 0.05 + pokeW * 0.16 + state.pettingGlow * 0.18 + microAhoge;
      }
      if (accessories.catTailRig) {
        const tailRig = accessories.catTailRig;
        const tailSitTarget = (isRoomSeated || isLounge || state.activity === 'sitting') ? 1.0 : 0.0;
        tailRig.sitBlend = (tailRig.sitBlend || 0.0) + (tailSitTarget - (tailRig.sitBlend || 0.0)) * Math.min(1.0, dtSec * 8.0);
        const sb = tailRig.sitBlend;
        // 坐姿时猫尾自然侧绕臀旁并柔和微翘搭于凳侧/沙发垫；书桌坐姿加大侧绕角彻底避开弧形椅背零穿模
        const isDeskSeat = isRoomMode && activeSeatedAnchor === 'desk' && isRoomSeated;
        if (tailRig.root && tailRig.basePos) {
          tailRig.root.position.set(
            tailRig.basePos.x - (isDeskSeat ? 0.058 : 0.032) * sb,
            tailRig.basePos.y + (isDeskSeat ? 0.085 : 0.048) * sb,
            tailRig.basePos.z + (isDeskSeat ? 0.045 : 0.025) * sb
          );
          tailRig.root.rotation.set(
            (isDeskSeat ? 0.42 : 0.26) * sb,   // 柔和托起尾身避开椅背与坐垫
            (isDeskSeat ? -1.08 : -0.52) * sb, // 贴身顺势侧绕至身体右外侧
            -0.22 * sb                         // 保持自然 S 形猫尾弧度
          );
        }
        const excitedTail = state.currentMood === 'celebrating' || state.pettingGlow > 0.2 || state.microIdleKind === 'happyWiggle';
        const drowsyTail = state.isSleepy || isLoungeNap;
        const wagSpeed = excitedTail ? 7.2 : (drowsyTail ? 0.85 : (isLoungeSit ? 1.85 : 2.3));
        const wagAmp = excitedTail ? 0.21 : (drowsyTail ? 0.045 : (isLoungeSit ? 0.12 : 0.11));
        for (const j of tailRig.joints) {
          j.node.rotation.z = j.base.z + Math.sin(state.simTime * wagSpeed) * wagAmp + pokeW * 0.12;
          j.node.rotation.x = j.base.x + Math.cos(state.simTime * wagSpeed * 0.7) * wagAmp * 0.32;
        }
      }
    }

    // 7. 眼珠追踪（小房间态直指世界注视目标且限幅防反撇；敲代码时叠加自然左右扫读；透明桌宠态按大角度侧/背视衰减）
    const isDrowsyClosed = state.isSleepy || isLoungeNap || isRoomBedSleep;
    const isCodingScan = isRoomDeskCoding || (!isRoomMode && state.currentMood === 'coding' && !state.isGrabbed && !isDrowsyClosed);
    const codeScanOffsetX = isCodingScan
      ? (Math.sin(state.simTime * 2.15) * 0.24 + Math.sin(state.simTime * 5.2) * 0.06)
      : 0.0;
    const codeScanOffsetY = isCodingScan
      ? (Math.sin(state.simTime * 1.15) * 0.04)
      : 0.0;
    if (isRoomMode) {
      const lt = room.lookTargetWorld || [0.2, 1.0, 1.5];
      rendererCtx.lookAtTarget.position.set(
        lt[0] + codeScanOffsetX,
        lt[1] + codeScanOffsetY,
        lt[2]
      );
    } else {
      const absYawForEye = Math.abs(rendererCtx.getCameraYawDeg ? rendererCtx.getCameraYawDeg() : 0);
      const eyeLookWeight = absYawForEye <= 45.0 ? 1.0 : clamp(1.0 - (absYawForEye - 45.0) / 30.0, 0.0, 1.0);
      rendererCtx.lookAtTarget.position.set(
        isDrowsyClosed ? 0.0 : (state.smoothLookX * 1.45 * eyeLookWeight + codeScanOffsetX * 1.6),
        rendererCtx.getBaseHeadHeightY() - (isDrowsyClosed ? 0.35 : (state.smoothLookY * 0.85 * eyeLookWeight - codeScanOffsetY + codingGlanceDown * 0.52)),
        2.2
      );
    }
    if (vrm.lookAt) {
      vrm.lookAt.target = rendererCtx.lookAtTarget;
    }

    // 8. 4 步非对称眨眼（欢呼弯月笑与单眼 Wink 聚焦期间暂停随机眨眼，彻底杜绝眼皮闪烁）
    const isRoomCelebratingAny = isRoomMode && roomPhase === 'idle' && roomAct === 'celebrating';
    const isFreshCelebrating = (state.currentMood === 'celebrating' && !state.celebratingHandDropped) || isRoomCelebratingAny;
    const isFocusWinkActive = Boolean(state.focusWinkUntil && state.simTime < state.focusWinkUntil);
    const suppressRandomBlink = isDrowsyClosed || isFreshCelebrating || isFocusWinkActive || state.microIdleKind === 'wink'
      || Boolean(idleActFrame && idleActFrame.pose.face.Fcl_EYE_Joy);

    if (suppressRandomBlink) {
      state.blinkProgress = -1.0;
    } else if (state.simTime >= state.nextBlinkAt && state.blinkProgress < 0) {
      state.blinkProgress = 0.0;
      if (state.queuedDoubleBlink) {
        state.queuedDoubleBlink = false;
        state.nextBlinkAt = state.simTime + 0.28;
      } else {
        state.nextBlinkAt = state.simTime + 2.6 + Math.random() * 3.2;
        state.queuedDoubleBlink = Math.random() < 0.22;
      }
    }
    let blinkVal = 0.0;
    if (isDrowsyClosed) {
      blinkVal = 0.96;
    } else if (!suppressRandomBlink && state.blinkProgress >= 0) {
      state.blinkProgress += dtSec * 6.8;
      if (state.blinkProgress >= 1.0) {
        state.blinkProgress = -1.0;
        blinkVal = 0.0;
      } else {
        blinkVal = Math.sin(state.blinkProgress * Math.PI);
      }
    }

    // 9. 平滑表情、精细部位微表情与五音素语音口型
    // 严格遵守写入顺序：标准 VRM 表达式（happy/sad/relaxed/blink/aa...）写于 vrm.update() 前，
    // 独立 Fcl_* 部位 Morph 写于 vrm.update() 后。
    const microTargets = Object.fromEntries(MICRO_MORPH_KEYS.map((k) => [k, 0]));

    if (expr) {
      const safeSet = (name, val) => {
        try { expr.setValue(name, clamp(val, 0, 1)); } catch (_) {}
      };
      const targets = { happy: hasFineFaceMorphs ? 0 : 0.04, sad: 0, surprised: 0, relaxed: 0 };

      if (state.isGrabbed || loco === 'dragged') {
        // 拎起时的 >_< 与委屈表情由 vrm_drop.js 随挣扎程度给出，这里只垫一点惊讶
        targets.surprised = hasFineFaceMorphs ? 0.16 : 0.72;
        targets.happy = 0;
      } else if (state.dropPhase === 'fall') {
        targets.surprised = hasFineFaceMorphs ? 0.42 : 0.80;
        targets.happy = 0;
      } else if (isLoungeNap || isRoomBedSleep) {
        // 沙发香甜打盹：柔和闭眼 + 唇角轻放松微张嘴（由下方 aa/oh 驱动呼吸微张）
        targets.relaxed = 0.72;
        targets.happy = 0;
        microTargets.Fcl_MTH_Fun = 0.18;
      } else if (isStretch) {
        // 伸大懒腰表情：惬意眯眼 + 中段小哈欠
        const p = isRoomMode
          ? clamp(room.stretchProgress || 0.0, 0.0, 1.0)
          : clamp((state.simTime - (state.locomotionEnteredAt || 0.0)) / 3.2, 0.0, 1.0);
        const env = Math.sin(p * Math.PI);
        targets.relaxed = 0.32 * env;
        microTargets.Fcl_EYE_Joy = 0.72 * env;
        microTargets.Fcl_BRW_Fun = 0.44 * env;
        microTargets.Fcl_MTH_Fun = 0.38 * env;
      } else if (isRoomGaming && room.gameLoseT >= 0.0) {
        // 打输了：眉毛倒竖、紧闭眼、咬牙，跟客厅工作时的皱眉嘟嘴区分开
        const rage = gameLoseFrame(room).anger;
        microTargets.Fcl_BRW_Angry = 1.0 * rage;
        microTargets.Fcl_EYE_Joy = 0.55 * rage;
        microTargets.Fcl_MTH_Sorrow = 0.80 * rage;
        microTargets.Fcl_MTH_SkinFung = 0.60 * rage;
      } else if (isRoomGaming && idleActFrame && idleActFrame.key === 'sad') {
        targets.sad = 0.55 * idleActFrame.weight;
      } else if (isRoomGaming) {
        // 卧室电竞桌打游戏：平时开心专注，欢呼时笑成弯月眼
        const win = idleActFrame && idleActFrame.key === 'cheer' ? idleActFrame.weight : 0.0;
        targets.happy = 0.16 + 0.62 * win;
        microTargets.Fcl_BRW_Joy = 0.30 + 0.26 * win;
        microTargets.Fcl_MTH_Fun = 0.52;
        microTargets.Fcl_MTH_SkinFung = 0.45 + 0.20 * win;
        microTargets.Fcl_EYE_Fun = 0.22 * (1.0 - win);
      } else if (isRoomDesk && !isRoomBedroomMirror && room.deskSurge > 0.0) {
        // 客厅工作烦躁高峰：皱眉、嘟嘴、眯眼
        const fed = room.deskSurge;
        microTargets.Fcl_BRW_Angry = 0.30 + 0.55 * fed;
        microTargets.Fcl_MTH_Small = 0.42 + 0.14 * fed;
        microTargets.Fcl_MTH_Up = 0.14 * (1.0 - fed);
        microTargets.Fcl_MTH_Sorrow = 0.34 * fed;
        microTargets.Fcl_EYE_Fun = 0.22 * fed;
      } else if (isRoomDeskCoding) {
        // 小房间书桌敲代码：清晰可读的认真微皱眉 (Fcl_BRW_Angry: 0.28) + 专注微抿嘴 + 眼球左右扫读
        targets.relaxed = 0.06;
        microTargets.Fcl_BRW_Angry = 0.28;
        microTargets.Fcl_MTH_Small = 0.42;
        microTargets.Fcl_MTH_Up = 0.14;
      } else if (isRoomDeskThinking) {
        // 小房间书桌托腮思考：轻蹙眉 + 抿小嘴，显得机灵认真
        targets.relaxed = 0.08;
        microTargets.Fcl_BRW_Angry = 0.14;
        microTargets.Fcl_BRW_Sorrow = 0.12;
        microTargets.Fcl_MTH_Small = 0.36;
        microTargets.Fcl_MTH_Up = 0.10;
      } else if (isRoomBedroomMirror) {
        // 卧室照镜子小臭美：俏皮亮眼微笑 + 小虎牙
        targets.happy = 0.38;
        microTargets.Fcl_MTH_Fun = 0.62;
        microTargets.Fcl_MTH_SkinFung = 0.48;
        microTargets.Fcl_BRW_Fun = 0.36;
      } else if (isRoomCelebratingAny) {
        // 欢呼弯月笑：高可读 happy: 0.90 弯月笑眼 + 小虎牙 + 暂停随机眨眼防闪烁
        targets.happy = 0.90;
        microTargets.Fcl_BRW_Joy = 0.56;
        microTargets.Fcl_MTH_SkinFung = 0.65;
      } else if (isRoomApologizing) {
        // 报错/道歉：高可读委屈表情（放大 sad 与委屈嘴型，弥补厚刘海对八字眉的遮挡）
        targets.sad = 0.85;
        microTargets.Fcl_BRW_Sorrow = 0.90;
        microTargets.Fcl_MTH_Sorrow = 0.85;
        microTargets.Fcl_MTH_Small = 0.45;
      } else if (state.isSleepy) {
        targets.relaxed = 0.68;
        targets.happy = 0;
        microTargets.Fcl_MTH_Fun = 0.12;
      } else if (state.activity === 'eating') {
        targets.happy = hasFineFaceMorphs ? 0.12 : 0.45;
        targets.relaxed = 0.25;
        microTargets.Fcl_EYE_Fun = 0.52;
        microTargets.Fcl_BRW_Fun = 0.45;
        microTargets.Fcl_MTH_Fun = 0.42;
      } else if (state.pettingGlow > 0.12) {
        const g = clamp(state.pettingGlow, 0, 1);
        targets.happy = hasFineFaceMorphs ? 0.06 * g : 0.48 * g;
        targets.relaxed = 0.28 * g;
        microTargets.Fcl_EYE_Joy = 0.68 * g;
        microTargets.Fcl_BRW_Fun = 0.55 * g;
        microTargets.Fcl_MTH_Fun = 0.68 * g;
        microTargets.Fcl_MTH_Up = 0.35 * g;
      } else if (state.simTime < state.pokeExprUntil) {
        targets.happy = 0;
        if (state.pokeExprName === 'happy' && hasFineFaceMorphs) {
          microTargets.Fcl_EYE_Fun = 0.46;
          microTargets.Fcl_BRW_Joy = 0.50;
          microTargets.Fcl_MTH_Fun = 0.64;
          microTargets.Fcl_MTH_SkinFung = 0.55;
        } else {
          targets[state.pokeExprName] = state.pokeExprName === 'happy' ? 0.48 : 0.72;
        }
      } else if (isFreshCelebrating) {
        // 桌面态欢呼：同样采用高可读弯月笑 (happy: 0.90) + 小虎牙 + 暂停随机眨眼
        targets.happy = 0.90;
        microTargets.Fcl_BRW_Joy = 0.54;
        microTargets.Fcl_MTH_SkinFung = 0.62;
      } else if (state.currentMood === 'apologizing') {
        targets.sad = 0.58;
        targets.happy = 0;
        microTargets.Fcl_BRW_Sorrow = 0.75;
        microTargets.Fcl_MTH_Sorrow = 0.58;
        microTargets.Fcl_MTH_Small = 0.26;
      } else if (state.currentMood === 'coding') {
        // 桌面态敲代码：认真微皱眉 (Fcl_BRW_Angry: 0.28) + 专注微抿嘴
        targets.relaxed = 0.06;
        microTargets.Fcl_BRW_Angry = 0.28;
        microTargets.Fcl_MTH_Small = 0.42;
        microTargets.Fcl_MTH_Up = 0.14;
      } else if (state.currentMood === 'thinking') {
        // 桌面态思考：轻蹙眉 + 抿小嘴
        targets.relaxed = 0.08;
        microTargets.Fcl_BRW_Angry = 0.14;
        microTargets.Fcl_BRW_Sorrow = 0.12;
        microTargets.Fcl_MTH_Small = 0.34;
        microTargets.Fcl_MTH_Up = 0.10;
      } else if (loco === 'crouch' || loco === 'crouchWalk' || loco === 'jumpAnticipation') {
        // 猫系潜行瞄准表情：亮眼 + 轻蹙眉 + 抿小嘴（跃跃欲试）
        microTargets.Fcl_BRW_Fun = 0.24;
        microTargets.Fcl_MTH_Small = 0.36;
        microTargets.Fcl_MTH_Fun = 0.22;
      } else if (isLoungeSit) {
        // 沙发悠闲小憩表情：放松笑眼 + 甜美小虎牙
        targets.relaxed = 0.14;
        microTargets.Fcl_MTH_Fun = 0.44;
        microTargets.Fcl_MTH_Up = 0.30;
        microTargets.Fcl_MTH_SkinFung = 0.36;
        microTargets.Fcl_BRW_Fun = 0.28;
        microTargets.Fcl_EYE_Fun = 0.24;
      } else {
        // 灵动待机（含任务完成收手后的静置态）：睁眼追光标 + 淡淡甜美猫猫微笑，并与多套 Idle 变体联动微表情
        const idleVariant = vrmaCtrl.getActiveIdleVarietyKey ? vrmaCtrl.getActiveIdleVarietyKey() : null;
        if (idleVariant === 'Idle_FoldArms_Loop.vrma') {
          // 抱臂小傲娇：轻扬眉 + 弯唇小虎牙
          microTargets.Fcl_MTH_Fun = 0.48;
          microTargets.Fcl_MTH_Up = 0.34;
          microTargets.Fcl_MTH_SkinFung = 0.42;
          microTargets.Fcl_BRW_Joy = 0.28;
          microTargets.Fcl_EYE_Fun = 0.22;
        } else if (idleVariant === 'Idle_Talking_Loop.vrma') {
          // 轻声比划自言自语：柔和小笑眼 + 亲切微笑
          microTargets.Fcl_MTH_Fun = 0.44;
          microTargets.Fcl_MTH_Up = 0.28;
          microTargets.Fcl_BRW_Fun = 0.30;
          microTargets.Fcl_EYE_Fun = 0.26;
        } else {
          microTargets.Fcl_MTH_Fun = 0.34;
          microTargets.Fcl_MTH_Up = 0.24;
          microTargets.Fcl_BRW_Fun = 0.18;
          microTargets.Fcl_EYE_Fun = 0.10;
        }
      }

      // 互动近景聚焦专属单眼 Wink（覆盖在摸头/点击反应之上，清零双眼笑眼确保清晰单眼 Wink）
      if (isFocusWinkActive && hasFineFaceMorphs) {
        const remain = Math.max(0.0, state.focusWinkUntil - state.simTime);
        const env = remain < 0.35 ? (remain / 0.35) : 1.0;
        targets.happy = 0;
        targets.relaxed = 0;
        microTargets.Fcl_EYE_Joy = 0;
        microTargets.Fcl_EYE_Fun = 0;
        microTargets.Fcl_EYE_Joy_R = Math.max(microTargets.Fcl_EYE_Joy_R, 1.0 * env);
        microTargets.Fcl_EYE_Close_R = Math.max(microTargets.Fcl_EYE_Close_R, 0.35 * env);
        microTargets.Fcl_MTH_Fun = Math.max(microTargets.Fcl_MTH_Fun, 0.62 * env);
        microTargets.Fcl_MTH_SkinFung = Math.max(microTargets.Fcl_MTH_SkinFung, 0.56 * env);
        microTargets.Fcl_BRW_Joy = Math.max(microTargets.Fcl_BRW_Joy, 0.46 * env);
      }

      // 偶发俏皮单眼 Wink 微生态
      if (state.microIdleKind === 'wink' && hasFineFaceMorphs) {
        const p = clamp((state.simTime - state.microIdleStartAt) / Math.max(0.1, state.microIdleDuration), 0, 1);
        const env = Math.sin(p * Math.PI);
        microTargets.Fcl_EYE_Joy_R = Math.max(microTargets.Fcl_EYE_Joy_R, 0.88 * env);
        microTargets.Fcl_MTH_Fun = Math.max(microTargets.Fcl_MTH_Fun, 0.56 * env);
        microTargets.Fcl_MTH_SkinFung = Math.max(microTargets.Fcl_MTH_SkinFung, 0.45 * env);
        microTargets.Fcl_BRW_Joy = Math.max(microTargets.Fcl_BRW_Joy, 0.35 * env);
      }

      // 待机小动作自带的表情
      if (idleActFrame) {
        for (const [k, v] of Object.entries(idleActFrame.pose.face)) {
          microTargets[k] = Math.max(microTargets[k], v * idleActFrame.weight);
        }
      }
      if (chatFrame && idleActFrame === chatFrame) {
        for (const [k, v] of Object.entries(chatFrame.expr)) {
          targets[k] = Math.max(targets[k], v * chatFrame.weight);
        }
        // 难过 / 担心 / 生气时压掉平时自带的微笑
        const keep = 1.0 - chatFrame.weight;
        if (!chatFrame.expr.happy) targets.happy *= keep;
        for (const k of ['Fcl_MTH_Fun', 'Fcl_MTH_Up', 'Fcl_MTH_Joy', 'Fcl_MTH_SkinFung', 'Fcl_EYE_Fun', 'Fcl_BRW_Fun', 'Fcl_BRW_Joy']) {
          if (!chatFrame.pose.face[k]) microTargets[k] *= keep;
        }
      }

      const exprLerp = Math.min(1.0, dtSec * 9.5);
      for (const k of ['happy', 'sad', 'surprised', 'relaxed']) {
        exprCurrent[k] += (targets[k] - exprCurrent[k]) * exprLerp;
        // WHY-NOT: 有的模型把 relaxed/happy 标为 overrideBlink=block，权重只要大于 0 就闭不上眼，睡着时必须给 0
        safeSet(k, isRoomBedSleep ? 0.0 : exprCurrent[k]);
      }
      safeSet('blink', blinkVal);
      // 单眼 Wink 走 VRM 标准 blinkRight 表达式（兼容 VRMUtils.combineMorphs，绝不失效）
      let winkRightVal = 0.0;
      if (isFocusWinkActive) {
        const remain = Math.max(0.0, state.focusWinkUntil - state.simTime);
        winkRightVal = remain < 0.35 ? (remain / 0.35) : 1.0;
      } else if (state.microIdleKind === 'wink') {
        const p = clamp((state.simTime - state.microIdleStartAt) / Math.max(0.1, state.microIdleDuration), 0, 1);
        winkRightVal = Math.sin(p * Math.PI);
      }
      safeSet('blinkRight', winkRightVal);

      // 通用猫牙联动：若模型缺失 Fcl_MTH_SkinFung 但自带 VRM custom expression `catFang`，同步映射虎牙权重
      if (!cachedHasSkinFungMorph && typeof expr.getExpression === 'function' && expr.getExpression('catFang')) {
        const mouthBusyForFang = state.smoothMouthOpen > 0.04 || state.activity === 'eating' || isLoungeNap || state.isSleepy;
        const targetCatFang = mouthBusyForFang ? 0.0 : clamp(microTargets.Fcl_MTH_SkinFung || 0.0, 0.0, 1.0);
        catFangCurrent += (targetCatFang - catFangCurrent) * exprLerp;
        if (catFangCurrent < 0.002) catFangCurrent = 0;
        safeSet('catFang', catFangCurrent);
      }

      if (state.smoothMouthOpen > 0.03) {
        const m = state.smoothMouthOpen;
        const p = state.simTime * 11.5;
        safeSet('aa', m * (0.45 + 0.35 * Math.max(0, Math.sin(p))));
        safeSet('ih', m * (0.25 * Math.max(0, Math.sin(p + 1.4))));
        safeSet('ou', m * (0.30 * Math.max(0, Math.sin(p + 2.8))));
        safeSet('ee', m * (0.20 * Math.max(0, Math.sin(p + 4.1))));
        safeSet('oh', m * (0.28 * Math.max(0, Math.sin(p + 5.2))));
      } else if (isLoungeNap || state.isSleepy) {
        // 打盹柔和闭眼微张嘴（随深沉呼吸轻启轻合）
        const napBreathMouth = 0.14 + 0.05 * Math.sin(state.simTime * 1.12);
        safeSet('aa', napBreathMouth);
        safeSet('ih', 0);
        safeSet('ou', 0.08);
        safeSet('ee', 0);
        safeSet('oh', 0.10);
      } else if (isStretch) {
        // 伸懒腰中段带一个轻柔可爱的小哈欠口型
        const p = isRoomMode
          ? clamp(room.stretchProgress || 0.0, 0.0, 1.0)
          : clamp((state.simTime - (state.locomotionEnteredAt || 0.0)) / 3.2, 0.0, 1.0);
        const yawn = (p > 0.22 && p < 0.72) ? Math.sin(((p - 0.22) / 0.50) * Math.PI) : 0.0;
        safeSet('aa', yawn * 0.34);
        safeSet('ih', 0);
        safeSet('ou', yawn * 0.26);
        safeSet('ee', 0);
        safeSet('oh', yawn * 0.20);
      } else if (isRoomApologizing || state.currentMood === 'apologizing') {
        // 报错委屈微嘟嘴（弥补厚刘海遮眉，增强情绪可读性）
        safeSet('aa', 0.08); safeSet('ih', 0); safeSet('ou', 0.22); safeSet('ee', 0); safeSet('oh', 0.10);
      } else if (state.activity === 'eating') {
        const chewMouth = Math.max(0, Math.sin(state.simTime * 9.5)) * 0.36;
        safeSet('aa', chewMouth); safeSet('ih', 0); safeSet('ou', chewMouth * 0.35); safeSet('ee', 0); safeSet('oh', 0);
      } else {
        const actMouth = idleActFrame ? idleActFrame.mouth * idleActFrame.weight : 0.0;
        safeSet('aa', actMouth); safeSet('ih', 0); safeSet('ou', actMouth * 0.4); safeSet('ee', 0); safeSet('oh', 0);
      }
    }

    // 9.5 特效舞台弹跳/星光悬浮的后置 Additive 下肢叠加（位于 vrm.update() 之前、独立于 proceduralBlend，保留上半身动捕并彻底消灭直腿僵尸跳）
    if (humanoid && !isRoomMode && state.specialStage && state.specialStage.active) {
      const sp = state.specialStage;
      if (sp.mode === 'aurora_halo') {
        // 星穹极光光环：仙气空中微屈轻悬 + 双脚尖柔和下垂绷直
        const h = sp.env;
        addBoneRot(humanoid, 'leftUpperLeg', -0.16 * h, 0.04 * h, -0.08 * h);
        addBoneRot(humanoid, 'rightUpperLeg', -0.10 * h, -0.04 * h, 0.08 * h);
        addBoneRot(humanoid, 'leftLowerLeg', 0.42 * h, 0, 0);
        addBoneRot(humanoid, 'rightLowerLeg', 0.32 * h, 0, 0);
        addBoneRot(humanoid, 'leftFoot', 0.32 * h, 0, 0);
        addBoneRot(humanoid, 'rightFoot', 0.30 * h, 0, 0);
      } else {
        // spin_cheer / star_dance：偶像少女轻盈小蹦（波谷并膝轻压、波峰娇俏后勾小腿绷脚尖）
        const lift = sp.hopLiftNorm; // 0(触地) -> 1(最高点)
        const squash = sp.hopSquash; // 触地停顿微屈权重
        const env = sp.env;
        const asym = sp.mode === 'star_dance' ? Math.sin(sp.p * Math.PI * 6.0) * 0.10 : 0.06;
        const thighL = (-0.28 * squash - 0.14 * lift - asym * lift) * env;
        const thighR = (-0.28 * squash - 0.10 * lift + asym * lift) * env;
        const kneeL = (0.52 * squash + 0.62 * lift + asym * 0.5 * lift) * env;
        const kneeR = (0.52 * squash + 0.48 * lift - asym * 0.5 * lift) * env;
        const footL = (0.32 * lift - 0.22 * squash) * env;
        const footR = (0.30 * lift - 0.22 * squash) * env;
        addBoneRot(humanoid, 'leftUpperLeg', thighL, 0.03 * env, -0.07 * env);
        addBoneRot(humanoid, 'rightUpperLeg', thighR, -0.03 * env, 0.07 * env);
        addBoneRot(humanoid, 'leftLowerLeg', kneeL, 0, 0);
        addBoneRot(humanoid, 'rightLowerLeg', kneeR, 0, 0);
        addBoneRot(humanoid, 'leftFoot', footL, 0, 0);
        addBoneRot(humanoid, 'rightFoot', footR, 0, 0);
      }
    }

    // 10. SpringBone 物理、Humanoid 与 ExpressionManager：
    // 正常帧间隔按真实时间推进，当 dtSec > 0.05s（如 eco 8fps ≈ 0.125s 或轻微掉帧）拆成多个 <= 1/30s 的小步更新，
    // 既彻底消除低帧率慢动作，又避免单步过大导致 SpringBone 长发/裙摆发散炸发。
    if (dtSec <= 0.05) {
      vrm.update(dtSec);
    } else {
      const safeTotal = Math.min(dtSec, 0.35);
      const subSteps = Math.max(2, Math.ceil(safeTotal / (1.0 / 30.0)));
      const subDt = safeTotal / subSteps;
      for (let i = 0; i < subSteps; i++) {
        vrm.update(subDt);
      }
    }

    // 10.5 将左右手食指~小指指尖换算至全息键盘局部坐标系（用于精确校验横向均落在 ±0.19m 键面内且两手分居左右不穿板）
    lastCodingHandsDebug = null;
    if (wantHologramKeyboard && humanoid && rendererCtx.hologramKeyboard.group.visible) {
      rendererCtx.hologramKeyboard.group.updateMatrixWorld(true);
      const kbGroup = rendererCtx.hologramKeyboard.group;
      const toKbLocal = (boneName) => {
        const node = humanoid.getRawBoneNode(boneName);
        if (!node) return null;
        node.getWorldPosition(_tmpVec);
        kbGroup.worldToLocal(_tmpVec);
        return [_tmpVec.x, _tmpVec.y, _tmpVec.z];
      };
      lastCodingHandsDebug = {};
      lastCodingHandsDebug.kbLocalFingers = {
        leftIndex: toKbLocal('leftIndexDistal') || toKbLocal('leftIndexProximal'),
        leftMiddle: toKbLocal('leftMiddleDistal') || toKbLocal('leftMiddleProximal'),
        leftLittle: toKbLocal('leftLittleDistal') || toKbLocal('leftLittleProximal'),
        rightIndex: toKbLocal('rightIndexDistal') || toKbLocal('rightIndexProximal'),
        rightMiddle: toKbLocal('rightMiddleDistal') || toKbLocal('rightMiddleProximal'),
        rightLittle: toKbLocal('rightLittleDistal') || toKbLocal('rightLittleProximal')
      };
    }

    // 11. 双颊 UV 腮红 uBlush 随情绪平滑驱动（零穿模零侧视浮空）
    if (state.blushUniform) {
      let targetBlush = 0.28; // 日常柔暖好气色基底
      if (isFocusWinkActive) {
        targetBlush = 0.92;
      } else if (chatFrame) {
        targetBlush = chatFrame.blush;
      } else if (state.pettingGlow > 0.12) {
        targetBlush = 0.65 + 0.35 * clamp(state.pettingGlow, 0, 1);
      } else if (state.simTime < state.pokeExprUntil) {
        targetBlush = state.pokeExprName === 'happy' ? 0.88 : 0.72;
      } else if (isFreshCelebrating || isRoomCelebratingInPlace) {
        targetBlush = 0.88;
      } else if (state.isGrabbed || loco === 'dragged') {
        targetBlush = 0.78;
      } else if (isLoungeNap || state.isSleepy) {
        targetBlush = 0.44;
      } else if (isRoomApologizing || state.currentMood === 'apologizing') {
        targetBlush = 0.56;
      } else if (state.microIdleKind === 'wink') {
        targetBlush = 0.72;
      } else if (isLoungeSit || isStretch) {
        targetBlush = 0.40;
      }
      const rage = isRoomGaming && room.gameLoseT >= 0.0 ? gameLoseFrame(room).anger : 0.0;
      if (rage > 0.0) targetBlush = 1.0;
      if (state.blushUniform.flush) state.blushUniform.flush.value += (rage - state.blushUniform.flush.value) * Math.min(1.0, dtSec * 6.5);
      state.blushUniform.value += (targetBlush - state.blushUniform.value) * Math.min(1.0, dtSec * 6.5);
    }

    // 12. 在 expressionManager 更新后叠加独立眉/眼/嘴微表情权重（眨眼与口型期间自动让位防穿模）
    if (hasFineFaceMorphs) {
      const eyeSuppression = clamp(1.0 - blinkVal * 1.15, 0.0, 1.0);
      const mouthBusy = state.smoothMouthOpen > 0.04 || state.activity === 'eating';
      const mouthSuppression = mouthBusy ? clamp(1.0 - state.smoothMouthOpen * 1.4, 0.15, 1.0) : 1.0;
      const microLerp = Math.min(1.0, dtSec * 10.0);

      for (const key of MICRO_MORPH_KEYS) {
        let targetVal = microTargets[key] || 0;
        if (key.startsWith('Fcl_EYE_')) {
          targetVal *= eyeSuppression;
        } else if (key.startsWith('Fcl_MTH_')) {
          targetVal *= mouthSuppression;
        }
        microMorphCurrent[key] += (targetVal - microMorphCurrent[key]) * microLerp;
        if (microMorphCurrent[key] < 0.002) microMorphCurrent[key] = 0;
      }

      for (const { mesh, indices } of faceMorphBindings) {
        const inf = mesh.morphTargetInfluences;
        for (const key of MICRO_MORPH_KEYS) {
          const idx = indices[key];
          if (idx !== undefined) {
            inf[idx] = clamp(microMorphCurrent[key], 0.0, 1.0);
          }
        }
      }
    }
  }

  function detectPokeRegionBySkeleton(vrm, camera, nx, nyTopDown) {
    if (!vrm || !vrm.humanoid) {
      if (nyTopDown < 0.28) return 'head';
      if (nyTopDown < 0.44) return 'face';
      return 'body';
    }
    const ndcX = nx * 2.0 - 1.0;
    const ndcY = (1.0 - nyTopDown) * 2.0 - 1.0;

    const projectBone = (name) => {
      const bone = vrm.humanoid.getRawBoneNode(name);
      if (!bone) return null;
      bone.getWorldPosition(_tmpVec);
      _tmpVec.project(camera);
      return { x: _tmpVec.x, y: _tmpVec.y };
    };

    const head = projectBone('head');
    const neck = projectBone('neck');
    const chest = projectBone('chest') || projectBone('spine');
    const hips = projectBone('hips');

    if (head) {
      const dyHead = ndcY - head.y;
      const dxHead = Math.abs(ndcX - head.x);
      if (dxHead < 0.42 && dyHead > 0.03) return 'head';
      if (dxHead < 0.36 && dyHead >= -0.14 && dyHead <= 0.03) return 'face';
    }
    if (hips && ndcY < hips.y && Math.abs(ndcX - hips.x) > 0.22) return 'tail';
    if (chest && Math.abs(ndcY - chest.y) < 0.28) return 'body';
    if (neck && ndcY >= neck.y) return 'face';
    return 'body';
  }

  function getMatchedMicroMorphKeys() {
    const matched = new Set();
    for (const { indices } of cachedFaceMeshes) {
      for (const k of Object.keys(indices)) matched.add(k);
    }
    return Array.from(matched);
  }

  function getCodingHandsDebug() {
    return lastCodingHandsDebug;
  }

  return {
    updatePoseAndExpressions,
    detectPokeRegionBySkeleton,
    resetTransitionSnapshot,
    getMatchedMicroMorphKeys,
    getCodingHandsDebug,
    playIdleAct: idleActs.play,
    playChatEmotion: chatEmotion.play,
    landFromFall: dropReaction.land
  };
}
