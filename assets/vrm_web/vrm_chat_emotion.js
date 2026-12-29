import { clamp } from './vrm_renderer.js';

// 聊天情绪表：键名须与 Swift 侧 QuickChatEmotion.rawValue 一致。
// 手部坐标约定同 vrm_idle_acts.js（单位 = 模型实测臂长；+X 角色左侧，+Y 上，+Z 前）。
// expr 为标准 VRM 表情（所有模型都有），face 为精细微表情（仅部分模型有），两者叠加。
// tail 为 vrm_spring_life.js 的 TAIL_MOODS 键，fx 为 vrm_emote_fx.js 的漫符。

const osc = (t, hz, ph = 0) => Math.sin(t * hz * Math.PI * 2 + ph);

export const CHAT_EMOTIONS = {
  // 双手合在脸侧开心地左右晃
  happy: {
    tail: 'celebrating', fx: 'music', blush: 0.75, expr: { happy: 0.55 },
    pose: (t) => ({
      spine: [0, 0, osc(t, 0.8) * 0.05], head: [-0.04, 0, 0.10 + osc(t, 0.8) * 0.10],
      left: { frame: 'face', p: [0.17, -0.50, 0.24], fingers: [-0.35, 1, 0.1], back: [0.9, 0.3, 0.3], curl: 0.4 },
      right: { frame: 'face', p: [-0.02, -0.52, 0.25], fingers: [0.35, 1, 0.1], back: [-0.9, 0.3, 0.3], curl: 0.4 },
      face: { Fcl_BRW_Joy: 0.5, Fcl_MTH_Fun: 0.5, Fcl_MTH_SkinFung: 0.6 }
    })
  },
  // 低头别开脸，手背掩嘴
  shy: {
    tail: 'petting', fx: 'heart', blush: 1.0, expr: { relaxed: 0.25 },
    pose: (t) => ({
      spine: [0.05, 0.06, 0.03], head: [0.14, 0.20 + osc(t, 0.35) * 0.05, 0.12],
      right: { frame: 'face', p: [-0.15, -0.38, 0.32], fingers: [0.75, 0.75, -0.1], back: [-0.2, 0.1, 1], curl: 0.7 },
      face: { Fcl_EYE_Fun: 0.35, Fcl_BRW_Sorrow: 0.45, Fcl_MTH_Small: 0.4, Fcl_MTH_Fun: 0.3 }
    })
  },
  // 双手握在胸前，前倾看着你
  worried: {
    tail: 'drowsy', fx: null, blush: 0.3, expr: { sad: 0.30 },
    pose: (t) => ({
      spine: [0.10, 0, 0.02], head: [-0.02, 0, 0.14 + osc(t, 0.3) * 0.03],
      left: { frame: 'chest', p: [0.07, 0.20, 0.36], fingers: [-0.6, 1, 0.1], back: [0.6, 0.2, 0.8], curl: 1.4 },
      right: { frame: 'chest', p: [-0.07, 0.18, 0.36], fingers: [0.6, 1, 0.1], back: [-0.6, 0.2, 0.8], curl: 1.4 },
      face: { Fcl_BRW_Sorrow: 0.85, Fcl_MTH_Small: 0.35 }
    })
  },
  // 垂头，双手搭在身前
  sad: {
    tail: 'apologizing', fx: 'sweat', blush: 0.4, expr: { sad: 0.58 },
    pose: (t) => ({
      spine: [0.10, 0, 0], head: [0.24 + osc(t, 0.25) * 0.02, osc(t, 0.4) * 0.04, 0.04],
      left: { frame: 'chest', p: [0.07, -0.52, 0.34], fingers: [-0.6, -1, 0.3], back: [0.2, 0.1, 1], curl: 0.7 },
      right: { frame: 'chest', p: [-0.07, -0.54, 0.35], fingers: [0.6, -1, 0.3], back: [-0.2, 0.1, 1], curl: 0.7 },
      face: { Fcl_BRW_Sorrow: 0.8, Fcl_MTH_Sorrow: 0.6, Fcl_MTH_Small: 0.25 }
    })
  },
  // 傲娇：抱臂扭头「哼」
  angry: {
    tail: 'angry', fx: null, blush: 0.8, expr: {},
    pose: (t) => ({
      spine: [-0.04, -0.06, 0], head: [-0.06, 0.36 + osc(t, 0.3) * 0.03, -0.06],
      left: { frame: 'chest', p: [-0.09, 0.09, 0.34], fingers: [-1, 0.25, -0.35], back: [-0.3, 0.2, 1], pole: [0.9, -0.6, 0], curl: 1.1 },
      right: { frame: 'chest', p: [0.09, 0.02, 0.40], fingers: [1, 0.25, -0.35], back: [0.3, 0.2, 1], pole: [-0.9, -0.6, 0], curl: 1.1 },
      face: { Fcl_BRW_Angry: 0.75, Fcl_MTH_Small: 0.55, Fcl_MTH_Up: 0.2 }
    })
  },
  // 双手一抬，睁大眼，随后慢慢放下
  surprised: {
    tail: 'surprised', fx: 'sparkle', blush: 0.5, expr: { surprised: 0.62 },
    pose: (t) => {
      const pop = Math.exp(-t * 1.6);
      return {
        spine: [-0.05 - pop * 0.06, 0, 0], head: [-0.05 - pop * 0.10, 0, osc(t, 0.4) * 0.04],
        left: { frame: 'face', p: [0.34, -0.40 + pop * 0.06, 0.18], fingers: [0.15, 1, 0], back: [0.1, 0, -1], curl: 0.2 },
        right: { frame: 'face', p: [-0.34, -0.40 + pop * 0.06, 0.18], fingers: [-0.15, 1, 0], back: [-0.1, 0, -1], curl: 0.2 },
        face: { Fcl_BRW_Fun: 0.7, Fcl_MTH_Small: 0.3 }
      };
    }
  },
  // 托下巴歪头
  curious: {
    tail: 'thinking', fx: 'idea', blush: 0.35, expr: {},
    pose: (t) => ({
      spine: [0.06, 0, 0.02], head: [-0.03, 0.04, 0.20 + osc(t, 0.3) * 0.04],
      right: { frame: 'face', p: [-0.14, -0.42, 0.25], fingers: [0.55, 1, 0.1], back: [-0.5, 0.1, 1], curl: 1.3 },
      face: { Fcl_BRW_Fun: 0.55, Fcl_EYE_Fun: 0.15, Fcl_MTH_Small: 0.3 }
    })
  },
  // 揉眼睛犯困
  sleepy: {
    tail: 'drowsy', fx: 'sleep', blush: 0.45, expr: { relaxed: 0.35 },
    pose: (t) => ({
      spine: [0.06, 0, 0.03], head: [0.14 + osc(t, 0.22) * 0.06, 0, 0.10],
      right: { frame: 'face', p: [-0.29, -0.23 + osc(t, 1.2) * 0.02, 0.20], fingers: [0.4, 1, 0.05], back: [-0.5, 0.2, 1], curl: 2.2 },
      face: { Fcl_EYE_Joy: 0.55, Fcl_BRW_Sorrow: 0.3, Fcl_MTH_Small: 0.3 }
    })
  },
  // 平静：微笑着轻轻点头，不动手
  neutral: {
    tail: 'idle', fx: null, blush: 0.35, expr: {},
    pose: (t) => ({
      head: [Math.max(0, osc(t, 0.5)) * 0.09 * Math.exp(-t * 0.5), 0, 0.06],
      face: { Fcl_MTH_Fun: 0.45, Fcl_BRW_Fun: 0.25 }
    })
  }
};

