import { CHAT_EMOTIONS } from './vrm_chat_emotion.js';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';
import { VRMLoaderPlugin, VRMUtils, VRMExpression, VRMExpressionMorphTargetBind } from '@pixiv/three-vrm';
import { VRMAnimationLoaderPlugin } from '@pixiv/three-vrm-animation';
import { createVRMRenderer, clamp } from './vrm_renderer.js';
import { createVRMAController } from './vrm_vrma.js';
import { createPoseController, preserveMicroMorphsBeforeCombine } from './vrm_pose.js';
import { measureArm } from './vrm_arm_ik.js';
import { createAccessoryRegistry } from './vrm_accessories.js';
import { createFurnitureController } from './vrm_furniture.js';
import { createCozyRoomController } from './vrm_room.js';
import { createEmoteFXController } from './vrm_emote_fx.js';
import { createStarFloatFXController } from './vrm_fx.js';

const ACTIVE_HOLD_MS = 3200;

function postNative(payload) {
  try {
    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.nekoLive2D) {
      window.webkit.messageHandlers.nekoLive2D.postMessage(payload);
    }
  } catch (_) {}
}

const stageCanvas = document.getElementById('stage');
const rendererCtx = createVRMRenderer(stageCanvas, postNative);

const loader = new GLTFLoader();
loader.crossOrigin = 'anonymous';
loader.register((parser) => new VRMLoaderPlugin(parser));
loader.register((parser) => new VRMAnimationLoaderPlugin(parser));

let currentVrm = null;
let currentModelURL = null;
let loadGeneration = 0; // 单调递增加载代数，彻底防止快速切形态的并发 loadAsync 叠模竞态

const accessoryRegistry = createAccessoryRegistry({
  getMaxAniso: () => Math.min(
    rendererCtx.getQualityProfile().maxAniso,
    rendererCtx.renderer.capabilities.getMaxAnisotropy()
  ),
  onStatus: (payload) => {
    markActive();
    if (currentVrm && !isPowerSuspended) {
      rendererCtx.renderer.render(rendererCtx.scene, rendererCtx.camera);
    }
    postNative(payload);
  }
});
const accessories = accessoryRegistry.animRefs;

let showStarClip = false;
let chibiHeadScaleEnabled = false;

const state = {
  facingLeft: false,
  currentMood: 'idle',
  activity: 'none',
  locomotionState: 'idle',
  locomotionSpeedRatio: 0.0,
  locomotionEnteredAt: 0.0,
  flightVelX: 0.0,
  flightVelY: 0.0,
  smoothFlightX: 0.0,
  smoothFlightY: 0.0,
  aerialSeat: 'none',
  aerialSwingAngle: 0.0,
  aerialBobY: 0.0,
  moodEnteredAt: 0.0,
  celebratingHandDropped: false,
  isWalking: false,
  isGrabbed: false,
  isFreeFalling: false,
  dropPhase: null,
  isSleepy: false,
  pettingGlow: 0.0,
  cursorNear: false,
  typingPulse: 0.0,
  typingHandSide: 1,
  microIdleKind: null,
  idleActKey: null,
  microIdleStartAt: 0.0,
  microIdleDuration: 0.0,
  nextMicroIdleAt: 13.0,
  targetMouthOpen: 0.0,
  smoothMouthOpen: 0.0,
  grabAngleRad: 0.0,
  targetGrabAngleRad: 0.0,
  targetLookX: 0.0,
  targetLookY: 0.0,
  smoothLookX: 0.0,
  smoothLookY: 0.0,
  simTime: 0.0,
  nextBlinkAt: 2.6,
  blinkProgress: -1.0,
  queuedDoubleBlink: false,
  pokeBounce: 0.0,
  pokeAt: -99.0,
  pokeRegion: 'head',
  pokeExprUntil: 0.0,
  pokeExprName: 'happy',
  focusWinkUntil: 0.0,
  specialActionId: null,
  specialActionStartAt: 0.0,
  specialActionUntil: 0.0,
  specialStage: null,
  landingSquash: 0.0,
  proceduralBlend: 0.0,
  roomPose: null,
  blushUniform: null
};

// 三档帧率节能 + 系统休眠挂起状态（累计目标时间调度，杜绝 60fps 掉成 48fps；仅休眠长间隔截断 dtSec）
const LONG_GAP_CUTOFF_SEC = 0.35;
let lastInteractionAt = performance.now();
let lastFrameAt = performance.now();
let nextTargetFrameMs = performance.now();
let lastMaskAt = 0;
let isSleepingZeroFPS = false;
let isPowerSuspended = false;
let wakeTimer = null;
let rafId = null;

function stopLoopTimers() {
  if (rafId != null) {
    cancelAnimationFrame(rafId);
    rafId = null;
  }
  if (wakeTimer) {
    clearTimeout(wakeTimer);
    wakeTimer = null;
  }
}

function scheduleLoop() {
  if (rafId == null && !isSleepingZeroFPS && !isPowerSuspended && currentVrm) {
    rafId = requestAnimationFrame(loop);
  }
}

function markActive() {
  const now = performance.now();
  lastInteractionAt = now;
  if (isPowerSuspended) return;
  if (isSleepingZeroFPS) {
    isSleepingZeroFPS = false;
    // WHY-NOT: 0fps 唤醒首帧必须重置 lastFrameAt 与 nextTargetFrameMs，避免时间差爆炸导致 SpringBone 长发/裙摆甩飞。
    lastFrameAt = now;
    nextTargetFrameMs = now;
    scheduleLoop();
  }
}

const vrmaCtrl = createVRMAController(loader, { onActive: markActive });
const poseCtrl = createPoseController();
const furnitureCtrl = createFurnitureController(rendererCtx.scene);
const emoteFxCtrl = createEmoteFXController(rendererCtx.scene);
const starFloatFxCtrl = createStarFloatFXController(rendererCtx.scene);
const roomCtrl = createCozyRoomController(rendererCtx.scene, rendererCtx, {
  onTeleportResetSpringBones: () => {
    if (currentVrm && currentVrm.springBoneManager && typeof currentVrm.springBoneManager.reset === 'function') {
      try { currentVrm.springBoneManager.reset(); } catch (_) {}
    }
  }
});
let lastRoomWasWalking = false;
let lastRoomCelebratedSeq = -1;
let lastRoomActivitySig = '';
let lastRoomSnapshotSig = '';

