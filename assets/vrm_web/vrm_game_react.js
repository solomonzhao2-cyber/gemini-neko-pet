import { clamp } from './vrm_renderer.js';

// 电竞桌打游戏的输赢反应：坐下后每 30 秒随机来一个，其余时间安静打游戏，不飘漫符。
// WHY-NOT: 不给每种情绪各排一个周期，叠起来就成了一直在做动作（用户明确要求共用一个 30 秒）。
// 红温捶桌（rage）的动作在 vrm_pose.js 的 gameLoseFrame；这里是欢呼（cheer）和委屈（sad）。
// 手位坐标约定同 vrm_idle_acts.js。

export const MOOD_EVERY_SEC = 30.0;
const FIRST_AT_SEC = 15.0;
const KIND_SEC = { rage: 4.8, cheer: 5.4, sad: 5.8 };

const smooth = (x) => { const k = clamp(x, 0.0, 1.0); return k * k * (3.0 - 2.0 * k); };
const osc = (t, hz, ph = 0) => Math.sin(t * hz * Math.PI * 2 + ph);

/** 排情绪：update 传入是否正坐在电竞桌前，返回 { kind, t }（t 为已过秒数），没有情绪时返回 null */
export function createGameRounds() {
  let since = null;
  let slot = -1;
  let kind = null;
  return {
    update(simTime, playing) {
      if (!playing) { since = null; return null; }
      if (since === null) { since = simTime; slot = -1; }
      const at = simTime - since - FIRST_AT_SEC;
      if (at < 0.0) return null;
      const n = Math.floor(at / MOOD_EVERY_SEC);
      if (n !== slot) {
        slot = n;
        const pool = Object.keys(KIND_SEC).filter((k) => k !== kind); // 不连着来同一种
        kind = pool[Math.floor(Math.random() * pool.length)];
      }
      const t = at - n * MOOD_EVERY_SEC;
      return t < KIND_SEC[kind] ? { kind, t } : null;
    }
  };
}

const REACTS = {
  // 双手举高一蹦一蹦地欢呼，再收回来捧着脸美滋滋地晃
  cheer: {
    sec: KIND_SEC.cheer,
    pose: (t) => {
      const hug = smooth((t - 3.0) / 0.5);
      const hop = Math.abs(osc(t, 1.25)) * (1.0 - hug);
      const pump = hop * 0.12;
      const arm = (sx) => [
        [{ frame: 'chest', p: [sx * 0.62, 1.06 + pump, 0.16], fingers: [sx * 0.25, 1, 0.05], back: [0, 0, -1], pole: [sx, -0.3, 0], curl: 0.3 }, 1.0],
        [{ frame: 'face', p: [sx * 0.25, -0.47, 0.20], fingers: [sx * 0.12, 1, 0], back: [sx * 0.75, -0.35, 0.45], pole: [sx, -0.7, 0], curl: 0.2 }, hug]
      ];
      return {
        lift: hop * 0.045,
        kick: osc(t, 1.25) * 0.22 * (1.0 - hug * 0.6),
        spine: [-0.10 * (1.0 - hug), 0, osc(t, 0.62) * 0.07], chest: [-0.05 * (1.0 - hug), 0, 0],
        head: [-0.10 * (1.0 - hug), 0, osc(t, 0.62) * 0.14],
        left: arm(1), right: arm(-1),
        tail: { side: osc(t, 1.8), lift: 1.0 },
        face: { Fcl_EYE_Joy: 0.9, Fcl_MTH_Fun: 0.8, Fcl_MTH_SkinFung: 0.6, Fcl_BRW_Joy: 0.6 }
      };
    },
    mouth: (t) => 0.40 * (1.0 - smooth((t - 3.0) / 0.5))
  },
  // 往后一靠侧过身（免得脸被显示器挡住），手背来回抹眼睛
  sad: {
    sec: KIND_SEC.sad,
    pose: (t) => {
      const wipe = smooth((t - 1.0) / 0.5) * (1.0 - smooth((t - 4.4) / 0.6));
      const sob = Math.exp(-((t * 1.1) % 1.0) * 5.0) * wipe;
      return {
        lift: 0.0, kick: 0.0,
        spine: [-0.14 + sob * 0.04, -0.34, 0], chest: [0.02 + sob * 0.04, -0.16, 0],
        head: [0.13 - sob * 0.06, -0.10 + osc(t, 0.5) * 0.06, 0.10 * wipe],
        left: [[{ frame: 'chest', p: [0.10, -0.30, 0.42], fingers: [-0.7, -0.5, 0.5], back: [0.2, 0.6, 0.8], curl: 0.7 }, 1.0]],
        right: [
          [{ frame: 'chest', p: [-0.10, -0.32, 0.42], fingers: [0.7, -0.5, 0.5], back: [-0.2, 0.6, 0.8], curl: 0.7 }, 1.0],
          [{ frame: 'face', p: [-0.25 + osc(t, 1.3) * 0.04, -0.13, 0.21], fingers: [0.75, 0.65, 0.05], back: [-0.35, 0.3, 0.9], pole: [-1, -0.6, 0], curl: 0.8 }, wipe]
        ],
        tail: { side: osc(t, 0.25) * 0.3, lift: -0.4 },
        face: { Fcl_BRW_Sorrow: 1.0, Fcl_MTH_Sorrow: 0.7, Fcl_EYE_Joy: 0.45 * wipe }
      };
    },
    mouth: () => 0.0
  }
};

/** 当前帧的欢呼 / 委屈动作；没有或已播完返回 null */
export function gameReactFrame(round) {
  const act = round && REACTS[round.kind];
  if (!act || round.t >= act.sec) return null;
  const weight = smooth(round.t / 0.35) * smooth((act.sec - round.t) / 0.6);
  return { key: round.kind, weight, pose: act.pose(round.t), mouth: act.mouth(round.t) };
}