// 冷淡系角色的「开心」：不捧脸不大笑，微微歪头点一下，浅浅一笑
const COOL_HAPPY = {
  tail: 'idle', blush: 0.45, expr: {},
  pose: (t) => ({
    head: [Math.max(0, osc(t, 0.5)) * 0.08 * Math.exp(-t * 0.5), 0.05, 0.09],
    face: { Fcl_MTH_Fun: 0.62 }
  })
};

// 大蓬裙的「难过」：双手叠在腰前。原来的位置在裙子里，会被裙面推散
const COOL_SAD = {
  ...CHAT_EMOTIONS.sad,
  pose: (t) => ({
    ...CHAT_EMOTIONS.sad.pose(t),
    left: { frame: 'chest', p: [0.13, -0.26, 0.40], fingers: [-1, -0.30, 0.15], back: [0.1, 0.35, 1], curl: 0.6 },
    right: { frame: 'chest', p: [-0.13, -0.25, 0.46], fingers: [1, -0.30, 0.10], back: [-0.1, 0.35, 1], curl: 0.6 }
  })
};
const COOL = { happy: COOL_HAPPY, sad: COOL_SAD };

const FADE_IN = 0.45;
const FADE_OUT = 0.6;

/** 聊天情绪调度：同一时刻只有一种；换情绪时先淡出旧的再进新的，避免手势瞬移 */
export function createChatEmotion() {
  let key = null;
  let queued = null; // { key, sec }
  let elapsed = 0.0;
  let endAt = 0.0;
  let weight = 0.0;

  function start(name, sec) {
    key = name;
    elapsed = 0.0;
    endAt = sec;
  }

  return {
    reset() { key = null; queued = null; weight = 0.0; },
    /** 开始或续时；同一情绪重复触发只延长，不重新起手。返回是否为有效情绪 */
    play(name, sec) {
      if (!Object.hasOwn(CHAT_EMOTIONS, name)) return false;
      const hold = clamp(Number(sec) || 5.0, 2.0, 12.0);
      if (key === name && !queued) {
        endAt = Math.max(endAt, elapsed + hold);
      } else if (key) {
        queued = { key: name, sec: hold };
      } else {
        start(name, hold);
      }
      return true;
    },
    getKey: () => key,
    update(dtSec, { blocked, cool = false }) {
      if (!key) return null;
      elapsed += dtSec;
      const ending = blocked || queued || elapsed >= endAt - FADE_OUT;
      const step = dtSec / (ending ? (blocked || queued ? 0.25 : FADE_OUT) : FADE_IN);
      weight = clamp(weight + (ending ? -step : step), 0.0, 1.0);
      if (ending && weight <= 0.0) {
        const next = blocked ? null : queued;
        key = null;
        queued = null;
        if (!next) return null;
        start(next.key, next.sec);
      }
      const spec = (cool && COOL[key]) || CHAT_EMOTIONS[key];
      return {
        key,
        weight: weight * weight * (3.0 - 2.0 * weight),
        pose: spec.pose(elapsed),
        mouth: 0.0,
        expr: spec.expr,
        blush: spec.blush,
        tailMood: spec.tail
      };
    }
  };
}
