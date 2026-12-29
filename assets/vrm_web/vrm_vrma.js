import * as THREE from 'three';
import { createVRMAnimationHumanoidTracks } from '@pixiv/three-vrm-animation';
import { clamp } from './vrm_renderer.js';

const VRMA_BASE_URL = 'neko-live2d://vrmlocal/animations/';

const CORE_VRMA_FILES = [
  'idle_loop.vrma',
  'Walk_Loop.vrma',
  'Jog_Fwd_Loop.vrma',
  'Crouch_Idle_Loop.vrma',
  'Crouch_Fwd_Loop.vrma',
  'Jump_Start.vrma',
  'Jump_Loop.vrma',
  'Jump_Land.vrma',
  'Sitting_Enter.vrma',
  'Sitting_Idle_Loop.vrma',
  'Sitting_Exit.vrma',
  'Sitting_Talking_Loop.vrma',
  'Yes.vrma',
  'Stretch_Yawn.vrma',
  'Wave_Hello.vrma',
  'Happy_Cheer.vrma',
  'Punch_Jab.vrma',
  'Idle_FoldArms_Loop.vrma',
  'Idle_Talking_Loop.vrma'
];

// 坐姿纯上半身派生映射：强制剥离 hips 与全部下肢轨道，交由程序化微斜并膝下半身独占
const UPPER_BODY_DERIVE_MAP = {
  'Sitting_Talking_Loop.vrma': 'Sitting_Talking_Upper',
  'Wave_Hello.vrma': 'Wave_Hello_Upper',
  'Yes.vrma': 'Yes_Upper'
};

const LOWER_BODY_BONES = new Set([
  'hips',
  'leftUpperLeg', 'rightUpperLeg',
  'leftLowerLeg', 'rightLowerLeg',
  'leftFoot', 'rightFoot',
  'leftToes', 'rightToes'
]);

const FINGER_BONE_RE = /(Thumb|Index|Middle|Ring|Little)(Metacarpal|Proximal|Intermediate|Distal)/i;

// 原地循环移动类动作：收紧 hips XZ 偏移至极小值，防止小窗内微漂移
const TIGHT_IN_PLACE_CLIPS = new Set([
  'Walk_Loop.vrma',
  'Jog_Fwd_Loop.vrma',
  'Crouch_Idle_Loop.vrma',
  'Crouch_Fwd_Loop.vrma',
  'Jump_Start.vrma',
  'Jump_Loop.vrma',
  'Jump_Land.vrma'
]);

const SITTING_CLIPS = new Set([
  'Sitting_Enter.vrma',
  'Sitting_Idle_Loop.vrma',
  'Sitting_Exit.vrma'
]);

// 日常待机丰富动作：仅保留优雅甜美少女态（剔除双脚前后开立/胸前比划像出拳的 Idle_Talking_Loop 与 Idle_FoldArms_Loop）
const IDLE_VARIETY_CLIPS = [
  'Stretch_Yawn.vrma'
];

// 运动状态到 CC0-1.0 VRMA 动作的映射配置
// WHY-NOT: Jog_Fwd_Loop.vrma 原始 hips.y 每步上下弹跳高达 24.5cm，视觉像“一蹦一蹦”极其诡异；
// 快走/追逐统一复用平稳优雅的 Walk_Loop.vrma 提速版，保证脚踏实地不弹跳。
// Walk_Loop 原动作含胸约 19 度、低头、架着胳膊，像壮汉赶路。加载时改成挺胸抬头、手臂自然垂在身侧。
// pitch 是绕左右轴补的角度（度，负为后仰），keep 是保留多少原动作，drop 是大臂再往下收多少度
const WALK_POSTURE = {
  chest: { pitch: -4.5 },
  upperChest: { pitch: -13.5, keep: 0.8 },
  neck: { pitch: 9.5 },
  head: { pitch: -7.0 },
  leftUpperArm: { drop: -7 },
  rightUpperArm: { drop: 7 },
  leftLowerArm: { keep: 0.5 },
  rightLowerArm: { keep: 0.5 }
};

