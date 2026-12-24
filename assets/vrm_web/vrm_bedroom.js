// =========================================================================
// P8：好感度 Lv.3 解锁的第二间专属治愈卧室（粉白公主风）装配入口。
// 严格对齐客厅锚点坐标与坐高（床边坐高 Y=0.415m、桌高 DESK_TOP_Y），与客厅家具组硬互斥显隐，
// 共享建筑壳体、窗景与实时软阴影。零件经 vrm_bedroom_kit.js 合批，新增小物请走 batcher，别逐个 new Mesh。
// =========================================================================
import * as THREE from 'three';
import { UNIT, addBow, addPlush, catBoardGeometry, createBatcher, crescentGeometry, heartGeometry, ruffleGeometry, starGeometry } from './vrm_bedroom_kit.js';
import { createArtAtlasTexture, createPawRugTexture, createQuiltTexture } from './vrm_bedroom_textures.js';
import { BED, PILLOW_HOME, addPrincessBed } from './vrm_bedroom_bed.js';
import { createBedroomSleep } from './vrm_bedroom_sleep.js';
import { addGamingDesk, addGamingChair, addNeonWall, createGamingMaterials, neonPath } from './vrm_bedroom_gaming.js';

export { createAllDoorPlaqueTextures } from './vrm_bedroom_textures.js';

const CREAM = 0xfffaf6;
const PINK = 0xfbcfe1;
const DEEP_PINK = 0xf49dbe;
const LILAC = 0xd9c6fa;
const W = 0xffffff;

const BED_POSE = { headZ: 0.17 };
/**
 * 卧室里 sofa 锚点 = 坐在床长边上（床是真正的长床，不能沿用客厅沙发的坐点）。
 * seat.z 比床沿靠里 0.27m，与沙发坐深一致；床沿 = headZ + BED.halfW。
 */
export const BED_ANCHOR = {
  approach: { x: 0.32, z: 1.40 },
  stand: { x: -1.00, z: BED_POSE.headZ + BED.halfW + 0.45 },
  seat: { x: -1.00, z: BED_POSE.headZ + BED.halfW - 0.27 },
  yaw: 0.0,
  isSeated: true,
  lookTarget: [0.75, 0.98, 2.40]
};

/** 床占地（含床尾板），走路规划按它绕行 */
export const BED_FOOTPRINT = { x: -2.53 + (BED.length + 0.05) / 2, z: BED_POSE.headZ, halfW: (BED.length + 0.05) / 2, halfD: BED.halfW + 0.04 };

/** 大床床尾伸到 x≈-0.06，卧室的过道中点、窗边绕行点和地毯站位都要比客厅靠右 */
export const BEDROOM_HUB = { x: 0.50, z: -0.10 };
export const BEDROOM_WINDOW_APPROACH = { x: 0.30, z: -0.96 };
export const BEDROOM_RUG_SPOT = { x: 0.62, z: 0.78 };

function addNightStand(b, slab) {
  const heart = heartGeometry();
  b.hot('lamp', () => {
    b.add('paint', slab(0.36, 0.32, 0.36, 0.04), CREAM, [0, 0.08, 0]);
    b.add('paint', slab(0.40, 0.36, 0.024, 0.05), 0xfff1f6, [0, 0.455, 0]);
    b.add('gold', slab(0.405, 0.365, 0.006, 0.05), W, [0, 0.448, 0]);
    for (const y of [0.115, 0.285]) {
      b.add('paint', slab(0.29, 0.012, 0.13, 0.005), PINK, [0, y, 0.172]);
      b.add('gold', heart, W, [0, y + 0.07, 0.186], [0, 0, 0], [0.016, 0.015, 0.014]);
    }
    for (const [x, z] of [[-0.14, -0.12], [0.14, -0.12], [-0.14, 0.12], [0.14, 0.12]]) {
      b.add('gold', new THREE.CylinderGeometry(0.014, 0.009, 0.08, 8), W, [x, 0.04, z]);
    }
    // 云朵灯座、小闹钟、牛奶杯
    for (const [x, y, r] of [[-0.05, 0.505, 0.036], [0, 0.515, 0.046], [0.05, 0.505, 0.036]]) b.add('plush', UNIT.ball, W, [x - 0.05, y, -0.04], [0, 0, 0], [r, r * 0.8, r]);
    b.add('paint', UNIT.cyl, DEEP_PINK, [0.115, 0.525, 0.05], [Math.PI * 0.5, 0, 0], [0.042, 0.032, 0.042]);
    b.add('paint', UNIT.cyl, CREAM, [0.115, 0.525, 0.067], [Math.PI * 0.5, 0, 0], [0.033, 0.004, 0.033]);
    b.add('paint', UNIT.box, 0x5a4668, [0.115, 0.535, 0.071], [0, 0, 0], [0.003, 0.022, 0.002]);
    b.add('paint', UNIT.box, 0x5a4668, [0.123, 0.525, 0.071], [0, 0, 0], [0.016, 0.003, 0.002]);
    for (const s of [-1, 1]) b.add('gold', UNIT.bead, W, [0.115 + s * 0.026, 0.568, 0.05], [0, 0, 0], [0.016, 0.013, 0.013]);
  });
}

