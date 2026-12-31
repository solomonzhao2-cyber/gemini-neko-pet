import { BED_ANCHOR, BED_FOOTPRINT, BEDROOM_HUB, BEDROOM_RUG_SPOT, BEDROOM_WINDOW_APPROACH } from './vrm_bedroom.js';

export function clamp(v, lo, hi) {
  return Math.max(lo, Math.min(hi, v));
}

export function lerp(a, b, t) {
  return a + (b - a) * t;
}

export function lerpAngle(current, target, t) {
  let diff = target - current;
  while (diff > Math.PI) diff -= Math.PI * 2;
  while (diff < -Math.PI) diff += Math.PI * 2;
  return current + diff * t;
}

/**
 * 19㎡ 客厅与卧室共用墙体和门窗，家具布局完全不同：
 * - 客厅：转角沙发摆在房间中央正对镜头，围着茶几和大地毯；左墙猫耳壁炉，右后方整面书墙配大书桌
 * - 卧室：床靠左墙，电竞桌在右侧（锚点见 BEDROOM_ANCHORS）
 */
export const ROOM_HUB = { x: 1.00, z: 0.20 };
export const DESK_TOP_Y = 0.68;

// 椅子到桌心固定 0.54m，打字姿势靠它对准键盘
const deskCenterOf = (seat, yaw) => ({ x: seat.x + Math.sin(yaw) * 0.54, z: seat.z + Math.cos(yaw) * 0.54 });

// 客厅大书桌：背靠书墙，微微转向沙发
export const DESK_YAW = -0.35;
export const DESK_SEAT = { x: 2.55, z: -0.80 };
export const DESK_CENTER = deskCenterOf(DESK_SEAT, DESK_YAW);
// 桌面只向远端加深，近人侧边缘不变
export const DESK_HALF = { w: 0.85, d: 0.33, shiftZ: 0.06 };

// 转角沙发：正对镜头，背后是窗；贵妃榻在猫娘右手边向前伸
export const SOFA_YAW = 0.0;
export const SOFA_SEAT = { x: -0.45, z: -0.30 };
export const TABLE_CENTER = { x: -0.18, z: 0.96 };

export const ROOM_ANCHORS = {
  desk: {
    approach: { x: 1.25, z: -1.20 },
    stand: { x: 2.12, z: -1.08 }, // 从椅子侧面起身，别往后退进靠背
    seat: DESK_SEAT,
    yaw: DESK_YAW,
    isSeated: true,
    lookTarget: [DESK_CENTER.x, DESK_TOP_Y + 0.18, DESK_CENTER.z]
  },
  sofa: {
    // 起身后从沙发与茶几之间向右走出去
    approach: { x: 0.80, z: 0.40 },
    stand: { x: -0.45, z: 0.42 },
    seat: SOFA_SEAT,
    yaw: SOFA_YAW,
    isSeated: true,
    lookTarget: [0.25, 1.02, 3.40]
  },
  window: {
    approach: { x: 0.96, z: -0.90 },
    stand: { x: 0.88, z: -1.28 },
    seat: { x: 0.88, z: -1.28 },
    yaw: 3.30,
    isSeated: false,
    lookTarget: [0.4, 1.48, -3.80]
  },
  rug: {
    approach: { x: 1.08, z: 0.80 },
    stand: { x: 1.08, z: 0.80 },
    seat: { x: 1.08, z: 0.80 },
    yaw: 0.10,
    isSeated: false,
    lookTarget: [1.0, 1.24, 4.00]
  }
};

// 卧室：床靠左墙，电竞桌朝右前方，窗边绕行点和地毯站位让开床尾
export const BEDROOM_DESK_YAW = 0.72;
export const BEDROOM_DESK_SEAT = { x: 1.24, z: -0.92 };
export const BEDROOM_DESK_CENTER = deskCenterOf(BEDROOM_DESK_SEAT, BEDROOM_DESK_YAW);
export const BEDROOM_ANCHORS = {
  desk: {
    approach: { x: 0.46, z: -0.44 },
    stand: { x: 0.79, z: -0.69 }, // 从椅子侧面起身，别往后退进靠背
    seat: BEDROOM_DESK_SEAT,
    yaw: BEDROOM_DESK_YAW,
    isSeated: true,
    lookTarget: [BEDROOM_DESK_CENTER.x, DESK_TOP_Y + 0.18, BEDROOM_DESK_CENTER.z]
  },
  sofa: BED_ANCHOR,
  window: {
    approach: BEDROOM_WINDOW_APPROACH,
    stand: { x: -0.02, z: -1.28 },
    seat: { x: -0.02, z: -1.28 },
    yaw: 2.98,
    isSeated: false,
    lookTarget: [0.0, 1.48, -3.80]
  },
  rug: {
    approach: BEDROOM_RUG_SPOT,
    stand: BEDROOM_RUG_SPOT,
    seat: BEDROOM_RUG_SPOT,
    yaw: 0.16,
    isSeated: false,
    lookTarget: [0.28, 1.24, 3.00]
  }
};

