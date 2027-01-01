#!/usr/bin/env node
// 3D VRM 前端纯逻辑与状态机零依赖单元测试（Node 22 原生 node:test + module hooks）
// 覆盖：vrm_room_nav / vrm_chat_emotion / vrm_drop / vrm_game_react / vrm_idle_acts / vrm_vrma
// 无需安装任何 npm 依赖，不改动 assets/vrm_web/*.js 生产代码，本机与云端无 .vrm 的 CI 均可直接执行。

import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import module from 'node:module';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT_DIR = path.resolve(__dirname, '..');
const VRM_WEB_DIR = path.join(ROOT_DIR, 'assets', 'vrm_web');
const VENDOR_DIR = path.join(VRM_WEB_DIR, 'vendor');

// 将浏览器 importmap 中的裸说明符映射到仓库内置离线 vendor，兼容 Node 22.15+ (registerHooks) 与旧版 22.x (register)
const VENDOR_MAP = {
  three: pathToFileURL(path.join(VENDOR_DIR, 'three.module.min.js')).href,
  '@pixiv/three-vrm': pathToFileURL(path.join(VENDOR_DIR, 'three-vrm.module.min.js')).href,
  '@pixiv/three-vrm-animation': pathToFileURL(path.join(VENDOR_DIR, 'three-vrm-animation.module.min.js')).href
};
const VENDOR_ADDONS_BASE = pathToFileURL(VENDOR_DIR + path.sep).href;

if (typeof module.registerHooks === 'function') {
  module.registerHooks({
    resolve(specifier, context, nextResolve) {
      if (Object.hasOwn(VENDOR_MAP, specifier)) {
        return { url: VENDOR_MAP[specifier], shortCircuit: true };
      }
      if (specifier.startsWith('three/addons/')) {
        return { url: new URL(specifier.slice('three/addons/'.length), VENDOR_ADDONS_BASE).href, shortCircuit: true };
      }
      return nextResolve(specifier, context);
    }
  });
} else {
  const loaderSource = `
    let map = {};
    let addonsBase = '';
    export function initialize(data) { map = data.map; addonsBase = data.addonsBase; }
    export async function resolve(specifier, context, nextResolve) {
      if (Object.hasOwn(map, specifier)) return { url: map[specifier], shortCircuit: true };
      if (specifier.startsWith('three/addons/')) {
        return { url: new URL(specifier.slice('three/addons/'.length), addonsBase).href, shortCircuit: true };
      }
      return nextResolve(specifier, context);
    }
  `;
  module.register('data:text/javascript,' + encodeURIComponent(loaderSource), {
    data: { map: VENDOR_MAP, addonsBase: VENDOR_ADDONS_BASE }
  });
}

// 注册钩子后动态导入，避免静态 import 提升绕过模块映射
const THREE = await import('three');
const navMod = await import(pathToFileURL(path.join(VRM_WEB_DIR, 'vrm_room_nav.js')).href);
const chatMod = await import(pathToFileURL(path.join(VRM_WEB_DIR, 'vrm_chat_emotion.js')).href);
const dropMod = await import(pathToFileURL(path.join(VRM_WEB_DIR, 'vrm_drop.js')).href);
const gameMod = await import(pathToFileURL(path.join(VRM_WEB_DIR, 'vrm_game_react.js')).href);
const idleMod = await import(pathToFileURL(path.join(VRM_WEB_DIR, 'vrm_idle_acts.js')).href);
const vrmaMod = await import(pathToFileURL(path.join(VRM_WEB_DIR, 'vrm_vrma.js')).href);