function addWardrobe(b, slab) {
  const heart = heartGeometry();
  b.add('paint', slab(1.02, 0.46, 1.72, 0.035), CREAM, [0, 0.08, 0]);
  b.add('paint', slab(1.10, 0.52, 0.05, 0.03), 0xfff1f6, [0, 1.80, 0]);
  b.add('gold', slab(1.105, 0.525, 0.008, 0.03), W, [0, 1.795, 0]);
  b.add('paint', catBoardGeometry(0.98, 0.05, 0.17, 0.11, 0.04), CREAM, [0, 1.85, 0.19]);
  b.add('gold', heart, W, [0, 1.925, 0.225], [0, 0, 0], [0.036, 0.033, 0.03]);
  for (const s of [-1, 1]) {
    b.add('paint', UNIT.cone, PINK, [s * 0.40, 1.972, 0.222], [0, 0, -s * 0.14], [0.042, 0.09, 0.010]);
    // 双开门：粉面板 + 金线框 + 蕾丝窗纱 + 小蝴蝶结把手
    b.add('paint', slab(0.45, 0.03, 1.20, 0.01), PINK, [s * 0.245, 0.54, 0.235]);
    b.add('paint', slab(0.34, 0.012, 0.68, 0.005), 0xfff5f9, [s * 0.245, 0.98, 0.252]);
    b.add('paint', slab(0.34, 0.012, 0.28, 0.005), 0xfff5f9, [s * 0.245, 0.61, 0.252]);
    for (const [y, h] of [[1.32, 0.68], [0.75, 0.28]]) {
      for (const sx of [-1, 1]) b.add('gold', UNIT.box, W, [s * 0.245 + sx * 0.178, y, 0.262], [0, 0, 0], [0.006, h + 0.02, 0.006]);
      for (const sy of [-1, 1]) b.add('gold', UNIT.box, W, [s * 0.245, y + sy * (h * 0.5 + 0.008), 0.262], [0, 0, 0], [0.36, 0.006, 0.006]);
    }
    for (let i = 0; i < 6; i++) {
      b.add('paint', heart, i % 2 ? LILAC : PINK, [s * 0.245 + (i % 2 ? 0.07 : -0.07), 1.07 + i * 0.105, 0.262], [0, 0, 0], [0.024, 0.022, 0.010]);
    }
    addBow(b, 'fabric', DEEP_PINK, 0xffe2a0, [s * 0.245, 0.765, 0.272], null, 0.062);
    b.add('gold', UNIT.ball, W, [s * 0.040, 1.12, 0.268], [0, 0, 0], [0.012, 0.045, 0.012]);
    b.add('gold', heart, W, [s * 0.23, 0.31, 0.262], [0, 0, 0], [0.022, 0.02, 0.018]);
  }
  b.add('paint', slab(0.94, 0.03, 0.34, 0.01), PINK, [0, 0.14, 0.235]);
  // 柜边与柜底灯带，和电竞角呼应
  neonPath(b, 'A', [[-0.522, 0.10, 0.215], [-0.522, 1.76, 0.215]], 0.006);
  neonPath(b, 'B', [[0.522, 0.10, 0.215], [0.522, 1.76, 0.215]], 0.006);
  neonPath(b, 'A', [[-0.46, 0.066, 0.225], [0.46, 0.066, 0.225]], 0.006);
  // 柜顶帽盒与小猫玩偶（在猫耳饰板后探头）
  b.add('paint', UNIT.cyl, LILAC, [-0.26, 1.935, -0.06], [0, 0, 0], [0.14, 0.16, 0.14]);
  b.add('paint', UNIT.cyl, CREAM, [-0.26, 2.025, -0.06], [0, 0, 0], [0.148, 0.035, 0.148]);
  addBow(b, 'fabric', DEEP_PINK, 0xffe2a0, [-0.26, 2.065, -0.02], [-0.5, 0, 0], 0.07);
  addPlush(b, 'cat', { fur: 0xfffaf2, inner: 0xffc6d9, bow: 0x9fc8f0 }, [0.22, 1.85, -0.03], 0, 0.36);
}