function softenWalkTrack(boneName, source, metaVer) {
  const fix = WALK_POSTURE[boneName];
  if (!fix) return source;
  const track = source.clone(); // 原轨道可能和缓存共用，不能就地改
  const flip = metaVer === '0' ? -1 : 1; // VRM 0.x 骨架前后相反
  const rad = Math.PI / 180;
  const pitch = new THREE.Quaternion().setFromAxisAngle(new THREE.Vector3(1, 0, 0), (fix.pitch || 0) * rad * flip);
  const drop = new THREE.Quaternion().setFromAxisAngle(new THREE.Vector3(0, 0, 1), (fix.drop || 0) * rad * flip);
  // 先扶正再收幅度：keep 只收左右摆动，不会把补好的角度又抹掉
  const q = new THREE.Quaternion();
  const rest = new THREE.Quaternion();
  for (let i = 0; i < track.values.length; i += 4) {
    q.fromArray(track.values, i).multiply(pitch).premultiply(drop);
    if (fix.keep !== undefined) q.slerp(rest, 1 - fix.keep);
    q.toArray(track.values, i);
  }
  return track;
}

const LOCOMOTION_MAP = {
  idle: { file: 'idle_loop.vrma', fadeSec: 0.34, loopOnce: false, baseTimeScale: 1.0, scaleBySpeed: false },
  walk: { file: 'Walk_Loop.vrma', fadeSec: 0.22, loopOnce: false, baseTimeScale: 1.05, scaleBySpeed: true },
  jog: { file: 'Walk_Loop.vrma', fadeSec: 0.18, loopOnce: false, baseTimeScale: 1.38, scaleBySpeed: true },
  crouch: { file: 'Crouch_Idle_Loop.vrma', fadeSec: 0.20, loopOnce: false, baseTimeScale: 1.0, scaleBySpeed: false },
  crouchWalk: { file: 'Crouch_Fwd_Loop.vrma', fadeSec: 0.20, loopOnce: false, baseTimeScale: 1.0, scaleBySpeed: true },
  // 四段跳跃交由 vrm_pose.js 少女星尘浮跃单源程序化驱动，避免 Jump_Start/Jump_Land 被短前摇截断成“僵尸跳”
  // WHY-NOT: Sitting_Enter.vrma 与 Sitting_Exit.vrma 原始轨道为 0.862->0.526->0.862 往返，播到后半段会弹回站立再瞬掉回 0.526 造成落座上下抽搐；
  // 统一由 Sitting_Idle_Loop.vrma 柔和 crossFade 落座、由 idle_loop.vrma 柔和起身，彻底消除落座卡顿弹跳。
  sitEnter: { file: 'Sitting_Idle_Loop.vrma', fadeSec: 0.28, loopOnce: false, baseTimeScale: 0.92, scaleBySpeed: false },
  sitIdle: { file: 'Sitting_Idle_Loop.vrma', fadeSec: 0.28, loopOnce: false, baseTimeScale: 0.92, scaleBySpeed: false },
  sitExit: { file: 'idle_loop.vrma', fadeSec: 0.22, loopOnce: false, baseTimeScale: 1.0, scaleBySpeed: false }
};

const MOVING_CLIPS = new Set(['walk', 'jog', 'crouch', 'crouchWalk'].map((k) => LOCOMOTION_MAP[k].file));