// =============================================================================
// 1. vrm_room_nav.js — 客厅与卧室寻路防穿模、改道绕障与折线边界
// =============================================================================
test('vrm_room_nav: 客厅与卧室全部锚点寻路零家具碰撞，且穿家具负向用例必命中', () => {
  const violations = navMod.validateAllRoomWalkPaths(0.22);
  assert.deepEqual(violations, [], `发现寻路家具碰撞: ${JSON.stringify(violations)}`);

  // 负向防假绿：故意穿过客厅茶几与卧室床心，必须报碰撞
  const tableObb = navMod.ROOM_FURNITURE_OBBS.find((o) => o.id === 'coffee_table');
  assert.ok(tableObb, '应存在客厅茶几 OBB');
  assert.equal(
    navMod.segmentIntersectsInflatedOBB({ x: tableObb.x - 1.0, z: tableObb.z }, { x: tableObb.x + 1.0, z: tableObb.z }, tableObb, 0.22),
    true,
    '横穿茶几中心的线段必须命中膨胀 OBB'
  );
  assert.equal(
    navMod.segmentIntersectsInflatedOBB({ x: tableObb.x + 2.0, z: tableObb.z + 2.0 }, { x: tableObb.x + 2.5, z: tableObb.z + 2.5 }, tableObb, 0.22),
    false,
    '远离茶几的过道线段不应误判碰撞'
  );

  const bedObb = navMod.BEDROOM_FURNITURE_OBBS.find((o) => o.id === 'bed');
  assert.ok(bedObb, '应存在卧室床 OBB');
  assert.equal(
    navMod.segmentIntersectsInflatedOBB({ x: bedObb.x, z: bedObb.z - 1.2 }, { x: bedObb.x, z: bedObb.z + 1.2 }, bedObb, 0.22),
    true,
    '纵穿床心的线段必须命中卧室床 OBB'
  );
});

test('vrm_room_nav: 半路改道绕障、未知锚点降级、折线边界与最短角插值', () => {
  // 同锚点无 override 返回单点
  const samePts = navMod.buildWalkWaypoints('sofa', 'sofa', null, navMod.ROOM_ANCHORS);
  assert.equal(samePts.length, 1);
  assert.deepEqual(samePts[0], navMod.ROOM_ANCHORS.sofa.stand);

  // 未知锚点安全降级到 sofa 不抛错
  const fallbackPts = navMod.buildWalkWaypoints('unknown_from', 'unknown_to', null, navMod.ROOM_ANCHORS);
  assert.ok(fallbackPts.length >= 1);

  // 卧室从床边站位外侧半路改道去书桌：必须绕开床与家具 OBB 到达目标 stand
  const bedStart = navMod.BEDROOM_ANCHORS.sofa.stand;
  const detourPts = navMod.buildWalkWaypoints('sofa', 'desk', bedStart, navMod.BEDROOM_ANCHORS);
  assert.ok(detourPts.length >= 2);
  assert.deepEqual(detourPts[0], { x: bedStart.x, z: bedStart.z });
  assert.deepEqual(detourPts[detourPts.length - 1], navMod.BEDROOM_ANCHORS.desk.stand);
  for (let i = 0; i < detourPts.length - 1; i++) {
    for (const obb of navMod.BEDROOM_FURNITURE_OBBS) {
      assert.equal(
        navMod.segmentIntersectsInflatedOBB(detourPts[i], detourPts[i + 1], obb, 0.20),
        false,
        `半路绕行第 ${i} 段不应穿模 ${obb.id}`
      );
    }
  }

  // samplePolyline 边界：空数组、单点、零长度两重点、越界 tNorm
  assert.deepEqual(navMod.samplePolyline([], 0.5), { x: 0, z: 0, dirX: 0, dirZ: 1 });
  assert.deepEqual(navMod.samplePolyline([{ x: 1.5, z: -0.5 }], 0.5), { x: 1.5, z: -0.5, dirX: 0, dirZ: 1 });
  const zeroLen = navMod.samplePolyline([{ x: 2, z: 3 }, { x: 2, z: 3 }], 0.5);
  assert.equal(zeroLen.x, 2);
  assert.equal(zeroLen.z, 3);
  assert.ok(Number.isFinite(zeroLen.dirX) && Number.isFinite(zeroLen.dirZ));

  const line = [{ x: 0, z: 0 }, { x: 3, z: 4 }];
  const startSample = navMod.samplePolyline(line, -0.5);
  const endSample = navMod.samplePolyline(line, 1.8);
  assert.deepEqual({ x: startSample.x, z: startSample.z }, { x: 0, z: 0 });
  assert.deepEqual({ x: endSample.x, z: endSample.z }, { x: 3, z: 4 });
  assert.ok(Math.abs(Math.hypot(endSample.dirX, endSample.dirZ) - 1.0) < 1e-6);

  // lerpAngle 跨 ±π 走最短角路径（从 3.0 到 -3.0 差值约 +0.283 rad，中点约 3.14159）
  const mid = navMod.lerpAngle(3.0, -3.0, 0.5);
  assert.ok(Math.abs(Math.abs(mid) - Math.PI) < 0.05, `跨 ±π 插值应走最短弧，实际 mid=${mid}`);
});