/** 软乎乎的角落：大熊坐垫 + 玩具筐，放在床左侧墙角，离走位路线 0.6m 以上 */
function addPlushCorner(b) {
  b.add('fabric', UNIT.ball, LILAC, [0, 0.055, 0], [0, 0, 0], [0.30, 0.075, 0.28]);
  addPlush(b, 'bear', { fur: 0xf3d3b2, inner: 0xfff3e2, bow: DEEP_PINK }, [0, 0.08, -0.02], 0, 0.62);
  addPlush(b, 'bunny', { fur: 0xffdbe8, inner: 0xfff4f8, bow: 0xb79df2 }, [-0.30, 0.02, 0.14], 0.2, 0.36);
}

function addShelfAndMoon(b, { slab, leftX }) {
  const star = starGeometry();
  // 左墙：弯月夜灯 + 垂星，下方小层板摆书和玩偶
  b.at([leftX + 0.05, 0, 1.66], [0, Math.PI * 0.5, 0], 1, () => {
    b.add('glowA', crescentGeometry(), 0xffe3a0, [0, 2.02, 0], [0, 0, -0.5], [0.20, 0.20, 0.10]);
    for (const [x, len, r] of [[-0.13, 0.30, 0.028], [0.02, 0.40, 0.036], [0.16, 0.24, 0.026]]) {
      b.add('gold', UNIT.cyl, W, [x, 1.90 - len * 0.5, 0.01], [0, 0, 0], [0.0022, len, 0.0022]);
      b.add('glowB', star, 0xfff0bc, [x, 1.90 - len, 0.01], [0, 0, 0], [r, r, r * 0.8]);
    }
    b.add('paint', slab(0.84, 0.19, 0.028, 0.03), CREAM, [0, 1.22, 0.09]);
    b.add('cloth', ruffleGeometry([[-0.42, -0.01], [-0.42, 0.19], [0.42, 0.19], [0.42, -0.01]], 1.235, 1.17, { amp: 0.006, pitch: 0.07, scallop: 0.02 }), PINK);
    const books = [0xc9b4f2, 0xffc6d9, 0xfff0dc, 0xa8d8c9, 0xf7a8c0];
    books.forEach((c, i) => b.add('paint', UNIT.box, c, [-0.34 + i * 0.04, 1.25 + 0.075 + (i % 3) * 0.009, 0.09], [0, 0, i === 4 ? -0.16 : 0], [0.032, 0.15 + (i % 3) * 0.018, 0.115]));
    addPlush(b, 'cat', { fur: 0xffcfe0, inner: 0xfff4f8, bow: 0xb79df2 }, [0.02, 1.25, 0.08], 0, 0.21);
    b.add('paint', new THREE.CylinderGeometry(0.045, 0.034, 0.075, 14), 0xffffff, [0.27, 1.288, 0.09]);
    for (let i = 0; i < 9; i++) b.add('fabric', UNIT.bead, i % 2 ? 0x86c79a : 0xa5dab0, [0.27 + Math.cos(i * 2.4) * 0.034, 1.345 + (i % 3) * 0.018, 0.09 + Math.sin(i * 2.4) * 0.034], [0, 0, 0], 0.024);
  });
}