export function createVRMAController(loader, { onActive }) {
  let boundVrm = null;
  let animationMixer = null;
  let activeVrmaAction = null;
  let activeVrmaKey = null;
  let oneShotUntil = 0.0;
  let currentLocoState = 'idle';
  let currentLocoSpeedRatio = 0.0;
  let nextIdleVarietyAt = 30.0;
  let idleVarietyUntil = 0.0;
  let activeIdleVarietyKey = null;

  const vrmaRawCache = new Map();      // filename -> VRMAnimation | null
  const vrmaClipsForModel = new Map(); // clipKey -> THREE.AnimationClip
  const clipHasFingerTracks = new Map(); // clipKey -> boolean
  const clipDrivenBones = new Map();   // clipKey -> Set<string>
  const activeActionsByKey = new Map(); // clipKey -> THREE.AnimationAction
  let fade = null; // { from: Map<action, 起始权重>, to: action | null, elapsed, sec }

  async function loadVRMARaw(filename) {
    if (vrmaRawCache.has(filename)) return vrmaRawCache.get(filename);
    const url = VRMA_BASE_URL + encodeURIComponent(filename);
    try {
      const gltf = await loader.loadAsync(url);
      const anims = gltf.userData && gltf.userData.vrmAnimations;
      if (anims && anims.length > 0) {
        vrmaRawCache.set(filename, anims[0]);
        return anims[0];
      }
    } catch (err) {
      // 缺失或未下载 .vrma 时静默降级至程序化姿态，绝不阻塞主流程
      console.warn('[vrm_vrma] load failed:', filename, err && err.message ? err.message : err);
    }
    vrmaRawCache.set(filename, null);
    return null;
  }

  function buildStableClipForCurrentVrm(filename, vrmAnim) {
    if (!boundVrm || !vrmAnim) return null;
    if (vrmaClipsForModel.has(filename)) return vrmaClipsForModel.get(filename);

    const metaVer = (boundVrm.meta && boundVrm.meta.metaVersion) ? boundVrm.meta.metaVersion : '1';
    const humanoidTracks = createVRMAnimationHumanoidTracks(vrmAnim, boundVrm.humanoid, metaVer);
    const tracks = [];
    const drivenBones = new Set();
    let hasFingers = false;
    const xzScale = TIGHT_IN_PLACE_CLIPS.has(filename) ? 0.06 : 0.18;

    // 稳定化 hips 位移轨道：抑制 XZ 水平偏移防跑出小窗，同时柔和收敛行走类 clip 的垂直重心弹跳，消除“一蹦一蹦”感
    const isWalkBounceDamped = (filename === 'Walk_Loop.vrma' || filename === 'Jog_Fwd_Loop.vrma' || filename === 'Crouch_Fwd_Loop.vrma');
    for (const [boneName, track] of humanoidTracks.translation.entries()) {
      const cloned = track.clone();
      if (cloned.values && cloned.values.length >= 3) {
        const baseX = cloned.values[0];
        const baseZ = cloned.values[2];
        let meanY = cloned.values[1];
        if (isWalkBounceDamped) {
          let sumY = 0;
          const cnt = Math.floor(cloned.values.length / 3);
          for (let i = 1; i < cloned.values.length; i += 3) sumY += cloned.values[i];
          meanY = cnt > 0 ? (sumY / cnt) : cloned.values[1];
        }
        const yScale = isWalkBounceDamped ? 0.35 : 1.0;
        for (let i = 0; i < cloned.values.length; i += 3) {
          cloned.values[i] = (cloned.values[i] - baseX) * xzScale;
          if (isWalkBounceDamped) {
            cloned.values[i + 1] = meanY + (cloned.values[i + 1] - meanY) * yScale;
          }
          cloned.values[i + 2] = (cloned.values[i + 2] - baseZ) * xzScale;
        }
      }
      tracks.push(cloned);
      drivenBones.add(boneName);
    }
    for (const [boneName, source] of humanoidTracks.rotation.entries()) {
      const track = filename === 'Walk_Loop.vrma' ? softenWalkTrack(boneName, source, metaVer) : source;
      tracks.push(track);
      drivenBones.add(boneName);
      if (FINGER_BONE_RE.test(boneName)) {
        hasFingers = true;
      }
    }

    const clip = new THREE.AnimationClip(filename, vrmAnim.duration, tracks);
    vrmaClipsForModel.set(filename, clip);
    clipHasFingerTracks.set(filename, hasFingers);
    clipDrivenBones.set(filename, drivenBones);

    // 同步派生坐姿纯上半身 Clip（彻底剥离 hips 与下肢轨道，确保程序化微斜并膝 100% 独占下半身）
    const upperKey = UPPER_BODY_DERIVE_MAP[filename];
    if (upperKey && !vrmaClipsForModel.has(upperKey)) {
      const upperTracks = [];
      const upperBones = new Set();
      let upperHasFingers = false;
      for (const [boneName, track] of humanoidTracks.rotation.entries()) {
        if (LOWER_BODY_BONES.has(boneName)) continue;
        upperTracks.push(track.clone());
        upperBones.add(boneName);
        if (FINGER_BONE_RE.test(boneName)) {
          upperHasFingers = true;
        }
      }
      if (upperTracks.length > 0) {
        const upperClip = new THREE.AnimationClip(upperKey, vrmAnim.duration, upperTracks);
        vrmaClipsForModel.set(upperKey, upperClip);
        clipHasFingerTracks.set(upperKey, upperHasFingers);
        clipDrivenBones.set(upperKey, upperBones);
      }
    }
    return clip;
  }

  function reset() {
    if (animationMixer) {
      animationMixer.stopAllAction();
      animationMixer = null;
    }
    boundVrm = null;
    activeVrmaAction = null;
    activeVrmaKey = null;
    vrmaClipsForModel.clear();
    clipHasFingerTracks.clear();
    clipDrivenBones.clear();
    activeActionsByKey.clear();
    fade = null;
    oneShotUntil = 0.0;
    currentLocoState = 'idle';
    currentLocoSpeedRatio = 0.0;
    nextIdleVarietyAt = 30.0;
    idleVarietyUntil = 0.0;
    activeIdleVarietyKey = null;
  }

  function bindModel(vrm) {
    reset();
    boundVrm = vrm;
    animationMixer = new THREE.AnimationMixer(vrm.scene);
  }

  // WHY-NOT: three.js 的 crossFadeTo 总是从满权重开始淡出，上一次过渡没走完就再切动作会突跳一帧；
  // 这里从各动作「此刻的真实权重」出发统一过渡，总和始终连续。
  function startFade(toAction, sec) {
    const from = new Map();
    for (const action of activeActionsByKey.values()) {
      const w = action.getEffectiveWeight();
      if (action === toAction || w > 0.0) from.set(action, w);
    }
    fade = { from, to: toAction, elapsed: 0.0, sec: Math.max(0.01, sec) };
  }

  function stepFade(dtSec) {
    if (!fade) return;
    fade.elapsed += dtSec;
    const p = clamp(fade.elapsed / fade.sec, 0.0, 1.0);
    const k = p * p * (3.0 - 2.0 * p);
    for (const [action, w0] of fade.from) {
      const target = action === fade.to ? 1.0 : 0.0;
      if (p >= 1.0 && target === 0.0) action.stop();
      else action.setEffectiveWeight(w0 + (target - w0) * k);
    }
    if (p >= 1.0) fade = null;
  }

  function fadeTo(filename, fadeSec = 0.35, options = {}, simTime = 0.0) {
    if (!boundVrm || !animationMixer) return false;
    const clip = vrmaClipsForModel.get(filename);
    if (!clip) return false;
    const targetScale = options.timeScale || 1.0;

    if (activeVrmaKey === filename && activeVrmaAction && !options.forceRestart) {
      activeVrmaAction.setEffectiveTimeScale(targetScale);
      return true;
    }

    const nextAction = animationMixer.clipAction(clip);
    activeActionsByKey.set(filename, nextAction);
    const liveWeight = nextAction.isRunning() ? nextAction.getEffectiveWeight() : 0.0;
    // 还在淡出途中的动作直接接着播，从头播会跳一下
    if (liveWeight <= 0.01 || options.forceRestart || options.loopOnce) nextAction.reset();
    if (options.loopOnce) {
      nextAction.setLoop(THREE.LoopOnce, 1);
      nextAction.clampWhenFinished = true;
    } else {
      nextAction.setLoop(THREE.LoopRepeat, Infinity);
      nextAction.clampWhenFinished = false;
    }
    nextAction.enabled = true;
    nextAction.setEffectiveTimeScale(targetScale);
    nextAction.setEffectiveWeight(liveWeight);
    // WHY-NOT: play() 会把骨骼当前姿势存成「初始姿势」参与混合；不先归位就会把上一帧的看鼠标 / 歪头叠加两遍，头会突然点一下
    boundVrm.humanoid.resetNormalizedPose();
    nextAction.play();
    startFade(nextAction, fadeSec);

    activeVrmaAction = nextAction;
    activeVrmaKey = filename;
    if (options.managedByLocomotion) {
      oneShotUntil = 0.0;
    } else if (options.oneShotDuration && options.oneShotDuration > 0) {
      oneShotUntil = simTime + options.oneShotDuration;
    } else if (options.loopOnce) {
      oneShotUntil = simTime + Math.max(1.4, Math.min(8.0, clip.duration));
    } else {
      oneShotUntil = 0.0;
    }
    if (!options.quiet) onActive(); // quiet：没人看着时的待机小动作，不把帧率顶到满速
    return true;
  }

  function computeLocomotionTimeScale(spec, speedRatio) {
    if (!spec.scaleBySpeed) return spec.baseTimeScale;
    const ratio = Number.isFinite(speedRatio) && speedRatio > 0.05 ? speedRatio : 1.0;
    return Math.max(0.65, Math.min(1.55, spec.baseTimeScale * ratio));
  }

  /// 同步 Locomotion FSM 状态到真动捕：命中对应 .vrma 返回 true，缺失文件或 dragged 时返回 false 交由程序化降级
  function applyLocomotion(locoState, speedRatio = 0.0, simTime = 0.0, options = {}) {
    const nextState = locoState || 'idle';
    currentLocoState = nextState;
    currentLocoSpeedRatio = Number.isFinite(speedRatio) ? speedRatio : 0.0;

    if (nextState !== 'idle') {
      // 坐下 / 靠沙发等由程序化姿态接管时，轮播动作的胯部转动仍会从底层漏出来，先退回平稳的 idle_loop
      if (activeIdleVarietyKey && vrmaClipsForModel.has('idle_loop.vrma')) {
        fadeTo('idle_loop.vrma', 0.35, { loopOnce: false, managedByLocomotion: true }, simTime);
      }
      activeIdleVarietyKey = null;
      idleVarietyUntil = 0.0;
    }

    if (
      nextState === 'dragged' || nextState === 'stretch' || nextState === 'loungeSit' || nextState === 'loungeNap' ||
      nextState === 'sitEnter' || nextState === 'sitIdle' || nextState === 'sitExit' ||
      nextState === 'jumpAnticipation' || nextState === 'jumpAscend' || nextState === 'jumpFall' || nextState === 'jumpLand'
    ) {
      // WHY-NOT: 不能放着走路 / 蹲走动作继续播，程序化姿态只改关节、不改胯部高度，人会整个陷进沙发（蹲走约 34 厘米）
      if (MOVING_CLIPS.has(activeVrmaKey) && vrmaClipsForModel.has('idle_loop.vrma')) {
        fadeTo('idle_loop.vrma', 0.35, { loopOnce: false, managedByLocomotion: true }, simTime);
      }
      return false;
    }
    // 单次演出（庆祝/拍打/点击动作）进行中，静默不抢占 idle 回落；若真正开始移动/起跳/坐姿则立即打断演出
    if (nextState === 'idle' && oneShotUntil > simTime && !options.forceIdle) {
      return vrmaClipsForModel.has('idle_loop.vrma');
    }

    const spec = LOCOMOTION_MAP[nextState];
    if (!spec) return false;
    if (!vrmaClipsForModel.has(spec.file)) {
      return false;
    }

    const timeScale = computeLocomotionTimeScale(spec, currentLocoSpeedRatio);
    const forceRestart = spec.loopOnce && (options.stateChanged !== false);
    return fadeTo(spec.file, spec.fadeSec, {
      loopOnce: spec.loopOnce,
      forceRestart,
      timeScale,
      managedByLocomotion: true
    }, simTime);
  }

  function isDrivingLocomotion(locoState) {
    const key = locoState || currentLocoState;
    const spec = LOCOMOTION_MAP[key];
    if (!spec) return false;
    return activeVrmaAction !== null && activeVrmaKey === spec.file;
  }

  function isSittingVrmaActive() {
    return activeVrmaAction !== null && SITTING_CLIPS.has(activeVrmaKey);
  }

  async function preloadCore(isStillValid, shouldAutoIdle, getSimTime) {
    if (!boundVrm || !isStillValid()) return;
    await Promise.all(CORE_VRMA_FILES.map(async (f) => {
      const raw = await loadVRMARaw(f);
      if (raw && boundVrm && isStillValid()) {
        buildStableClipForCurrentVrm(f, raw);
      }
    }));
    if (!boundVrm || !isStillValid()) return;
    // 预加载完成后，若当前正处于运动/坐姿态则立刻切入对应真动捕，否则在 idle 时平滑淡入 idle_loop.vrma
    if (currentLocoState !== 'idle' && currentLocoState !== 'dragged') {
      applyLocomotion(currentLocoState, currentLocoSpeedRatio, getSimTime(), { stateChanged: true });
    } else if (shouldAutoIdle() && !activeVrmaAction && vrmaClipsForModel.has('idle_loop.vrma')) {
      fadeTo('idle_loop.vrma', 0.45, { loopOnce: false }, getSimTime());
    }
  }

  async function playCustom(filename, isStillValid, getSimTime) {
    if (!boundVrm || !filename || !isStillValid()) return;
    const raw = await loadVRMARaw(filename);
    if (!raw || !boundVrm || !isStillValid()) return;
    const clip = buildStableClipForCurrentVrm(filename, raw);
    if (!clip) return;
    const isLoop = filename.endsWith('_Loop.vrma') || filename === 'idle_loop.vrma';
    fadeTo(filename, 0.32, {
      loopOnce: !isLoop,
      forceRestart: true,
      oneShotDuration: isLoop ? 0 : Math.max(0.8, Math.min(7.5, clip.duration))
    }, getSimTime());
  }

  function stopAll(fadeSec = 0.22) {
    if (activeVrmaAction) {
      startFade(null, fadeSec);
    }
    activeVrmaAction = null;
    activeVrmaKey = null;
    oneShotUntil = 0.0;
    activeIdleVarietyKey = null;
    idleVarietyUntil = 0.0;
  }

  function isUpperBodyClipActive() {
    return activeVrmaAction !== null && typeof activeVrmaKey === 'string' && activeVrmaKey.endsWith('_Upper');
  }

  function getActiveDrivenBones() {
    if (!activeVrmaAction || !activeVrmaKey) return null;
    return clipDrivenBones.get(activeVrmaKey) || null;
  }

  /**
   * 权重门控：返回自然手指柔曲应施加的权重 (0~1)。
   * 自动豁免自带手指轨道的动捕（如 Walk_Loop 等），crossfade 期间随有效权重平滑过渡零跳帧。
   */
  function getFingerCurlGateWeight() {
    let fingerTrackWeight = 0.0;
    for (const [key, action] of activeActionsByKey.entries()) {
      if (!action || !action.isRunning()) continue;
      if (clipHasFingerTracks.get(key)) {
        const w = typeof action.getEffectiveWeight === 'function' ? action.getEffectiveWeight() : 0.0;
        if (w > fingerTrackWeight) fingerTrackWeight = w;
      }
    }
    return Math.max(0.0, Math.min(1.0, 1.0 - fingerTrackWeight));
  }

  function stepTimersAndUpdate(dtSec, state) {
    const isRoomMode = Boolean(state.roomPose && state.roomPose.active);
    const roomSeatedNow = isRoomMode && (
      (state.roomPose.seatBlend || 0) > 0.25
      || state.roomPose.activity === 'sofa_sit'
      || state.roomPose.activity === 'sofa_nap'
      || state.roomPose.activity === 'desk_coding'
      || state.roomPose.activity === 'desk_thinking'
      || (state.roomPose.celebrateInPlace && (state.roomPose.anchor === 'sofa' || state.roomPose.anchor === 'desk'))
    );

    // 检查单次 VRMA 动作收尾时机（坐姿严禁淡回带 hips 的站姿 idle_loop.vrma！）
    if (oneShotUntil > 0 && state.simTime >= oneShotUntil) {
      oneShotUntil = 0.0;
      if (roomSeatedNow) {
        if (state.roomPose.activity === 'sofa_sit' && vrmaClipsForModel.has('Sitting_Talking_Upper')) {
          fadeTo('Sitting_Talking_Upper', 0.30, { loopOnce: false, timeScale: 0.72 }, state.simTime);
        } else {
          stopAll(0.25);
        }
      } else if (currentLocoState !== 'idle' && currentLocoState !== 'dragged') {
        applyLocomotion(currentLocoState, currentLocoSpeedRatio, state.simTime, { stateChanged: false });
      } else if (vrmaClipsForModel.has('idle_loop.vrma')) {
        fadeTo('idle_loop.vrma', 0.30, { loopOnce: false }, state.simTime);
      }
    }
    if (!isRoomMode && state.currentMood === 'celebrating' && !state.celebratingHandDropped && (state.simTime - state.moodEnteredAt) >= 2.35) {
      state.celebratingHandDropped = true;
      if (currentLocoState === 'sitIdle' && vrmaClipsForModel.has('Sitting_Idle_Loop.vrma')) {
        fadeTo('Sitting_Idle_Loop.vrma', 0.35, { loopOnce: false, managedByLocomotion: true }, state.simTime);
      } else if (vrmaClipsForModel.has('idle_loop.vrma')) {
        fadeTo('idle_loop.vrma', 0.45, { loopOnce: false }, state.simTime);
      }
    }

    // 切片 4：多套 Idle 动捕平滑轮播（小房间模式下严格门控，仅允许在站立 rug_idle / window_gaze 轮播，绝不把沙发/书桌坐姿切成站姿穿模！）
    const roomAllowsIdleVariety = !isRoomMode || (
      !state.roomPose.isWalking
      && state.roomPose.phase === 'idle'
      && (state.roomPose.activity === 'rug_idle' || state.roomPose.activity === 'window_gaze')
    );
    const isCalmIdle = currentLocoState === 'idle'
      && roomAllowsIdleVariety
      && (state.activity === 'none' || state.activity === 'focusing')
      && (state.currentMood === 'idle' || (state.currentMood === 'celebrating' && state.celebratingHandDropped))
      && !state.isGrabbed
      && !state.dropPhase
      && !state.chatEmotionKey
      && !state.isSleepy
      && !state.isWalking
      && oneShotUntil <= state.simTime;

    if (!isCalmIdle) {
      if (activeIdleVarietyKey) {
        activeIdleVarietyKey = null;
        idleVarietyUntil = 0.0;
        nextIdleVarietyAt = state.simTime + 30.0;
        if (currentLocoState === 'idle' && oneShotUntil <= state.simTime && vrmaClipsForModel.has('idle_loop.vrma')) {
          fadeTo('idle_loop.vrma', 0.35, { loopOnce: false, managedByLocomotion: true }, state.simTime);
        }
      }
      return;
    }

    if (activeIdleVarietyKey && state.simTime >= idleVarietyUntil) {
      activeIdleVarietyKey = null;
      idleVarietyUntil = 0.0;
      nextIdleVarietyAt = state.simTime + 40.0 + Math.random() * 30.0; // 只剩伸懒腰一种，别太频繁
      if (vrmaClipsForModel.has('idle_loop.vrma')) {
        fadeTo('idle_loop.vrma', 0.65, { loopOnce: false, managedByLocomotion: true, quiet: !state.cursorNear }, state.simTime);
      }
    } else if (!activeIdleVarietyKey && !state.idleActKey && state.simTime >= nextIdleVarietyAt) {
      const candidates = IDLE_VARIETY_CLIPS.filter((k) => vrmaClipsForModel.has(k));
      if (candidates.length > 0) {
        const chosen = candidates[Math.floor(Math.random() * candidates.length)];
        // 不许播过片尾，绕回片头会跳
        const holdSec = Math.min(7.0, Math.max(1.0, vrmaClipsForModel.get(chosen).duration - 0.7));
        if (fadeTo(chosen, 0.65, { loopOnce: false, managedByLocomotion: true, quiet: !state.cursorNear }, state.simTime)) {
          activeIdleVarietyKey = chosen;
          idleVarietyUntil = state.simTime + holdSec;
        }
      }
      if (!activeIdleVarietyKey) {
        nextIdleVarietyAt = state.simTime + 12.0;
      }
    }
  }

  // WHY-NOT: three.js 混合器发现本帧结果与上一帧完全相同时会跳过写骨骼；而我们每帧先 resetNormalizedPose()，
  // 被跳过的骨骼就会闪一帧双臂平举的初始姿势（肉眼看像抽搐）。更新前改掉上一帧缓存，强制每帧都写。
  function forceMixerWrite(mixer) {
    const bindings = mixer._bindings;
    if (!Array.isArray(bindings)) return;
    for (let i = 0; i < mixer._nActiveBindings; i++) {
      const b = bindings[i];
      b.buffer[(mixer._accuIndex + 1) * b.valueSize] = 9.0; // 归一化旋转 / 位移都不会出现的值
    }
  }

  function updateMixer(dtSec) {
    if (animationMixer) {
      stepFade(dtSec);
      forceMixerWrite(animationMixer);
      animationMixer.update(dtSec);
    }
  }

  return {
    reset,
    bindModel,
    fadeTo,
    applyLocomotion,
    isDrivingLocomotion,
    isSittingVrmaActive,
    preloadCore,
    playCustom,
    stepTimersAndUpdate,
    updateMixer,
    stopAll,
    isUpperBodyClipActive,
    getActiveDrivenBones,
    getFingerCurlGateWeight,
    hasClip: (name) => vrmaClipsForModel.has(name),
    hasActiveAction: () => !!activeVrmaAction,
    getActiveKey: () => activeVrmaKey,
    getActiveIdleVarietyKey: () => activeIdleVarietyKey,
    getOneShotUntil: () => oneShotUntil,
    clearOneShot: () => { oneShotUntil = 0.0; }
  };
}
