import { clamp } from './vrm_renderer.js';

// 待机小动作表：叠加在 idle_loop / 坐姿之上，手部目标由 vrm_arm_ik.js 按模型实测比例求解。
// 坐标约定（单位 = 模型实测臂长）：+X 角色左侧，+Y 上，+Z 前；frame 指目标点所挂的骨骼。
// sweet：撒娇卖萌的动作，冷淡系角色（cool）不做。
// 每个动作 pose(t, env) 返回本帧叠加量，env 为 0→1→0 的进出权重（已平滑）。

const osc = (t, hz, ph = 0) => Math.sin(t * hz * Math.PI * 2 + ph);

export const IDLE_ACTS = {
  // 双手握拳举在脸侧，左右交替招财猫「喵」
  nekoPaws: {
    sec: 3.4, seated: true, sweet: true,
    pose: (t) => ({
      spine: [0.03, 0, osc(t, 0.9) * 0.05], head: [0.02, 0, osc(t, 0.9) * 0.13],
      left: { frame: 'face', p: [0.36, -0.30 + osc(t, 1.8) * 0.05, 0.10], fingers: [-0.1, 1, 0.45], back: [0.1, 0.4, -1], curl: 2.1 },
      right: { frame: 'face', p: [-0.36, -0.30 - osc(t, 1.8) * 0.05, 0.10], fingers: [0.1, 1, 0.45], back: [-0.1, 0.4, -1], curl: 2.1 },
      tail: { side: osc(t, 1.1) * 0.9, lift: 0.5 },
      face: { Fcl_EYE_Joy: 0.7, Fcl_MTH_Fun: 0.7, Fcl_MTH_SkinFung: 0.7, Fcl_BRW_Joy: 0.4 }
    })
  },
  // 猫咪洗脸：右手握拳蹭脸颊
  pawWash: {
    sec: 3.8, seated: true, sweet: true,
    pose: (t) => ({
      spine: [0.05, 0.04, -0.03], head: [0.12, -0.05, -0.16 + osc(t, 1.5) * 0.05],
      right: { frame: 'face', p: [-0.27, -0.27 + osc(t, 1.5) * 0.07, 0.17], fingers: [0.55, 1, 0.05], back: [-0.6, 0.2, 1], curl: 1.9 },
      tail: { side: osc(t, 0.5) * 0.6, lift: 0.2 },
      face: { Fcl_EYE_Joy: 0.85, Fcl_MTH_Small: 0.3, Fcl_MTH_Fun: 0.4 }
    })
  },
  // 手指绕鬓发
  hairTwirl: {
    sec: 4.2, seated: true,
    pose: (t) => ({
      spine: [0.02, -0.05, 0.03], head: [0.05, 0.10, 0.13 + osc(t, 0.4) * 0.03],
      left: { frame: 'face', p: [0.42 + osc(t, 1.0) * 0.03, -0.56 + osc(t, 1.0, 1.57) * 0.035, 0.16], fingers: [-0.35, 1, 0.1], back: [0.9, 0.2, 0.5], curl: 1.1 },
      tail: { side: osc(t, 0.45) * 0.7, lift: 0.1 },
      face: { Fcl_MTH_Small: 0.35, Fcl_MTH_Fun: 0.3, Fcl_BRW_Fun: 0.3 }
    })
  },
  // 背手探身：歪头凑近看你
  peek: {
    sec: 3.6, seated: false,
    pose: (t) => ({
      spine: [0.20, 0, 0.04], chest: [0.08, 0, 0], head: [-0.20, 0, 0.20 + osc(t, 0.55) * 0.06],
      left: { frame: 'hips', p: [0.12, 0.20, -0.34], fingers: [-0.8, -0.6, 0], back: [0, 0, -1], pole: [0.8, -0.2, -0.8], curl: 1.0 },
      right: { frame: 'hips', p: [-0.12, 0.16, -0.36], fingers: [0.8, -0.6, 0], back: [0, 0, -1], pole: [-0.8, -0.2, -0.8], curl: 1.0 },
      tail: { side: osc(t, 1.3) * 0.8, lift: 0.8 },
      face: { Fcl_EYE_Fun: 0.4, Fcl_MTH_Fun: 0.65, Fcl_MTH_SkinFung: 0.5, Fcl_BRW_Joy: 0.45 }
    })
  },
  // 回头看自己的尾巴
  lookTail: {
    sec: 4.0, seated: false,
    pose: (t) => ({
      hips: [0, -0.16, 0], spine: [0.02, -0.26, 0], chest: [0, -0.22, -0.04], head: [0.20, -0.46, -0.06],
      tail: { side: -0.9 + osc(t, 1.4) * 0.7, lift: 1.1 },
      face: { Fcl_EYE_Fun: 0.3, Fcl_MTH_Fun: 0.4, Fcl_BRW_Fun: 0.4 }
    })
  },
  // 捂嘴打小哈欠
  yawnCover: {
    sec: 3.4, seated: true, mouth: 0.42,
    pose: (t) => ({
      spine: [-0.05, 0, 0], chest: [-0.06, 0, 0], head: [-0.10 + osc(t, 0.3) * 0.02, 0.03, 0.05],
      right: { frame: 'face', p: [-0.16, -0.36, 0.36], fingers: [0.75, 0.75, -0.1], back: [-0.2, 0.1, 1], curl: 0.35 },
      tail: { side: osc(t, 0.3) * 0.4, lift: 0 },
      face: { Fcl_EYE_Joy: 0.8, Fcl_BRW_Sorrow: 0.35 }
    })
  },
  // 脸侧小幅挥手
  smallWave: {
    sec: 3.0, seated: true,
    pose: (t) => ({
      spine: [0, 0, 0.03], head: [0, 0, 0.12],
      right: { frame: 'face', p: [-0.50, -0.26, 0.16], fingers: [-0.15 + osc(t, 2.0) * 0.38, 1, 0.05], back: [0, 0, -1], curl: 0.15 },
      tail: { side: osc(t, 1.5) * 0.9, lift: 0.5 },
      face: { Fcl_EYE_Joy: 0.6, Fcl_MTH_Fun: 0.7, Fcl_BRW_Joy: 0.45 }
    })
  },
  // 举高手打招呼
  greet: {
    sec: 3.0, seated: true,
    pose: (t) => ({
      spine: [-0.02, 0, 0.06 + osc(t, 1.0) * 0.02], head: [0, 0, 0.14 + osc(t, 1.0) * 0.04],
      right: { frame: 'chest', p: [-0.66 - osc(t, 2.0) * 0.07, 1.08, 0.18], fingers: [-0.1 - osc(t, 2.0, -0.6) * 0.45, 1, 0.05], back: [0, 0, -1], pole: [-1, -0.5, 0], curl: 0.15 },
      tail: { side: osc(t, 1.6) * 0.9, lift: 0.7 },
      face: { Fcl_EYE_Joy: 0.65, Fcl_MTH_Fun: 0.75, Fcl_BRW_Joy: 0.5 }
    })
  },
  // 俏皮敬礼（WHY-NOT: 不做比耶 / 指人，Gemini 娘的手指没有绑定网格，弯不了单根手指）
  salute: {
    sec: 2.8, seated: true,
    pose: (t) => ({
      spine: [-0.02, 0.04, 0.03], head: [0, 0.03, 0.15 + osc(t, 0.7) * 0.03],
      right: { frame: 'face', p: [-0.46, -0.03 + osc(t, 1.4) * 0.012, 0.20], fingers: [0.75, 0.62, 0.02], back: [-0.45, 0.65, 0.5], pole: [-1, -0.5, 0], curl: 0.1 },
      tail: { side: osc(t, 1.2) * 0.8, lift: 0.6 },
      face: { Fcl_EYE_Joy: 0.6, Fcl_MTH_Fun: 0.7, Fcl_MTH_SkinFung: 0.6, Fcl_BRW_Joy: 0.45 }
    })
  },
  // 被点到脸：双手捧脸害羞（只在被点时出现）
  shyCheeks: {
    sec: 2.8, seated: true, onRequest: true, sweet: true,
    pose: (t) => ({
      spine: [0.03, 0, osc(t, 0.45) * 0.03], head: [0.07, 0, osc(t, 0.45) * 0.07],
      left: { frame: 'face', p: [0.25, -0.34, 0.19], fingers: [-0.30, 1, 0.0], back: [0.8, 0, 0.5], curl: 0.8 },
      right: { frame: 'face', p: [-0.25, -0.34, 0.19], fingers: [0.30, 1, 0.0], back: [-0.8, 0, 0.5], curl: 0.8 },
      tail: { side: osc(t, 0.9) * 0.8, lift: 0.5 },
      face: { Fcl_EYE_Joy: 0.8, Fcl_MTH_Fun: 0.5, Fcl_BRW_Joy: 0.4 }
    })
  },
  // 一手叉腰、一手托脸摆姿势
  strikePose: {
    sec: 4.0, seated: false,
    pose: (t) => ({
      hips: [0, 0.10, 0.06], spine: [0, -0.06, -0.05], chest: [0, -0.05, -0.04], head: [0, 0.06, 0.15 + osc(t, 0.5) * 0.03],
      left: { frame: 'hips', p: [0.36, 0.18, 0.04], fingers: [-0.7, -0.6, 0.35], back: [0.4, 0.2, 1], pole: [1, 0, -0.5], curl: 0.6 },
      right: { frame: 'face', p: [-0.27, -0.36, 0.19], fingers: [0.30, 1, 0.0], back: [-0.8, 0, 0.5], curl: 0.8 },
      tail: { side: osc(t, 0.7) * 0.9, lift: 0.7 },
      face: { Fcl_EYE_Fun: 0.35, Fcl_MTH_Fun: 0.55, Fcl_MTH_SkinFung: 0.45, Fcl_BRW_Joy: 0.35 }
    })
  },
  // 敲代码途中停手托下巴想一想（仅工作时出现，左手留在键盘上）
  codingPonder: {
    sec: 4.4, seated: true, coding: true,
    pose: (t) => ({
      spine: [0.02, 0.05, 0.02], head: [-0.04, 0.12 + osc(t, 0.25) * 0.05, 0.12],
      right: { frame: 'face', p: [-0.14, -0.40, 0.25], fingers: [0.55, 1, 0.1], back: [-0.5, 0.1, 1], curl: 1.3 },
      tail: { side: osc(t, 0.5) * 0.7, lift: 0.3 },
      face: { Fcl_MTH_Small: 0.45, Fcl_BRW_Sorrow: 0.2 }
    })
  }
};

