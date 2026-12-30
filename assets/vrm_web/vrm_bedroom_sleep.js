// 卧室睡觉流程：走到床边 → 星星换衣帘里换睡衣 → 星空过场 → 已经盖着被子睡着；醒来过场后直接穿好原衣站在床边。
// WHY-NOT: 不做「坐下、转身、躺倒、拉被子」的过程动作，程序硬凑出来不自然，用户明确要求改用过场。
// 只负责这段时间的站位 / 姿态 / 帘子 / 被子，走路与其他活动仍归 vrm_room.js。
import * as THREE from 'three';
import { circlePath, ruffleGeometry, starGeometry } from './vrm_bedroom_kit.js';
import { createPajamaController } from './vrm_pajama.js';
import { createSceneWipe } from './vrm_scene_wipe.js';

const smooth01 = (x) => { const c = Math.min(1, Math.max(0, x)); return c * c * (3 - 2 * c); };
const mix = (a, b, t) => a + (b - a) * t;

/** 各步时长（秒）；PetRoom.swift 的 bedWakeSeconds 必须不小于「合拢 0.55 + wakeHold」 */
const DUR = { toSpot: 0.9, curtainDown: 0.45, dressing: 1.05, curtainUp: 0.55, admire: 0.9, backOut: 0.9, sleepHold: 0.9, wakeHold: 0.35 };
const CURTAIN = { r: 0.54, top: 1.98 };
// 被面 26 格，两侧垂边各 4 格；y 与床上铺着的那床被面同高，hem 是垂边下沿
const BLANKET = { nx: 34, top: 26, side: 4, nz: 34, y: 0.417, hem: 0.195 };
const MATTRESS_Y = 0.315; // 床垫顶面；睡着时铺着的被子收起来了，人和枕头都直接落在床垫上
const FOLD = 4; // 被头翻折的白边占几格