function attachOrUpdateAccessories() {
  if (!currentVrm || !currentVrm.humanoid) return;
  accessoryRegistry.bindToVRM(currentVrm, rendererCtx.getBaseModelHeight(), chibiHeadScaleEnabled);
}

function applyChibiHeadScale(shouldReframe = true) {
  if (!currentVrm || !currentVrm.humanoid) return;
  const rawHead = currentVrm.humanoid.getRawBoneNode('head');
  if (!rawHead) return;
  const s = chibiHeadScaleEnabled ? 1.55 : 1.0;
  rawHead.scale.set(s, s, s);
  accessoryRegistry.setChibiHead(chibiHeadScaleEnabled);
  if (shouldReframe) {
    rendererCtx.adjustFramingForChibiHead(chibiHeadScaleEnabled);
  }
  markActive();
}

const CALM_LOCOMOTION = new Set(['idle', 'sitIdle', 'loungeSit', 'loungeNap']);
// 刚切换姿势（坐下、起身、坐具弹出）时先保持活跃帧率，等动作落定再降
const CALM_SETTLE_MS = 1500;
const calmSince = { key: '', enteredAt: 0 };

// 鼠标离开她这么久之后，再降一级
const LONG_AWAY_MS = 30000;
let cursorNearAt = 0;

/** 安静时的帧率：鼠标离得远说明用户在忙别的，均衡档逐级降；20 / 15 帧正好是 60Hz 屏每 3 / 4 次刷新画一次，不会忽快忽慢 */
function calmFps(profile, nowMs) {
  if (state.cursorNear) cursorNearAt = nowMs;
  if (state.cursorNear || !profile.awayFps) return profile.idleFps;
  const longAway = nowMs - Math.max(cursorNearAt, lastInteractionAt) > LONG_AWAY_MS;
  return longAway ? profile.longAwayFps : profile.awayFps;
}

const isWorkMood = (m) => m === 'thinking' || m === 'coding';

/** 点到她：记下部位和时间，动作由 vrm_idle_acts.js 的 pokeFrame 给出；连点时停在回应姿势里，不从头再来 */
function reactToPoke(region, exprSec) {
  const since = state.simTime - state.pokeAt;
  if (since > 1.5) state.pokeAt = state.simTime;
  else if (since > 0.25) state.pokeAt = state.simTime - 0.25;
  state.pokeRegion = region;
  state.pokeBounce = 1.0;
  state.pokeExprName = region === 'face' ? 'relaxed' : 'happy';
  state.pokeExprUntil = state.simTime + exprSec;
  if (region !== 'head') poseCtrl.playIdleAct(region === 'face' ? 'shyCheeks' : 'smallWave');
}

function computeTargetFPS(nowMs) {
  const profile = rendererCtx.getQualityProfile();
  const calmKey = `${state.locomotionState}|${state.aerialSeat}|${isWorkMood(state.currentMood) ? 'work' : state.currentMood}|${state.activity}`;
  if (calmKey !== calmSince.key) {
    calmSince.key = calmKey;
    calmSince.enteredAt = nowMs;
  }
  const activeIdleVariety = vrmaCtrl.getActiveIdleVarietyKey ? vrmaCtrl.getActiveIdleVarietyKey() : null;
  if (roomCtrl.isEnabled()) {
    // 小房间模式同步提帧：balanced/high 活跃 60fps、待机 30fps（鼠标离得远时 20fps）、打盹 ≥20fps；eco 档保持低功耗策略
    const rp = state.roomPose;
    const isEco = profile.name === 'eco';
    if (rp && rp.isWalking) return isEco ? Math.max(15, profile.activeFps) : profile.activeFps;
    if (rp && (rp.activity === 'bed_change' || (rp.activity === 'bed_sleep' && !rp.sleepSettled))) return profile.activeFps;
    if (rp && (rp.activity === 'sofa_nap' || rp.activity === 'bed_sleep') && state.pokeBounce < 0.01) {
      return isEco ? profile.idleFps : Math.max(20, Math.min(20, profile.idleFps));
    }
    if (
      state.pokeBounce > 0.01 ||
      state.pettingGlow > 0.02 ||
      state.simTime < state.focusWinkUntil ||
      state.targetMouthOpen > 0.04 ||
      state.chatEmotionKey ||
      (rp && (rp.activity === 'rug_stretch' || rp.activity === 'celebrating' || rp.phase === 'sit_enter' || rp.phase === 'sit_exit'))
      || (rp && rp.phase === 'idle' && rp.gameRound && rp.anchor === 'desk' && state.cursorNear)
    ) {
      return profile.activeFps;
    }
    const idleElapsed = nowMs - lastInteractionAt;
    if (idleElapsed < ACTIVE_HOLD_MS) return profile.activeFps;
    return calmFps(profile, nowMs);
  }
  // 幅度小、速度慢的状态（思考、敲代码、坐着、月亮 / 秋千、待机小动作）用待机帧率即可，肉眼看不出差别却省近一半绘制
  const isCalmMood = state.currentMood === 'idle' || state.currentMood === 'thinking' || state.currentMood === 'coding';
  const isCalmActivity = state.activity === 'none' || state.activity === 'sitting' || state.activity === 'focusing';
  if (
    !isCalmMood ||
    !isCalmActivity ||
    !CALM_LOCOMOTION.has(state.locomotionState) ||
    nowMs - calmSince.enteredAt < CALM_SETTLE_MS ||
    state.isWalking ||
    state.isGrabbed ||
    state.dropPhase !== null ||
    state.pettingGlow > 0.02 ||
    state.chatEmotionKey ||
    (activeIdleVariety !== null && state.cursorNear) ||
    vrmaCtrl.getOneShotUntil() > state.simTime ||
    state.targetMouthOpen > 0.04 ||
    Math.abs(state.targetGrabAngleRad) > 0.01 ||
    state.pokeBounce > 0.01 ||
    state.landingSquash > 0.01
  ) {
    lastInteractionAt = nowMs;
    return profile.activeFps;
  }
  const idleElapsed = nowMs - lastInteractionAt;
  if (idleElapsed < ACTIVE_HOLD_MS) return profile.activeFps;
  // 没人看着时的伸懒腰、转身等小动作：幅度比呼吸大，用 30 帧，不降到 20
  if (activeIdleVariety !== null) return Math.min(30, profile.activeFps);
  // eco 档待机仅 8fps，做小动作或坐着时仍用它的活跃帧率
  const isPlainIdle = state.locomotionState === 'idle' && state.currentMood === 'idle' && !state.idleActKey && !state.microIdleKind;
  if (profile.name === 'eco' && !isPlainIdle) return profile.activeFps;
  // WHY-NOT: 严禁在桌宠前台可见时因无交互掉入 0 FPS 冻屏（会导致猫娘变成每 5s 眨一次眼的蜡像且卡死待机轮播）；
  // 真正 0 FPS 节能由原生层在窗口隐藏、全屏避让、遮挡或系统锁屏休眠时通过 setPowerSuspended(true) 触发。
  return calmFps(profile, nowMs);
}

