import { clamp } from './vrm_renderer.js';

// 「拎起 → 下落 → 落地」全身反应。只产出每帧姿态数据，由 vrm_pose.js 写入骨骼。
// 手部坐标约定同 vrm_idle_acts.js（单位 = 臂长，均以 face 为参考系）；legs = 大腿 / 膝 / 脚踝绕 X 弧度。

const HARD_LANDING = 0.7;      // 冲击强度达到此值才会跌坐抱头，否则只屈膝稳住
const STRUGGLE_SEC = 1.5;      // 刚被拎起时扑腾多久后认命垂爪
const HARD_SEC = 3.0;
const SOFT_SEC = 1.0;
const FADE_IN_SEC = 0.12;
const FADE_OUT_SEC = 0.40;

const osc = (t, hz, ph = 0) => Math.sin(t * hz * Math.PI * 2 + ph);
const smooth = (t, from, to) => { const k = clamp((t - from) / (to - from), 0, 1); return k * k * (3 - 2 * k); };

/** 逐项混合两个同结构姿态（数字 / 数组 / 嵌套对象） */
function mix(a, b, k) {
  if (typeof b === 'number') return (a === undefined ? b : a) + (b - (a === undefined ? b : a)) * k;
  if (typeof b === 'string') return b;
  if (Array.isArray(b)) return b.map((v, i) => mix(a && a[i], v, k));
  const out = {};
  for (const key of Object.keys(b)) out[key] = mix(a && a[key], b[key], k);
  return out;
}

/** 左右对称的双手目标；lift 为左右反相的上下摆幅 */
function hands(p, fingers, back, curl, lift = 0) {
  const one = (sx) => ({
    frame: 'face', p: [p[0] * sx, p[1] + lift * sx, p[2]],
    fingers: [fingers[0] * sx, fingers[1], fingers[2]], back: [back[0] * sx, back[1], back[2]], pole: [0.75 * sx, -0.7, -0.1], curl
  });
  return { left: one(1), right: one(-1) };
}

const face = (eyeJoy, browSorrow, mouthSmall, mouthSorrow, mouthFun) => ({
  Fcl_EYE_Joy: eyeJoy, Fcl_BRW_Sorrow: browSorrow, Fcl_MTH_Small: mouthSmall, Fcl_MTH_Sorrow: mouthSorrow, Fcl_MTH_Fun: mouthFun
});

const REST_HANDS = hands([0.40, -1.45, 0.10], [0.05, -1, 0.12], [1, 0, 0.2], 0.9);

/** 拎起：先手脚乱蹬，再像被拎后颈的猫一样垂爪轻晃；一甩动又会扑腾 */
function heldPose(t, struggle) {
  const a = osc(t, 2.3);
  const sway = osc(t, 0.45);
  const wild = {
    legs: { lt: -0.48 + a * 0.42, rt: -0.48 - a * 0.42, lk: 0.85 - a * 0.35, rk: 0.85 + a * 0.35, lf: 0.3, rf: 0.3 },
    spine: [-0.04, a * 0.10, a * 0.05], chest: [0, a * 0.08, 0], head: [0.04, -a * 0.10, a * 0.08],
    ...hands([0.80, -0.32, 0.32], [0.45, 0.9, 0.3], [0, 0.2, -1], 0.5, a * 0.24),
    tail: { side: osc(t, 1.9), lift: 0.9 }, face: face(0.85, 0.65, 0.5, 0, 0), mouth: 0
  };
  const calm = {
    legs: { lt: -0.40 + sway * 0.08, rt: -0.24 - sway * 0.08, lk: 0.78 + sway * 0.12, rk: 0.60 - sway * 0.12, lf: 0.42, rf: 0.38 },
    spine: [0.07, 0, sway * 0.04], chest: [0.04, 0, 0], head: [0.10, 0, sway * 0.06],
    ...hands([0.20, -0.60, 0.40], [-0.12, -0.9, 0.45], [0.15, 0.45, 1], 1.3, sway * 0.02),
    tail: { side: sway * 0.6, lift: 0.1 }, face: face(0, 0.7, 0.55, 0.25, 0), mouth: 0
  };
  return mix(calm, wild, struggle);
}

/** 下落：双手举高乱挥、双腿收起、张嘴惊叫 */
function fallPose(t) {
  const a = osc(t, 3.2);
  return {
    legs: { lt: -0.90 + a * 0.22, rt: -0.55 - a * 0.22, lk: 1.15 - a * 0.2, rk: 0.95 + a * 0.2, lf: 0.35, rf: 0.35 },
    spine: [-0.10, 0, a * 0.05], chest: [-0.06, 0, 0], head: [0.06, 0, -a * 0.06],
    ...hands([0.62, 0.22, 0.12], [0.35, 1, 0.1], [0, 0.1, -1], 0.25, a * 0.13),
    tail: { side: a * 0.8, lift: 1.3 }, face: face(0, 0.75, 0, 0.2, 0), mouth: 0.75
  };
}

