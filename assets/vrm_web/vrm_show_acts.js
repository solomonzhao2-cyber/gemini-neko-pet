import { clamp } from './vrm_renderer.js';

// 亲密解锁动作（转圈 / 轻舞 / 光环）的手写编排，全身位移与跳跃由 vrm_viewer.js 的舞台叠加负责。
// 坐标约定同 vrm_idle_acts.js；p 为 0~1 进度，t 为秒。

const smooth = (x) => { const k = clamp(x, 0.0, 1.0); return k * k * (3.0 - 2.0 * k); };
const bump = (p, a, b) => (p <= a || p >= b ? 0.0 : Math.sin(((p - a) / (b - a)) * Math.PI));

const mirror = (g) => {
  const flip = (v) => v && [-v[0], v[1], v[2]];
  return { ...g, p: flip(g.p), fingers: flip(g.fingers), back: flip(g.back), pole: flip(g.pole) };
};
const pair = (right) => ({ right, left: mirror(right) });

/** 按进度依次切换手位：keys = [[开始进度, 过渡时长, 目标], ...]，返回要依次混合的 [目标, 权重] */
function sequence(p, keys) {
  let i = 0;
  while (i + 1 < keys.length && p >= keys[i + 1][0]) i++;
  const k = i === 0 ? 1.0 : smooth((p - keys[i][0]) / keys[i][1]);
  return k < 1.0 ? [[keys[i - 1][2], 1.0], [keys[i][2], k]] : [[keys[i][2], 1.0]];
}

const GATHER = pair({ frame: 'chest', p: [-0.13, 0.12, 0.42], fingers: [0.35, 1, 0.1], back: [-0.6, 0, 1], curl: 1.5 });
const OPEN = pair({ frame: 'chest', p: [-0.80, -0.06, 0.20], fingers: [-1, -0.1, 0.25], back: [0, 1, 0.1], pole: [-0.1, -0.7, -0.8], curl: 0.3 });
const CHEER = pair({ frame: 'chest', p: [-0.66, 1.22, 0.10], fingers: [-0.25, 1, 0], back: [0, 0, -1], pole: [-1, -0.2, -0.1], curl: 0.15 });
const SKIRT = pair({ frame: 'chest', p: [-0.56, -0.56, 0.18], fingers: [-0.8, -0.6, 0.2], back: [-0.4, 0.8, 0.2], pole: [-0.6, 0, -0.8], curl: 0.5 });
const LOW = pair({ frame: 'chest', p: [-0.10, -0.42, 0.42], fingers: [0.8, -0.4, 0.2], back: [0, -0.2, 1], pole: [-1, 0, -0.1], curl: 0.4 });
const ARC = pair({ frame: 'chest', p: [-0.52, 1.30, 0.06], fingers: [0.55, 1, 0], back: [-1, 0.5, 0], pole: [-1, 0.1, 0], curl: 0.35 });
const OFFER = pair({ frame: 'chest', p: [-0.86, 0.34, 0.34], fingers: [-0.8, 0.35, 0.5], back: [0, -1, 0.3], pole: [-0.3, -1, -0.3], curl: 0.3 });
// 双手托脸
const FLOWER = pair({ frame: 'face', p: [-0.25, -0.47, 0.20], fingers: [-0.12, 1, 0.0], back: [-0.75, -0.35, 0.45], pole: [-1, -0.7, 0], curl: 0.2 });

const hands = (p, keys) => ({
  left: sequence(p, keys.map(([a, d, l]) => [a, d, l])),
  right: sequence(p, keys.map(([a, d, l, r]) => [a, d, r]))
});
const both = (a, d, g) => [a, d, g.left, g.right];

export const SHOW_ACTS = {
  // 收手蓄力 → 张开手臂转一圈 → 举手小跳
  spin_cheer: (p) => {
    const charge = bump(p, 0.0, 0.24);
    const up = smooth((p - 0.64) / 0.12);
    return {
      spine: [0.10 * charge - 0.07 * up, 0, 0], chest: [-0.05 * up, 0, 0],
      head: [0.10 * charge - 0.10 * up, 0, 0.10 * up],
      ...hands(p, [both(0, 0.1, GATHER), both(0.16, 0.16, OPEN), both(0.62, 0.14, CHEER)]),
      tail: { side: Math.sin(p * Math.PI * 6.0) * 0.9, lift: 0.9 },
      face: { Fcl_EYE_Joy: 0.75 * up, Fcl_MTH_Fun: 0.7, Fcl_BRW_Joy: 0.45 }
    };
  },
  // 左右换手摆两拍，最后双手托脸
  star_dance: (p) => {
    const end = smooth((p - 0.62) / 0.12);
    const sway = Math.sin(p * Math.PI * 6.4) * (1.0 - end);
    return {
      hips: [0, 0, -0.07 * sway], spine: [0.02, 0, 0.09 * sway], chest: [0, 0.10 * sway, 0.05 * sway],
      head: [0, 0, 0.12 * sway + 0.16 * end],
      ...hands(p, [
        [0, 0.1, SKIRT.left, CHEER.right],
        [0.30, 0.14, CHEER.left, SKIRT.right],
        both(0.60, 0.14, FLOWER)
      ]),
      tail: { side: sway * 0.9 + end * Math.sin(p * 40.0) * 0.6, lift: 0.7 },
      face: { Fcl_EYE_Joy: 0.8 * end, Fcl_MTH_Fun: 0.7, Fcl_MTH_SkinFung: 0.5 * end, Fcl_BRW_Joy: 0.4 }
    };
  },
  // 双手自下而上画弧举过头顶，再向两侧缓缓打开
  aurora_halo: (p) => {
    const rise = smooth((p - 0.12) / 0.24) * (1.0 - smooth((p - 0.84) / 0.16));
    return {
      spine: [-0.06 * rise, 0, 0], chest: [-0.07 * rise, 0, 0],
      head: [-0.12 * rise, 0, 0.06 * Math.sin(p * Math.PI * 2.0)],
      ...hands(p, [both(0, 0.1, LOW), both(0.14, 0.24, ARC), both(0.54, 0.26, OFFER)]),
      tail: { side: Math.sin(p * Math.PI * 2.0) * 0.6, lift: 0.8 },
      face: { Fcl_EYE_Joy: 0.7 * rise, Fcl_MTH_Fun: 0.5, Fcl_BRW_Joy: 0.25 }
    };
  }
};

/** 当前帧的编排；span 为动作总秒数，首尾各留一小段淡入淡出 */
export function showActFrame(stage, span) {
  const act = stage && stage.active ? SHOW_ACTS[stage.mode] : null;
  if (!act) return null;
  const t = stage.p * span;
  const weight = smooth(t / 0.30) * smooth((span - t) / 0.42);
  return { key: stage.mode, weight, pose: act(stage.p), mouth: 0.0 };
}