function loop(nowMs) {
  rafId = null;
  if (!currentVrm || isPowerSuspended) return;

  const targetFPS = computeTargetFPS(nowMs);
  const minInterval = 1000.0 / Math.max(1, targetFPS);
  // 留出 1.8ms 容差吸收 vsync/timer 抖动，确保 60fps/30fps 稳态跑满不掉频
  if (nowMs + 1.8 >= nextTargetFrameMs) {
    const rawElapsedSec = Math.max(0.001, (nowMs - lastFrameAt) / 1000.0);
    lastFrameAt = nowMs;
    // 按目标时间累计推进（落后超过 1.5 帧如切窗/休眠唤醒时归位，杜绝追债连画与 60fps 掉成 48fps）
    nextTargetFrameMs += minInterval;
    if (nowMs - nextTargetFrameMs > minInterval * 1.5 || nextTargetFrameMs < nowMs - minInterval) {
      nextTargetFrameMs = nowMs + minInterval;
    }
    // 正常帧间隔按真实时间推进（eco 8fps 也保持 1.0x 正常流速，物理交由 vrm_pose.js 拆子步），
    // 仅休眠唤醒/长卡顿（>0.35s）截断至 0.05s 防瞬移炸发。
    const dtSec = rawElapsedSec > LONG_GAP_CUTOFF_SEC ? 0.05 : rawElapsedSec;
    try {
      const inRoom = roomCtrl.isEnabled();
      if (inRoom) {
        const rp = roomCtrl.update(dtSec, state.simTime, currentVrm);
        state.roomPose = rp;
        // 驱动室内真走路动捕、坐姿纯上半身动捕与站姿欢呼/伸懒腰动捕（互斥分层，绝不把坐姿切回带 hips 的站姿！）
        const walkingPhaseNow = rp.phase === 'walking';
        if (walkingPhaseNow !== lastRoomWasWalking) {
          lastRoomWasWalking = walkingPhaseNow;
          vrmaCtrl.applyLocomotion(walkingPhaseNow ? 'walk' : 'idle', rp.walkSpeedRatio, state.simTime, { stateChanged: true });
        }
        const rs = roomCtrl.getState();
        const actSig = `${rs.seq}:${rp.phase}:${rp.activity}:${rp.celebrateInPlace ? 1 : 0}:${rp.anchor}`;
        if (!walkingPhaseNow && actSig !== lastRoomActivitySig) {
          lastRoomActivitySig = actSig;
          if (rp.phase === 'sit_exit' || rp.phase === 'sit_enter') {
            vrmaCtrl.stopAll(0.18);
          } else if (rp.phase === 'idle') {
            if (rp.activity === 'rug_stretch') {
              if (vrmaCtrl.hasClip('Stretch_Yawn.vrma')) {
                vrmaCtrl.fadeTo('Stretch_Yawn.vrma', 0.30, { loopOnce: true, oneShotDuration: 3.1, forceRestart: true }, state.simTime);
              }
            } else if (rp.activity === 'celebrating' && !rp.celebrateInPlace) {
              if (rs.seq !== lastRoomCelebratedSeq) {
                lastRoomCelebratedSeq = rs.seq;
                const pool = ['Wave_Hello.vrma', 'Happy_Cheer.vrma'].filter((k) => vrmaCtrl.hasClip(k));
                if (pool.length > 0) {
                  const clip = pool[Math.floor(Math.random() * pool.length)];
                  vrmaCtrl.fadeTo(clip, 0.30, { loopOnce: true, oneShotDuration: 2.8, forceRestart: true }, state.simTime);
                }
              }
            } else if (rp.activity === 'celebrating' && rp.celebrateInPlace && (rp.anchor === 'sofa' || rp.anchor === 'desk')) {
              // 坐姿原位欢呼交由 vrm_pose.js 精调少女屈肘招手，避免 Wave_Hello_Upper 动捕左臂 90° 僵直平举
              vrmaCtrl.stopAll(0.22);
            } else if (rp.activity === 'sofa_sit') {
              // 沙发日常坐姿交由 vrm_pose.js 精调自然搭膝放松姿态，避免 Sitting_Talking_Upper 在腹前怪异比划手势
              vrmaCtrl.stopAll(0.22);
            } else if (rp.activity === 'sofa_nap' || rp.activity === 'bed_change' || rp.activity === 'bed_sleep' || rp.activity === 'desk_coding' || rp.activity === 'desk_thinking' || rp.activity === 'bedroom_mirror' || rp.activity === 'apologizing') {
              vrmaCtrl.stopAll(0.22);
            } else if (rp.activity === 'rug_idle' || rp.activity === 'window_gaze') {
              if (vrmaCtrl.getOneShotUntil() <= state.simTime && vrmaCtrl.hasClip('idle_loop.vrma')) {
                vrmaCtrl.fadeTo('idle_loop.vrma', 0.35, { loopOnce: false }, state.simTime);
              }
            }
          }
        }
        // 小房间模式下立即复位透明桌宠的原点口袋沙发、空中幻化坐具与粒子，杜绝幽灵家具残留
        if (furnitureCtrl.isActive() || furnitureCtrl.root.visible || (furnitureCtrl.aerialRoot && furnitureCtrl.aerialRoot.visible)) {
          furnitureCtrl.resetImmediate();
        }
        state.aerialSeat = 'none';
        state.aerialSwingAngle = 0.0;
        state.aerialBobY = 0.0;
      } else {
        state.roomPose = null;
        lastRoomWasWalking = false;
        lastRoomActivitySig = '';
        furnitureCtrl.update(dtSec, state.simTime, state, rendererCtx.getBaseModelHeight());
        state.aerialSwingAngle = furnitureCtrl.getAerialSwingAngle ? furnitureCtrl.getAerialSwingAngle() : 0.0;
        state.aerialBobY = furnitureCtrl.getAerialBobY ? furnitureCtrl.getAerialBobY() : 0.0;
        rendererCtx.setFurnitureFramingBlend(furnitureCtrl.getFramingBlend());
      }
      computeSpecialActionStageState();
      poseCtrl.updatePoseAndExpressions({
        vrm: currentVrm,
        dtSec,
        state,
        rendererCtx,
        vrmaCtrl,
        accessories
      });
      emoteFxCtrl.update(dtSec, state.simTime, {
        vrm: currentVrm,
        state,
        inRoom,
        rendererCtx
      });
      starFloatFxCtrl.update(dtSec, state.simTime, {
        state,
        inRoom,
        rendererCtx
      });
      accessoryRegistry.updateAnimations(state.simTime, state);
      applySpecialActionStageMotion();
      rendererCtx.scheduleShadowUpdate(targetFPS >= 58);
      rendererCtx.renderer.render(rendererCtx.scene, rendererCtx.camera);

      // 小房间模式为实心圆角框，彻底关闭 3.5Hz sendAlphaMask GPU->CPU 同步回读大幅省电
      if (!inRoom) {
        const maskInterval = (targetFPS >= 24) ? 280 : 1000;
        if (nowMs - lastMaskAt >= maskInterval) {
          lastMaskAt = nowMs;
          rendererCtx.sendAlphaMask(currentVrm);
        }
      }
    } catch (err) {
      postNative({ type: 'error', error: String(err && err.message ? err.message : err) });
    }
  }

  // 精确排程下一帧：
  // - 60fps 档直接交由 rAF 对齐 vsync（零 setTimeout 额外延迟，避免 60fps 实际掉成 48fps）；
  // - 低帧率档（30/20/15/8fps）按 nextTargetFrameMs 提前 ~7ms 唤醒再进 rAF 对齐 vsync，既稳帧又压低 120Hz 屏空转。
  if (wakeTimer) {
    clearTimeout(wakeTimer);
    wakeTimer = null;
  }
  const remainMs = nextTargetFrameMs - performance.now();
  if (targetFPS >= 58 || remainMs <= 5.5) {
    scheduleLoop();
  } else {
    const sleepMs = Math.max(1, Math.floor(remainMs - 3.5));
    wakeTimer = setTimeout(() => {
      wakeTimer = null;
      scheduleLoop();
    }, sleepMs);
  }
}