function addWindowDressing(b, { backZ }) {
  const heart = heartGeometry();
  // 窗帘盒荷叶帘头 + 两侧系带蝴蝶结（原白纱帘与客厅共用，不改动）
  b.add('cloth', ruffleGeometry([[-1.27, backZ + 0.135], [1.33, backZ + 0.135]], 2.50, 2.27, { amp: 0.018, pitch: 0.13, scallop: 0.055, flare: 0.012 }), PINK);
  b.add('cloth', ruffleGeometry([[-1.27, backZ + 0.150], [1.33, backZ + 0.150]], 2.51, 2.41, { amp: 0.014, pitch: 0.10, scallop: 0.02, flare: 0.012 }), CREAM);
  for (const x of [-1.09, 1.15]) {
    b.add('cloth', ruffleGeometry([[x - 0.17, backZ + 0.165], [x + 0.17, backZ + 0.165]], 1.25, 1.19, { amp: 0.004, pitch: 0.08, scallop: 0.008, flare: 0 }), PINK);
    addBow(b, 'fabric', DEEP_PINK, 0xffe2a0, [x, 1.22, backZ + 0.20], null, 0.10);
  }
  // 窗台小摆件
  b.add('paint', heart, DEEP_PINK, [-0.70, 0.645, backZ + 0.12], [0, 0.3, 0], [0.045, 0.042, 0.05]);
  addPlush(b, 'bunny', { fur: 0xfff7ee, inner: 0xffd3e2, bow: 0x9fc8f0 }, [-0.50, 0.59, backZ + 0.13], 0.1, 0.22);
}

function addWallStars(b, { leftX, backZ }) {
  const star = starGeometry(0.1);
  for (let i = 0; i < 26; i++) {
    const r = 0.018 + (i % 3) * 0.008;
    // 低差异序列撒点，保证均匀又不呆板
    const u = (i * 0.618) % 1;
    const v = (i * 0.755) % 1;
    b.add('gold', star, W, [leftX + 0.006, 1.15 + v * 1.75, -1.75 + u * 3.7], [0, Math.PI * 0.5, i], [r, r, 0.012]);
    b.add('gold', star, W, [2.65 + u * 1.85, 1.0 + v * 1.9, backZ + 0.006], [0, 0, i], [r, r, 0.012]);
  }
}

function addArtFrames(b, { slab }) {
  // 右墙三联画 + 下方矮柜玩偶（局部 z=0 为墙面，朝房间内）
  [[-0.48, 1.58], [0, 1.66], [0.48, 1.58]].forEach(([x, y], i) => {
    b.add('paint', UNIT.box, i === 1 ? PINK : CREAM, [x, y, 0.02], [0, 0, 0], [0.38, 0.47, 0.03]);
    const art = new THREE.PlaneGeometry(0.31, 0.39);
    for (let k = 0; k < 4; k++) art.attributes.uv.setX(k, (i + art.attributes.uv.getX(k)) / 3);
    b.add('art', art, W, [x, y, 0.037]);
    addBow(b, 'fabric', DEEP_PINK, 0xffe2a0, [x, y + 0.25, 0.045], null, 0.042);
  });
  b.at([0, 0, 0.24], null, 1, () => {
    b.add('paint', slab(1.10, 0.34, 0.46, 0.03), CREAM, [0, 0.07, 0]);
    b.add('paint', slab(1.16, 0.38, 0.03, 0.03), 0xfff1f6, [0, 0.54, 0]);
    for (const x of [-0.36, 0, 0.36]) {
      b.add('paint', slab(0.32, 0.014, 0.36, 0.005), x ? PINK : LILAC, [x, 0.12, 0.176]);
      b.add('gold', heartGeometry(), W, [x, 0.36, 0.19], [0, 0, 0], [0.02, 0.018, 0.016]);
    }
    addPlush(b, 'bunny', { fur: 0xe9dcff, inner: 0xffffff, bow: DEEP_PINK }, [-0.34, 0.57, 0], 0.15, 0.40);
    addPlush(b, 'bear', { fur: 0xfff0dc, inner: 0xffd3e2, bow: 0x9fc8f0 }, [0.02, 0.57, 0], 0, 0.34);
    addPlush(b, 'cat', { fur: 0xffc9dc, inner: 0xffffff, bow: 0xb79df2 }, [0.36, 0.57, 0], -0.2, 0.38);
  });
}

