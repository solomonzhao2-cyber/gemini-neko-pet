// =========================================================================
// 客厅装配入口（奶油杏色 + 原木的暖调小窝）。锚点、坐高、桌高都由 vrm_room.js 给定，与卧室家具组互斥显隐。
// 零件经 vrm_bedroom_kit.js 合批，新增小物请走 batcher，别逐个 new Mesh。
// =========================================================================
import * as THREE from 'three';
import { UNIT, addBow, addPaw, addPlush, createBatcher, crescentGeometry, ruffleGeometry, starGeometry, puff } from './vrm_bedroom_kit.js';
import { PHOTO_COLS, PHOTO_ROWS, createCatFaceRugTexture, createHearthGlowTexture, createPhotoAtlasTexture, createTvScreenTexture } from './vrm_living_textures.js';
import {
  CARAMEL, CREAM, DARK_WOOD, PEACH, ROSE, SAGE, WOOD,
  addBookcase, addBooks, addCatTree, addFireplace, addMediaCabinet, addPawMug, addPotPlant, addSofa, addDeskChair, addTableShell, addTableTop
} from './vrm_living_furniture.js';

const W = 0xffffff;
const BEANBAG = { x: 2.20, z: 1.38 };
const MEDIA_X = 3.23;
const HEARTH_Z = 0.42;

function photoGeometry(i, w, h) {
  const geo = new THREE.PlaneGeometry(w, h);
  const uv = geo.attributes.uv;
  for (let k = 0; k < 4; k++) {
    uv.setXY(k, ((i % PHOTO_COLS) + uv.getX(k)) / PHOTO_COLS, (PHOTO_ROWS - 1 - Math.floor(i / PHOTO_COLS) + uv.getY(k)) / PHOTO_ROWS);
  }
  return geo;
}

function addFrame(b, i, x, y, w, h, color) {
  b.add('frame', UNIT.box, color, [x, y, 0.014], [0, 0, 0], [w + 0.055, h + 0.055, 0.028]);
  b.add('frame', UNIT.box, W, [x, y, 0.029], [0, 0, 0], [w + 0.022, h + 0.022, 0.003]);
  b.add('photo', photoGeometry(i, w, h), W, [x, y, 0.032]);
}

/** 照片墙：局部 z=0 为墙面，+x 指向卧室门一侧；中间大画由调用方单独挂 */
function addPhotoWall(b) {
  addFrame(b, 0, 0.42, 1.98, 0.22, 0.275, CARAMEL);
  addFrame(b, 2, 0.42, 1.56, 0.22, 0.275, CREAM);
  addFrame(b, 6, -0.80, 2.02, 0.28, 0.35, PEACH);
  addFrame(b, 5, -0.80, 1.52, 0.26, 0.325, WOOD);
  addFrame(b, 7, -1.22, 1.86, 0.22, 0.275, SAGE);
  addFrame(b, 9, -1.22, 1.46, 0.20, 0.25, CARAMEL);
  addPaw(b, 'frame', ROSE, [0.74, 1.84, 0.008], [0, 0, -0.3], 0.052);
  addPaw(b, 'frame', ROSE, [0.90, 2.02, 0.008], [0, 0, -0.3], 0.042);
  // 一串灯绳夹着拍立得
  const sag = (t) => 2.62 - Math.sin(t * Math.PI) * 0.16;
  const at = (t) => [-1.55 + t * 3.05, sag(t), 0.030];
  const wire = new THREE.CatmullRomCurve3(Array.from({ length: 13 }, (_, i) => new THREE.Vector3(...at(i / 12))));
  b.add('frame', new THREE.TubeGeometry(wire, 40, 0.004, 5), DARK_WOOD);
  for (let i = 0; i <= 12; i++) {
    const [x, y, z] = at(i / 12);
    b.add(i % 2 ? 'glowA' : 'glowB', UNIT.bead, 0xffe7b0, [x, y - 0.018, z + 0.006], [0, 0, 0], [0.016, 0.021, 0.016]);
  }
  [[0.21, 1], [0.38, 8], [0.62, 3], [0.79, 4]].forEach(([t, i], k) => {
    const [x, y] = at(t);
    b.at([x, y - 0.105, 0.026], [0, 0, k % 2 ? 0.07 : -0.06], 1, () => {
      b.add('frame', UNIT.box, W, [0, 0, 0], [0, 0, 0], [0.145, 0.180, 0.004]);
      b.add('photo', photoGeometry(i, 0.122, 0.130), W, [0, 0.014, 0.0035]);
      b.add('frame', UNIT.box, CARAMEL, [0, 0.092, 0.004], [0, 0, 0], [0.012, 0.030, 0.010]);
    });
  });
}

