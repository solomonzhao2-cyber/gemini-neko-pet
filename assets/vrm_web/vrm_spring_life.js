import * as THREE from 'three';
import { VRMSpringBoneCollider, VRMSpringBoneColliderShapePlane, VRMSpringBoneColliderShapeSphere } from '@pixiv/three-vrm';
import { updateKimono } from './vrm_kimono.js';

// 给模型自带的弹簧骨骼补「主动力」与「桌面碰撞」。
// WHY-NOT: 不改模型作者标定的 stiffness / drag；尾巴只在原重力上叠加一股随时间变化的力，
// 由弹簧自身算出逐节滞后的甩动，解绑时恢复原值。
// WHY-NOT: three-vrm 3.3.3 的平面碰撞体忽略 shape.offset，必须直接移动 collider 节点。

const TAIL_RE = /tail/i;
const HAIR_RE = /hair/i;
// WHY-NOT: ribbon_tail 是女仆背后蝴蝶结飘带，必须排除，否则会被猫尾物理强行往前拽穿裙子
const TAIL_EXCLUDE_RE = /(hair|pony|twin|pig|detail|coat|skirt|ribbon)/i;
const INACTIVE_Y = -100.0;

// 各心情的尾巴语言。speed 摆动快慢，amp 左右幅度，out 尾根向后伸出（贴着身体直垂会像插上去的），
// lift 抬尾（负为垂下），curl 尾尖上下卷，flick 尾尖抽甩力度，
// aside 偏向身侧的程度（正后方会被长发和衣摆挡住，正面看不见尾巴），
// wrap 站着不动时尾巴卷住腿的程度（情绪激动才松开甩）
const TAIL_MOODS = {
  idle:        { speed: 1.7, amp: 0.62, lift: 0.30,  curl: 0.34, flick: 0.9, out: 0.62, aside: 0.95, wrap: 1 },
  thinking:    { speed: 1.1, amp: 0.34, lift: 0.50,  curl: 0.60, flick: 1.3, out: 0.55, aside: 0.85, wrap: 1 },
  coding:      { speed: 2.3, amp: 0.46, lift: 0.36,  curl: 0.30, flick: 1.0, out: 0.58, aside: 0.90, wrap: 1 },
  celebrating: { speed: 6.8, amp: 0.95, lift: 1.15,  curl: 0.30, flick: 0.0, out: 0.70, aside: 0.75, wrap: 0 },
  petting:     { speed: 3.6, amp: 0.66, lift: 1.25,  curl: 0.50, flick: 0.4, out: 0.75, aside: 0.85, wrap: 0 },
  apologizing: { speed: 0.9, amp: 0.14, lift: -0.75, curl: 0.06, flick: 0.0, out: 0.12, aside: 0.25, wrap: 1 },
  drowsy:      { speed: 0.8, amp: 0.16, lift: -0.15, curl: 0.14, flick: 0.3, out: 0.30, aside: 0.55, wrap: 1 },
  bed:         { speed: 0.6, amp: 0.04, lift: -1.10, curl: 0.03, flick: 0.0, out: 0.00, aside: 0.10, wrap: 0 }, // 躺在被子里，顺着腿收好
  angry:       { speed: 4.6, amp: 0.90, lift: 0.10,  curl: 0.10, flick: 1.6, out: 0.60, aside: 0.70, wrap: 0 },
  surprised:   { speed: 2.0, amp: 0.12, lift: 1.50,  curl: 0.05, flick: 0.0, out: 0.45, aside: 0.55, wrap: 0 }
};

// 卷腿时各节的朝向（x 朝所绕的那一侧，y 上，z 前），从尾根到尾尖。
// WHY-NOT: 不能从两腿中间穿过去卷，腿缝只有几厘米，毛尾巴必穿模；只从外侧绕。
const WRAP_STAND = [[0.20, -1.0, -0.25], [0.70, -0.75, 0.10], [0.70, -0.20, 0.80], [0.0, 0.0, 1.0], [-0.85, 0.08, 0.60]];
const WRAP_SEAT = [[1.0, 0.10, 0.0], [0.90, 0.08, 0.45], [0.22, 0.03, 1.0], [-0.22, 0.12, 0.95], [-0.80, 0.26, 0.50]];
const WRAP_POWER = 2.4; // 要明显盖过骨骼自身的回弹（约 0.5），否则卷不拢