// 在 poseCtrl.updatePoseAndExpressions() 之前计算本帧特效阶段，彻底消除 1 帧滞后并驱动下肢屈膝/悬空叠加
function computeSpecialActionStageState() {
  if (!state.specialActionId || roomCtrl.isEnabled()) {
    state.specialStage = null;
    return;
  }
  if (state.simTime >= state.specialActionUntil) {
    state.specialStage = null;
    return;
  }
  const span = Math.max(0.1, state.specialActionUntil - state.specialActionStartAt);
  const p = clamp((state.simTime - state.specialActionStartAt) / span, 0.0, 1.0);
  const env = Math.sin(p * Math.PI);
  const mode = state.specialActionId;

  let hopLiftNorm = 0.0;
  let hopSquash = 0.0;
  if (mode === 'spin_cheer') {
    // 转圈时脚下平稳，转完蹲一下再跳一次
    const squashAt = (a, b) => (p > a && p < b ? Math.sin(((p - a) / (b - a)) * Math.PI) : 0.0);
    hopSquash = squashAt(0.02, 0.18) + squashAt(0.58, 0.68) + squashAt(0.88, 0.98);
    hopLiftNorm = squashAt(0.68, 0.88);
  } else if (mode === 'star_dance') {
    const frac = (p * 5.0) % 1.0;
    // 前 24% 留出触地弹性屈膝停顿，后 76% 柔美轻盈腾空（告别尖点 |sin| 硬蹦）
    if (frac < 0.24) {
      hopSquash = Math.sin((frac / 0.24) * Math.PI);
      hopLiftNorm = 0.0;
    } else {
      const airT = (frac - 0.24) / 0.76;
      hopLiftNorm = Math.sin(airT * Math.PI);
      hopSquash = 0.0;
    }
  } else if (mode === 'aurora_halo') {
    hopLiftNorm = env;
  }

  state.specialStage = { active: true, mode, p, env, hopLiftNorm, hopSquash };
}

function applySpecialActionStageMotion() {
  if (!state.specialActionId) return;
  if (roomCtrl.isEnabled()) {
    // 小房间模式下严禁舞台位移/转身覆写 avatarRoot.position.y 与 rotation.y，防止坐姿悬空或偏离导航朝向
    state.specialActionId = null;
    state.specialStage = null;
    return;
  }
  const baseYaw = state.facingLeft ? -0.30 : 0.0;
  if (state.simTime >= state.specialActionUntil) {
    state.specialActionId = null;
    state.specialStage = null;
    rendererCtx.avatarRoot.position.y = 0;
    rendererCtx.avatarRoot.rotation.z = 0;
    rendererCtx.avatarRoot.rotation.y = baseYaw;
    if (accessories.starClipMesh) {
      accessories.starClipMesh.scale.setScalar(1.0);
    }
    return;
  }
  const sp = state.specialStage;
  if (!sp) return;
  const { p, env, hopLiftNorm, hopSquash } = sp;

  if (state.specialActionId === 'spin_cheer') {
    const k = clamp((p - 0.14) / 0.48, 0.0, 1.0);
    rendererCtx.avatarRoot.rotation.y = baseYaw + k * k * (3.0 - 2.0 * k) * Math.PI * 2.0;
    rendererCtx.avatarRoot.position.y = (hopLiftNorm * 0.12 - hopSquash * 0.024) * env;
    rendererCtx.avatarRoot.rotation.z = 0;
  } else if (state.specialActionId === 'star_dance') {
    rendererCtx.avatarRoot.rotation.y = baseYaw + Math.sin(p * Math.PI * 4.0) * 0.24 * env;
    rendererCtx.avatarRoot.rotation.z = Math.sin(p * Math.PI * 6.0) * 0.075 * env;
    rendererCtx.avatarRoot.position.y = (hopLiftNorm * 0.056 - hopSquash * 0.020) * env;
  } else if (state.specialActionId === 'aurora_halo') {
    rendererCtx.avatarRoot.rotation.y = baseYaw + Math.sin(p * Math.PI * 2.0) * 0.32 * env;
    rendererCtx.avatarRoot.rotation.z = Math.sin(p * Math.PI * 2.0) * 0.03 * env;
    rendererCtx.avatarRoot.position.y = 0.075 * env + Math.sin(p * Math.PI * 4.0) * 0.014 * env;
    if (accessories.starClipMesh) {
      accessories.starClipMesh.scale.setScalar(1.0 + 0.32 * env * (0.5 + 0.5 * Math.sin(p * Math.PI * 6.0)));
    }
  }
}