// 权威家具 OBB 定义（局部坐标系，供导航防穿模自检与外置 GLB 越界拒绝共用，绝不读取不稳定几何包围盒）
export const ROOM_FURNITURE_OBBS = [
  { id: 'sofa', x: SOFA_SEAT.x, z: SOFA_SEAT.z, yaw: SOFA_YAW, halfW: 1.06, halfD: 0.39 },
  { id: 'chaise', x: SOFA_SEAT.x - 0.71, z: SOFA_SEAT.z + 0.62, yaw: SOFA_YAW, halfW: 0.35, halfD: 0.40 },
  { id: 'coffee_table', x: TABLE_CENTER.x, z: TABLE_CENTER.z, yaw: SOFA_YAW, halfW: 0.50, halfD: 0.28 },
  {
    id: 'desk',
    x: DESK_CENTER.x + Math.sin(DESK_YAW) * DESK_HALF.shiftZ,
    z: DESK_CENTER.z + Math.cos(DESK_YAW) * DESK_HALF.shiftZ,
    yaw: DESK_YAW, halfW: DESK_HALF.w, halfD: DESK_HALF.d
  },
  { id: 'stool', x: DESK_SEAT.x - Math.sin(DESK_YAW) * 0.05, z: DESK_SEAT.z - Math.cos(DESK_YAW) * 0.05, yaw: DESK_YAW, halfW: 0.23, halfD: 0.26 }
];

// 卧室占地只供走路规划用：床（含床尾板）、电竞桌（含机箱）、电竞椅
export const BEDROOM_FURNITURE_OBBS = [
  { id: 'bed', ...BED_FOOTPRINT, yaw: 0 },
  {
    id: 'gaming_desk',
    x: BEDROOM_DESK_CENTER.x + Math.cos(BEDROOM_DESK_YAW) * 0.30,
    z: BEDROOM_DESK_CENTER.z - Math.sin(BEDROOM_DESK_YAW) * 0.30,
    yaw: BEDROOM_DESK_YAW, halfW: 0.85, halfD: 0.28
  },
  {
    id: 'gaming_stool',
    x: BEDROOM_DESK_SEAT.x - Math.sin(BEDROOM_DESK_YAW) * 0.06,
    z: BEDROOM_DESK_SEAT.z - Math.cos(BEDROOM_DESK_YAW) * 0.06,
    yaw: BEDROOM_DESK_YAW, halfW: 0.23, halfD: 0.27
  }
];

/**
 * 局部坐标系 OBB + 角色半径膨胀线段相交检测（用于防穿模自动化门禁）
 */
export function segmentIntersectsInflatedOBB(p0, p1, obb, radius = 0.22) {
  const cos = Math.cos(obb.yaw);
  const sin = Math.sin(obb.yaw);
  const toLocal = (p) => {
    const dx = p.x - obb.x;
    const dz = p.z - obb.z;
    // 局部 X 为 right=(cos, -sin)，局部 Z 为 fwd=(sin, cos)
    return {
      x: dx * cos - dz * sin,
      z: dx * sin + dz * cos
    };
  };
  const a = toLocal(p0);
  const b = toLocal(p1);
  const minX = -(obb.halfW + radius);
  const maxX = obb.halfW + radius;
  const minZ = -(obb.halfD + radius);
  const maxZ = obb.halfD + radius;

  let tMin = 0.0;
  let tMax = 1.0;
  const dx = b.x - a.x;
  const dz = b.z - a.z;

  const clipAxis = (origin, dir, lo, hi) => {
    if (Math.abs(dir) < 1e-8) {
      return origin >= lo && origin <= hi;
    }
    let t1 = (lo - origin) / dir;
    let t2 = (hi - origin) / dir;
    if (t1 > t2) [t1, t2] = [t2, t1];
    tMin = Math.max(tMin, t1);
    tMax = Math.min(tMax, t2);
    return tMin <= tMax;
  };

  if (!clipAxis(a.x, dx, minX, maxX)) return false;
  if (!clipAxis(a.z, dz, minZ, maxZ)) return false;
  return tMax >= 0.0 && tMin <= 1.0;
}

function walkSegmentClear(a, b, anchors, radius = 0.20) {
  const obbs = anchors === BEDROOM_ANCHORS ? BEDROOM_FURNITURE_OBBS : ROOM_FURNITURE_OBBS;
  return !obbs.some((o) => segmentIntersectsInflatedOBB(a, b, o, radius));
}