/** 按 k（0 尾根，1 尾尖）在朝向表里取值 */
function sampleWrap(table, k, out) {
  const f = k * (table.length - 1);
  const i = Math.min(table.length - 2, Math.floor(f));
  const a = table[i];
  const b = table[i + 1];
  return out.set(a[0] + (b[0] - a[0]) * (f - i), a[1] + (b[1] - a[1]) * (f - i), a[2] + (b[2] - a[2]) * (f - i));
}

export function createSpringLife() {
  let boundVrm = null;
  let tailJoints = []; // { settings, baseDir, basePower, k }
  const plane = new VRMSpringBoneCollider(new VRMSpringBoneColliderShapePlane({ normal: new THREE.Vector3(0, 1, 0) }));
  const force = new THREE.Vector3();
  const lateral = new THREE.Vector3();
  const hold = new THREE.Vector3();
  const holdSeat = new THREE.Vector3();
  const rootQuat = new THREE.Quaternion();
  let side = 0.0;
  let lift = 0.0;
  let seat = 0.0;
  let wrap = 0.0;
  let phase = 0.0;
  let flickAt = -10.0;
  let sideWant = -1.0; // 偏向哪一侧（-1 角色右侧）
  let sideNow = -1.0;
  let nextSwapAt = 12.0;
  let nextFlickAt = 3.0;
  const now = { ...TAIL_MOODS.idle };

  function bind(vrm) {
    boundVrm = vrm;
    tailJoints = [];
    const mgr = vrm && vrm.springBoneManager;
    if (!mgr) return;
    const forearms = ['leftLowerArm', 'rightLowerArm'].map((n) => vrm.humanoid.getRawBoneNode(n)).filter(Boolean);
    const deskGroup = { colliders: [plane], name: 'NekoDeskTop' };
    const tails = [];
    const hairs = [];
    const head = vrm.humanoid.getRawBoneNode('head');
    for (const joint of mgr.joints) {
      const name = String(joint.bone.name || '');
      if (TAIL_RE.test(name) && !TAIL_EXCLUDE_RE.test(name)) tails.push(joint);
      let h = joint.bone.parent;
      while (h && h !== vrm.scene && h !== head) h = h.parent;
      if (h && h === head && HAIR_RE.test(name)) hairs.push(joint);
      // 前臂下的弹簧链即袖摆：只让袖摆与桌面碰撞，不影响长发和裙摆
      let p = joint.bone.parent;
      while (p && p !== vrm.scene && !forearms.includes(p)) p = p.parent;
      if (forearms.includes(p)) joint.colliderGroups = [...joint.colliderGroups, deskGroup];
    }
    tails.sort((a, b) => a.bone.name.localeCompare(b.bone.name, 'en', { numeric: true }));
    // 长发碰到尾巴时从旁边让开，不插进毛里
    const tailBody = tails.slice(1).map((joint) => {
      const ball = new VRMSpringBoneCollider(new VRMSpringBoneColliderShapeSphere({ radius: Math.min(0.055, joint.settings.hitRadius * 1.8) }));
      joint.bone.add(ball);
      ball.updateWorldMatrix(true, false);
      return ball;
    });
    if (tailBody.length > 0) {
      const tailGroup = { colliders: tailBody, name: 'NekoTailBody' };
      for (const joint of hairs) joint.colliderGroups = [...joint.colliderGroups, tailGroup];
    }
    tailJoints = tails.map((joint, i) => ({
      settings: joint.settings,
      baseDir: joint.settings.gravityDir.clone(),
      basePower: joint.settings.gravityPower,
      k: i / Math.max(1, tails.length - 1)
    }));
  }

  /**
   * @param tail { side, lift } 小动作指定的甩尾；null 时完全按心情摆
   * @param mood 心情名，见 TAIL_MOODS
   * @param still 站定不动；走路、跳跃、被拎起时为 false，尾巴松开
   * @param tuck 必须收拢（换衣帘里地方小）
   * @param loco 桌面上的移动状态，房间里为 null
   * @param deskY 桌面世界高度；null 表示附近没有桌面
   */
  function update(vrm, dtSec, simTime, { tail, mood, seated, still, tuck, loco, rootNode, deskY, deskSeat = false, pocketSofa = false }) {
    if (vrm !== boundVrm) bind(vrm);
    const wantY = deskY === null ? INACTIVE_Y : deskY;
    if (plane.position.y !== wantY) {
      plane.position.set(0, wantY, 0);
      plane.updateWorldMatrix(false, false);
    }

    const want = TAIL_MOODS[mood] || TAIL_MOODS.idle;
    const k = Math.min(1.0, dtSec * 3.5);
    for (const key of Object.keys(now)) now[key] += (want[key] - now[key]) * k;
    side += ((tail ? tail.side : 0.0) - side) * k;
    lift += ((tail ? Math.max(tail.lift, now.lift) : now.lift) - lift) * k;
    seat += ((seated ? 1.0 : 0.0) - seat) * k;
    // WHY-NOT: 相位必须累加；直接用 simTime * speed，心情一变速度就变，尾巴会瞬间跳到别的位置
    phase += dtSec * now.speed;

    // 尾尖偶尔快速抽甩两下，猫在留意什么时的样子
    if (simTime >= nextFlickAt) {
      flickAt = simTime;
      nextFlickAt = simTime + 3.0 + Math.random() * 5.0;
    }
    const f = (simTime - flickAt) / 0.9;
    const flick = f < 1.0 ? Math.sin(f * Math.PI * 4.0) * Math.sin(f * Math.PI) * now.flick : 0.0;
    if (tailJoints.length === 0) {
      updateKimono(vrm, dtSec, { now, flick, mood, seated, still, tuck, loco, rootNode, deskY, deskSeat, pocketSofa });
      return;
    }
    // 坐着始终收拢：尾巴往后往上甩会扎进垂在身后的长发和椅背
    const showOff = tail && tail.lift > 0.6;
    const wantWrap = mood === 'bed' ? 0.0 : (tuck || seated) ? 1.0 : (still && !showOff) ? now.wrap : 0.0;
    wrap += (wantWrap - wrap) * Math.min(1.0, dtSec * (tuck ? 7.0 : 2.6));
    // 站着时隔一阵换到另一侧；坐着固定在右侧。卷着腿时不换，否则会从腿中间扫过去
    if (seated || tuck) {
      if (seated) sideWant = -1.0; // 起身后仍留在右侧，不会一站起来就换边
      nextSwapAt = Math.max(nextSwapAt, simTime + 6.0);
    } else if (simTime >= nextSwapAt && wrap < 0.1) {
      sideWant = -sideWant;
      nextSwapAt = simTime + 10.0 + Math.random() * 10.0;
    }
    sideNow += ((seated ? -1.0 : sideWant) - sideNow) * Math.min(1.0, dtSec * 1.6);
    // 慢速起伏包络：时而慵懒时而来劲，避免节拍器式匀速摇
    const envelope = 0.78 + 0.22 * Math.sin(simTime * 0.37);
    const amp = now.amp * envelope * (tail ? 0.6 : 1.0);

    // 换边途中（sideNow 经过 0）先松开，绕到位再卷
    const w = wrap * Math.min(1.0, Math.abs(sideNow) * 1.25);
    rootNode.getWorldQuaternion(rootQuat);
    for (const j of tailJoints) {
      // 波从尾根传到尾尖；尾根也要真的动，否则整条像插上去的
      const wave = Math.sin(phase - j.k * 2.2) * amp * (0.55 + 0.45 * j.k);
      const curl = Math.sin(phase * 0.5 - j.k * 2.6) * now.curl * j.k;
      // 坐姿：把尾巴带到身体右侧并向前绕，避免插进椅背 / 沙发背
      lateral.set(
        side * (0.4 + 0.6 * j.k) * 0.75 + wave + flick * j.k * j.k + sideNow * now.aside * (1.0 - seat) - 0.95 * seat,
        lift * (0.45 + 0.55 * j.k) + curl + 0.22 * seat,
        0.55 * j.k * seat - now.out * (1.0 - j.k) * (1.0 - seat)
      ).applyQuaternion(rootQuat);
      force.copy(j.baseDir).multiplyScalar(j.basePower).add(lateral);
      if (w > 0.001) {
        sampleWrap(WRAP_STAND, j.k, hold).lerp(sampleWrap(WRAP_SEAT, j.k, holdSeat), seat).normalize();
        hold.x *= sideNow;
        // 卷着时只有尾尖轻轻点动
        const tip = j.k * j.k;
        hold.x += (Math.sin(phase * 0.6) * now.amp * 0.22 + flick * 0.18) * tip;
        hold.y += (Math.sin(phase * 0.8 + 0.7) * now.amp * 0.20 + Math.abs(flick) * 0.30) * tip;
        force.lerp(hold.applyQuaternion(rootQuat).multiplyScalar(WRAP_POWER), w);
      }
      const power = force.length();
      j.settings.gravityPower = power;
      if (power > 1e-5) j.settings.gravityDir.copy(force).multiplyScalar(1.0 / power);
    }
  }

  return { update, getTailJointCount: () => tailJoints.length };
}