function disposeCurrentVrm() {
  stopLoopTimers();
  vrmaCtrl.reset();
  poseCtrl.resetTransitionSnapshot();
  if (rendererCtx.hologramKeyboard && rendererCtx.hologramKeyboard.resetAnchor) {
    rendererCtx.hologramKeyboard.resetAnchor();
  }
  state.blushUniform = null;
  // 统一先解绑并释放所有程序化与外置 .glb 挂件，防止切换模型时显存泄漏或纹理损坏
  accessoryRegistry.detachAll();

  if (currentVrm) {
    rendererCtx.avatarRoot.remove(currentVrm.scene);
    VRMUtils.deepDispose(currentVrm.scene);
    currentVrm = null;
  }
  rendererCtx.purgeAvatarModels();
}

async function loadVRM(modelURL, initialFacingLeft, options) {
  // WHY-NOT: 利用 WebGL preserveDrawingBuffer=true 特性：先停循环定格旧画面（不 clear），
  // 立刻 disposeCurrentVrm() 释放显存防双模型峰值翻倍，待新模型首帧 render 无缝覆盖实现零黑闪 + 单份显存。
  const myGen = ++loadGeneration;
  disposeCurrentVrm();
  currentModelURL = modelURL;
  state.facingLeft = !!initialFacingLeft;
  state.isSleepy = false;
  const nextQualityMode = (options && typeof options.qualityMode === 'string') ? options.qualityMode : null;
  if (options) {
    if (typeof options.chibiHead === 'boolean') chibiHeadScaleEnabled = options.chibiHead;
    if (typeof options.showStarClip === 'boolean') {
      showStarClip = options.showStarClip;
      accessoryRegistry.setLegacyStarClip(showStarClip);
    }
  }

  try {
    const gltf = await loader.loadAsync(modelURL);
    if (myGen !== loadGeneration) {
      try { VRMUtils.deepDispose(gltf.scene); } catch (_) {}
      return;
    }
    const vrm = gltf.userData.vrm;
    if (!vrm) throw new Error('文件中未解析到合法 VRM 数据');

    if (nextQualityMode) {
      rendererCtx.setQualityMode(nextQualityMode);
    }

    VRMUtils.removeUnnecessaryVertices(gltf.scene);
    VRMUtils.combineSkeletons(gltf.scene);
    preserveMicroMorphsBeforeCombine(vrm, VRMExpression, VRMExpressionMorphTargetBind);
    VRMUtils.combineMorphs(vrm);
    vrm.scene.traverse((obj) => { obj.frustumCulled = false; });
    VRMUtils.rotateVRM0(vrm);
    await rendererCtx.optimizeVrmTextures(vrm);

    if (myGen !== loadGeneration) {
      try { VRMUtils.deepDispose(vrm.scene); } catch (_) {}
      return;
    }

    rendererCtx.purgeAvatarModels();
    currentVrm = vrm;
    state.blushUniform = rendererCtx.configureVrmFaceBlushAndShadows(vrm);
    vrmaCtrl.bindModel(vrm);
    const arm = measureArm(vrm.humanoid);
    if (arm) roomCtrl.setTypingReach(arm.armLen);
    rendererCtx.avatarRoot.position.set(0, 0, 0);
    rendererCtx.avatarRoot.rotation.set(0, state.facingLeft ? -0.30 : 0.0, 0);
    rendererCtx.avatarRoot.add(vrm.scene);

    applyChibiHeadScale(false);
    rendererCtx.fitCameraToAvatar(vrm, null, true);
    attachOrUpdateAccessories();

    state.proceduralBlend = 1.0;
    poseCtrl.updatePoseAndExpressions({
      vrm,
      dtSec: 0.016,
      state,
      rendererCtx,
      vrmaCtrl,
      accessories
    });
    rendererCtx.renderer.render(rendererCtx.scene, rendererCtx.camera);
    rendererCtx.sendAlphaMask(vrm);

    const metaVer = (vrm.meta && vrm.meta.metaVersion) ? String(vrm.meta.metaVersion) : 'unknown';
    const triCount = rendererCtx.countTriangles(vrm.scene);

    isSleepingZeroFPS = false;
    const loadedNow = performance.now();
    lastInteractionAt = loadedNow;
    lastFrameAt = loadedNow;
    nextTargetFrameMs = loadedNow;
    scheduleLoop();

    vrmaCtrl.preloadCore(
      () => myGen === loadGeneration,
      () => state.currentMood === 'idle',
      () => state.simTime
    );

    postNative({
      type: 'vrmLoaded',
      url: modelURL,
      metaVersion: metaVer,
      triangles: triCount
    });
  } catch (err) {
    if (myGen !== loadGeneration) return;
    postNative({
      type: 'vrmLoadFailed',
      url: modelURL,
      error: String(err && err.message ? err.message : err)
    });
  }
}

window.addEventListener('resize', () => {
  rendererCtx.handleResize(currentVrm, accessories.catTailRig);
  markActive();
});