export function buildBedroomDecorGroup(deps) {
  const {
    animeFurnitureToonGrad, softArchToonGrad, animeFabricTex,
    createRoundedSlabGeometry: slab, createPlushPillowGeometry: pillow, createContactDecal,
    DESK_TOP_Y, DESK_CENTER, DESK_SEAT, DESK_YAW, backZ, leftX
  } = deps;

  const group = new THREE.Group();
  group.name = 'BedroomExclusiveScene';
  group.visible = false;

  const toon = (extra) => new THREE.MeshToonMaterial({ vertexColors: true, gradientMap: animeFurnitureToonGrad, ...extra });
  const glowA = new THREE.MeshBasicMaterial({ vertexColors: true, color: 0xffe2a0 });
  const glowB = new THREE.MeshBasicMaterial({ vertexColors: true, color: 0xffe2a0 });
  const quiltTex = createQuiltTexture() || animeFabricTex;
  const materials = {
    ...createGamingMaterials(),
    paint: { mat: toon() },
    fabric: { mat: toon({ map: animeFabricTex }) },
    plush: { mat: toon({ map: animeFabricTex }), outline: 0.0026 },
    quilt: { mat: toon({ map: quiltTex }) },
    quiltHang: { mat: toon({ map: quiltTex, side: THREE.DoubleSide }) },
    cloth: { mat: toon({ map: animeFabricTex, side: THREE.DoubleSide }) },
    clothSoft: { mat: toon({ map: animeFabricTex, side: THREE.DoubleSide }), shadow: 'none' }, // 高处布件不投影，免得墙上一大块黑影
    sheer: {
      mat: toon({ gradientMap: softArchToonGrad, transparent: true, opacity: 0.56, side: THREE.DoubleSide, depthWrite: false }),
      shadow: 'none'
    },
    gold: { mat: toon({ color: 0xf7d58e, emissive: 0x5a3f12, emissiveIntensity: 0.35 }), shadow: 'receiverOnly' },
    mirror: { mat: new THREE.MeshStandardMaterial({ color: 0xe8f2ff, roughness: 0.14, metalness: 0.22, emissive: 0xdbe9ff, emissiveIntensity: 0.22 }), shadow: 'none' },
    art: { mat: toon({ map: createArtAtlasTexture() || animeFabricTex, gradientMap: softArchToonGrad }), shadow: 'receiverOnly' },
    glowA: { mat: glowA, shadow: 'none' },
    glowB: { mat: glowB, shadow: 'none' }
  };
  const b = createBatcher(materials);

  // 1. 大猫爪绒毯
  const rugTex = createPawRugTexture();
  if (rugTex) {
    const rug = new THREE.Mesh(
      new THREE.PlaneGeometry(2.35, 2.2),
      new THREE.MeshToonMaterial({ map: rugTex, gradientMap: softArchToonGrad, transparent: true, depthWrite: false })
    );
    rug.rotation.x = -Math.PI * 0.5;
    rug.position.set(1.00, 0.005, 1.18);
    rug.userData.shadowRole = 'receiverOnly';
    group.add(rug);
  }

  const loose = { pals: createBatcher(materials), pillow: createBatcher(materials), quilt: createBatcher(materials) };
  // 2. 公主床：床头贴左墙，床身沿 +X 伸进房间
  b.at([leftX + 0.02, 0, BED_POSE.headZ], [0, Math.PI * 0.5, 0], 1, () => addPrincessBed(b, { slab, pillow, loose }));
  const looseRoot = new THREE.Group();
  looseRoot.position.set(leftX + 0.02, 0, BED_POSE.headZ);
  looseRoot.rotation.y = Math.PI * 0.5;
  const palsGroup = new THREE.Group();
  const pillowGroup = new THREE.Group();
  pillowGroup.position.set(...PILLOW_HOME.pos);
  pillowGroup.rotation.x = PILLOW_HOME.rotX;
  const quiltGroup = new THREE.Group();
  loose.quilt.build(quiltGroup);
  loose.pals.build(palsGroup);
  loose.pillow.build(pillowGroup);
  looseRoot.add(palsGroup, pillowGroup, quiltGroup);
  group.add(looseRoot);
  const sleep = createBedroomSleep({
    parent: group,
    materials,
    seat: BED_ANCHOR.seat,
    lieZ: BED_POSE.headZ - PILLOW_HOME.pos[0],
    headX: -2.02,
    footX: leftX + 0.02 + BED.length - 0.06,
    nearZ: BED_POSE.headZ + BED.halfW + 0.004,
    farZ: BED_POSE.headZ - BED.halfW,
    pals: palsGroup,
    pillow: pillowGroup,
    quilt: quiltGroup
  });
  // 床底灯带：长边粉、床尾青
  const bedEdge = BED_POSE.headZ + BED.halfW - 0.012;
  const footX = leftX + 0.02 + BED.length + 0.034;
  neonPath(b, 'A', [[leftX + 0.16, 0.030, bedEdge], [footX - 0.08, 0.030, bedEdge]], 0.007);
  neonPath(b, 'B', [[footX, 0.075, BED_POSE.headZ + BED.halfW - 0.04], [footX, 0.075, BED_POSE.headZ - BED.halfW + 0.04]], 0.007);
  const bedDecal = createContactDecal(1.42, 1.02, 0.26);
  bedDecal.position.x = leftX + 0.02 + BED.length * 0.5;
  bedDecal.position.z = BED_POSE.headZ;
  group.add(bedDecal);

  // 3. 床里侧床头柜 + 月球夜灯（发光体不投影，防墙面黑影）
  const standPos = [-2.26, 0, BED_POSE.headZ - BED.halfW - 0.30];
  b.at(standPos, [0, 0.95, 0], 1, () => addNightStand(b, slab));
  const nightLampOrbMat = new THREE.MeshStandardMaterial({ color: 0xfff4d6, emissive: 0xffca72, emissiveIntensity: 0.92, roughness: 0.35 });
  const orb = new THREE.Mesh(new THREE.SphereGeometry(0.085, 20, 16), nightLampOrbMat);
  orb.position.set(standPos[0] - 0.02, 0.61, standPos[2] - 0.01);
  orb.userData.shadowRole = 'none';
  orb.userData.interactTarget = 'lamp';
  group.add(orb);
  const nightLampLight = new THREE.PointLight(0xffcf84, 0.85, 3.0, 1.5);
  nightLampLight.position.set(standPos[0] + 0.05, 0.74, standPos[2] + 0.12);
  group.add(nightLampLight);

  // 4. 赛博电竞桌与电竞椅
  const deskGroup = new THREE.Group();
  deskGroup.position.set(DESK_CENTER.x, 0, DESK_CENTER.z);
  deskGroup.rotation.y = DESK_YAW;
  group.add(deskGroup);
  const vlShadeMat = new THREE.MeshStandardMaterial({ color: 0xf3ebff, emissive: 0xff9be0, emissiveIntensity: 0.85, roughness: 0.4 });
  let gaming = null;
  b.at([DESK_CENTER.x, 0, DESK_CENTER.z], [0, DESK_YAW, 0], 1, () => {
    gaming = addGamingDesk(b, { topY: DESK_TOP_Y, parent: deskGroup, materials, lightBarMat: vlShadeMat });
  });
  b.at([DESK_SEAT.x, 0, DESK_SEAT.z], [0, DESK_YAW, 0], 1, () => addGamingChair(b));
  deskGroup.add(createContactDecal(0.68, 0.38, 0.25));
  const deskLampLight = new THREE.PointLight(0xd8a0ff, 0.78, 2.6, 1.5); // 屏幕映在她脸上的紫光
  deskLampLight.position.set(-0.05, DESK_TOP_Y + 0.40, -0.04);
  deskGroup.add(deskLampLight);

  // 5. 衣柜、玩偶角、墙面与窗边
  b.at([3.52, 0, backZ + 0.28], null, 1, () => addWardrobe(b, slab));
  b.at([-2.02, 0, 1.52], [0, 0.85, 0], 1, () => addPlushCorner(b));
  addShelfAndMoon(b, { slab, leftX });
  addWindowDressing(b, { backZ });
  addWallStars(b, { leftX, backZ });
  b.at([4.60, 0, -0.45], [0, -Math.PI * 0.5, 0], 1, () => addArtFrames(b, { slab }));
  b.at([2.10, 1.27, backZ + 0.002], null, 1, () => addNeonWall(b));
  b.build(group);

  let glowLevel = 1.0;
  /** 两组灯珠交替呼吸；关灯时压暗但不熄灭 */
  function updateGlow(simTime, dtSec, lampOn) {
    glowLevel += ((lampOn ? 1.0 : 0.42) - glowLevel) * Math.min(1.0, dtSec * 6.0);
    glowA.color.setHex(0xffe2a0).multiplyScalar(glowLevel * (0.88 + 0.12 * Math.sin(simTime * 1.7)));
    glowB.color.setHex(0xffd3b0).multiplyScalar(glowLevel * (0.88 - 0.12 * Math.sin(simTime * 1.7)));
    gaming.update(simTime, dtSec, glowLevel);
  }

  return { group, nightLampLight, deskLampLight, nightLampOrbMat, vlShadeMat, updateGlow, gamingKeyboard: gaming.keyboard, sleep };
}