function addWindowDressing(b, { backZ }) {
  b.add('clothSoft', ruffleGeometry([[-1.27, backZ + 0.135], [1.33, backZ + 0.135]], 2.445, 2.22, { amp: 0.018, pitch: 0.15, scallop: 0.05, flare: 0.012 }), PEACH);
  b.add('clothSoft', ruffleGeometry([[-1.27, backZ + 0.150], [1.33, backZ + 0.150]], 2.450, 2.36, { amp: 0.014, pitch: 0.11, scallop: 0.02, flare: 0.012 }), CREAM);
  for (const x of [-1.09, 1.15]) {
    b.add('clothSoft', ruffleGeometry([[x - 0.17, backZ + 0.165], [x + 0.17, backZ + 0.165]], 1.25, 1.19, { amp: 0.004, pitch: 0.08, scallop: 0.008, flare: 0 }), PEACH);
    addBow(b, 'fabric', ROSE, 0xffe2a0, [x, 1.22, backZ + 0.20], null, 0.105);
  }
  // 窗台：坐垫、看风景的小猫、一杯茶
  b.add('fabric', puff(0.62, 0.045, 0.19, 0.022), PEACH, [0.42, 0.612, backZ + 0.10]);
  addPlush(b, 'cat', { fur: 0xfffaf0, inner: 0xffd9cf, bow: 0xe58f86 }, [0.44, 0.630, backZ + 0.10], 0.12, 0.25);
  addPotPlant(b, [-0.42, 0.592, backZ + 0.12], 0.9, CREAM, 0.7);
}

/** 沙发左手边：毛线篮和懒洋洋的大猫靠枕 */
function addYarnCorner(b) {
  b.add('fabric', puff(0.62, 0.17, 0.52, 0.084), SAGE, [0, 0.085, 0]);
  addPlush(b, 'cat', { fur: 0xf6c08a, inner: 0xfff1df, bow: 0xe58f86 }, [-0.02, 0.150, -0.04], 0, 0.56);
  b.at([0.40, 0, 0.16], null, 1, () => {
    b.add('wood', new THREE.CylinderGeometry(0.135, 0.105, 0.17, 18), 0xe6c79f, [0, 0.085, 0]);
    for (const y of [0.045, 0.10, 0.165]) b.add('wood', UNIT.cyl, 0xcda276, [0, y, 0], [0, 0, 0], [0.112 + y * 0.17, 0.012, 0.112 + y * 0.17]);
    [[-0.05, 0.19, 0.02, ROSE], [0.052, 0.195, 0.03, 0xf2cf8d], [0.0, 0.205, -0.055, 0x9cc7d8]].forEach(([x, y, z, c]) => b.add('plush', UNIT.ball, c, [x, y, z], [0, 0, 0], 0.058));
  });
}