// =========================================================================
// Native <-> WebView 桥接接口
// =========================================================================
window.nekoBridge = {
  loadVRM,
  setQualityMode(mode) {
    const changed = rendererCtx.setQualityMode(mode);
    if (changed && currentModelURL) {
      loadVRM(currentModelURL, state.facingLeft, {
        chibiHead: chibiHeadScaleEnabled,
        showStarClip,
        qualityMode: rendererCtx.getQualityMode()
      });
    }
  },
  setPowerSuspended(flag) {
    const next = !!flag;
    if (next === isPowerSuspended) return;
    isPowerSuspended = next;
    if (isPowerSuspended) {
      stopLoopTimers();
    } else if (currentVrm) {
      isSleepingZeroFPS = false;
      poseCtrl.resetTransitionSnapshot();
      const resumeNow = performance.now();
      lastInteractionAt = resumeNow;
      lastFrameAt = resumeNow;
      nextTargetFrameMs = resumeNow;
      scheduleLoop();
    }
  },
  playVRMA(filename) {
    state.isSleepy = false;
    const expectedGen = loadGeneration;
    vrmaCtrl.playCustom(filename, () => expectedGen === loadGeneration, () => state.simTime);
  },
  setFacingLeft(flag) {
    state.facingLeft = !!flag;
    markActive();
  },
  setWalking(flag) {
    state.isWalking = !!flag;
    if (state.isWalking) {
      state.isSleepy = false;
      if (state.locomotionState === 'idle') {
        state.locomotionState = 'walk';
        state.locomotionSpeedRatio = 1.0;
        vrmaCtrl.applyLocomotion('walk', 1.0, state.simTime, { stateChanged: true });
      }
      markActive();
    } else if (state.locomotionState === 'walk') {
      state.locomotionState = 'idle';
      state.locomotionSpeedRatio = 0.0;
      vrmaCtrl.applyLocomotion('idle', 0.0, state.simTime, { stateChanged: true });
    }
  },
  setDisplayMode(mode) {
    const next = (mode === 'cozy_room') ? 'cozy_room' : 'desktop_float';
    poseCtrl.resetTransitionSnapshot();
    rendererCtx.setDisplayMode(next);
    roomCtrl.setEnabled(next === 'cozy_room');
    if (next === 'cozy_room') {
      state.aerialSeat = 'none';
      state.aerialSwingAngle = 0.0;
      state.aerialBobY = 0.0;
      furnitureCtrl.resetImmediate();
      rendererCtx.setFurnitureFramingBlend(0.0);
      state.isGrabbed = false;
      state.targetGrabAngleRad = 0;
    } else {
      state.roomPose = null;
      state.focusWinkUntil = 0.0;
      lastRoomWasWalking = false;
      if (currentVrm && currentVrm.springBoneManager && typeof currentVrm.springBoneManager.reset === 'function') {
        try { currentVrm.springBoneManager.reset(); } catch (_) {}
      }
    }
    markActive();
  },
  setRoomSnapshot(snap) {
    // 工作期间会反复推送内容相同的快照，只有动作 / 地点真的变了才提到活跃帧率
    // 坐在桌前时「写代码 / 思考」随每次工具调用来回切，人没挪地方，不算变化
    const atDesk = snap && (snap.activity === 'desk_coding' || snap.activity === 'desk_thinking') && !(Number(snap.walkDurationSec) > 0.05);
    const what = atDesk ? 'desk' : snap && `${snap.activity}|${snap.startedAtUnixMs}`;
    const sig = snap ? `${snap.roomScene}|${what}|${snap.anchor}|${snap.cameraPreset}` : '';
    roomCtrl.applySnapshot(snap, false);
    if (sig === lastRoomSnapshotSig) return;
    lastRoomSnapshotSig = sig;
    markActive();
  },
  // 立刻画一帧并等显卡真正画完；原生端据此决定何时撤掉加载画面
  renderRoomNow() {
    const { renderer, scene, camera } = rendererCtx;
    renderer.render(scene, camera);
    const gl = renderer.getContext();
    gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(4));
    return true;
  },
  roomOrbitDelta(dx, dy) {
    roomCtrl.adjustOrbit(Number(dx) || 0, Number(dy) || 0);
    markActive();
  },
  roomZoomDelta(delta) {
    if (roomCtrl.adjustZoom) {
      roomCtrl.adjustZoom(Number(delta) || 0);
      markActive();
    }
  },
  setRoomCloseUp(on) {
    roomCtrl.setCloseUp(Boolean(on));
    markActive();
  },
  roomTap(nx, ny) {
    if (!roomCtrl.isEnabled()) {
      window.nekoBridge.poke(nx, ny);
      return;
    }
    const hit = roomCtrl.pickTapTarget(currentVrm, Number(nx) || 0.5, Number(ny) || 0.5);
    if (hit.kind === 'pet') {
      state.isSleepy = false;
      reactToPoke(hit.region, 1.8);
      // 仅限小房间的互动近景聚焦 + 单眼 Wink + 腮红加深 + 手绘爱心漫符
      roomCtrl.triggerInteractionFocus(currentVrm, state.simTime, 2.2);
      state.focusWinkUntil = state.simTime + 2.2;
      emoteFxCtrl.triggerBurst('heart', state.simTime, 2.2);
      markActive();
      postNative({ type: 'pokeResult', region: hit.region, hitAreas: [hit.region] });
    } else if (hit.kind === 'room' && hit.target) {
      markActive();
      postNative({ type: 'roomInteract', region: hit.target });
    }
  },
  setLocomotion(stateName, speedRatio) {
    const next = String(stateName || 'idle');
    const ratio = Number.isFinite(Number(speedRatio)) ? Number(speedRatio) : 0.0;
    const stateChanged = next !== state.locomotionState;
    state.locomotionState = next;
    state.locomotionSpeedRatio = ratio;
    if (!next.startsWith('jump')) state.isFreeFalling = false;
    if (stateChanged) {
      state.locomotionEnteredAt = state.simTime;
    }
    state.isWalking = (next === 'walk' || next === 'jog' || next === 'crouchWalk');
    if (next !== 'idle') {
      state.isSleepy = false;
    }
    vrmaCtrl.applyLocomotion(next, ratio, state.simTime, { stateChanged });
    markActive();
  },
  setFlightVelocity(vx, vy) {
    state.flightVelX = clamp(Number(vx) || 0.0, -1.0, 1.0);
    state.flightVelY = clamp(Number(vy) || 0.0, -1.0, 1.0);
    markActive();
  },
  setAerialSeat(kind) {
    const k = String(kind || 'none');
    state.aerialSeat = (!roomCtrl.isEnabled() && (k === 'crescentMoon' || k === 'starSwing')) ? k : 'none';
    markActive();
  },
  setSleepy(flag) {
    state.isSleepy = !!flag;
    if (state.isSleepy) {
      state.isWalking = false;
      vrmaCtrl.clearOneShot();
    }
    markActive();
  },
  setActivity(activity) {
    const changed = (activity || 'none') !== state.activity;
    state.activity = activity || 'none';
    if (state.activity !== 'none') {
      state.isSleepy = false;
      state.isWalking = false;
    }
    if (state.activity === 'sitting' && state.locomotionState !== 'sitEnter' && state.locomotionState !== 'sitIdle') {
      state.locomotionState = 'sitIdle';
      vrmaCtrl.applyLocomotion('sitIdle', 0.0, state.simTime, { stateChanged: true });
    } else if (state.activity !== 'sitting' && (state.locomotionState === 'sitEnter' || state.locomotionState === 'sitIdle')) {
      state.locomotionState = 'idle';
      vrmaCtrl.applyLocomotion('idle', 0.0, state.simTime, { stateChanged: true });
    }
    if (state.activity === 'petting') {
      state.pettingGlow = 1.0;
    }
    if (changed) markActive();
  },
  triggerPetting(intensity) {
    state.isSleepy = false;
    state.pettingGlow = clamp(Number(intensity) || 0.9, 0.3, 1.0);
    emoteFxCtrl.triggerBurst('heart', state.simTime, 2.2);
    if (roomCtrl.isEnabled()) {
      roomCtrl.triggerInteractionFocus(currentVrm, state.simTime, 2.2);
      state.focusWinkUntil = state.simTime + 2.2;
    }
    markActive();
  },
  /// 聊天情绪反应（键名见 vrm_chat_emotion.js 与 Swift QuickChatEmotion）；同一情绪重复调用只续时
  playChatEmotion(emotion, durationSec) {
    const isNew = state.chatEmotionKey !== emotion;
    if (!poseCtrl.playChatEmotion(emotion, durationSec)) return;
    state.isSleepy = false;
    state.chatEmotionKey = emotion;
    const fx = CHAT_EMOTIONS[emotion].fx;
    if (isNew && fx) emoteFxCtrl.triggerBurst(fx, state.simTime, 2.6);
    markActive();
  },
  triggerTypingPulse() {
    state.isSleepy = false;
    state.typingPulse = 1.0;
    state.typingHandSide = -state.typingHandSide;
    // WHY-NOT: 不要在这里延长活跃帧率；用户每敲一下键盘都会触发，打字期间会一直满速绘制，拖慢正在用的程序
    if (isSleepingZeroFPS) markActive();
  },
  setMood(mood) {
    const next = mood || 'idle';
    if (next !== state.currentMood) {
      // WHY-NOT: 思考 ↔ 敲代码不提到满速；AI 干活时每调一次工具就切一次，会让整个任务期间一直 60 帧
      if (isSleepingZeroFPS || !(isWorkMood(next) && isWorkMood(state.currentMood))) markActive();
      state.moodEnteredAt = state.simTime;
      state.celebratingHandDropped = false;
      state.isSleepy = false;
      if (next === 'celebrating') {
        if (!roomCtrl.isEnabled()) {
          poseCtrl.playIdleAct(Math.random() < 0.55 ? 'greet' : 'salute');
        }
      } else if (next === 'coding') {
        // 桌面敲代码保留 idle_loop.vrma 作为下肢与躯干自然呼吸基底，上肢由程序化分层叠加
        if (!roomCtrl.isEnabled() && state.locomotionState === 'idle' && vrmaCtrl.hasClip('idle_loop.vrma')) {
          if (vrmaCtrl.getActiveKey() !== 'idle_loop.vrma') {
            vrmaCtrl.fadeTo('idle_loop.vrma', 0.32, { loopOnce: false, quiet: !state.cursorNear }, state.simTime);
          }
        }
      } else if (next === 'idle') {
        if (!roomCtrl.isEnabled()) {
          if (state.locomotionState !== 'idle' && state.locomotionState !== 'dragged') {
            vrmaCtrl.applyLocomotion(state.locomotionState, state.locomotionSpeedRatio, state.simTime, { stateChanged: false });
          } else if (vrmaCtrl.hasClip('idle_loop.vrma')) {
            vrmaCtrl.fadeTo('idle_loop.vrma', 0.42, { loopOnce: false }, state.simTime);
          }
        }
      }
    }
    state.currentMood = next;
  },
  lookAt(nx, ny) {
    // 鼠标在窗口内或紧挨窗口（外扩约三成）才算「在看她」；原生层 480pt 的视线范围占小半个屏幕，拿来判断会一直降不下来。
    // (0.5, 0.42) 是原生层在鼠标走远后推来的居中信号，不是真实鼠标位置
    state.cursorNear = Math.abs(nx - 0.5) < 0.8 && Math.abs(ny - 0.5) < 0.8 && !(nx === 0.5 && ny === 0.42);
    const lx = clamp((nx - 0.5) * 1.15, -1.0, 1.0);
    const ly = clamp((ny - 0.42) * 1.15, -1.0, 1.0);
    if (Math.abs(lx - state.targetLookX) > 0.012 || Math.abs(ly - state.targetLookY) > 0.012) {
      // 不延长活跃帧率：鼠标一动就满速绘制会让待机几乎永远省不下电，转头用待机帧率足够顺
      state.targetLookX = lx;
      state.targetLookY = ly;
      if (isSleepingZeroFPS) markActive();
    }
  },
  setMouthOpen(level) {
    const v = clamp(Number(level) || 0.0, 0.0, 1.0);
    state.targetMouthOpen = v;
    if (v > 0.04) {
      state.isSleepy = false;
      markActive();
    }
  },
  setGrabState(isGrabbedNow, tiltRad) {
    state.isGrabbed = !!isGrabbedNow;
    if (state.isGrabbed) state.isSleepy = false;
    state.targetGrabAngleRad = state.isGrabbed ? clamp(Number(tiltRad) || 0, -0.34, 0.34) : 0;
    markActive();
  },
  /// 原生层开始自由落体（松手 / 坐处消失）时调用；与主动御风飞行、起跳区分，触发惊慌下落与摔地反应
  setFreeFall(falling) {
    state.isFreeFalling = !!falling;
    markActive();
  },
  triggerLandingImpact(intensity) {
    const impact = clamp(Number(intensity) || 0.65, 0.25, 1.0);
    if (state.isFreeFalling) {
      state.isFreeFalling = false;
      poseCtrl.landFromFall(impact);
    } else {
      state.landingSquash = impact;
    }
    markActive();
  },
  setChibiHeadScale(enabled) {
    chibiHeadScaleEnabled = !!enabled;
    applyChibiHeadScale(true);
  },
  setShowStarClip(enabled) {
    showStarClip = !!enabled;
    accessoryRegistry.setLegacyStarClip(showStarClip);
    markActive();
    if (currentVrm && !isPowerSuspended) {
      rendererCtx.renderer.render(rendererCtx.scene, rendererCtx.camera);
    }
  },
  setWardrobe(outfitObj) {
    accessoryRegistry.setWardrobe(outfitObj);
    markActive();
    if (currentVrm && !isPowerSuspended) {
      rendererCtx.renderer.render(rendererCtx.scene, rendererCtx.camera);
      const now = performance.now();
      if (now - lastMaskAt >= 180) {
        lastMaskAt = now;
        rendererCtx.sendAlphaMask(currentVrm);
      }
    }
  },
  setStudioParams(params) {
    rendererCtx.setStudioParams(params);
    markActive();
    if (currentVrm && !isPowerSuspended) {
      rendererCtx.renderer.render(rendererCtx.scene, rendererCtx.camera);
      const now = performance.now();
      if (now - lastMaskAt >= 180) {
        lastMaskAt = now;
        rendererCtx.sendAlphaMask(currentVrm);
      }
    }
  },
  triggerEvolutionEffect() {
    state.isSleepy = false;
    state.pokeBounce = 1.0;
    state.pokeExprName = 'happy';
    state.pokeExprUntil = state.simTime + 2.2;
    window.nekoBridge.playSpecialAction('spin_cheer');
  },
  playSpecialAction(actionId) {
    const id = String(actionId || '');
    if (!id) return;
    state.isSleepy = false;
    state.isWalking = false;
    state.specialActionId = id;
    state.specialActionStartAt = state.simTime;
    if (id === 'spin_cheer') {
      state.specialActionUntil = state.simTime + 2.5;
      state.pokeBounce = 1.0;
      state.pokeExprName = 'happy';
      state.pokeExprUntil = state.simTime + 2.5;
    } else if (id === 'star_dance') {
      state.specialActionUntil = state.simTime + 2.9;
      state.pokeBounce = 0.85;
      state.pokeExprName = 'happy';
      state.pokeExprUntil = state.simTime + 2.9;
    } else if (id === 'aurora_halo') {
      state.specialActionUntil = state.simTime + 3.3;
      state.pokeBounce = 0.7;
      state.pokeExprName = 'relaxed';
      state.pokeExprUntil = state.simTime + 3.3;
    }
    // 小房间里不做舞台位移，改用原地手势回应
    if (roomCtrl.isEnabled()) {
      state.specialActionId = null;
      poseCtrl.playIdleAct(id === 'aurora_halo' ? 'greet' : 'salute');
    }
    markActive();
  },
  poke(nx, ny) {
    state.isSleepy = false;
    const region = poseCtrl.detectPokeRegionBySkeleton(currentVrm, rendererCtx.camera, nx, ny);
    reactToPoke(region, 1.8);
    if (region === 'head') {
      state.blinkProgress = 0.0;
      emoteFxCtrl.triggerBurst('heart', state.simTime, 1.8);
      if (state.currentMood === 'idle' && Math.random() < 0.35) poseCtrl.playIdleAct('salute');
    }
    markActive();
    postNative({ type: 'pokeResult', region, hitAreas: [region] });
  },
  getDebugState() {
    const headNode = currentVrm && currentVrm.humanoid ? currentVrm.humanoid.getNormalizedBoneNode('head') : null;
    const q = headNode ? headNode.quaternion : null;
    return {
      avatarChildCount: rendererCtx.avatarRoot.children.length,
      qualityMode: rendererCtx.getQualityMode(),
      isPowerSuspended,
      isSleepingZeroFPS,
      simTime: state.simTime,
      mood: state.currentMood,
      displayMode: rendererCtx.getDisplayMode(),
      locomotionState: state.locomotionState,
      activeVrmaKey: vrmaCtrl.getActiveKey(),
      idleActKey: state.idleActKey,
      isSofaVisible: furnitureCtrl.isSofaVisible(),
      isAerialVisible: furnitureCtrl.isAerialVisible ? furnitureCtrl.isAerialVisible() : false,
      aerialSeat: state.aerialSeat,
      furniturePop: furnitureCtrl.getPopProgress(),
      baseModelHeight: rendererCtx.getBaseModelHeight(),
      restHipsY: rendererCtx.getRestHipsY(),
      matchedMicroMorphs: poseCtrl.getMatchedMicroMorphKeys ? poseCtrl.getMatchedMicroMorphKeys() : [],
      codingKeyboard: rendererCtx.hologramKeyboard.getDebugInfo ? rendererCtx.hologramKeyboard.getDebugInfo() : null,
      codingHands: poseCtrl.getCodingHandsDebug ? poseCtrl.getCodingHandsDebug() : null,
      room: roomCtrl.getState(),
      emoteKind: emoteFxCtrl.getActiveKind(),
      headQuat: q ? [q.x, q.y, q.z, q.w] : null,
      studio: rendererCtx.getStudioState(),
      wardrobe: accessoryRegistry.getDebugInfo()
    };
  },
  cancelLoad() {
    ++loadGeneration;
    disposeCurrentVrm();
    try { rendererCtx.renderer.clear(); } catch (_) {}
  }
};

postNative({ type: 'ready', engine: 'vrm' });