/** 被点一下的回应进度 0→1→0：0.25s 迎上来、停住、再慢慢放松。WHY-NOT: 不用衰减振荡，那样脑袋像装了弹簧 */
const POKE_RISE = 0.25;
const POKE_HOLD = 1.5;
const POKE_FADE = 0.8;
export function pokeAmount(sinceSec) {
  if (!(sinceSec >= 0) || sinceSec > POKE_HOLD + POKE_FADE) return 0.0;
  const s = (x) => { const k = clamp(x, 0, 1); return k * k * (3 - 2 * k); };
  return s(sinceSec / POKE_RISE) * (1.0 - s((sinceSec - POKE_HOLD) / POKE_FADE));
}

/** 点到哪里就怎么回应：头顶→低头歪过来等摸，脸→害羞别过去，身上→歪头看过来。返回头和上身的叠加量 [俯仰, 转头, 侧倾] */
export function pokeFrame(region, sinceSec) {
  const w = pokeAmount(sinceSec);
  if (w <= 0) return null;
  if (region === 'head') {
    return { w, head: [0.13, 0, 0.13], spine: [0.03, 0, 0.02] };
  }
  if (region === 'face') return { w, head: [0.09, 0.20, 0.07], spine: [0, 0.05, 0] };
  return { w, head: [-0.03, 0, -0.15], spine: [-0.03, 0, -0.03] };
}