export function createBedroomSleep({ parent, materials, seat, lieZ, headX, footX, nearZ, farZ, pals, pillow, quilt }) {
  const pajama = createPajamaController();
  const spot = { x: seat.x + 0.05, z: nearZ + 0.62 };

  // —— 换衣帘：从上往下展开的一圈布 ——
  const curtain = new THREE.Group();
  curtain.name = 'DressingCurtain';
  curtain.position.set(spot.x, CURTAIN.top, spot.z);
  curtain.visible = false;
  const paint = (geo, hex) => {
    const c = new THREE.Color(hex);
    const list = new Float32Array(geo.attributes.position.count * 3);
    for (let i = 0; i < list.length; i += 3) c.toArray(list, i);
    geo.setAttribute('color', new THREE.BufferAttribute(list, 3));
    return geo;
  };
  const cloth = new THREE.Mesh(paint(ruffleGeometry(circlePath(CURTAIN.r), 0, -(CURTAIN.top - 0.02), { amp: 0.030, pitch: 0.17, scallop: 0.03, flare: 0.03 }), 0xffdfeb), materials.cloth.mat);
  cloth.rotation.y = 2.4; // 布的接缝转到背对镜头的一侧
  const valance = new THREE.Mesh(paint(ruffleGeometry(circlePath(CURTAIN.r + 0.03), 0.03, -0.17, { amp: 0.018, pitch: 0.11, scallop: 0.045, flare: 0.02 }), 0xfff6fa), materials.cloth.mat);
  const ring = new THREE.Mesh(paint(new THREE.TorusGeometry(CURTAIN.r + 0.02, 0.018, 8, 48).rotateX(Math.PI * 0.5), 0xffffff), materials.gold.mat);
  curtain.add(cloth, valance, ring);
  const starGeo = paint(starGeometry(), 0xffffff);
  const stars = [];
  for (let i = 0; i < 26; i++) {
    const a = i * 2.4;
    const m = new THREE.Mesh(starGeo, i % 2 ? materials.glowA.mat : materials.glowB.mat);
    m.userData.shadowRole = 'none';
    m.userData.a = a;
    m.userData.h = Math.abs(Math.sin(i * 12.9898) * 43758.5453) % 1;
    parent.add(m);
    m.visible = false;
    stars.push(m);
  }
  parent.add(curtain);

  // 被头翻折的白边，与铺着时的翻折边对应
  const hemGeo = paint(new THREE.PlaneGeometry(1, 1, FOLD, BLANKET.nz), 0xfff4fa);
  const hem = new THREE.Mesh(hemGeo, materials.cloth.mat);
  hem.name = 'SleepBlanketHem';
  hem.frustumCulled = false;
  hem.visible = false;
  parent.add(hem);

  // —— 被子：睡着时顶替床上铺着的那床（同时只显示一床），按她的骨骼位置鼓起 ——
  const cover = new THREE.PlaneGeometry(1, 1, BLANKET.nx, BLANKET.nz);
  paint(cover, 0xffffff);
  const blanket = new THREE.Mesh(cover, materials.quiltHang.mat);
  blanket.name = 'SleepBlanket';
  blanket.frustumCulled = false;
  blanket.visible = false;
  parent.add(blanket);

  let step = 'none';
  let t = 0;
  let cancel = false;
  let returnToSeat = false; // 醒来后是否仍坐回床边
  let dressed = false;      // 流程要求穿睡衣（实际能否穿上由 pajama 决定）
  let lying = false;
  let from = { x: 0, z: 0, seat: 0 };
  const wipe = createSceneWipe();
  let burst = 0;
  const hipsWorld = new THREE.Vector3();
  const hipsLocal = new THREE.Vector3();
  const headWorld = new THREE.Vector3();
  const p = new THREE.Vector3();
  // 头朝床头(-X)、脸朝上
  const qLie = new THREE.Quaternion().setFromRotationMatrix(new THREE.Matrix4().makeBasis(
    new THREE.Vector3(0, 0, -1), new THREE.Vector3(-1, 0, 0), new THREE.Vector3(0, 1, 0)));
  let torsoLen = 0.52;
  const palsHome = pals.position.clone();
  const pillowHome = { pos: pillow.position.clone(), rot: pillow.rotation.x };

  const go = (next) => { step = next; t = 0; };

  /** seatBlend：此刻坐着的程度；走路过来时为 0，不必先坐下再站起来 */
  function start(navX, navZ, seatBlend) {
    if (step !== 'none') return;
    cancel = false;
    from = { x: navX, z: navZ, seat: seatBlend };
    go('toSpot');
  }

  function abort(vrm) {
    step = 'none';
    cancel = false;
    dressed = false;
    burst = 0;
    curtain.visible = false;
    wipe.remove();
    for (const s of stars) s.visible = false;
    setLying(false);
    if (vrm) pajama.setWorn(vrm, false);
    pajama.dispose();
  }

  /** 只在过场合拢时切换：铺着的被子换成盖着的，小玩偶让位，枕头放平，拖鞋脱在床边 */
  function setLying(on) {
    lying = on;
    quilt.visible = !on;
    blanket.visible = hem.visible = on;
    const k = on ? 1 : 0;
    pals.position.set(palsHome.x + 0.42 * k, palsHome.y, palsHome.z + 0.10 * k);
    pillow.position.set(pillowHome.pos.x, mix(pillowHome.pos.y, MATTRESS_Y + 0.070, k), mix(pillowHome.pos.z, 0.39, k));
    pillow.rotation.x = mix(pillowHome.rot, -Math.PI * 0.5 + 0.10, k);
    pajama.setSlippersOff(on, parent, materials.cloth.mat, seat.x, nearZ + 0.20);
  }

  /** 被子要盖住的身体各段：[骨骼A, 骨骼B, 半径, 上方留量] */
  const BODY = [
    ['chest', 'hips', 0.125, 0.155], ['hips', 'LowerLeg', 0.095, 0.130], ['LowerLeg', 'Foot', 0.065, 0.082],
    ['UpperArm', 'LowerArm', 0.055, 0.068], ['LowerArm', 'Hand', 0.075, 0.082]
  ];
  const height = new Float32Array((BLANKET.nx + 1) * (BLANKET.nz + 1));
  const blur = new Float32Array(height.length);

  /** 安全读取 VRM 骨骼世界坐标，支持候选回退链，避免缺少可选骨骼（如 neck）时每帧抛 TypeError */
  function readBonePos(vrm, candidates, out) {
    if (!vrm || !vrm.humanoid) return null;
    for (const name of candidates) {
      const node = vrm.humanoid.getRawBoneNode(name);
      if (node) {
        node.getWorldPosition(out);
        return out;
      }
    }
    return null;
  }

  function bodySegments(vrm, breathe) {
    const at = (names) => {
      if (!readBonePos(vrm, names, p)) return null;
      return { x: p.x, y: p.y, z: p.z };
    };
    const out = [];
    for (const [a, b, r, pad] of BODY) {
      for (const side of a === 'chest' ? [''] : ['left', 'right']) {
        const resolveNames = (n) => {
          if (n === 'hips') return ['hips', 'spine'];
          if (n === 'chest') return ['chest', 'upperChest', 'spine', 'hips'];
          return [side + n, 'hips'];
        };
        const pa = at(resolveNames(a));
        const pb = at(resolveNames(b));
        if (pa && pb) {
          out.push({ a: pa, b: pb, r, pad: pad + (a === 'chest' ? breathe : 0) });
        }
      }
    }
    for (const side of ['left', 'right']) {
      const f = at([`${side}Foot`, `${side}LowerLeg`]); // 脚尖朝上，拖鞋最高
      if (f) {
        out.push({ a: f, b: { x: f.x + 0.05, y: f.y, z: f.z }, r: 0.060, pad: 0.150 });
      }
    }
    return out;
  }

  function updateBlanket(vrm, simTime) {
    const segs = bodySegments(vrm, Math.sin(simTime * 1.35) * 0.007);
    const neckPos = readBonePos(vrm, ['neck', 'head', 'upperChest', 'chest', 'spine', 'hips'], p);
    const edgeX = (neckPos ? neckPos.x : (headX + 0.22)) + 0.035; // 被头盖到肩膀
    const pos = cover.attributes.position;
    const uv = cover.attributes.uv;
    const row = BLANKET.nx + 1;
    const { side, top, nz } = BLANKET;
    // 从近侧到远侧排行，保证正面朝上；首尾几行是两侧垂边
    const topT = (iz) => Math.min(1, Math.max(0, (iz - side) / top));
    for (let iz = 0, i = 0; iz <= nz; iz++) {
      const z = mix(nearZ, farZ, topT(iz));
      for (let ix = 0; ix <= BLANKET.nx; ix++, i++) {
        const x = mix(footX, edgeX, ix / BLANKET.nx);
        let h = 0;
        for (const s of segs) {
          const dx = s.b.x - s.a.x;
          const dz = s.b.z - s.a.z;
          const f = Math.min(1, Math.max(0, ((x - s.a.x) * dx + (z - s.a.z) * dz) / (dx * dx + dz * dz + 1e-6)));
          const d = Math.hypot(x - s.a.x - dx * f, z - s.a.z - dz * f);
          const drop = 1 - smooth01((d - s.r) / 0.17);
          if (drop > 0) h = Math.max(h, (mix(s.a.y, s.b.y, f) + s.pad - BLANKET.y) * drop);
        }
        height[i] = h;
      }
    }
    // 布料会在两腿、手臂之间绷平：抹匀两遍，但不低于原高度的 92%
    for (let pass = 0; pass < 2; pass++) {
      blur.set(height);
      for (let i = 0; i < height.length; i++) {
        const ix = i % row;
        const l = blur[ix ? i - 1 : i];
        const r = blur[ix < row - 1 ? i + 1 : i];
        const n = blur[i >= row ? i - row : i];
        const f = blur[i + row < height.length ? i + row : i];
        height[i] = Math.max(blur[i] * 0.96, (l + r + n + f) * 0.25);
      }
    }
    for (let i = 0; i < height.length; i++) {
      const ix = i % row;
      const iz = Math.floor(i / row);
      const x = mix(footX, edgeX, ix / BLANKET.nx);
      const hang = Math.max(0, side - iz, iz - side - top) / side; // 0 在被面上，1 在垂边下沿
      const out = iz < side ? 1 : iz > side + top ? -1 : 0;
      const edgeRow = out > 0 ? side : side + top;
      const h = out ? height[edgeRow * row + ix] : height[i];
      const wrinkle = Math.sin(x * 23 + iz * 0.55) * 0.005 * Math.min(1, h * 12);
      const scallop = Math.abs(Math.sin(x * 24)) * 0.020;
      // 被头没有身体撑着的地方搭到床垫上，不留一道悬空的直边
      const lay = smooth01((ix - (BLANKET.nx - FOLD - 2)) / (FOLD + 2)) * (1 - smooth01(h / 0.10));
      const top0 = BLANKET.y - lay * (BLANKET.y - MATTRESS_Y - 0.018);
      const y = mix(top0 + h + wrinkle, BLANKET.hem + scallop, hang);
      const z = mix(nearZ, farZ, topT(iz)) + out * (Math.sin(Math.PI * Math.min(1, hang * 1.6)) * 0.010 + Math.sin(x * 48) * 0.006 * hang);
      pos.setXYZ(i, x, y, z);
      uv.setXY(i, (z + out * hang * (BLANKET.y - BLANKET.hem)) * 1.1, x * 1.1);
    }
    pos.needsUpdate = uv.needsUpdate = true;
    cover.computeVertexNormals();
    const nrm = cover.attributes.normal;
    const hp = hemGeo.attributes.position;
    for (let iz = 0; iz <= nz; iz++) {
      for (let c = 0; c <= FOLD; c++) {
        const src = iz * row + row - 1 - FOLD + c;
        const lift = 0.006 + 0.008 * Math.sin((Math.PI * c) / FOLD);
        const o = iz * (FOLD + 1) + c;
        hp.setXYZ(o, pos.getX(src) - (c === FOLD ? 0.008 : 0), pos.getY(src) + nrm.getY(src) * lift, pos.getZ(src) + nrm.getZ(src) * lift);
      }
    }
    hp.needsUpdate = true;
    hemGeo.computeVertexNormals();
  }

  function updateStars(dtSec, simTime, closed) {
    burst = Math.max(0, burst - dtSec * 0.75);
    const show = closed || burst > 0.02;
    for (const s of stars) {
      s.visible = show;
      if (!show) continue;
      const { a, h } = s.userData;
      const spread = closed ? 0.10 : 0.10 + (1 - burst) * 0.55;
      const r = CURTAIN.r + spread;
      const ang = a + simTime * 1.9;
      s.position.set(spot.x + Math.cos(ang) * r, 0.25 + ((h + simTime * 0.22) % 1) * 1.75, spot.z + Math.sin(ang) * r);
      s.rotation.set(0, 0, simTime * 2 + a);
      const size = (0.028 + 0.022 * h) * (closed ? 0.7 + 0.3 * Math.sin(simTime * 6 + a) : burst);
      s.scale.set(size, size, size);
    }
  }

  /** 推进一帧；返回 null 表示流程结束 */
  function update(dtSec, simTime, vrm, nav) {
    if (step === 'none') return null;
    t += dtSec;
    const u = smooth01(t / (DUR[step] || 1));
    const over = t >= (DUR[step] || Infinity);
    const out = { phase: 'idle', activity: 'bed_change', seatBlend: 0, seated: false, x: spot.x, z: spot.z, yaw: 0, lie: 0, settled: false, transform: false };
    let closed = false;

    if (step === 'toSpot') {
      const dur = mix(0.35, DUR.toSpot, from.seat);
      const k = smooth01(t / dur);
      Object.assign(out, { phase: 'sit_exit', seatBlend: from.seat * (1 - k), seated: true, x: mix(from.x, spot.x, k), z: mix(from.z, spot.z, k) });
      if (t >= dur) {
        if (cancel) { if (!returnToSeat) return finish(); go('backOut'); } else go('curtainDown');
      }
    } else if (step === 'curtainDown') {
      curtain.visible = true;
      curtain.scale.set(mix(0.75, 1, u), Math.max(0.02, u), mix(0.75, 1, u));
      if (over) go('dressing');
    } else if (step === 'dressing') {
      closed = true;
      curtain.scale.set(1 + Math.sin(t * 17) * 0.018, 1, 1 + Math.cos(t * 15) * 0.018); // 里面在换衣服，帘子晃
      if (t > DUR.dressing * 0.5) dressed = !cancel;
      if (over) { burst = 1; go('curtainUp'); }
    } else if (step === 'curtainUp') {
      curtain.scale.set(1, Math.max(0.02, 1 - u), 1);
      if (over) {
        curtain.visible = false;
        if (cancel === dressed) go('curtainDown');  // 换到一半改了主意，再换一次
        else if (!cancel) go('admire');
        else if (returnToSeat) go('backOut');
        else return finish();
      }
    } else if (step === 'backOut') {
      Object.assign(out, { phase: 'sit_enter', seatBlend: u, seated: true, x: mix(spot.x, seat.x, u), z: mix(spot.z, seat.z, u) });
      if (over) return finish();
    } else if (step === 'admire') {
      if (over || cancel) { wipe.close(cancel ? 'wake' : 'sleep'); go('closing'); }
    } else if (step === 'asleep') {
      if (cancel) { wipe.close('wake'); go('closing'); }
    } else if (step === 'closing') {
      // 合拢后才看最终意图：途中改主意也只在幕后切换
      if (wipe.isClosed()) go(cancel ? 'wakeHold' : 'sleepHold');
    } else if (step === 'sleepHold') {
      if (!lying) { measureTorso(vrm); setLying(true); }
      if (over) { wipe.open(); go('asleep'); } // 多停一会儿，让头发在幕后落稳
    }
    if (step === 'wakeHold') {
      dressed = false;
      if (lying) setLying(false);
      if (returnToSeat) Object.assign(out, { phase: 'sit_enter', seatBlend: 1, seated: true, x: seat.x, z: seat.z });
      if (t >= DUR.wakeHold) {
        pajama.setWorn(vrm, false);
        wipe.open();
        return finish();
      }
    }
    if (lying) Object.assign(out, { activity: 'bed_sleep', seated: true, lie: 1, x: seat.x, z: seat.z, transform: true, settled: step === 'asleep' && t > 1.0 });

    pajama.setWorn(vrm, dressed);
    updateStars(dtSec, simTime, closed);
    if (lying) {
      applyLieTransform(vrm, nav);
      // WHY-NOT: 必须在放平之后算，否则骨骼还是竖着的位置，被子会鼓成一堵墙
      updateBlanket(vrm, simTime);
    }
    return out;
  }

  function measureTorso(vrm) {
    const hasHips = readBonePos(vrm, ['hips', 'spine'], hipsWorld);
    const hasHead = readBonePos(vrm, ['head', 'neck', 'upperChest', 'chest'], headWorld);
    torsoLen = (hasHips && hasHead) ? Math.max(0.25, headWorld.distanceTo(hipsWorld)) : 0.52;
  }

  /** 以胯为支点放平；胯的局部位置取上一帧，姿势怎么变人都不会飘 */
  function applyLieTransform(vrm, nav) {
    if (!readBonePos(vrm, ['hips', 'spine'], hipsLocal)) {
      nav.quaternion.copy(qLie);
      nav.position.set(headX + torsoLen, MATTRESS_Y + 0.105, lieZ);
      nav.updateMatrixWorld(true);
      return;
    }
    nav.worldToLocal(hipsLocal);
    nav.quaternion.copy(qLie);
    nav.position.set(headX + torsoLen, MATTRESS_Y + 0.105, lieZ).sub(hipsLocal.applyQuaternion(qLie));
    nav.updateMatrixWorld(true);
  }

  function finish() {
    step = 'none';
    cancel = false;
    return null;
  }

  return {
    start,
    abort,
    update,
    requestWake(backToSeat) { cancel = true; returnToSeat = backToSeat; },
    resume() { cancel = false; },
    isActive: () => step !== 'none',
    isAsleep: () => lying,
    tickWipe: wipe.tick,
    clearWipe: wipe.remove
  };
}