/** 从任意位置走到过道中点要经过的点；四周都被挡住（正从座位上起身）时退到最近的锚点站位 */
function detourToHub(start, hub, anchors) {
  if (walkSegmentClear(start, hub, anchors)) return [];
  const dist = (a, b) => Math.hypot(a.x - b.x, a.z - b.z);
  let best = null;
  let nearest = null;
  for (const { stand, approach } of Object.values(anchors)) {
    const d = dist(start, stand);
    if (!nearest || d < nearest.d) nearest = { d, pts: [stand, approach] };
    for (const pts of [[approach], [stand, approach]]) {
      if (!walkSegmentClear(start, pts[0], anchors)) continue;
      const len = dist(start, pts[0]) + (pts[1] ? dist(pts[0], pts[1]) : 0) + dist(approach, hub);
      if (!best || len < best.len) best = { len, pts };
    }
  }
  return (best || nearest).pts;
}

/**
 * 仅规划站立点到站立点的步行折线（离座 seat→stand 与入座 stand→seat 由专门的过渡相位接管，杜绝直穿茶几/软凳）
 */
export function buildWalkWaypoints(fromKey, toKey, startPosOverride = null, anchors = ROOM_ANCHORS) {
  const from = anchors[fromKey] || anchors.sofa;
  const to = anchors[toKey] || anchors.sofa;
  const startPt = startPosOverride ? { x: startPosOverride.x, z: startPosOverride.z } : { x: from.stand.x, z: from.stand.z };
  if (fromKey === toKey && !startPosOverride) {
    return [{ x: to.stand.x, z: to.stand.z }];
  }
  const pts = [startPt];
  const pushIfFar = (p) => {
    const last = pts[pts.length - 1];
    if (Math.hypot(p.x - last.x, p.z - last.z) > 0.08) {
      pts.push({ x: p.x, z: p.z });
    }
  };
  const hub = anchors === BEDROOM_ANCHORS ? BEDROOM_HUB : ROOM_HUB;
  if (startPosOverride) {
    // WHY-NOT: 半路改道或睡醒起身时不能直奔过道中点，那条直线会斜穿床角；先看能否直达，不能就借最近的锚点绕出去
    if (walkSegmentClear(startPt, to.stand, anchors)) {
      pushIfFar(to.stand);
      return pts;
    }
    for (const p of detourToHub(startPt, hub, anchors)) pushIfFar(p);
  } else {
    pushIfFar(from.approach);
  }
  pushIfFar(hub);
  pushIfFar(to.approach);
  pushIfFar(to.stand);
  return pts;
}

export function validateAllRoomWalkPaths(avatarRadius = 0.22) {
  const suites = [
    ['living_room', ROOM_ANCHORS, ROOM_FURNITURE_OBBS],
    ['bedroom', BEDROOM_ANCHORS, BEDROOM_FURNITURE_OBBS]
  ];
  const violations = [];
  for (const [sceneName, anchors, obbs] of suites) {
    const keys = Object.keys(anchors);
    for (const fromKey of keys) {
      for (const toKey of keys) {
        if (fromKey === toKey) continue;
        const pts = buildWalkWaypoints(fromKey, toKey, null, anchors);
        for (let i = 0; i < pts.length - 1; i++) {
          for (const obb of obbs) {
            if (segmentIntersectsInflatedOBB(pts[i], pts[i + 1], obb, avatarRadius)) {
              violations.push({ sceneName, fromKey, toKey, segIndex: i, p0: pts[i], p1: pts[i + 1], obbId: obb.id });
            }
          }
        }
      }
    }
  }
  return violations;
}

export function samplePolyline(pts, tNorm) {
  if (!pts || pts.length === 0) return { x: 0, z: 0, dirX: 0, dirZ: 1 };
  if (pts.length === 1) return { x: pts[0].x, z: pts[0].z, dirX: 0, dirZ: 1 };

  let totalLen = 0.0;
  const segLens = [];
  for (let i = 1; i < pts.length; i++) {
    const l = Math.hypot(pts[i].x - pts[i - 1].x, pts[i].z - pts[i - 1].z);
    segLens.push(l);
    totalLen += l;
  }
  if (totalLen < 1e-4) {
    const last = pts[pts.length - 1];
    return { x: last.x, z: last.z, dirX: 0, dirZ: 1 };
  }

  const targetDist = clamp(tNorm, 0.0, 1.0) * totalLen;
  let acc = 0.0;
  for (let i = 0; i < segLens.length; i++) {
    const segLen = segLens[i];
    if (acc + segLen >= targetDist || i === segLens.length - 1) {
      const localT = segLen > 1e-4 ? clamp((targetDist - acc) / segLen, 0.0, 1.0) : 1.0;
      const p0 = pts[i];
      const p1 = pts[i + 1];
      const dx = p1.x - p0.x;
      const dz = p1.z - p0.z;
      const inv = segLen > 1e-4 ? (1.0 / segLen) : 1.0;
      return {
        x: lerp(p0.x, p1.x, localT),
        z: lerp(p0.z, p1.z, localT),
        dirX: dx * inv,
        dirZ: dz * inv
      };
    }
    acc += segLen;
  }
  const end = pts[pts.length - 1];
  return { x: end.x, z: end.z, dirX: 0, dirZ: 1 };
}