/** 小动作调度：上一个结束后隔 5~10s 再选一个，不与上次重复；中断时 0.25s 内淡出 */
export function createIdleActs() {
  let key = null;
  let lastKey = null;
  let elapsed = 0.0;
  let weight = 0.0;
  let nextIn = 4.0;
  let requested = false;
  let isCool = false;
  let queued = null; // 手上还有别的动作时先收住，再接这个

  return {
    getKey: () => key,
    /** 当前动作是点名播放的（庆祝 / 摸头回应），不受待机闲置条件限制 */
    isRequested: () => requested,
    reset() { key = null; lastKey = null; elapsed = 0.0; weight = 0.0; nextIn = 4.0; requested = false; queued = null; },
    /** 播放指定动作；正做着别的就先收住（约 0.25 秒）再接上，不硬切姿势 */
    play(name) {
      if (!IDLE_ACTS[name] || (isCool && IDLE_ACTS[name].sweet) || (requested && key === name)) return;
      if (key && weight > 0.0) { queued = name; return; }
      key = name; elapsed = 0.0; requested = true; queued = null;
    },
    /** 返回 { key, weight, pose, mouth }，无动作时返回 null */
    update(dtSec, { allowed, seated, coding, cool = false }) {
      isCool = cool;
      if (!key) {
        if (!allowed) { nextIn = Math.max(nextIn, 2.0); return null; }
        nextIn -= dtSec;
        if (nextIn > 0) return null;
        const pool = Object.keys(IDLE_ACTS).filter((k) => {
          const a = IDLE_ACTS[k];
          return !a.onRequest && !(cool && a.sweet) && Boolean(a.coding) === coding && (coding || k !== lastKey) && (!seated || a.seated);
        });
        key = pool[Math.floor(Math.random() * pool.length)];
        elapsed = 0.0;
      }
      const act = IDLE_ACTS[key];
      const fits = allowed && Boolean(act.coding) === coding && (!seated || act.seated);
      elapsed += dtSec;
      const ending = !fits || queued || elapsed > act.sec - 0.55;
      const target = ending ? 0.0 : 1.0;
      const step = dtSec / (fits && !queued ? 0.55 : 0.25);
      weight = clamp(weight + clamp(target - weight, -step, step), 0.0, 1.0);
      if (ending && weight <= 0.0) {
        lastKey = key;
        key = queued;
        requested = Boolean(queued);
        queued = null;
        elapsed = 0.0;
        if (key) return null;
        nextIn = coding ? (12.0 + Math.random() * 10.0) : (5.0 + Math.random() * 5.0);
        return null;
      }
      return { key, weight: weight * weight * (3.0 - 2.0 * weight), pose: act.pose(elapsed), mouth: act.mouth || 0.0 };
    }
  };
}