/** 重摔：跪坐在地 → 晕乎乎晃头 → 抱头揉揉 → 起身 */
function hardLandPose(t) {
  const down = 1 - smooth(t, 2.15, 2.85);
  const hug = smooth(t, 0.95, 1.25);
  const up = smooth(t, 2.0, 2.4);
  const daze = (1 - smooth(t, 0.9, 1.4)) * smooth(t, 0.1, 0.3);
  const rub = osc(t, 1.9);
  const support = hands([0.24, -1.20, 0.52], [-0.10, -0.45, 1], [0.1, 1, 0.4], 0.4);
  const hold = hands([0.40, 0.02, 0.10], [-0.55, 1, 0.05], [1, 0.25, 0.3], 0.55, rub * 0.05);
  return {
    legs: { lt: -1.30 * down, rt: -1.30 * down, lk: 2.58 * down, rk: 2.58 * down, lf: 0.70 * down, rf: 0.70 * down },
    spine: [(0.20 + 0.14 * (1 - smooth(t, 0.05, 0.6))) * down, 0, daze * osc(t, 0.9) * 0.07],
    chest: [0.10 * down, 0, 0],
    head: [0.16 * down + daze * osc(t, 0.9, 1.57) * 0.10, 0, daze * osc(t, 0.9) * 0.20 + (1 - daze) * down * 0.06 * rub],
    ...mix(mix(support, hold, hug), REST_HANDS, up),
    tail: { side: osc(t, 0.6) * 0.5, lift: 0.1 },
    face: face(t < 1.0 ? 0.95 : 0.45 * down, 0.85 * down, 0, 0.6 * down, 0.35 * up), mouth: 0.25 * (1 - smooth(t, 0.2, 0.6))
  };
}

/** 轻落：屈膝张手稳住，随即松一口气 */
function softLandPose(t, strength) {
  const squat = (1 - smooth(t, 0.22, 0.80)) * clamp(0.45 + strength * 0.75, 0.5, 1.0);
  return {
    legs: { lt: -0.95 * squat, rt: -0.95 * squat, lk: 1.75 * squat, rk: 1.75 * squat, lf: -0.80 * squat, rf: -0.80 * squat },
    spine: [0.26 * squat, 0, 0], chest: [0.06 * squat, 0, 0], head: [-0.12 * squat, 0, 0],
    ...mix(REST_HANDS, hands([0.78, -0.72, 0.26], [0.9, 0.1, 0.3], [0, 1, 0], 0.4), squat),
    tail: { side: osc(t, 1.6) * 0.6, lift: 0.7 }, face: face(0, 0.5 * squat, 0.4 * squat, 0, 0.5 * (1 - squat)), mouth: 0
  };
}

export function createDropReaction() {
  let phase = null;            // held | fall | land
  let elapsed = 0.0;
  let strength = 0.0;
  let struggle = 1.0;
  let lastTilt = 0.0;
  let weight = 0.0;
  let pose = null;

  const enter = (next) => { if (phase !== next) { phase = next; elapsed = 0.0; } };

  return {
    getPhase: () => phase,
    reset() { phase = null; weight = 0.0; pose = null; },
    land(impact) { phase = 'land'; elapsed = 0.0; strength = impact; },
    /**
     * @param held 被拎着；falling 失重下落中；canLand 当前运动状态允许播完落地反应；tilt 拖拽倾角
     * @returns { phase, weight, pose, mouth } 或 null
     */
    update(dtSec, { held, falling, canLand, tilt }) {
      if (held) {
        if (phase !== 'held') struggle = 1.0;
        enter('held');
      } else if (falling) {
        enter('fall');
      } else if (phase === 'held' || phase === 'fall' || (phase === 'land' && !canLand)) {
        phase = null;
      }
      elapsed += dtSec;
      if (phase === 'land' && elapsed >= (strength >= HARD_LANDING ? HARD_SEC : SOFT_SEC)) phase = null;

      weight = clamp(weight + (phase ? dtSec / FADE_IN_SEC : -dtSec / FADE_OUT_SEC), 0.0, 1.0);
      if (!phase && weight <= 0.0) { pose = null; return null; }

      let target = null;
      if (phase === 'held') {
        const shake = Math.abs(tilt - lastTilt) / Math.max(0.001, dtSec);
        const want = (elapsed < STRUGGLE_SEC || shake > 1.2) ? 1.0 : 0.0;
        struggle += (want - struggle) * Math.min(1.0, dtSec * (want > struggle ? 6.0 : 2.4));
        target = heldPose(elapsed, struggle);
      } else if (phase === 'fall') {
        target = fallPose(elapsed);
      } else if (phase === 'land') {
        target = strength >= HARD_LANDING ? hardLandPose(elapsed) : softLandPose(elapsed, strength);
      }
      lastTilt = tilt;
      // 阶段切换时低通衔接；触地瞬间更快，才有「砸」下去的力度
      if (target) pose = mix(pose || target, target, 1.0 - Math.exp(-dtSec * (phase === 'land' && elapsed < 0.25 ? 20.0 : 13.0)));
      return { phase, weight: weight * weight * (3.0 - 2.0 * weight), pose, mouth: pose.mouth };
    }
  };
}

/** 双脚保持踩地（跪姿则膝盖贴地）时，胯部应下沉多少（负值）；取支撑更高的那条腿 */
export function legLift(legs, { thighLen, shinLen, footHeight }) {
  // 小腿越放平，着地点越从鞋底换成膝盖与小腿前侧，脚踝高度也随之省掉大半
  const drop = (thigh, knee) => thighLen * (Math.cos(thigh) - 1) + (shinLen + footHeight * 0.7) * (Math.cos(thigh + knee) - 1);
  return Math.max(drop(legs.lt, legs.lk), drop(legs.rt, legs.rk));
}