function addRightSide(b, { slab, backZ, rightX }) {
  // 卧室门上方的猫耳挂钟
  b.at([-1.78, 0.74, backZ + 0.004], null, 1, () => {
    b.add('frame', UNIT.cyl, CARAMEL, [0, 1.95, 0.018], [Math.PI * 0.5, 0, 0], [0.185, 0.036, 0.185]);
    b.add('frame', UNIT.cyl, CREAM, [0, 1.95, 0.034], [Math.PI * 0.5, 0, 0], [0.160, 0.010, 0.160]);
    for (const s of [-1, 1]) b.add('frame', UNIT.cone, CARAMEL, [s * 0.118, 2.128, 0.016], [0, 0, -s * 0.5], [0.062, 0.100, 0.022]);
    for (let i = 0; i < 12; i++) b.add('frame', UNIT.bead, i % 3 ? CARAMEL : ROSE, [Math.sin(i * Math.PI / 6) * 0.132, 1.95 + Math.cos(i * Math.PI / 6) * 0.132, 0.041], [0, 0, 0], i % 3 ? 0.007 : 0.012);
    b.add('frame', UNIT.box, 0x5b4250, [-0.022, 1.982, 0.044], [0, 0, 0.6], [0.010, 0.082, 0.004]);
    b.add('frame', UNIT.box, 0x5b4250, [0.040, 1.973, 0.046], [0, 0, -1.05], [0.007, 0.110, 0.004]);
  });
  // 右墙：猫跳台与相框
  b.at([rightX - 0.012, 0, -0.10], [0, -Math.PI * 0.5, 0], 1, () => {
    [[-0.72, 1.12], [-0.12, 1.46], [0.48, 1.80]].forEach(([x, y], i) => {
      b.add('wood', slab(0.46, 0.22, 0.034, 0.08), WOOD, [x, y, 0.11]);
      b.add('fabric', slab(0.40, 0.18, 0.018, 0.07), i % 2 ? SAGE : PEACH, [x, y + 0.034, 0.11]);
    });
    addPlush(b, 'cat', { fur: 0x6b6076, inner: 0xf3e3d6, bow: 0xf2cf8d }, [-0.12, 1.51, 0.11], 0.1, 0.30);
    addPotPlant(b, [0.48, 1.852, 0.11], 1.3, CREAM, 0.2);
    addFrame(b, 1, -0.74, 1.88, 0.32, 0.40, CARAMEL);
  });
  // 猫耳懒人沙发，和转角沙发围着茶几
  b.at([BEANBAG.x, 0, BEANBAG.z], [0, -1.75, 0], 1, () => {
    b.add('fabric', UNIT.ball, PEACH, [0, 0.20, 0], [0, 0, 0], [0.42, 0.22, 0.42]);
    b.add('fabric', UNIT.ball, PEACH, [0, 0.42, -0.20], [-0.35, 0, 0], [0.34, 0.30, 0.20]);
    b.add('fabric', UNIT.ball, CREAM, [0, 0.345, 0.06], [0.1, 0, 0], [0.27, 0.10, 0.25]);
    for (const s of [-1, 1]) b.add('fabric', UNIT.cone, PEACH, [s * 0.19, 0.71, -0.29], [-0.35, 0, -s * 0.24], [0.085, 0.13, 0.055]);
  });
}