// =============================================================================
// 2. vrm_chat_emotion.js — 与 Swift QuickChatEmotion 双向对拍及状态机过渡
// =============================================================================
test('vrm_chat_emotion: 与 Swift QuickChatEmotion.swift 枚举键完全双向一致', () => {
  const swiftSrc = fs.readFileSync(
    path.join(ROOT_DIR, 'app', 'Sources', 'NekoCore', 'QuickChatEmotion.swift'),
    'utf8'
  );
  const enumMatch = swiftSrc.match(/public\s+enum\s+QuickChatEmotion\b[\s\S]*?\{([\s\S]*?)\n\s*public\s+var\s+label/);
  assert.ok(enumMatch, '应能在 QuickChatEmotion.swift 中解析出 QuickChatEmotion 枚举体');
  const swiftCases = [...enumMatch[1].matchAll(/^\s*case\s+([A-Za-z_]\w*)/gm)].map((m) => m[1]).sort();
  const jsKeys = Object.keys(chatMod.CHAT_EMOTIONS).sort();
  assert.ok(swiftCases.length >= 9, 'QuickChatEmotion 枚举项不应异常缩水');
  assert.deepEqual(jsKeys, swiftCases, 'JS CHAT_EMOTIONS 必须与 Swift QuickChatEmotion.rawValue 严格一致');
});

test('vrm_chat_emotion: 原型键拦截、续时不重启、排队先淡出再切换、blocked 中断与 cool 分支', () => {
  const ctrl = chatMod.createChatEmotion();

  // 非法键与原型链污染键一律返回 false
  for (const bad of ['nonexistent', '__proto__', 'constructor', 'toString', '', null, undefined]) {
    assert.equal(ctrl.play(bad, 4.0), false, `非法键 ${String(bad)} 应返回 false`);
  }
  assert.equal(ctrl.getKey(), null);

  // 同情绪重复 play 只续时，不重启、不中断
  assert.equal(ctrl.play('happy', 3.0), true);
  let frame = ctrl.update(1.0, { blocked: false, cool: false });
  assert.equal(frame.key, 'happy');
  assert.equal(frame.blush, 0.75);
  assert.equal(frame.tailMood, 'celebrating');

  // cool 分支验证（冷淡系 happy 走 COOL_HAPPY）
  const coolFrame = ctrl.update(0.1, { blocked: false, cool: true });
  assert.equal(coolFrame.blush, 0.45);
  assert.equal(coolFrame.tailMood, 'idle');

  // 在 t=1.1s 续时 4s（endAt 拉到 5.1s），到 3.5s 时仍维持 happy
  assert.equal(ctrl.play('happy', 4.0), true);
  frame = ctrl.update(2.4, { blocked: false, cool: false });
  assert.ok(frame && frame.key === 'happy' && frame.weight > 0.5);

  // 切新情绪 shy：先快速淡出旧 happy，再切入 shy
  assert.equal(ctrl.play('shy', 4.0), true);
  const fading = ctrl.update(0.1, { blocked: false, cool: false });
  assert.equal(fading.key, 'happy', '切换瞬间应先淡出旧情绪防瞬移');
  assert.ok(fading.weight < 1.0);
  const switched = ctrl.update(0.3, { blocked: false, cool: false });
  assert.equal(switched.key, 'shy', '旧情绪淡出归零后应进入新情绪 shy');

  // blocked 立刻中断并清空排队
  assert.equal(ctrl.play('angry', 4.0), true);
  ctrl.update(0.1, { blocked: true, cool: false });
  const cleared = ctrl.update(0.5, { blocked: true, cool: false });
  assert.equal(cleared, null);
  assert.equal(ctrl.getKey(), null);
});

// =============================================================================
// 3. vrm_drop.js — 拎起 → 甩动 → 下落 → 轻/重摔落地与打断
// =============================================================================
test('vrm_drop: 拎起扑腾→冷静→下落惊叫→重摔与轻落差异→canLand 打断及 legLift', () => {
  const drop = dropMod.createDropReaction();

  // 拎起并稳定进入 held
  let res = drop.update(0.15, { held: true, falling: false, canLand: true, tilt: 0.0 });
  assert.equal(res.phase, 'held');
  assert.ok(res.weight > 0.5);

  // 推进超过 STRUGGLE_SEC (1.5s) 后猛甩（tilt 突变），应继续稳定产出有限姿态
  for (let i = 0; i < 20; i++) {
    res = drop.update(0.1, { held: true, falling: false, canLand: true, tilt: 0.0 });
  }
  const shaken = drop.update(0.05, { held: true, falling: false, canLand: true, tilt: 0.3 });
  assert.equal(shaken.phase, 'held');
  assert.ok(Number.isFinite(shaken.pose.head[0]));

  // 松手自由落体：切到 fall，张嘴惊叫
  const falling = drop.update(0.1, { held: false, falling: true, canLand: true, tilt: 0.0 });
  assert.equal(falling.phase, 'fall');
  assert.ok(falling.mouth > 0.3, '下落阶段应有张嘴惊叫幅度');

  // 重摔（impact=0.85 >= 0.7）：持续 3.0s，在 1.6s 时仍处于 land
  drop.land(0.85);
  let hardMid = null;
  for (let i = 0; i < 16; i++) {
    hardMid = drop.update(0.1, { held: false, falling: false, canLand: true, tilt: 0.0 });
  }
  assert.equal(hardMid.phase, 'land');
  // 继续推进超过 3.0s + 0.4s 淡出，最终归 null
  let hardEnd = hardMid;
  for (let i = 0; i < 25; i++) {
    hardEnd = drop.update(0.1, { held: false, falling: false, canLand: true, tilt: 0.0 });
  }
  assert.equal(hardEnd, null);

  // 轻落（impact=0.35 < 0.7）：仅持续 1.0s，1.1s 时 phase 归 null，再经淡出归 null
  drop.land(0.35);
  let softAfterOneSec = null;
  for (let i = 0; i < 11; i++) {
    softAfterOneSec = drop.update(0.1, { held: false, falling: false, canLand: true, tilt: 0.0 });
  }
  assert.equal(softAfterOneSec.phase, null);
  let softEnd = softAfterOneSec;
  for (let i = 0; i < 10; i++) {
    softEnd = drop.update(0.1, { held: false, falling: false, canLand: true, tilt: 0.0 });
  }
  assert.equal(softEnd, null);

  // canLand=false 立即终止进行中的 land（先推进 1 帧让 weight > 0，再打断并淡出归 null）
  drop.land(0.9);
  const landing = drop.update(0.1, { held: false, falling: false, canLand: true, tilt: 0.0 });
  assert.equal(landing.phase, 'land');
  const aborted = drop.update(0.1, { held: false, falling: false, canLand: false, tilt: 0.0 });
  assert.equal(drop.getPhase(), null);
  assert.ok(aborted === null || aborted.phase === null);

  // legLift 屈腿下沉量应为非正有限值
  const lift = dropMod.legLift(
    { lt: -1.2, rt: -1.2, lk: 2.2, rk: 2.2, lf: 0.5, rf: 0.5 },
    { thighLen: 0.38, shinLen: 0.38, footHeight: 0.08 }
  );
  assert.ok(Number.isFinite(lift) && lift <= 0);
});

// =============================================================================
// 4. vrm_game_react.js — 30 秒统一周期、防连播与帧输出边界
// =============================================================================
test('vrm_game_react: 离座重置、15s 前静默、30s 周期不连播及 gameReactFrame 边界', () => {
  const rounds = gameMod.createGameRounds();
  assert.equal(rounds.update(10.0, false), null);
  // 刚坐下前 15s 保持静默
  assert.equal(rounds.update(100.0, true), null);
  assert.equal(rounds.update(114.9, true), null);

  // 连续 12 个周期相邻情绪不得重复
  let prevKind = null;
  for (let slot = 0; slot < 12; slot++) {
    const t0 = 115.0 + slot * gameMod.MOOD_EVERY_SEC + 0.5;
    const hit = rounds.update(t0, true);
    assert.ok(hit && ['rage', 'cheer', 'sad'].includes(hit.kind), `第 ${slot} 轮应触发合法游戏情绪`);
    if (prevKind !== null) {
      assert.notEqual(hit.kind, prevKind, `第 ${slot} 轮不应与上一轮连播同一情绪 ${prevKind}`);
    }
    prevKind = hit.kind;
    // 超过全部情绪最大时长 (5.8s) 后归 null
    assert.equal(rounds.update(t0 + 6.5, true), null);
  }

  // 离座后重置，重新坐下前 15s 再次静默
  assert.equal(rounds.update(600.0, false), null);
  assert.equal(rounds.update(605.0, true), null);
  assert.equal(rounds.update(619.5, true), null);
  assert.ok(rounds.update(620.5, true) !== null);

  // gameReactFrame 边界
  assert.equal(gameMod.gameReactFrame(null), null);
  assert.equal(gameMod.gameReactFrame({ kind: 'rage', t: 1.0 }), null, 'rage 由 vrm_pose 驱动，这里返回 null');
  assert.equal(gameMod.gameReactFrame({ kind: 'cheer', t: 6.0 }), null, '超时应返回 null');
  const cheer = gameMod.gameReactFrame({ kind: 'cheer', t: 1.5 });
  assert.ok(cheer && cheer.key === 'cheer' && cheer.weight > 0.5 && cheer.weight <= 1.0);
  const sad = gameMod.gameReactFrame({ kind: 'sad', t: 2.0 });
  assert.ok(sad && sad.key === 'sad' && sad.weight > 0.5 && sad.weight <= 1.0 && sad.mouth === 0.0);
});

// =============================================================================
// 5. vrm_idle_acts.js — 戳一戳响应、cool 禁撒娇、坐姿过滤与排队切换
// =============================================================================
test('vrm_idle_acts: pokeAmount / pokeFrame 边界与不同部位响应', () => {
  assert.equal(idleMod.pokeAmount(-0.1), 0.0);
  assert.equal(idleMod.pokeAmount(Number.NaN), 0.0);
  assert.equal(idleMod.pokeAmount(2.5), 0.0);
  assert.equal(idleMod.pokeFrame('head', -1), null);
  assert.equal(idleMod.pokeFrame('head', 2.5), null);

  const head = idleMod.pokeFrame('head', 0.5);
  const face = idleMod.pokeFrame('face', 0.5);
  const body = idleMod.pokeFrame('body', 0.5);
  assert.ok(head.w > 0.9 && face.w > 0.9 && body.w > 0.9);
  assert.notDeepEqual(head.head, face.head);
  assert.notDeepEqual(head.head, body.head);
});

test('vrm_idle_acts: cool 角色禁播 sweet 撒娇动作、seated 过滤站姿与排队淡出切换', () => {
  const acts = idleMod.createIdleActs();

  // 先驱动一次 update 同步 isCool = true
  assert.equal(acts.update(0.1, { allowed: false, seated: false, coding: false, cool: true }), null);
  acts.play('nekoPaws'); // sweet: true，应被拦截
  assert.equal(acts.getKey(), null, 'cool 角色点名 sweet 动作必须被拦截');
  acts.play('nonexistent_act');
  assert.equal(acts.getKey(), null);

  // 非 sweet 动作放行，且已播放时再点名另一动作走排队先淡出再切换
  acts.play('salute');
  assert.equal(acts.getKey(), 'salute');
  assert.equal(acts.isRequested(), true);
  let cur = acts.update(0.5, { allowed: true, seated: true, coding: false, cool: true });
  assert.equal(cur.key, 'salute');
  assert.ok(cur.weight > 0.5);

  acts.play('greet');
  // 淡出过渡完成后切入 greet
  for (let i = 0; i < 6; i++) {
    acts.update(0.1, { allowed: true, seated: true, coding: false, cool: true });
  }
  assert.equal(acts.getKey(), 'greet');
  assert.equal(acts.isRequested(), true);

  // 多次随机选择校验：cool=true 且 seated=true 时绝不选中 sweet 或 seated=false 动作
  acts.reset();
  const picked = new Set();
  for (let round = 0; round < 30; round++) {
    acts.reset();
    let chosen = null;
    for (let step = 0; step < 80; step++) {
      const f = acts.update(0.2, { allowed: true, seated: true, coding: false, cool: true });
      if (f) { chosen = f.key; break; }
    }
    assert.ok(chosen, '应能选出待机小动作');
    picked.add(chosen);
    const spec = idleMod.IDLE_ACTS[chosen];
    assert.equal(Boolean(spec.sweet), false, `cool 模式不应随机选中撒娇动作 ${chosen}`);
    assert.equal(Boolean(spec.seated), true, `seated 模式不应随机选中站姿动作 ${chosen}`);
    assert.equal(Boolean(spec.onRequest), false, `随机池不应选中 onRequest 动作 ${chosen}`);
  }
  assert.ok(picked.size >= 2, '随机池应能覆盖多种合法动作');
});

// =============================================================================
// 6. vrm_vrma.js — 动捕状态机、缺文件降级、oneShot 保护与防坐姿穿模红线
// =============================================================================
function makeMockVRM() {
  const scene = new THREE.Group();
  const boneNames = ['hips', 'spine', 'chest', 'head', 'leftUpperArm', 'rightUpperArm', 'leftUpperLeg', 'rightUpperLeg'];
  const bones = new Map();
  for (const name of boneNames) {
    const node = new THREE.Object3D();
    node.name = `norm_${name}`;
    scene.add(node);
    bones.set(name, node);
  }
  let resetCalls = 0;
  return {
    scene,
    meta: { metaVersion: '1' },
    humanoid: {
      normalizedRestPose: { hips: { position: [0, 1, 0] } },
      getNormalizedBoneNode: (name) => bones.get(name) || null,
      resetNormalizedPose: () => { resetCalls += 1; }
    },
    getResetCalls: () => resetCalls
  };
}

function makeFakeVRMAnimation(duration = 2.0, { withLowerBody = true } = {}) {
  const rotMap = new Map();
  rotMap.set('spine', new THREE.QuaternionKeyframeTrack('spine.quaternion', [0, duration], [0, 0, 0, 1, 0, 0.1, 0, 0.995]));
  rotMap.set('head', new THREE.QuaternionKeyframeTrack('head.quaternion', [0, duration], [0, 0, 0, 1, 0.05, 0, 0, 0.998]));
  if (withLowerBody) {
    rotMap.set('hips', new THREE.QuaternionKeyframeTrack('hips.quaternion', [0, duration], [0, 0, 0, 1, 0, 0.02, 0, 0.999]));
    rotMap.set('leftUpperLeg', new THREE.QuaternionKeyframeTrack('leftUpperLeg.quaternion', [0, duration], [0, 0, 0, 1, 0.2, 0, 0, 0.98]));
  }
  const transMap = new Map();
  transMap.set('hips', new THREE.VectorKeyframeTrack('hips.position', [0, duration], [0, 1, 0, 0.5, 1.2, 0.5]));
  return {
    duration,
    restHipsPosition: new THREE.Vector3(0, 1, 0),
    humanoidTracks: { rotation: rotMap, translation: transMap },
    expressionTracks: { preset: new Map(), custom: new Map() },
    lookAtTrack: null
  };
}

test('vrm_vrma: 缺文件静默降级、上半身派生去下肢、程序化独占态保护与坐姿收尾不切回 idle_loop', async () => {
  const available = new Set(['idle_loop.vrma', 'Walk_Loop.vrma', 'Sitting_Talking_Loop.vrma', 'Happy_Cheer.vrma']);
  const origWarn = console.warn;
  console.warn = () => {}; // 抑制刻意触发的缺文件降级日志，保持测试输出整洁
  try {
    const loader = {
      async loadAsync(url) {
        const name = decodeURIComponent(url.split('/').pop());
        if (!available.has(name)) {
          throw new Error(`404 ${name}`);
        }
        return { userData: { vrmAnimations: [makeFakeVRMAnimation(2.0)] } };
      }
    };

    let activeCount = 0;
    const ctrl = vrmaMod.createVRMAController(loader, { onActive: () => { activeCount += 1; } });
    const vrm = makeMockVRM();
    ctrl.bindModel(vrm);

    // 1) 未加载时 applyLocomotion 安全返回 false
    assert.equal(ctrl.applyLocomotion('walk', 1.0, 0.0), false);

    // 2) 预加载（含大量不存在文件）：缺文件静默降级，已有文件构建稳定 clip 且派生 Sitting_Talking_Upper；
    //    因预加载前已收到 walk 状态，加载完成后应自动补切至 Walk_Loop.vrma（不丢运动态）
    await ctrl.preloadCore(() => true, () => true, () => 0.0);
    assert.equal(ctrl.hasClip('idle_loop.vrma'), true);
    assert.equal(ctrl.hasClip('Walk_Loop.vrma'), true);
    assert.equal(ctrl.hasClip('Stretch_Yawn.vrma'), false, '缺失文件应安全降级为无 clip');
    assert.equal(ctrl.hasClip('Sitting_Talking_Upper'), true, '应自动派生坐姿纯上半身 clip');
    assert.equal(ctrl.getActiveKey(), 'Walk_Loop.vrma', '预加载完成后应自动恢复预加载前请求的 walk 状态');
    assert.ok(activeCount >= 1);

    // 验证派生 Sitting_Talking_Upper 彻底剥离 hips 与下肢骨骼
    assert.equal(ctrl.fadeTo('Sitting_Talking_Upper', 0.1, { loopOnce: false }, 1.0), true);
    const upperBones = ctrl.getActiveDrivenBones();
    assert.ok(upperBones && upperBones.has('spine'));
    assert.equal(upperBones.has('hips'), false, '上半身派生动作不得驱动 hips');
    assert.equal(upperBones.has('leftUpperLeg'), false, '上半身派生动作不得驱动下肢');

    // 3) 行走态切入程序化独占态（loungeSit / dragged / jumpAscend）：返回 false 且退回 idle_loop 防陷沙发
    assert.equal(ctrl.applyLocomotion('walk', 1.0, 2.0), true);
    assert.equal(ctrl.getActiveKey(), 'Walk_Loop.vrma');
    assert.equal(ctrl.applyLocomotion('loungeSit', 0.0, 2.5), false);
    assert.equal(ctrl.getActiveKey(), 'idle_loop.vrma', '进入沙发坐姿前必须停止 Walk_Loop 退回 idle_loop');
    assert.equal(ctrl.applyLocomotion('dragged', 0.0, 2.6), false);
    assert.equal(ctrl.applyLocomotion('jumpAscend', 0.0, 2.7), false);

    // 4) oneShot 单次演出保护：保护期内 idle 不抢占，forceIdle 或切 walk 可打断
    await ctrl.playCustom('Happy_Cheer.vrma', () => true, () => 3.0);
    assert.equal(ctrl.getActiveKey(), 'Happy_Cheer.vrma');
    assert.ok(ctrl.getOneShotUntil() > 3.0);
    ctrl.applyLocomotion('idle', 0.0, 3.5);
    assert.equal(ctrl.getActiveKey(), 'Happy_Cheer.vrma', 'oneShot 进行中 idle 不应抢占');
    ctrl.applyLocomotion('idle', 0.0, 3.6, { forceIdle: true });
    assert.equal(ctrl.getActiveKey(), 'idle_loop.vrma', 'forceIdle 应打断 oneShot');

    // 5) 核心防穿模红线：小房间坐姿下 oneShot 到期绝不能切回站姿 idle_loop.vrma
    await ctrl.playCustom('Happy_Cheer.vrma', () => true, () => 10.0);
    const expiry = ctrl.getOneShotUntil() + 0.1;
    // 5a) sofa_sit 应切回 Sitting_Talking_Upper
    ctrl.stepTimersAndUpdate(0.016, {
      simTime: expiry,
      currentMood: 'idle',
      activity: 'none',
      roomPose: { active: true, activity: 'sofa_sit', seatBlend: 1.0, isWalking: false, phase: 'idle' }
    });
    assert.equal(ctrl.getActiveKey(), 'Sitting_Talking_Upper', '沙发坐姿单次演出结束应回落纯上半身动作，严禁切回站姿 idle_loop');

    // 5b) desk_coding 应 stopAll 归 null，绝不切回站姿 idle_loop.vrma
    await ctrl.playCustom('Happy_Cheer.vrma', () => true, () => 20.0);
    const expiry2 = ctrl.getOneShotUntil() + 0.1;
    ctrl.stepTimersAndUpdate(0.016, {
      simTime: expiry2,
      currentMood: 'coding',
      activity: 'none',
      roomPose: { active: true, activity: 'desk_coding', seatBlend: 1.0, isWalking: false, phase: 'idle' }
    });
    assert.equal(ctrl.getActiveKey(), null, '书桌敲代码单次演出结束应停止 VRMA，严禁切回站姿 idle_loop');

    // 6) updateMixer 驱动与 reset 清理
    ctrl.updateMixer(0.016);
    assert.ok(vrm.getResetCalls() >= 1);
    ctrl.reset();
    assert.equal(ctrl.hasActiveAction(), false);
    assert.equal(ctrl.getActiveKey(), null);
  } finally {
    console.warn = origWarn;
  }
});