export function buildLivingDecorGroup(deps) {
  const {
    animeFurnitureToonGrad, softArchToonGrad, animeFabricTex, teaDoilyTex, posterTexture,
    createRoundedSlabGeometry: slab, createPlushPillowGeometry: pillow, createContactDecal,
    SOFA_SEAT, SOFA_YAW, TABLE_CENTER, TABLE_TOP_Y, DESK_TOP_Y, DESK_SEAT, DESK_YAW, backZ, leftX, rightX
  } = deps;
  const group = new THREE.Group();
  group.name = 'LivingRoomScene';

  const toon = (extra) => new THREE.MeshToonMaterial({ vertexColors: true, gradientMap: animeFurnitureToonGrad, ...extra });
  const glowA = new THREE.MeshBasicMaterial({ vertexColors: true });
  const glowB = new THREE.MeshBasicMaterial({ vertexColors: true });
  const fireMat = new THREE.MeshBasicMaterial({ vertexColors: true });
  const shadeMat = new THREE.MeshStandardMaterial({
    vertexColors: true, emissive: 0xffca74, emissiveIntensity: 0.72, roughness: 0.48, side: THREE.DoubleSide
  });
  const materials = {
    paint: { mat: toon() },
    // 木纹贴图本身已是木色，这里提亮抵消顶点色叠乘，否则会变成深褐色
    wood: { mat: toon({ map: deps.animeWoodTex, color: new THREE.Color().setRGB(1.18, 1.42, 1.80) }) },
    fabric: { mat: toon({ map: animeFabricTex }) },
    plush: { mat: toon({ map: animeFabricTex }), outline: 0.0024 },
    cloth: { mat: toon({ map: animeFabricTex, side: THREE.DoubleSide }) },
    clothSoft: { mat: toon({ map: animeFabricTex, side: THREE.DoubleSide }), shadow: 'none' }, // 高处布件不投影，免得墙上一大块黑影
    gold: { mat: toon({ color: 0xf7d58e, emissive: 0x5a3f12, emissiveIntensity: 0.35 }), shadow: 'receiverOnly' },
    frame: { mat: toon({ gradientMap: softArchToonGrad }), shadow: 'receiverOnly' },
    photo: { mat: toon({ map: createPhotoAtlasTexture() || animeFabricTex, gradientMap: softArchToonGrad }), shadow: 'receiverOnly' },
    glass: { mat: toon({ transparent: true, opacity: 0.38, depthWrite: false }), shadow: 'none' },
    shade: { mat: shadeMat, shadow: 'none' }, // 发光灯罩不投影，否则墙上一大块黑影
    glowA: { mat: glowA, shadow: 'none' },
    glowB: { mat: glowB, shadow: 'none' },
    fire: { mat: fireMat, shadow: 'none' }
  };
  const b = createBatcher(materials);

  // 1. 大猫脸地毯
  const rugTex = createCatFaceRugTexture();
  if (rugTex) {
    const rug = new THREE.Mesh(
      new THREE.PlaneGeometry(3.30, 2.40),
      new THREE.MeshToonMaterial({ map: rugTex, gradientMap: softArchToonGrad, transparent: true, depthWrite: false })
    );
    rug.rotation.x = -Math.PI * 0.5;
    rug.position.set(0.10, 0.005, 0.92);
    rug.userData.shadowRole = 'receiverOnly';
    group.add(rug);
  }

  // 2. 沙发、茶几、圆凳（位置就是走路与坐姿锚点，不能挪）
  b.at([SOFA_SEAT.x, 0, SOFA_SEAT.z], [0, SOFA_YAW, 0], 1, () => addSofa(b, { pillow }));
  b.at([DESK_SEAT.x, 0, DESK_SEAT.z], [0, DESK_YAW, 0], 1, () => addDeskChair(b));
  const tableGroup = new THREE.Group();
  tableGroup.name = 'CoffeeTableRoot';
  tableGroup.position.set(TABLE_CENTER.x, 0, TABLE_CENTER.z);
  tableGroup.rotation.y = SOFA_YAW;
  const tableShellGroup = new THREE.Group(); // 可选外置 GLB 只换外壳，桌面小物保留
  tableShellGroup.name = 'CoffeeTableShell';
  const tb = createBatcher(materials);
  addTableShell(tb, { slab });
  tb.build(tableShellGroup);
  addTableTop(tb, TABLE_TOP_Y);
  tb.build(tableGroup);
  tableGroup.add(tableShellGroup);
  if (teaDoilyTex) {
    const doily = new THREE.Mesh(
      new THREE.PlaneGeometry(0.80, 0.40),
      new THREE.MeshToonMaterial({ map: teaDoilyTex, gradientMap: softArchToonGrad, transparent: true, opacity: 0.94, depthWrite: false })
    );
    doily.rotation.x = -Math.PI * 0.5;
    doily.position.y = TABLE_TOP_Y + 0.002;
    doily.userData.shadowRole = 'receiverOnly';
    tableGroup.add(doily);
  }
  tableGroup.add(createContactDecal(0.54, 0.32, 0.24));
  group.add(tableGroup);

  const decal = (x, z, rx, rz, yaw = 0) => {
    const holder = new THREE.Group();
    holder.position.set(x, 0, z);
    holder.rotation.y = yaw;
    holder.add(createContactDecal(rx, rz, 0.26));
    group.add(holder);
  };
  decal(SOFA_SEAT.x, SOFA_SEAT.z, 1.18, 0.47, SOFA_YAW);
  decal(SOFA_SEAT.x - 0.70, SOFA_SEAT.z + 0.62, 0.44, 0.52);
  decal(DESK_SEAT.x, DESK_SEAT.z, 0.24, 0.24);

  // 3. 窗边猫爬架、整面书墙、懒人沙发
  b.at([-0.88, 0, backZ + 0.36], [0, 0.18, 0], 1, () => addCatTree(b, { slab }));
  decal(-0.88, backZ + 0.36, 0.36, 0.30);
  b.at([1.94, 0, backZ + 0.26], null, 1, () => addBookcase(b, { slab }));
  decal(1.94, backZ + 0.26, 0.58, 0.25);
  addRightSide(b, { slab, backZ, rightX });
  let screen = null;
  b.at([MEDIA_X, 0, backZ + 0.26], null, 1, () => { screen = addMediaCabinet(b, { slab }); });
  const tvTex = createTvScreenTexture();
  if (tvTex) {
    const tv = new THREE.Mesh(new THREE.PlaneGeometry(...screen.size), new THREE.MeshBasicMaterial({ map: tvTex, color: 0xd8d2cc }));
    tv.position.set(MEDIA_X + screen.pos[0], screen.pos[1], backZ + 0.26 + screen.pos[2]);
    tv.userData.shadowRole = 'none';
    group.add(tv);
  }
  decal(MEDIA_X, backZ + 0.26, 0.82, 0.25);
  decal(BEANBAG.x, BEANBAG.z, 0.50, 0.50);

  // 4. 左墙：猫耳壁炉，上方猫咪弯月大挂画 + 照片墙
  b.at([leftX + 0.004, 0, HEARTH_Z], [0, Math.PI * 0.5, 0], 1, () => {
    addFireplace(b, { slab });
    b.at([0.18, 0.06, 0], null, 1, () => {
      b.add('frame', UNIT.box, WOOD, [-0.18, 1.74, 0.019], [0, 0, 0], [0.76, 0.98, 0.038]);
      addPhotoWall(b);
    });
  });
  decal(leftX + 0.30, HEARTH_Z, 0.34, 0.80);
  // 炉火照亮沙发一侧，关掉台灯也有暖意；地板上再叠一层柔光贴片
  const hearthLight = new THREE.PointLight(0xff9450, 1.1, 4.6, 1.3);
  hearthLight.position.set(leftX + 0.75, 0.62, HEARTH_Z);
  group.add(hearthLight);
  const hearthTex = createHearthGlowTexture();
  const hearthMat = new THREE.MeshBasicMaterial({ map: hearthTex, color: 0xff9a4a, transparent: true, opacity: 0.4, depthWrite: false, blending: THREE.AdditiveBlending });
  if (hearthTex) {
    const glow = new THREE.Mesh(new THREE.PlaneGeometry(1.9, 2.1), hearthMat);
    glow.rotation.x = -Math.PI * 0.5;
    glow.position.set(leftX + 1.00, 0.012, HEARTH_Z);
    glow.userData.shadowRole = 'none';
    group.add(glow);
  }
  const poster = new THREE.Mesh(
    new THREE.PlaneGeometry(0.68, 0.90),
    new THREE.MeshLambertMaterial({ map: posterTexture, emissive: 0xffffff, emissiveMap: posterTexture, emissiveIntensity: 0.08 })
  );
  poster.rotation.y = Math.PI * 0.5;
  poster.position.set(leftX + 0.046, 1.80, HEARTH_Z);
  poster.userData.shadowRole = 'receiverOnly';
  group.add(poster);
  b.at([-1.92, 0, 1.78], [0, 0.95, 0], 1, () => addYarnCorner(b));
  decal(-1.92, 1.78, 0.42, 0.36, 0.95);

  // 5. 窗边布置与猫耳落地灯
  addWindowDressing(b, { backZ });
  const lampPos = [-1.86, 0, -0.62];
  b.at(lampPos, null, 1, () => b.hot('lamp', () => {
    b.add('wood', new THREE.CylinderGeometry(0.13, 0.155, 0.034, 24), WOOD, [0, 0.017, 0]);
    b.add('wood', new THREE.CylinderGeometry(0.014, 0.017, 1.44, 10), WOOD, [0, 0.75, 0]);
    b.add('shade', new THREE.CylinderGeometry(0.12, 0.20, 0.25, 24, 1, true), 0xfff3d8, [0, 1.54, 0]);
    b.add('clothSoft', ruffleGeometry(Array.from({ length: 33 }, (_, i) => [Math.cos(-i * Math.PI / 16) * 0.198, Math.sin(-i * Math.PI / 16) * 0.198]), 1.425, 1.385, { amp: 0.006, pitch: 0.07, scallop: 0.010 }), PEACH);
    for (const s of [-1, 1]) b.add('shade', UNIT.cone, 0xfff3d8, [s * 0.082, 1.692, 0], [0, 0, -s * 0.28], [0.045, 0.080, 0.028]);
    b.add('gold', UNIT.cyl, W, [0.10, 1.33, 0.10], [0, 0, 0], [0.002, 0.15, 0.002]);
    b.add('gold', starGeometry(), W, [0.10, 1.245, 0.10], [0, 0, 0], [0.018, 0.018, 0.012]);
  }));
  const floorLampLight = new THREE.PointLight(0xffcf82, 0.78, 3.4, 1.4);
  floorLampLight.position.set(lampPos[0] + 0.08, 1.44, lampPos[2] + 0.08);
  group.add(floorLampLight);
  b.build(group);

  let glowLevel = 1.0;
  /** 串灯与星星罐交替呼吸；关灯时压暗但不熄灭 */
  function updateGlow(simTime, dtSec, lampOn) {
    glowLevel += ((lampOn ? 1.0 : 0.72) - glowLevel) * Math.min(1.0, dtSec * 6.0);
    glowA.color.setScalar(glowLevel * (0.90 + 0.10 * Math.sin(simTime * 1.7)));
    glowB.color.setScalar(glowLevel * (0.90 - 0.10 * Math.sin(simTime * 1.7)));
    // 炉火不跟台灯开关，几个不成倍数的慢波叠出火苗忽明忽暗
    const f = 0.88 + 0.07 * Math.sin(simTime * 5.3) + 0.05 * Math.sin(simTime * 8.9 + 1.2);
    fireMat.color.setScalar(f);
    hearthMat.opacity = 0.34 * f;
    hearthLight.intensity = 1.25 * f;
  }

  // 书桌小物（局部坐标系与书桌一致，由 vrm_room.js 挂到桌上）
  const deskProps = new THREE.Group();
  tb.hot('desk', () => {
    tb.add('paint', UNIT.cyl, CREAM, [0.30, DESK_TOP_Y + 0.0025, -0.07], [0, 0, 0], [0.048, 0.005, 0.048]);
    addPawMug(tb, 0xf7bfae, 0xfff4e6, [0.30, DESK_TOP_Y + 0.005, -0.07], 0.2, 1.15);
    tb.add('paint', new THREE.CylinderGeometry(0.030, 0.026, 0.085, 14), SAGE, [0.20, DESK_TOP_Y + 0.0425, 0.17]);
    [[-0.012, 0xf5b5b0, 0.15], [0.004, 0xf2cf8d, -0.05], [0.014, 0x9cc7d8, -0.2]].forEach(([x, c, r]) => {
      tb.add('paint', UNIT.cyl, c, [0.20 + x, DESK_TOP_Y + 0.105, 0.17 + x * 0.4], [0, 0, r], [0.004, 0.09, 0.004]);
    });
  });
  // 加长桌面上的一排书、相框和收音机
  tb.hot('desk', () => {
    tb.at([-0.36, DESK_TOP_Y, 0.28], [0, Math.PI, 0], 0.86, () => addBooks(tb, -0.02, 0, 0, 6, 1, false));
    tb.add('wood', UNIT.box, WOOD, [-0.56, DESK_TOP_Y + 0.07, 0.28], [0, 0, 0], [0.020, 0.14, 0.14]);
    tb.add('paint', puff(0.22, 0.13, 0.10, 0.035), 0xf2a593, [0.36, DESK_TOP_Y + 0.068, 0.29]);
    tb.add('paint', UNIT.cyl, CREAM, [0.31, DESK_TOP_Y + 0.070, 0.342], [Math.PI * 0.5, 0, 0], [0.038, 0.006, 0.038]);
    for (const s of [-1, 1]) tb.add('paint', UNIT.cone, 0xf2a593, [0.36 + s * 0.070, DESK_TOP_Y + 0.148, 0.29], [0, 0, -s * 0.15], [0.026, 0.046, 0.018]);
  });
  tb.hot('lamp', () => {
    tb.add('wood', UNIT.cyl, DARK_WOOD, [-0.22, DESK_TOP_Y + 0.009, 0.17], [0, 0, 0], [0.046, 0.018, 0.034]);
    tb.add('shade', crescentGeometry(), 0xfff3dc, [-0.22, DESK_TOP_Y + 0.072, 0.17], [0, 0, 0.45], [0.056, 0.056, 0.06]);
  });
  tb.build(deskProps);

  return { group, deskProps, tableGroup, tableShellGroup, floorLampLight, shadeMat, updateGlow };
}
