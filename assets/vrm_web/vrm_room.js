import { MOOD_EVERY_SEC, createGameRounds } from './vrm_game_react.js';
import * as THREE from 'three';
import { buildLivingDecorGroup } from './vrm_living.js';
import { buildBedroomDecorGroup, createAllDoorPlaqueTextures } from './vrm_bedroom.js';
import {
  addSoftAnimeOutline,
  buildOrganicPottedPlant,
  createAnimeFabricTexture,
  createAnimeFurnitureWoodTexture,
  createContactDecal,
  createCreamWallTexture,
  createPleatedCurtainGeometry,
  createPlushPillowGeometry,
  createRainShaderMaterial,
  createRoundedSlabGeometry,
  createTeaDoilyTexture,
  createToonGradientTexture,
  createWarmWoodFloorTexture,
  tagInteractive
} from './vrm_room_assets.js';
import {
  BEDROOM_ANCHORS,
  BEDROOM_DESK_CENTER,
  BEDROOM_DESK_SEAT,
  BEDROOM_DESK_YAW,
  DESK_CENTER,
  DESK_SEAT,
  DESK_TOP_Y,
  DESK_YAW,
  ROOM_ANCHORS,
  SOFA_SEAT,
  SOFA_YAW,
  TABLE_CENTER,
  buildWalkWaypoints,
  clamp,
  lerp,
  lerpAngle,
  samplePolyline
} from './vrm_room_nav.js';
import { buildStudyDeskGroup } from './vrm_room_desk.js';

export {
  ROOM_ANCHORS,
  BEDROOM_ANCHORS,
  ROOM_FURNITURE_OBBS,
  BEDROOM_FURNITURE_OBBS,
  segmentIntersectsInflatedOBB,
  buildWalkWaypoints,
  validateAllRoomWalkPaths
} from './vrm_room_nav.js';

const TEXTURE_BASE = 'neko-live2d://vrmapp/textures/';

// 4 种窗外天气与室内暖光氛围调色板（保持 NoToneMapping，压低混光过曝并保留夜景柔和补光）
const WEATHER_PALETTES = {
  day: {
    clearHex: 0xdbe6f6,
    skyKey: 'day',
    hemiSky: 0xf4f7ff,
    hemiGround: 0xd8cab8,
    hemiInt: 0.56,
    keyColor: 0xfff6e8,
    keyInt: 1.02,
    fillColor: 0xdce6ff,
    fillInt: 0.24,
    beamColor: 0xfff3d4,
    beamOpacity: 0.20,
    fairyGlow: 0.24,
    rainOpacity: 0.0,
    wallTint: 0xf7f1ec
  },
  sunset: {
    clearHex: 0x3b2c4a,
    skyKey: 'sunset',
    hemiSky: 0xffd0b4,
    hemiGround: 0x6e5478,
    hemiInt: 0.50,
    keyColor: 0xffb880,
    keyInt: 1.04,
    fillColor: 0xd5a8fa,
    fillInt: 0.22,
    beamColor: 0xffb87c,
    beamOpacity: 0.24,
    fairyGlow: 0.72,
    rainOpacity: 0.0,
    wallTint: 0xf2dfd4
  },
  night: {
    clearHex: 0x16182c,
    skyKey: 'night',
    hemiSky: 0x9aaae8,
    hemiGround: 0x453964,
    hemiInt: 0.46,
    keyColor: 0xcbd8ff,
    keyInt: 0.90,
    fillColor: 0xb9a0ff,
    fillInt: 0.20,
    beamColor: 0x9eb8ff,
    beamOpacity: 0.13,
    fairyGlow: 1.0,
    rainOpacity: 0.0,
    wallTint: 0xdfd8f2
  },
  rainy_night: {
    clearHex: 0x121626,
    skyKey: 'night',
    hemiSky: 0x8499d6,
    hemiGround: 0x373252,
    hemiInt: 0.42,
    keyColor: 0xb3cbff,
    keyInt: 0.88,
    fillColor: 0x9c92eb,
    fillInt: 0.16,
    beamColor: 0x89aef8,
    beamOpacity: 0.09,
    fairyGlow: 1.0,
    rainOpacity: 0.78,
    wallTint: 0xd2cee8
  }
};

/**
 * 3D 治愈宽敞大客厅控制器实现（在首次进入小房间时由外部懒构建壳实例化）
 */
function createCozyRoomControllerImpl(roomRoot, rendererCtx, { onTeleportResetSpringBones }) {
  const texLoader = new THREE.TextureLoader();

  const interactiveMeshes = [];

  // 1. 加载 4 张离线高清二次元插画贴图（昼/晚霞/星夜窗景 + 墙面猫咪弯月水彩画）
  const loadTex = (name) => {
    const t = texLoader.load(TEXTURE_BASE + name);
    t.colorSpace = THREE.SRGBColorSpace;
    t.anisotropy = 4;
    return t;
  };
  const windowTextures = {
    day: loadTex('window_day.jpg'),
    sunset: loadTex('window_sunset.jpg'),
    night: loadTex('window_night.jpg')
  };
  const posterTexture = loadTex('wall_poster.jpg');

  // 2. 二次元赛璐璐 Toon 材质库（墙地用 4 阶柔和色阶防点光源脏环；家具用 3 阶暖色阶 + 手绘木纹/针织纹理，与猫娘 MToon 融为一体！）
  const floorTex = createWarmWoodFloorTexture();
  const wallTex = createCreamWallTexture();
  const doorPlaqueTextures = createAllDoorPlaqueTextures();
  const plaqueTex = doorPlaqueTextures.unlocked;
  const livingOnlyObjects = [];
  const animeWoodTex = createAnimeFurnitureWoodTexture('#e3be99', 'rgba(136, 90, 56, 0.14)');
  const animeDarkWoodTex = createAnimeFurnitureWoodTexture('#be916d', 'rgba(92, 56, 36, 0.18)');
  const animeFabricTex = createAnimeFabricTexture('#fbf6ff');
  const teaDoilyTex = createTeaDoilyTexture();

  // 柔和 4 阶（墙/地防同心圆色带）+ 鲜明 3 阶（核心家具赛璐璐立体明暗）
  const softArchToonGrad = createToonGradientTexture([188, 214, 236, 255]);
  const animeFurnitureToonGrad = createToonGradientTexture([164, 214, 255]);

  const floorMat = new THREE.MeshToonMaterial({
    map: floorTex,
    color: 0xf9f1ea,
    gradientMap: softArchToonGrad
  });
  const wallMat = new THREE.MeshToonMaterial({
    map: wallTex,
    color: 0xf8f2fc,
    gradientMap: softArchToonGrad,
    side: THREE.FrontSide
  });
  const wainscotMat = new THREE.MeshToonMaterial({
    color: 0xfaf6fe,
    gradientMap: softArchToonGrad,
    side: THREE.FrontSide
  });
  const trimWhiteMat = new THREE.MeshToonMaterial({
    color: 0xfcf9ff,
    gradientMap: animeFurnitureToonGrad
  });
  const woodMat = new THREE.MeshToonMaterial({
    map: animeWoodTex,
    color: 0xfbeee2,
    gradientMap: animeFurnitureToonGrad
  });
  const darkWoodMat = new THREE.MeshToonMaterial({
    map: animeDarkWoodTex,
    color: 0xf2dfd0,
    gradientMap: animeFurnitureToonGrad
  });
  const creamDoorMat = new THREE.MeshToonMaterial({
    color: 0xfaf3eb,
    gradientMap: animeFurnitureToonGrad
  });
  const goldTrimMat = new THREE.MeshToonMaterial({
    color: 0xf5d68c,
    emissive: 0x694e16,
    emissiveIntensity: 0.26,
    gradientMap: animeFurnitureToonGrad
  });
  const creamSoftMat = new THREE.MeshToonMaterial({
    map: animeFabricTex,
    color: 0xfbf7ff,
    gradientMap: animeFurnitureToonGrad
  });
  const lavenderSoftMat = new THREE.MeshToonMaterial({
    map: animeFabricTex,
    color: 0xd0bef7,
    gradientMap: animeFurnitureToonGrad
  });
  const pastelPinkMat = new THREE.MeshToonMaterial({
    color: 0xf9d5e6,
    gradientMap: animeFurnitureToonGrad
  });
  const mintLeafMat = new THREE.MeshToonMaterial({
    color: 0x7fd098,
    gradientMap: animeFurnitureToonGrad,
    side: THREE.DoubleSide
  });
  const deepLeafMat = new THREE.MeshToonMaterial({
    color: 0x5aa878,
    gradientMap: animeFurnitureToonGrad,
    side: THREE.DoubleSide
  });
  const soilMat = new THREE.MeshToonMaterial({
    color: 0x6f5544,
    gradientMap: animeFurnitureToonGrad
  });

  // 3. 19㎡ 暖橡木地板（延伸至 X = +4.65 彻底消灭书桌右下角黑洞；顶面严格位于 Y = 0.000m）
  const floorGeo = createRoundedSlabGeometry(7.30, 4.20, 0.08, 0.06);
  const floorMesh = new THREE.Mesh(floorGeo, floorMat);
  floorMesh.position.set(1.04, -0.092, 0.16);
  floorMesh.userData.shadowRole = 'receiverOnly';
  roomRoot.add(floorMesh);

  // 独立远距世界主光（负责小房间平衡/高画质实时软阴影，运行时静音影棚旧 keyLight 防双主光叠加）
  const roomKeyLight = new THREE.DirectionalLight(0xcbd8ff, 0.90);
  roomKeyLight.position.set(3.2, 5.0, 3.8);
  roomKeyLight.target.position.set(0.0, 0.4, -0.2);
  roomKeyLight.castShadow = false;
  roomKeyLight.shadow.mapSize.set(1024, 1024);
  roomKeyLight.shadow.camera.left = -3.8;
  roomKeyLight.shadow.camera.right = 3.8;
  roomKeyLight.shadow.camera.top = 3.8;
  roomKeyLight.shadow.camera.bottom = -3.8;
  roomKeyLight.shadow.camera.near = 0.5;
  roomKeyLight.shadow.camera.far = 14.0;
  roomKeyLight.shadow.normalBias = 0.025;
  roomKeyLight.shadow.bias = -0.0004;
  roomKeyLight.shadow.radius = 2.4;
  roomRoot.add(roomKeyLight);
  roomRoot.add(roomKeyLight.target);

  // 4. L 型扩容住宅建筑壳体（层高 3.12m，后墙 Z=-1.90，左墙 X=-2.55，使 1.55m 猫娘显得娇小舒展！）
  const wallH = 3.12;
  const backZ = -1.90;
  const leftX = -2.55;
  const rightWallX = 4.60; // 充分延伸右墙，近景或大幅旋转视角绝不露底边穿帮

  // 后墙镂空超大落地观景飘窗：X ∈ [-1.02, +1.08], Y ∈ [0.56, 2.34]（宽 2.10m × 高 1.78m！）
  const winX0 = -1.02;
  const winX1 = 1.08;
  const winY0 = 0.56;
  const winY1 = 2.34;
  const winW = winX1 - winX0;
  const winH = winY1 - winY0;
  const winCenterX = (winX0 + winX1) * 0.5;
  const winCenterY = (winY0 + winY1) * 0.5;

  const addBackWallPiece = (x0, x1, y0, y1, mat = wallMat) => {
    const w = x1 - x0;
    const h = y1 - y0;
    const m = new THREE.Mesh(new THREE.PlaneGeometry(w, h), mat);
    m.position.set((x0 + x1) * 0.5, (y0 + y1) * 0.5, backZ);
    m.userData.shadowRole = 'receiverOnly';
    roomRoot.add(m);
  };
  addBackWallPiece(leftX, winX0, 0.0, wallH);
  addBackWallPiece(winX1, rightWallX, 0.0, wallH);
  addBackWallPiece(winX0, winX1, 0.0, winY0);
  addBackWallPiece(winX0, winX1, winY1, wallH);

  // 左墙（X=-2.55，法线朝 +X）
  const leftWall = new THREE.Mesh(new THREE.PlaneGeometry(4.20, wallH), wallMat);
  leftWall.rotation.y = Math.PI * 0.5;
  leftWall.position.set(leftX, wallH * 0.5, 0.16);
  leftWall.userData.shadowRole = 'receiverOnly';
  roomRoot.add(leftWall);

  // 右墙（X=+4.60，PlaneGeometry + FrontSide 法线朝 -X，背面自动剔除不挡外部 overview 相机，彻底消灭右下角黑洞）
  const rightWall = new THREE.Mesh(new THREE.PlaneGeometry(4.20, wallH), wallMat);
  rightWall.rotation.y = -Math.PI * 0.5;
  rightWall.position.set(rightWallX, wallH * 0.5, 0.16);
  rightWall.userData.shadowRole = 'receiverOnly';
  roomRoot.add(rightWall);

  // 法式半高白色护墙板 + 踢脚线 + 暖木腰线（极大提升住宅建筑高级感）
  const wainscotH = 0.80;
  const addWainscotBack = (x0, x1, h = wainscotH) => {
    const w = x1 - x0;
    const panel = new THREE.Mesh(new THREE.BoxGeometry(w, h, 0.02), wainscotMat);
    panel.position.set((x0 + x1) * 0.5, h * 0.5, backZ + 0.01);
    panel.userData.shadowRole = 'receiverOnly';
    roomRoot.add(panel);
    const rail = new THREE.Mesh(new THREE.BoxGeometry(w, 0.038, 0.040), woodMat);
    rail.position.set((x0 + x1) * 0.5, h + 0.016, backZ + 0.018);
    rail.userData.shadowRole = 'receiverOnly';
    roomRoot.add(rail);
  };
  addWainscotBack(leftX, winX0);
  addWainscotBack(winX1, rightWallX);
  addWainscotBack(winX0, winX1, winY0 - 0.02);

  const leftWainscot = new THREE.Mesh(new THREE.BoxGeometry(0.02, wainscotH, 4.20), wainscotMat);
  leftWainscot.position.set(leftX + 0.01, wainscotH * 0.5, 0.16);
  leftWainscot.userData.shadowRole = 'receiverOnly';
  roomRoot.add(leftWainscot);
  const leftRail = new THREE.Mesh(new THREE.BoxGeometry(0.040, 0.038, 4.20), woodMat);
  leftRail.position.set(leftX + 0.018, wainscotH + 0.016, 0.16);
  leftRail.userData.shadowRole = 'receiverOnly';
  roomRoot.add(leftRail);

  // 右墙单面护墙板与腰线（PlaneGeometry FrontSide，外部视角自动剔除绝不遮挡相机）
  const rightWainscot = new THREE.Mesh(new THREE.PlaneGeometry(4.20, wainscotH), wainscotMat);
  rightWainscot.rotation.y = -Math.PI * 0.5;
  rightWainscot.position.set(rightWallX - 0.008, wainscotH * 0.5, 0.16);
  rightWainscot.userData.shadowRole = 'receiverOnly';
  roomRoot.add(rightWainscot);
  const rightRail = new THREE.Mesh(new THREE.PlaneGeometry(4.20, 0.042), woodMat);
  rightRail.rotation.y = -Math.PI * 0.5;
  rightRail.position.set(rightWallX - 0.012, wainscotH + 0.018, 0.16);
  rightRail.userData.shadowRole = 'receiverOnly';
  roomRoot.add(rightRail);

  // 顶角石膏檐线
  const backCrown = new THREE.Mesh(new THREE.BoxGeometry(rightWallX - leftX, 0.068, 0.055), trimWhiteMat);
  backCrown.position.set((leftX + rightWallX) * 0.5, wallH - 0.034, backZ + 0.028);
  backCrown.userData.shadowRole = 'receiverOnly';
  roomRoot.add(backCrown);
  const leftCrown = new THREE.Mesh(new THREE.BoxGeometry(0.055, 0.068, 4.20), trimWhiteMat);
  leftCrown.position.set(leftX + 0.028, wallH - 0.034, 0.16);
  leftCrown.userData.shadowRole = 'receiverOnly';
  roomRoot.add(leftCrown);

  // 5. 后墙左角「通往卧室的温馨木门」（高 2.18m × 宽 0.88m，角色站在门前头顶留足 60cm 空间）
  const doorGroup = new THREE.Group();
  doorGroup.name = 'BedroomLockedDoor';
  doorGroup.position.set(-1.78, 0, backZ + 0.02);
  const doorFrameTop = new THREE.Mesh(new THREE.BoxGeometry(1.00, 0.075, 0.075), woodMat);
  doorFrameTop.position.set(0, 2.22, 0.01);
  doorGroup.add(doorFrameTop);
  for (const dx of [-0.47, 0.47]) {
    const jamb = new THREE.Mesh(new THREE.BoxGeometry(0.070, 2.22, 0.075), woodMat);
    jamb.position.set(dx, 1.11, 0.01);
    doorGroup.add(jamb);
  }
  const doorLeaf = new THREE.Mesh(new THREE.BoxGeometry(0.88, 2.18, 0.042), creamDoorMat);
  doorLeaf.position.set(0, 1.09, 0.005);
  doorGroup.add(doorLeaf);
  // 门板上下法式立体装饰框
  for (const [py, ph] of [[1.58, 0.74], [0.58, 0.68]]) {
    const inset = new THREE.Mesh(new THREE.BoxGeometry(0.62, ph, 0.014), wainscotMat);
    inset.position.set(0, py, 0.029);
    doorGroup.add(inset);
  }
  // 金色圆球门把手
  const knob = new THREE.Mesh(new THREE.SphereGeometry(0.036, 14, 12), goldTrimMat);
  knob.position.set(0.33, 1.02, 0.058);
  doorGroup.add(knob);
  // 门上动态挂牌（「✨ 我的卧室」 / 「← 返回客厅」）
  let doorPlaqueMat = null;
  if (plaqueTex) {
    doorPlaqueMat = new THREE.MeshToonMaterial({ map: plaqueTex, emissive: 0xffffff, emissiveMap: plaqueTex, emissiveIntensity: 0.08, gradientMap: softArchToonGrad });
    const plaque = new THREE.Mesh(
      new THREE.BoxGeometry(0.34, 0.16, 0.014),
      doorPlaqueMat
    );
    plaque.position.set(0, 1.62, 0.044);
    doorGroup.add(plaque);
  }
  tagInteractive(doorGroup, 'bedroom_door');
  roomRoot.add(doorGroup);

  // 6. 1.80m 超大观景飘窗 + 5.2m 超宽视差高清窗景 + 着色器雨丝 + 软羽化斜光束
  const windowGroup = new THREE.Group();
  windowGroup.name = 'LivingWindowGroup';
  const frameDepth = 0.11;

  const sill = new THREE.Mesh(createRoundedSlabGeometry(winW + 0.18, 0.24, 0.05, 0.025), woodMat);
  sill.position.set(winCenterX, winY0 - 0.02, backZ + 0.08);
  windowGroup.add(sill);

  const topFrame = new THREE.Mesh(new THREE.BoxGeometry(winW + 0.10, 0.065, frameDepth), trimWhiteMat);
  topFrame.position.set(winCenterX, winY1 + 0.015, backZ + 0.01);
  windowGroup.add(topFrame);
  for (const sx of [winX0, winX1]) {
    const sideF = new THREE.Mesh(new THREE.BoxGeometry(0.065, winH + 0.05, frameDepth), trimWhiteMat);
    sideF.position.set(sx, winCenterY, backZ + 0.01);
    windowGroup.add(sideF);
  }
  // 优雅三等分法式细窗格
  for (const mx of [winX0 + winW / 3, winX0 + (winW * 2) / 3]) {
    const mv = new THREE.Mesh(new THREE.BoxGeometry(0.026, winH, 0.035), trimWhiteMat);
    mv.position.set(mx, winCenterY, backZ + 0.005);
    windowGroup.add(mv);
  }
  const mh = new THREE.Mesh(new THREE.BoxGeometry(winW, 0.026, 0.035), trimWhiteMat);
  mh.position.set(winCenterX, winY0 + winH * 0.62, backZ + 0.005);
  windowGroup.add(mh);

  // 窗帘杆与双侧褶皱垂坠布艺柔纱窗帘
  const rod = new THREE.Mesh(new THREE.CylinderGeometry(0.015, 0.015, winW + 0.48, 10), goldTrimMat);
  rod.rotation.z = Math.PI * 0.5;
  rod.position.set(winCenterX, winY1 + 0.12, backZ + 0.09);
  windowGroup.add(rod);
  for (const side of [-1, 1]) {
    const finial = new THREE.Mesh(new THREE.SphereGeometry(0.026, 10, 8), goldTrimMat);
    finial.position.set(winCenterX + side * (winW * 0.5 + 0.25), winY1 + 0.12, backZ + 0.09);
    windowGroup.add(finial);
  }
  const curtainMat = new THREE.MeshToonMaterial({
    color: 0xfaf5ff,
    gradientMap: softArchToonGrad,
    transparent: true,
    opacity: 0.84,
    side: THREE.DoubleSide
  });
  const curtainGeo = createPleatedCurtainGeometry(0.40, 2.12, 4.5);
  for (const side of [-1, 1]) {
    const curtain = new THREE.Mesh(curtainGeo, curtainMat);
    curtain.position.set(winCenterX + side * (winW * 0.5 + 0.06), 1.38, backZ + 0.11);
    curtain.rotation.y = side < 0 ? 0.14 : -0.14;
    curtain.userData.shadowRole = 'none';
    windowGroup.add(curtain);
  }

  // 窗台弯曲叶柄+弧面水滴真叶盆栽
  const sillPlant = buildOrganicPottedPlant(lavenderSoftMat, deepLeafMat, mintLeafMat, soilMat, 1.08);
  sillPlant.position.set(winX1 - 0.24, winY0 + 0.025, backZ + 0.11);
  windowGroup.add(sillPlant);

  // 窗外超大视差高清风景画板（6.4m × 3.6m，大角度环视绝不露边！）
  const backdropMat = new THREE.MeshBasicMaterial({ map: windowTextures.night });
  const backdropPlane = new THREE.Mesh(new THREE.PlaneGeometry(6.40, 3.60), backdropMat);
  backdropPlane.position.set(winCenterX, 1.62, backZ - 2.35);
  backdropPlane.userData.shadowRole = 'none';
  roomRoot.add(backdropPlane);

  // 窗洞雨丝着色器
  const rainMat = createRainShaderMaterial();
  const rainPlane = new THREE.Mesh(new THREE.PlaneGeometry(winW - 0.04, winH - 0.04), rainMat);
  rainPlane.position.set(winCenterX, winCenterY, backZ - 0.03);
  rainPlane.userData.shadowRole = 'none';
  windowGroup.add(rainPlane);

  // 软羽化斜射光束（Canvas 四周 Alpha 柔化渐隐，无硬边！）
  const beamCanvas = document.createElement('canvas');
  beamCanvas.width = 256;
  beamCanvas.height = 256;
  const bctx = beamCanvas.getContext('2d');
  if (bctx) {
    const gradY = bctx.createLinearGradient(0, 0, 0, 256);
    gradY.addColorStop(0.0, 'rgba(255,255,255,0.0)');
    gradY.addColorStop(0.18, 'rgba(255,255,255,0.65)');
    gradY.addColorStop(0.58, 'rgba(255,255,255,0.24)');
    gradY.addColorStop(1.0, 'rgba(255,255,255,0.0)');
    bctx.fillStyle = gradY;
    bctx.fillRect(0, 0, 256, 256);
    bctx.globalCompositeOperation = 'destination-in';
    const gradX = bctx.createLinearGradient(0, 0, 256, 0);
    gradX.addColorStop(0.0, 'rgba(255,255,255,0.0)');
    gradX.addColorStop(0.24, 'rgba(255,255,255,1.0)');
    gradX.addColorStop(0.76, 'rgba(255,255,255,1.0)');
    gradX.addColorStop(1.0, 'rgba(255,255,255,0.0)');
    bctx.fillStyle = gradX;
    bctx.fillRect(0, 0, 256, 256);
  }
  const beamTex = new THREE.CanvasTexture(beamCanvas);
  const beamMat = new THREE.MeshBasicMaterial({
    color: 0x9eb8ff,
    map: beamTex,
    transparent: true,
    opacity: 0.14,
    depthWrite: false,
    blending: THREE.AdditiveBlending,
    side: THREE.DoubleSide
  });
  const sunBeam = new THREE.Mesh(new THREE.PlaneGeometry(1.78, 1.95), beamMat);
  sunBeam.position.set(winCenterX + 0.08, 1.02, backZ + 0.62);
  sunBeam.rotation.set(-0.52, 0.06, -0.04);
  sunBeam.userData.shadowRole = 'none';
  roomRoot.add(sunBeam);

  // 点击窗户直接切天气
  const windowHitPlane = new THREE.Mesh(
    new THREE.PlaneGeometry(winW, winH),
    new THREE.MeshBasicMaterial({ visible: false })
  );
  windowHitPlane.position.set(winCenterX, winCenterY, backZ + 0.04);
  windowHitPlane.userData.shadowRole = 'none';
  windowGroup.add(windowHitPlane);
  tagInteractive(windowGroup, 'window');
  roomRoot.add(windowGroup);

  // 飘窗上方弯曲悬垂黑细电线 + 暖金星光串灯
  const fairyBulbs = [];
  const fairyPoints = [];
  const fairyBulbGeo = new THREE.SphereGeometry(0.020, 10, 8);
  const fairySocketGeo = new THREE.CylinderGeometry(0.008, 0.009, 0.015, 8);
  const fairyWireMat = new THREE.MeshToonMaterial({ color: 0x3a3242, gradientMap: animeFurnitureToonGrad });
  for (let i = 0; i < 11; i++) {
    const t = i / 10;
    const x = lerp(winX0 - 0.20, winX1 + 0.20, t);
    const sag = Math.sin(t * Math.PI) * 0.19;
    const y = winY1 + 0.29 - sag;
    const z = backZ + 0.048;
    fairyPoints.push(new THREE.Vector3(x, y + 0.018, z));

    const socket = new THREE.Mesh(fairySocketGeo, fairyWireMat);
    socket.position.set(x, y + 0.016, z);
    socket.userData.shadowRole = 'none';
    roomRoot.add(socket);

    const mat = new THREE.MeshBasicMaterial({ color: 0xffe8a6 });
    const bulb = new THREE.Mesh(fairyBulbGeo, mat);
    bulb.position.set(x, y, z);
    bulb.userData.shadowRole = 'none';
    roomRoot.add(bulb);
    fairyBulbs.push({ mesh: bulb, phase: i * 0.65 });
  }
  const fairyWireCurve = new THREE.CatmullRomCurve3(fairyPoints);
  const fairyWire = new THREE.Mesh(new THREE.TubeGeometry(fairyWireCurve, 32, 0.0045, 6, false), fairyWireMat);
  fairyWire.userData.shadowRole = 'none';
  roomRoot.add(fairyWire);

  // 7. 客厅家具组（vrm_living.js）：猫耳沙发、茶几、猫爬架、书架、照片墙、电视角、落地灯，与卧室组互斥显隐
  const TABLE_TOP_Y = 0.374;
  const livingPack = buildLivingDecorGroup({
    animeFurnitureToonGrad,
    softArchToonGrad,
    animeFabricTex,
    animeWoodTex,
    teaDoilyTex,
    posterTexture,
    createRoundedSlabGeometry,
    createPlushPillowGeometry,
    createContactDecal,
    SOFA_SEAT,
    SOFA_YAW,
    TABLE_CENTER,
    TABLE_TOP_Y,
    DESK_TOP_Y,
    DESK_SEAT,
    DESK_YAW,
    backZ,
    leftX,
    rightX: rightWallX
  });
  const { tableGroup, tableShellGroup, floorLampPos, hearthLightPos, shadeMat: flShadeMat } = livingPack;
  roomRoot.add(livingPack.group);
  livingOnlyObjects.push(livingPack.group);

  // 书墙右侧墙角的落地龟背竹
  const cornerPlantGroup = new THREE.Group();
  cornerPlantGroup.name = 'LivingCornerPlant';
  cornerPlantGroup.position.set(4.24, 0.0, backZ + 0.40);
  const cpBasketMat = new THREE.MeshToonMaterial({ color: 0xdab384, map: animeFabricTex, gradientMap: animeFurnitureToonGrad });
  const cpLeafDarkMat = new THREE.MeshToonMaterial({ color: 0x4b9366, gradientMap: animeFurnitureToonGrad, side: THREE.DoubleSide });
  const cpLeafLightMat = new THREE.MeshToonMaterial({ color: 0x6ec289, gradientMap: animeFurnitureToonGrad, side: THREE.DoubleSide });
  const cpStemMat = new THREE.MeshToonMaterial({ color: 0x3d7d55, gradientMap: animeFurnitureToonGrad });

  const potBasket = new THREE.Mesh(new THREE.CylinderGeometry(0.155, 0.125, 0.22, 18), cpBasketMat);
  potBasket.position.y = 0.11;
  addSoftAnimeOutline(potBasket, 1.04, 0x6d503a, 0.52);
  cornerPlantGroup.add(potBasket);
  const potRim = new THREE.Mesh(new THREE.CylinderGeometry(0.162, 0.156, 0.065, 18), creamSoftMat);
  potRim.position.y = 0.245;
  cornerPlantGroup.add(potRim);
  const soilDisk = new THREE.Mesh(new THREE.CircleGeometry(0.146, 16), soilMat);
  soilDisk.rotation.x = -Math.PI * 0.5;
  soilDisk.position.y = 0.272;
  cornerPlantGroup.add(soilDisk);

  // 6 片高低错落的舒展心形大叶片（有生命力的日系治愈绿意）
  const leafSpecs = [
    { yaw: 0.25, tilt: 0.42, h: 0.56, r: 0.145, light: true },
    { yaw: 1.32, tilt: 0.50, h: 0.48, r: 0.135, light: false },
    { yaw: 2.38, tilt: 0.38, h: 0.62, r: 0.155, light: true },
    { yaw: 3.45, tilt: 0.55, h: 0.42, r: 0.125, light: false },
    { yaw: 4.55, tilt: 0.44, h: 0.54, r: 0.140, light: true },
    { yaw: 5.58, tilt: 0.52, h: 0.46, r: 0.130, light: false }
  ];
  for (const lf of leafSpecs) {
    const branch = new THREE.Group();
    branch.rotation.y = lf.yaw;
    const stem = new THREE.Mesh(new THREE.CylinderGeometry(0.007, 0.011, lf.h, 8), cpStemMat);
    stem.position.set(0.045, 0.24 + lf.h * 0.46, 0);
    stem.rotation.z = -lf.tilt * 0.42;
    branch.add(stem);

    const blade = new THREE.Mesh(new THREE.SphereGeometry(lf.r, 12, 10), lf.light ? cpLeafLightMat : cpLeafDarkMat);
    blade.scale.set(1.22, 0.16, 0.92);
    blade.position.set(0.09 + lf.tilt * 0.14, 0.24 + lf.h * 0.90, 0);
    blade.rotation.z = -lf.tilt * 0.72;
    addSoftAnimeOutline(blade, 1.04, 0x2d5e42, 0.42);
    branch.add(blade);
    cornerPlantGroup.add(branch);
  }
  cornerPlantGroup.add(createContactDecal(0.24, 0.24, 0.24));
  roomRoot.add(cornerPlantGroup);
  livingOnlyObjects.push(cornerPlantGroup);

  // 10. 右翼靠窗书房工作区（由 vrm_room_desk.js 独立装配，严禁把下方共享 3 点光源池混入书桌）
  const {
    deskGroup,
    livingDeskLampAnchor,
    laptopGroup,
    kbPad,
    screenPack,
    lampShadeMat,
    steamSprites
  } = buildStudyDeskGroup({
    woodMat,
    darkWoodMat,
    creamSoftMat,
    trimWhiteMat,
    goldTrimMat,
    pastelPinkMat,
    lavenderSoftMat,
    deepLeafMat,
    mintLeafMat,
    soilMat,
    softArchToonGrad,
    animeFurnitureToonGrad,
    deskProps: livingPack.deskProps
  });

  roomRoot.add(deskGroup);
  livingOnlyObjects.push(deskGroup);

  // 共享 3 盏 PointLight 池（直接挂在 roomRoot 下，客厅与卧室均保持 NUM_POINT_LIGHTS === 3，切房间零 Shader 重编！）
  const sharedLampA = new THREE.PointLight(0xffcb78, 0.95, 2.8, 1.5); // 客厅书桌台灯 / 卧室床头月球灯
  const sharedLampB = new THREE.PointLight(0xffcf82, 0.78, 3.4, 1.4); // 客厅落地灯 / 卧室电竞桌氛围灯
  const sharedLampC = new THREE.PointLight(0xff9450, 1.10, 4.6, 1.3); // 客厅壁炉暖光 / 卧室态 intensity=0 占位
  roomRoot.add(sharedLampA, sharedLampB, sharedLampC);

  roomRoot.updateMatrixWorld(true);
  const livingDeskLampWorldPos = new THREE.Vector3();
  livingDeskLampAnchor.getWorldPosition(livingDeskLampWorldPos);
  const bedroomDeskLampWorldPos = new THREE.Vector3();

  function syncSharedPointLightsForScene(isBedroom) {
    if (isBedroom && bedroomPack) {
      sharedLampA.color.setHex(0xffcf84);
      sharedLampA.distance = 3.0;
      sharedLampA.decay = 1.5;
      sharedLampA.position.set(...bedroomPack.nightLampPos);

      sharedLampB.color.setHex(0xd8a0ff);
      sharedLampB.distance = 2.6;
      sharedLampB.decay = 1.5;
      sharedLampB.position.copy(bedroomDeskLampWorldPos);

      sharedLampC.intensity = 0.0;
    } else {
      sharedLampA.color.setHex(0xffcb78);
      sharedLampA.distance = 2.8;
      sharedLampA.decay = 1.5;
      sharedLampA.position.copy(livingDeskLampWorldPos);

      sharedLampB.color.setHex(0xffcf82);
      sharedLampB.distance = 3.4;
      sharedLampB.decay = 1.4;
      sharedLampB.position.set(...floorLampPos);

      sharedLampC.color.setHex(0xff9450);
      sharedLampC.distance = 4.6;
      sharedLampC.decay = 1.3;
      sharedLampC.position.set(...hearthLightPos);
    }
  }

  // P8：专属卧室 3D 家具组改为按需懒构建（未解锁或仅待在客厅时零卧室几何体/贴图/材质开销）
  let bedroomPack = null;
  let lastTypingArmLen = 0.47;
  function ensureBedroomBuilt() {
    if (bedroomPack) return bedroomPack;
    bedroomPack = buildBedroomDecorGroup({
      animeFurnitureToonGrad,
      softArchToonGrad,
      animeFabricTex,
      createRoundedSlabGeometry,
      createPlushPillowGeometry,
      createContactDecal,
      DESK_TOP_Y,
      DESK_CENTER: BEDROOM_DESK_CENTER,
      DESK_SEAT: BEDROOM_DESK_SEAT,
      DESK_YAW: BEDROOM_DESK_YAW,
      backZ,
      leftX
    });
    bedroomPack.group.visible = true;
    roomRoot.add(bedroomPack.group);
    bedroomPack.gamingKeyboard.position.z = laptopGroup.position.z - 0.008;
    bedroomPack.group.updateMatrixWorld(true);
    bedroomPack.deskLampAnchor.getWorldPosition(bedroomDeskLampWorldPos);
    applyRoomShadowPolicy();
    rebuildInteractiveMeshes();
    rendererCtx.renderer.shadowMap.needsUpdate = true;
    return bedroomPack;
  }
  syncSharedPointLightsForScene(false);

  // 11. 头顶情绪漫符（含蓬松云朵 zZ）已由 vrm_emote_fx.js 统一接管，此处彻底移除旧 sleepZItems 消灭双 zZ 重影

  const contactDecals = [];
  function applyRoomShadowPolicy() {
    contactDecals.length = 0;
    roomRoot.traverse((obj) => {
      if (!obj.isMesh) return;
      if (obj.userData.isContactDecal) {
        obj.castShadow = false;
        obj.receiveShadow = false;
        contactDecals.push(obj);
        return;
      }
      if (obj.userData.isOutlineShell || obj.userData.shadowRole === 'none') {
        obj.castShadow = false;
        obj.receiveShadow = false;
        return;
      }
      if (obj.userData.shadowRole === 'receiverOnly') {
        obj.castShadow = false;
        obj.receiveShadow = true;
        return;
      }
      // 其余实心家具与摆件均纳入白名单投影与接影
      obj.castShadow = true;
      obj.receiveShadow = true;
    });
  }
  applyRoomShadowPolicy();

  // 汇总可交互家具 Mesh（封装为可重算函数，支持外置 GLB 外壳热替换后立即刷新命中列表！）
  function rebuildInteractiveMeshes() {
    interactiveMeshes.length = 0;
    // WHY-NOT: 客厅与卧室互斥靠父级 Group.visible 切换，必须用 traverseVisible 跳过隐藏房间子树，防隐形热区被 Raycaster 误中
    roomRoot.traverseVisible((obj) => {
      if (obj.isMesh && obj.userData.interactTarget && !obj.userData.isOutlineShell) {
        interactiveMeshes.push(obj);
      }
    });
  }
  rebuildInteractiveMeshes();

  // =========================================================================
  // 权威快照消费 + 权威三段进出座导航（SitExit → Walk → SitEnter）+ 舒展多景别运镜
  // =========================================================================
  let isEnabled = false;
  let lastSnapshot = {
    seq: 0,
    anchor: 'sofa',
    fromAnchor: 'sofa',
    activity: 'sofa_sit',
    startedAtUnixMs: Date.now(),
    walkDurationSec: 0,
    sitExitDurationSec: 0,
    sitEnterDurationSec: 0,
    weather: 'auto',
    resolvedWeather: 'night',
    cameraPreset: 'smart_follow',
    lampOn: true,
    celebrateInPlace: false,
    roomScene: 'living_room'
  };
  let currentPlaqueMode = 'unlocked';
  // 卧室睡觉流程进行中收到的新动作先存着，等她起床换好衣服再执行（卧室懒构建前为 null）
  const getSleep = () => (bedroomPack ? bedroomPack.sleep : null);
  let pendingSnapshot = null;
  let startShift = null; // { orig, now }：推迟执行后，同一动作的后续快照也按推迟后的起点算
  let lastVrm = null;
  const sleepNav = { x: 0, z: 0 };
  let currentBedroomActive = false;
  const activeAnchors = () => (currentBedroomActive ? BEDROOM_ANCHORS : ROOM_ANCHORS);

  function syncRoomSceneAndDoorPlaque() {
    const wantBedroom = lastSnapshot.roomScene === 'bedroom';
    const nextPlaqueMode = wantBedroom ? 'back' : 'unlocked';
    if (doorPlaqueMat && nextPlaqueMode !== currentPlaqueMode && doorPlaqueTextures[nextPlaqueMode]) {
      currentPlaqueMode = nextPlaqueMode;
      doorPlaqueMat.map = doorPlaqueTextures[nextPlaqueMode];
      doorPlaqueMat.emissiveMap = doorPlaqueTextures[nextPlaqueMode];
      doorPlaqueMat.needsUpdate = true;
    }
    if (wantBedroom !== currentBedroomActive) {
      currentBedroomActive = wantBedroom;
      for (const obj of livingOnlyObjects) {
        if (obj) obj.visible = !wantBedroom;
      }
      if (wantBedroom) {
        ensureBedroomBuilt();
        bedroomPack.group.visible = true;
      } else if (bedroomPack) {
        bedroomPack.group.visible = false;
      }
      syncSharedPointLightsForScene(wantBedroom);
      refreshTypingSurface();
      rebuildInteractiveMeshes();
      rendererCtx.renderer.shadowMap.needsUpdate = true;
    }
  }
  let activeWalkWaypoints = [{ x: SOFA_SEAT.x, z: SOFA_SEAT.z }];
  let exitFromPos = { x: SOFA_SEAT.x, z: SOFA_SEAT.z };
  let exitKey = 'sofa'; // 实际正在离开的座位；半路改道时未必等于快照里的 fromAnchor
  let exitStartSeatBlend = 1.0;
  let currentSeatBlend = 1.0;
  let currentPhase = 'idle'; // 'sit_exit' | 'walking' | 'sit_enter' | 'idle'
  let navX = SOFA_SEAT.x;
  let navZ = SOFA_SEAT.z;
  let navYaw = SOFA_YAW;
  let orbitOffsetYawDeg = 0.0;
  let orbitOffsetPitchDeg = 0.0;
  const CLOSE_UP_ZOOM = 0.5;
  let userZoomFactor = 1.0; // 支持鼠标滚轮在 0.5（半身看脸）~ 1.32（超大客厅全景）间无级平滑推拉
  // 仅限小房间的互动近景聚焦：独立临时乘子，绝不修改 userZoomFactor
  let focusUntilSimTime = -1.0;
  let focusBlend = 0.0;
  let focusTargetVrm = null;
  const focusHeadWorld = new THREE.Vector3();
  let smoothCamPos = new THREE.Vector3(2.45, 2.55, 4.35);
  let smoothCamTarget = new THREE.Vector3(-0.08, 1.00, -0.45);
  let smoothCamFov = 35.0;
  let lastScreenDrawAt = -10.0;
  let currentSkyKey = 'night';
  const raycaster = new THREE.Raycaster();
  const tmpNDC = new THREE.Vector2();
  const tmpVec = new THREE.Vector3();
  const tmpWallLift = new THREE.Color();
  const tmpColor = new THREE.Color();
  const tmpWallColor = new THREE.Color();
  const tmpCamPos = new THREE.Vector3();
  const tmpCamTarget = new THREE.Vector3();

  const gameRounds = createGameRounds();
  const roomPoseOutput = {
    active: false,
    phase: 'idle',
    isWalking: false,
    walkSpeedRatio: 0.0,
    seatBlend: 1.0,
    seatedAnchor: 'sofa',
    activity: 'sofa_sit',
    anchor: 'sofa',
    celebrateInPlace: false,
    isGaming: false,
    deskSurge: 0.0,
    gameLoseT: -1.0,
    gameRound: null,
    stretchProgress: 0.0,
    lookTargetWorld: [0.3, 0.95, 1.4],
    typingSurface: { pos: new THREE.Vector3(), quat: new THREE.Quaternion(), deskY: DESK_TOP_Y }
  };

  /** 按模型实测臂长把笔记本拉向座位（短臂最多拉近 9cm，仍留在桌沿内），并刷新键盘区世界坐标 */
  function setTypingReach(armLen) {
    lastTypingArmLen = armLen;
    laptopGroup.position.z = -0.075 - clamp(0.47 - armLen, 0.0, 0.09);
    if (bedroomPack) {
      bedroomPack.gamingKeyboard.position.z = laptopGroup.position.z - 0.008; // 卧室键盘与同一打字落点对齐
    }
    refreshTypingSurface();
  }

  /** 双手落点跟着当前房间的那张桌子走（两个房间书桌位置、朝向都不同） */
  function refreshTypingSurface() {
    const board = (currentBedroomActive && bedroomPack) ? bedroomPack.gamingKeyboard : laptopGroup;
    board.updateWorldMatrix(true, true);
    if (currentBedroomActive && bedroomPack) {
      roomPoseOutput.typingSurface.pos.set(0, 0.0185, 0).applyMatrix4(board.matrixWorld);
    } else {
      kbPad.getWorldPosition(roomPoseOutput.typingSurface.pos);
    }
    board.getWorldQuaternion(roomPoseOutput.typingSurface.quat);
  }
  setTypingReach(lastTypingArmLen);

  function setEnabled(flag) {
    const next = !!flag;
    if (isEnabled === next) return;
    isEnabled = next;
    roomRoot.visible = isEnabled;
    roomPoseOutput.active = isEnabled;
    if (isEnabled) {
      // WHY-NOT: 建房时整间是隐藏的，那次统计会得到空列表；必须在显示后重算，否则进客厅后点门 / 沙发 / 灯全没反应
      rebuildInteractiveMeshes();
      applySnapshot(lastSnapshot, true);
    } else {
      cancelSleep();
      focusUntilSimTime = -1.0;
      focusBlend = 0.0;
      focusTargetVrm = null;
      userZoomFactor = 1.0;
    }
  }

  function cancelSleep() {
    pendingSnapshot = null;
    const sleep = getSleep();
    if (!sleep) return;
    if (sleep.isActive()) sleep.abort(lastVrm);
    sleep.clearWipe(); // 起床过场打开到一半时流程已结束，幕布要单独撤
  }

  /** 切换或销毁 VRM 前调用：安全终止睡眠流程、复原躺平根节点姿态、承接未落地的唤醒快照并清空旧模型引用 */
  function onVrmDisposed() {
    if (pendingSnapshot) {
      lastSnapshot = { ...lastSnapshot, ...pendingSnapshot };
      pendingSnapshot = null;
    }
    const sleep = getSleep();
    if (sleep) {
      sleep.abort(lastVrm);
      sleep.clearWipe();
    }
    rendererCtx.avatarNavRoot.position.set(navX, 0, navZ);
    rendererCtx.avatarNavRoot.rotation.set(0, navYaw, 0);
    lastVrm = null;
    focusTargetVrm = null;
    focusUntilSimTime = -1.0;
    focusBlend = 0.0;
  }

  function tripStillRunning(s) {
    const dur = Number(s.walkDurationSec) || 0.0;
    return dur > 0.05 && (Date.now() - (s.startedAtUnixMs || 0)) / 1000.0 < dur;
  }

  function applySnapshot(snap, forceSnapPosition = false) {
    if (!snap || typeof snap !== 'object') return;
    const incomingSeq = Number(snap.seq) || 0;
    if (!forceSnapPosition && incomingSeq > 0 && incomingSeq < lastSnapshot.seq) {
      return;
    }
    if (startShift && snap.startedAtUnixMs === startShift.orig) snap = { ...snap, startedAtUnixMs: startShift.now };
    const sleep = getSleep();
    if (sleep && sleep.isActive()) {
      const next = { ...lastSnapshot, ...snap };
      if (!forceSnapPosition && next.roomScene === 'bedroom') {
        const { seq, weather, resolvedWeather, cameraPreset, lampOn } = next;
        if (cameraPreset !== lastSnapshot.cameraPreset) userZoomFactor = 1.0;
        lastSnapshot = { ...lastSnapshot, seq, weather, resolvedWeather, cameraPreset, lampOn };
        if (next.activity === 'sofa_nap') {
          pendingSnapshot = null;
          sleep.resume();
        } else {
          pendingSnapshot = next;
          sleep.requestWake(next.anchor === 'sofa' && !(Number(next.walkDurationSec) > 0.05));
        }
        return;
      }
      cancelSleep();
      forceSnapPosition = true;
    }
    const prevWasMoving = (currentPhase === 'walking' || currentPhase === 'sit_exit' || currentPhase === 'sit_enter');
    const presetChanged = snap.cameraPreset && snap.cameraPreset !== lastSnapshot.cameraPreset;
    const anchorChanged = snap.anchor !== lastSnapshot.anchor || snap.fromAnchor !== lastSnapshot.fromAnchor;
    const prevSnap = lastSnapshot;
    lastSnapshot = { ...lastSnapshot, ...snap };
    const inPlaceNow = !(Number(lastSnapshot.walkDurationSec) > 0.05);
    const sameTrip = lastSnapshot.startedAtUnixMs === prevSnap.startedAtUnixMs && lastSnapshot.fromAnchor === prevSnap.fromAnchor;
    // 还没走到就收到同一目的地的原地快照（写代码 / 思考切换、开关灯、换天气）：把这趟走完，不瞬移也不重新规划
    const keepTrip = !forceSnapPosition && prevWasMoving && tripStillRunning(prevSnap)
      && lastSnapshot.anchor === prevSnap.anchor && (inPlaceNow || sameTrip);
    if (keepTrip) {
      const { fromAnchor, startedAtUnixMs, walkDurationSec, sitExitDurationSec, sitEnterDurationSec } = prevSnap;
      lastSnapshot = { ...lastSnapshot, fromAnchor, startedAtUnixMs, walkDurationSec, sitExitDurationSec, sitEnterDurationSec };
    }
    const wasBedroom = currentBedroomActive;
    syncRoomSceneAndDoorPlaque();
    // 两间房的坐点不同，切房间必须直接就位，不能从旧坐点滑过去
    if (wasBedroom !== currentBedroomActive) forceSnapPosition = true;
    const anchors = activeAnchors();

    if (presetChanged) {
      userZoomFactor = 1.0;
    }

    const fromKey = ROOM_ANCHORS[lastSnapshot.fromAnchor] ? lastSnapshot.fromAnchor : 'sofa';
    const toKey = ROOM_ANCHORS[lastSnapshot.anchor] ? lastSnapshot.anchor : 'sofa';
    const fromAnchorSpec = anchors[fromKey];
    const toAnchorSpec = anchors[toKey];
    if (keepTrip && !forceSnapPosition) return;

    // 中途打断时从当前实时位置无缝续走，绝不瞬移回旧座位
    const interruptedMidway = !forceSnapPosition && prevWasMoving;
    exitFromPos = interruptedMidway ? { x: navX, z: navZ } : { x: fromAnchorSpec.seat.x, z: fromAnchorSpec.seat.z };
    exitStartSeatBlend = interruptedMidway ? currentSeatBlend : (fromAnchorSpec.isSeated ? 1.0 : 0.0);
    // 刚起身或快坐下时改道：从眼前这个座位离开，不能朝快照里那个还没到过的座位起身
    exitKey = fromKey;
    if (interruptedMidway && currentSeatBlend >= 0.15) {
      const seatDist = (k) => Math.hypot(anchors[k].seat.x - navX, anchors[k].seat.z - navZ);
      exitKey = Object.keys(anchors).filter((k) => anchors[k].isSeated).sort((a, b) => seatDist(a) - seatDist(b))[0];
    }
    activeWalkWaypoints = buildWalkWaypoints(
      exitKey,
      toKey,
      (interruptedMidway && currentSeatBlend < 0.15) ? { x: navX, z: navZ } : null,
      anchors
    );

    const nowMs = Date.now();
    const elapsedSec = Math.max(0.0, (nowMs - (lastSnapshot.startedAtUnixMs || nowMs)) / 1000.0);
    const totalDur = Math.max(0.0, Number(lastSnapshot.walkDurationSec) || 0.0);

    if (forceSnapPosition || totalDur <= 0.05 || elapsedSec >= totalDur) {
      const jumped = Math.hypot(navX - toAnchorSpec.seat.x, navZ - toAnchorSpec.seat.z);
      navX = toAnchorSpec.seat.x;
      navZ = toAnchorSpec.seat.z;
      navYaw = toAnchorSpec.yaw;
      currentPhase = 'idle';
      currentSeatBlend = toAnchorSpec.isSeated ? 1.0 : 0.0;
      // WHY-NOT: 桌面模式下换模型后也会补发一次房间快照，这时不能搬人，否则新角色会站到窗口外面
      if (isEnabled) {
        rendererCtx.avatarNavRoot.position.set(navX, 0, navZ);
        rendererCtx.avatarNavRoot.rotation.set(0, navYaw, 0);
      }
      if (forceSnapPosition || (anchorChanged && jumped > 0.05)) {
        if (onTeleportResetSpringBones) onTeleportResetSpringBones();
      }
    }
  }

  function adjustOrbit(dx, dy) {
    orbitOffsetYawDeg = clamp(orbitOffsetYawDeg + dx * 0.22, -28.0, 28.0);
    orbitOffsetPitchDeg = clamp(orbitOffsetPitchDeg - dy * 0.14, -10.0, 16.0);
  }

  function adjustZoom(delta) {
    userZoomFactor = clamp(userZoomFactor + delta * 0.85, CLOSE_UP_ZOOM, 1.32);
  }

  /** 「看脸」开关：推近到半身并跟住头部；再近就会看出模型细节粗糙，所以到此为止 */
  function setCloseUp(on) {
    userZoomFactor = on ? CLOSE_UP_ZOOM : 1.0;
  }

  function triggerInteractionFocus(vrm, simTime, durationSec = 2.2) {
    // 硬门禁：仅限 cozy_room 小房间模式触发，desktop_float 严禁聚焦防裁头
    if (!isEnabled) return;
    focusTargetVrm = vrm || null;
    focusUntilSimTime = simTime + Math.max(0.5, Number(durationSec) || 2.2);
  }

  function redrawLaptopScreen(simTime, activity, isWorking) {
    const { ctx, canvas, tex } = screenPack;
    if (!ctx) return;
    const w = canvas.width;
    const h = canvas.height;
    ctx.fillStyle = isWorking ? '#14182b' : '#1b1d33';
    ctx.fillRect(0, 0, w, h);

    ctx.fillStyle = '#242946';
    ctx.fillRect(0, 0, w, 20);
    ctx.fillStyle = '#ff7aa8';
    ctx.beginPath(); ctx.arc(12, 10, 3.5, 0, Math.PI * 2); ctx.fill();
    ctx.fillStyle = '#ffd166';
    ctx.beginPath(); ctx.arc(24, 10, 3.5, 0, Math.PI * 2); ctx.fill();
    ctx.fillStyle = '#6ce5c2';
    ctx.beginPath(); ctx.arc(36, 10, 3.5, 0, Math.PI * 2); ctx.fill();

    if (activity === 'apologizing') {
      ctx.fillStyle = 'rgba(255, 92, 128, 0.25)';
      ctx.fillRect(14, 34, w - 28, 96);
      ctx.fillStyle = '#ff6b8b';
      ctx.fillRect(26, 52, 120, 10);
      ctx.fillStyle = '#ffd6e0';
      ctx.fillRect(26, 74, 180, 8);
      ctx.fillRect(26, 92, 140, 8);
    } else {
      const scroll = isWorking ? Math.floor(simTime * 3.5) : 0;
      const lineColors = ['#8ea6ff', '#7ce8dc', '#f6d48a', '#d7a8ff', '#a8c2ff'];
      for (let i = 0; i < 8; i++) {
        const y = 32 + i * 14;
        const seed = (i + scroll) % 11;
        const indent = (seed % 3) * 14;
        const len = 46 + ((seed * 37) % 126);
        ctx.fillStyle = lineColors[seed % lineColors.length];
        ctx.globalAlpha = isWorking ? 0.92 : 0.45;
        ctx.fillRect(18 + indent, y, Math.min(len, w - 34 - indent), 6);
      }
      ctx.globalAlpha = 1.0;
    }
    tex.needsUpdate = true;
  }

  function applyAtmosphere(dtSec, simTime) {
    const wKey = WEATHER_PALETTES[lastSnapshot.resolvedWeather] ? lastSnapshot.resolvedWeather : 'night';
    const pal = WEATHER_PALETTES[wKey];

    if (currentSkyKey !== pal.skyKey && windowTextures[pal.skyKey]) {
      currentSkyKey = pal.skyKey;
      backdropMat.map = windowTextures[pal.skyKey];
      backdropMat.needsUpdate = true;
    }
    rendererCtx.renderer.setClearColor(pal.clearHex, 1.0);

    // 联动影棚基础灯光 + 小房间独立世界主光（静音影棚旧 keyLight 防双主光叠加！）
    const lightLerp = Math.min(1.0, dtSec * 3.5);
    const shadowActive = Boolean(rendererCtx.isRealtimeShadowActive && rendererCtx.isRealtimeShadowActive());
    roomKeyLight.color.lerp(tmpColor.setHex(pal.keyColor), lightLerp);
    roomKeyLight.intensity = lerp(roomKeyLight.intensity, pal.keyInt, lightLerp);
    roomKeyLight.castShadow = shadowActive;

    const lights = rendererCtx.lights;
    if (lights) {
      if (lights.hemiLight) {
        lights.hemiLight.color.lerp(tmpColor.setHex(pal.hemiSky), lightLerp);
        lights.hemiLight.groundColor.lerp(tmpColor.setHex(pal.hemiGround), lightLerp);
        lights.hemiLight.intensity = lerp(lights.hemiLight.intensity, pal.hemiInt, lightLerp);
      }
      if (lights.keyLight) {
        // 小房间模式下隐藏并静音影棚旧主光，由远距世界 roomKeyLight 唯一担当主光与软阴影投射源
        lights.keyLight.visible = false;
        lights.keyLight.intensity = 0.0;
      }
      if (lights.fillLight) {
        lights.fillLight.color.lerp(tmpColor.setHex(pal.fillColor), lightLerp);
        lights.fillLight.intensity = lerp(lights.fillLight.intensity, pal.fillInt, lightLerp);
      }
      if (lights.rimLight) {
        lights.rimLight.color.lerp(tmpColor.setHex(pal.beamColor), lightLerp);
        lights.rimLight.intensity = lerp(lights.rimLight.intensity, (wKey === 'day') ? 0.24 : 0.36, lightLerp);
      }
    }

    // 开启实时软阴影时将旧假阴影贴片透明度降至 0.12 防双层脏黑叠影（共享单张纹理后直接驱动 material.opacity）
    for (const decal of contactDecals) {
      if (decal.material) {
        const baseOp = decal.userData.baseDecalOpacity || 0.28;
        decal.material.opacity = shadowActive ? Math.min(0.12, baseOp) : baseOp;
      }
    }

    tmpWallColor.setHex(pal.wallTint);
    if (currentBedroomActive) {
      // 夜 / 雨时墙面往浅雾蓝灰提亮（允许大于 1），让她的紫头发从背景里跳出来
      if (wKey === 'day' || wKey === 'sunset') tmpWallColor.multiply(tmpWallLift.setHex(0xfff1f8));
      else tmpWallColor.multiply(tmpWallLift.setRGB(1.34, 1.60, 1.27));
    } else if (wKey === 'day' || wKey === 'sunset') {
      tmpWallColor.multiply(tmpWallLift.setRGB(1.24, 1.18, 1.07));
    } else {
      // 客厅夜里往暖奶油色提亮，不让整间屋子泛紫
      tmpWallColor.multiply(tmpWallLift.setRGB(1.66, 1.50, 1.08));
    }
    wallMat.color.lerp(tmpWallColor, lightLerp);
    // 客厅夜里护墙板也往暖白提，白底最容易被夜色染成蓝紫
    const warmPanel = !currentBedroomActive && (wKey === 'night' || wKey === 'rainy_night');
    wainscotMat.color.lerp(warmPanel ? tmpWallLift.setRGB(1.30, 1.16, 0.84) : tmpWallLift.setHex(0xfaf6fe), lightLerp);
    creamDoorMat.color.lerp(warmPanel ? tmpWallLift.setRGB(1.26, 1.10, 0.80) : tmpWallLift.setHex(0xfaf3eb), lightLerp);
    beamMat.color.lerp(tmpColor.setHex(pal.beamColor), lightLerp);
    beamMat.opacity = lerp(beamMat.opacity, pal.beamOpacity, lightLerp);
    rainMat.uniforms.uTime.value = simTime;
    rainMat.uniforms.uOpacity.value = lerp(rainMat.uniforms.uOpacity.value, pal.rainOpacity, lightLerp);

    // 客厅与卧室暖光灯共用 3 盏 PointLight 池，按当前激活房间切换强度，零跨房串光且零 Shader 重编
    const lampLerp = Math.min(1.0, dtSec * 8.0);
    if (currentBedroomActive && bedroomPack) {
      const bedNightInt = lastSnapshot.lampOn ? ((wKey === 'day') ? 0.26 : 0.74) : 0.0;
      const bedDeskInt = lastSnapshot.lampOn ? ((wKey === 'day') ? 0.16 : 0.40) : 0.0;
      sharedLampA.intensity = lerp(sharedLampA.intensity, bedNightInt, lampLerp);
      sharedLampB.intensity = lerp(sharedLampB.intensity, bedDeskInt, lampLerp);
      sharedLampC.intensity = 0.0;
      bedroomPack.nightLampOrbMat.emissiveIntensity = lerp(bedroomPack.nightLampOrbMat.emissiveIntensity, lastSnapshot.lampOn ? 0.95 : 0.08, lampLerp);
      bedroomPack.vlShadeMat.emissiveIntensity = lerp(bedroomPack.vlShadeMat.emissiveIntensity, lastSnapshot.lampOn ? 0.86 : 0.05, lampLerp);
      bedroomPack.updateGlow(simTime, dtSec, lastSnapshot.lampOn);
    } else {
      const lampTargetInt = lastSnapshot.lampOn ? ((wKey === 'day') ? 0.32 : 0.95) : 0.0;
      const flTargetInt = lastSnapshot.lampOn ? ((wKey === 'day') ? 0.24 : 0.78) : 0.0;
      sharedLampA.intensity = lerp(sharedLampA.intensity, lampTargetInt, lampLerp);
      sharedLampB.intensity = lerp(sharedLampB.intensity, flTargetInt, lampLerp);
      lampShadeMat.emissiveIntensity = lerp(lampShadeMat.emissiveIntensity, lastSnapshot.lampOn ? 0.92 : 0.04, lampLerp);
      flShadeMat.emissiveIntensity = lerp(flShadeMat.emissiveIntensity, lastSnapshot.lampOn ? 0.78 : 0.05, lampLerp);
      const hearthScale = (wKey === 'day') ? 0.35 : (wKey === 'sunset' ? 0.70 : 1.0);
      sharedLampC.intensity = livingPack.updateGlow(simTime, dtSec, lastSnapshot.lampOn, hearthScale);
    }

    // 星光串灯轻柔闪烁
    for (const b of fairyBulbs) {
      const tw = 0.65 + 0.35 * Math.sin(simTime * 2.2 + b.phase);
      const v = pal.fairyGlow * tw;
      b.mesh.material.color.setRGB(1.0 * Math.max(0.35, v), 0.90 * Math.max(0.32, v), 0.62 * Math.max(0.25, v));
    }

    // 仅在客厅可见时驱动猫爪杯热气粒子与 4Hz 笔记本屏幕重绘，避免卧室态空转画布上传
    if (!currentBedroomActive) {
      const showSteam = lastSnapshot.activity !== 'sofa_nap';
      for (const item of steamSprites) {
        if (!showSteam) {
          item.sp.visible = false;
          continue;
        }
        const cyc = (simTime * 0.42 + item.offset) % 1.0;
        item.sp.visible = true;
        item.sp.position.set(
          0.30 + Math.sin(cyc * Math.PI * 2 + item.offset * 5) * 0.018,
          DESK_TOP_Y + 0.095 + cyc * 0.16,
          -0.07
        );
        const s = 0.036 + cyc * 0.042;
        item.sp.scale.set(s, s, 1);
        item.sp.material.opacity = Math.sin(cyc * Math.PI) * 0.45;
      }

      if (simTime - lastScreenDrawAt >= 0.28) {
        lastScreenDrawAt = simTime;
        const working = lastSnapshot.activity === 'desk_coding' || lastSnapshot.activity === 'desk_thinking';
        redrawLaptopScreen(simTime, lastSnapshot.activity, working);
      }
    }
  }

  function updateCamera(dtSec, simTime, vrm) {
    // 任务完成会跑到地毯上庆祝，固定机位拍不到人，这时一律跟人
    const preset = lastSnapshot.activity === 'celebrating' ? 'smart_follow' : (lastSnapshot.cameraPreset || 'smart_follow');
    let targetPos;
    let targetLook;
    let targetFov = 36.0;

    if (preset === 'overview') {
      // 19㎡ 扩容宽屏全景（卧室门、挂画、双人沙发、安全走廊茶几、2.1m大飘窗、高挑书柜与暖灯书桌层次舒展）
      targetPos = [1.75, 2.40, 5.30];
      targetLook = [0.42, 0.90, -0.60];
      targetFov = 37.0;
      if (currentBedroomActive) {
        targetPos = [2.48, 2.68, 4.78];
        targetLook = [-0.08, 1.00, -0.52];
        targetFov = 36.0;
      }
    } else if (preset === 'desk_close') {
      // 主播机位书桌中近景
      targetPos = [2.95, 1.50, 1.30];
      targetLook = [2.42, 0.94, -0.62];
      targetFov = 32.5;
      if (currentBedroomActive) {
        targetPos = [0.84, 1.48, 1.18];
        targetLook = [1.32, 0.94, -0.70];
      }
    } else if (preset === 'sofa_close') {
      // 左翼双人沙发与落地灯温馨微俯特写
      targetPos = [0.10, 1.48, 2.45];
      targetLook = [-0.45, 0.84, -0.20];
      targetFov = 33.0;
      if (currentBedroomActive) {
        targetPos = [0.95, 1.62, 2.75];
        targetLook = [-1.30, 0.80, 0.25];
      }
    } else {
      // 默认「舒展中远景柔跟」（扩容客厅中人物自然占画高 ~40%~46%，娇小可爱不压迫，滚轮随时推近看微表情！）
      const act = lastSnapshot.activity;
      const isDeskAct = (act === 'desk_coding' || act === 'desk_thinking');
      const isSofaAct = (act === 'sofa_sit' || act === 'sofa_nap');
      // 卧室床到书桌要绕过床尾，起身和走路时镜头先跟人，坐下再切书桌 / 床边机位
      const followWalk = currentBedroomActive && (currentPhase === 'sit_exit' || currentPhase === 'walking');
      if ((isDeskAct || (currentBedroomActive && act === 'bedroom_mirror')) && !followWalk) {
        targetLook = [2.20, 0.98, -0.65];
        targetPos = [3.20, 1.78, 2.60];
        targetFov = 34.5;
        if (currentBedroomActive) {
          // 电竞桌：机位右移拉远，机箱侧透不被屏幕挡住，桌腿灯也入画
          targetLook = [1.72, 0.92, -0.80];
          targetPos = [1.40, 1.80, 3.15];
        }
      } else if (isSofaAct && !followWalk) {
        // 正对沙发略偏右：左边壁炉、身后窗景、右边书墙都入画
        targetLook = [-0.28, 0.94, -0.40];
        targetPos = [1.02, 1.90, 4.15];
        targetFov = 37.0;
        if (currentBedroomActive) {
          // 床比沙发长，镜头略左移并压低，整张床和皇冠纱帘都要入画
          targetLook = [-0.86, 0.88, 0.05];
          targetPos = [1.70, 2.22, 4.25];
          const sleep = getSleep();
          if (sleep && sleep.isAsleep()) {
            // 睡着后镜头慢慢推近，看得清睡脸
            targetLook = [-1.42, 0.62, 0.38];
            targetPos = [0.35, 2.05, 3.05];
          }
        }
      } else {
        targetLook = [
          lerp(navX, currentBedroomActive ? -0.05 : 0.40, 0.48),
          1.00,
          lerp(navZ, -0.40, 0.48)
        ];
        targetPos = [
          targetLook[0] + (currentBedroomActive ? 1.75 : 0.85),
          targetLook[1] + 1.24,
          targetLook[2] + 3.95
        ];
        targetFov = 36.0;
      }
    }

    // 仅限小房间的互动近景聚焦：独立临时乘子 focusZoomMul = 0.82（不改 userZoomFactor），
    // 并按 55% 权重将观察焦点平滑拉向角色头部世界坐标，持续 2.2s 后柔顺复原
    const wantFocus = (isEnabled && simTime < focusUntilSimTime) ? 1.0 : 0.0;
    const focusRate = wantFocus > focusBlend ? 6.8 : 3.6;
    focusBlend += (wantFocus - focusBlend) * Math.min(1.0, dtSec * focusRate);
    if (focusBlend < 0.002 && wantFocus === 0.0) {
      focusBlend = 0.0;
      focusTargetVrm = null;
    }
    const focusZoomMul = lerp(1.0, 0.82, focusBlend);
    let finalLook = targetLook;
    // 推得越近越对准头部，否则放大的是家具不是她
    const closeUp = clamp((1.0 - userZoomFactor) / (1.0 - CLOSE_UP_ZOOM), 0.0, 1.0);
    if (focusBlend > 0.002 || closeUp > 0.0) {
      const headVrm = focusTargetVrm || vrm;
      const headNode = headVrm && headVrm.humanoid ? headVrm.humanoid.getRawBoneNode('head') : null;
      if (headNode) {
        headNode.getWorldPosition(focusHeadWorld);
      } else {
        focusHeadWorld.set(navX, currentSeatBlend > 0.5 ? 1.08 : 1.42, navZ);
      }
      focusHeadWorld.y -= 0.10 * closeUp; // 看向下巴附近，头顶和耳朵不被裁掉
      const headPull = Math.max(0.55 * focusBlend, 0.95 * closeUp);
      finalLook = [
        lerp(targetLook[0], focusHeadWorld.x, headPull),
        lerp(targetLook[1], focusHeadWorld.y, headPull),
        lerp(targetLook[2], focusHeadWorld.z, headPull)
      ];
    }

    // 叠加用户右键拖拽受限环视（±28°）+ 鼠标滚轮无级景别推拉（0.56x 特写 ↔ 1.32x 全景）× 互动临时聚焦乘子
    const dx = targetPos[0] - targetLook[0];
    const dy = targetPos[1] - targetLook[1];
    const dz = targetPos[2] - targetLook[2];
    // 近景机位本来就近，用户再推近时最多到 1.9m，否则头顶会被裁掉
    const presetDist = Math.hypot(dx, dy, dz);
    const baseDist = Math.max(presetDist * userZoomFactor, Math.min(1.9, presetDist)) * focusZoomMul;
    const baseYaw = Math.atan2(dx, dz);
    const basePitch = Math.asin(clamp(dy / Math.max(0.1, Math.hypot(dx, dy, dz)), -0.9, 0.9));
    // 电竞桌默认机位只拍得到侧脸，看脸时绕到显示器斜前方并抬高，免得显示器挡住嘴
    const atGamingDesk = currentBedroomActive && currentPhase === 'idle' && lastSnapshot.anchor === 'desk';
    const finalYaw = baseYaw + THREE.MathUtils.degToRad(orbitOffsetYawDeg + (atGamingDesk ? 21.0 * closeUp : 0.0));
    const finalPitch = clamp(basePitch + THREE.MathUtils.degToRad(orbitOffsetPitchDeg + (atGamingDesk ? 7.0 * closeUp : 0.0)), 0.08, 0.70);

    const rotPos = [
      finalLook[0] + baseDist * Math.cos(finalPitch) * Math.sin(finalYaw),
      finalLook[1] + baseDist * Math.sin(finalPitch),
      finalLook[2] + baseDist * Math.cos(finalPitch) * Math.cos(finalYaw)
    ];

    const camLerp = Math.min(1.0, dtSec * (focusBlend > 0.05 ? 5.2 : 3.8));
    smoothCamPos.lerp(tmpCamPos.set(rotPos[0], rotPos[1], rotPos[2]), camLerp);
    smoothCamTarget.lerp(tmpCamTarget.set(finalLook[0], finalLook[1], finalLook[2]), camLerp);
    smoothCamFov = lerp(smoothCamFov, targetFov, camLerp);

    rendererCtx.applyRoomCamera(
      [smoothCamPos.x, smoothCamPos.y, smoothCamPos.z],
      [smoothCamTarget.x, smoothCamTarget.y, smoothCamTarget.z],
      smoothCamFov
    );
  }

  function update(dtSec, simTime, vrm = null) {
    if (!isEnabled) {
      roomPoseOutput.active = false;
      return roomPoseOutput;
    }

    applyAtmosphere(dtSec, simTime);

    const anchorKey = ROOM_ANCHORS[lastSnapshot.anchor] ? lastSnapshot.anchor : 'sofa';
    const fromSpec = activeAnchors()[exitKey];
    const targetSpec = activeAnchors()[anchorKey];
    const nowMs = Date.now();
    const elapsedSec = Math.max(0.0, (nowMs - (lastSnapshot.startedAtUnixMs || nowMs)) / 1000.0);
    const totalDur = Math.max(0.0, Number(lastSnapshot.walkDurationSec) || 0.0);
    const sitExitDur = Math.max(0.0, Math.min(totalDur * 0.35, Number(lastSnapshot.sitExitDurationSec) || 0.0));
    const sitEnterDur = Math.max(0.0, Math.min(totalDur * 0.35, Number(lastSnapshot.sitEnterDurationSec) || 0.0));
    const pureWalkDur = Math.max(0.0, totalDur - sitExitDur - sitEnterDur);

    const smooth01 = (x) => {
      const c = clamp(x, 0.0, 1.0);
      return c * c * (3.0 - 2.0 * c);
    };

    let seatedAnchor = null;
    if (totalDur > 0.05 && elapsedSec < totalDur) {
      if (sitExitDur > 0.05 && elapsedSec < sitExitDur && exitStartSeatBlend > 0.05) {
        // 阶段 1：离座起身侧移回 standPoint（seatBlend 1 → 0，绝不直接从凳子里直穿书桌/茶几）
        currentPhase = 'sit_exit';
        const u = smooth01(elapsedSec / sitExitDur);
        const targetX = lerp(exitFromPos.x, fromSpec.stand.x, u);
        const targetZ = lerp(exitFromPos.z, fromSpec.stand.z, u);
        navX = lerp(navX, targetX, Math.min(1.0, dtSec * 14.0));
        navZ = lerp(navZ, targetZ, Math.min(1.0, dtSec * 14.0));
        const exitYaw = Math.atan2(fromSpec.stand.x - exitFromPos.x, fromSpec.stand.z - exitFromPos.z);
        navYaw = lerpAngle(navYaw, lerpAngle(fromSpec.yaw, exitYaw, u * 0.65), Math.min(1.0, dtSec * 7.5));
        currentSeatBlend = exitStartSeatBlend * (1.0 - u);
        seatedAnchor = exitKey;
      } else if (elapsedSec < sitExitDur + pureWalkDur) {
        // 阶段 2：全站立沿 OBB 零碰撞走廊漫步（Walk_Loop.vrma）
        currentPhase = 'walking';
        const walkT = pureWalkDur > 0.05 ? clamp((elapsedSec - sitExitDur) / pureWalkDur, 0.0, 1.0) : 1.0;
        const sample = samplePolyline(activeWalkWaypoints, walkT);
        navX = lerp(navX, sample.x, Math.min(1.0, dtSec * 12.0));
        navZ = lerp(navZ, sample.z, Math.min(1.0, dtSec * 12.0));
        const moveYaw = Math.atan2(sample.dirX, sample.dirZ);
        const desiredYaw = (walkT > 0.85)
          ? lerpAngle(moveYaw, targetSpec.yaw, (walkT - 0.85) / 0.15)
          : moveYaw;
        navYaw = lerpAngle(navYaw, desiredYaw, Math.min(1.0, dtSec * 7.0));
        currentSeatBlend = 0.0;
      } else {
        // 阶段 3：在侧前方 standPoint 转正并平滑滑坐进 seat（seatBlend 0 → 1，彻底告别到达瞬间下砸穿家具）
        currentPhase = 'sit_enter';
        const enterElapsed = elapsedSec - (sitExitDur + pureWalkDur);
        const u = sitEnterDur > 0.05 ? smooth01(enterElapsed / sitEnterDur) : 1.0;
        const targetX = lerp(targetSpec.stand.x, targetSpec.seat.x, u);
        const targetZ = lerp(targetSpec.stand.z, targetSpec.seat.z, u);
        navX = lerp(navX, targetX, Math.min(1.0, dtSec * 14.0));
        navZ = lerp(navZ, targetZ, Math.min(1.0, dtSec * 14.0));
        navYaw = lerpAngle(navYaw, targetSpec.yaw, Math.min(1.0, dtSec * 9.0));
        currentSeatBlend = targetSpec.isSeated ? u : 0.0;
        seatedAnchor = targetSpec.isSeated ? anchorKey : null;
      }
    } else {
      currentPhase = 'idle';
      navX = lerp(navX, targetSpec.seat.x, Math.min(1.0, dtSec * 9.0));
      navZ = lerp(navZ, targetSpec.seat.z, Math.min(1.0, dtSec * 9.0));
      navYaw = lerpAngle(navYaw, targetSpec.yaw, Math.min(1.0, dtSec * 6.5));
      currentSeatBlend = targetSpec.isSeated ? 1.0 : 0.0;
      seatedAnchor = targetSpec.isSeated ? anchorKey : null;
    }

    lastVrm = vrm;
    const sleep = getSleep();
    if (sleep) sleep.tickWipe(dtSec);
    let sleepFrame = null;
    if (sleep && vrm && (sleep.isActive() || (currentBedroomActive && (currentPhase === 'idle' || currentPhase === 'sit_enter') && lastSnapshot.activity === 'sofa_nap'))) {
      if (!sleep.isActive()) sleep.start(navX, navZ, currentSeatBlend);
      // WHY-NOT: 不要在这里先把根节点扶正再放平；中间那一下会进头发弹簧的计算，头发每帧被猛甩一次
      sleepFrame = sleep.update(dtSec, simTime, vrm, rendererCtx.avatarNavRoot);
      if (sleepFrame) {
        navX = sleepNav.x = sleepFrame.x;
        navZ = sleepNav.z = sleepFrame.z;
        navYaw = lerpAngle(navYaw, sleepFrame.yaw, Math.min(1.0, dtSec * 8.0));
        currentPhase = sleepFrame.phase;
        currentSeatBlend = sleepFrame.seatBlend;
        seatedAnchor = sleepFrame.seated ? 'sofa' : null;
      } else if (pendingSnapshot) {
        const next = pendingSnapshot;
        pendingSnapshot = null;
        startShift = { orig: next.startedAtUnixMs, now: Date.now() };
        const inPlace = !(Number(next.walkDurationSec) > 0.05);
        navX = sleepNav.x;
        navZ = sleepNav.z;
        currentPhase = inPlace ? 'idle' : 'walking'; // 走路类动作从帘子位置接着走，不闪回床边
        currentSeatBlend = inPlace ? 1.0 : 0.0;
        applySnapshot(next);
      }
    }
    if (!sleep || !sleep.isActive()) { sleepNav.x = navX; sleepNav.z = navZ; }

    const walkingNow = currentPhase === 'walking';
    if (!(sleepFrame && sleepFrame.transform)) {
      rendererCtx.avatarNavRoot.position.set(navX, 0, navZ);
      rendererCtx.avatarNavRoot.rotation.set(0, navYaw, 0);
    }

    const isNappingNow = currentPhase === 'idle' && lastSnapshot.activity === 'sofa_nap';
    const glanceCycle = Math.sin(simTime * 0.42);
    const shouldGlanceCamera = currentPhase === 'idle' && (!isNappingNow || (sleepFrame && sleepFrame.activity === 'bed_change')) && (glanceCycle > 0.78 || focusBlend > 0.15);
    const lookTarget = shouldGlanceCamera
      ? [smoothCamPos.x, smoothCamPos.y - 0.14, smoothCamPos.z]
      : targetSpec.lookTarget;

    const activityAfterWalk = Math.max(0.0, elapsedSec - totalDur);
    roomPoseOutput.active = true;
    roomPoseOutput.phase = currentPhase;
    roomPoseOutput.isWalking = walkingNow;
    roomPoseOutput.walkSpeedRatio = walkingNow ? 0.96 : 0.0;
    roomPoseOutput.seatBlend = currentSeatBlend;
    roomPoseOutput.seatedAnchor = seatedAnchor;
    roomPoseOutput.activity = sleepFrame ? sleepFrame.activity : lastSnapshot.activity;
    roomPoseOutput.lieBlend = sleepFrame ? sleepFrame.lie : 0.0;
    roomPoseOutput.sleepSettled = Boolean(sleepFrame && sleepFrame.settled);
    roomPoseOutput.anchor = anchorKey;
    roomPoseOutput.celebrateInPlace = Boolean(lastSnapshot.celebrateInPlace);
    roomPoseOutput.stretchProgress = (lastSnapshot.activity === 'rug_stretch' && currentPhase === 'idle')
      ? clamp(activityAfterWalk / 3.4, 0.0, 1.0)
      : 0.0;
    roomPoseOutput.lookTargetWorld = lookTarget;
    roomPoseOutput.isGaming = currentBedroomActive;
    // 桌前情绪起伏：电竞桌的输赢见 vrm_game_react.js（gameLoseT 为红温捶桌已过秒数，其余时候为负）；
    // 客厅工作同样 30 秒烦躁一次，每次 3.6 秒（deskSurge）
    const atDesk = currentPhase === 'idle' && (lastSnapshot.activity === 'desk_coding' || lastSnapshot.activity === 'desk_thinking');
    const round = gameRounds.update(simTime, currentBedroomActive && atDesk);
    roomPoseOutput.gameRound = round;
    roomPoseOutput.gameLoseT = round && round.kind === 'rage' ? round.t : -1.0;
    const surgeT = (simTime % MOOD_EVERY_SEC) - MOOD_EVERY_SEC * 0.5;
    roomPoseOutput.deskSurge = !currentBedroomActive && surgeT > 0.0 && surgeT < 3.6 ? Math.min(1.0, Math.sin((surgeT / 3.6) * Math.PI) * 1.8) : 0.0;

    updateCamera(dtSec, simTime, vrm);
    return roomPoseOutput;
  }

  /**
   * 精准 3D 点击命中：先判角色骨骼屏幕投影，再判家具/卧室门 Raycaster 交互
   */
  function pickTapTarget(vrm, nx, nyTopDown) {
    const ndcX = nx * 2.0 - 1.0;
    const ndcY = (1.0 - nyTopDown) * 2.0 - 1.0;

    tmpNDC.set(ndcX, ndcY);
    raycaster.setFromCamera(tmpNDC, rendererCtx.camera);
    if (vrm && vrm.humanoid) {
      // 按真实身体大小判断（米），镜头拉近拉远都点得准。WHY-NOT: 不用屏幕距离，拉近后点头顶会落空
      const parts = [['head', 0.22, 0.17, 'head'], ['head', 0.08, 0.13, 'face'], ['chest', 0.04, 0.17, 'body'],
        ['hips', 0.0, 0.17, 'body'], ['leftLowerLeg', 0.0, 0.12, 'body'], ['rightLowerLeg', 0.0, 0.12, 'body']];
      let best = null;
      for (const [boneName, up, radius, region] of parts) {
        const b = vrm.humanoid.getRawBoneNode(boneName);
        if (!b) continue;
        b.getWorldPosition(tmpVec);
        tmpVec.y += up;
        const ratio = raycaster.ray.distanceToPoint(tmpVec) / radius;
        if (ratio <= 1.0 && (!best || ratio < best.dist)) best = { kind: 'pet', region, dist: ratio };
      }
      if (best) return best;
    }

    const intersects = raycaster.intersectObjects(interactiveMeshes, false);
    if (intersects.length > 0) {
      const hitTarget = intersects[0].object.userData.interactTarget;
      if (hitTarget) {
        return { kind: 'room', target: hitTarget };
      }
    }
    return { kind: 'none' };
  }

  function lightPeakWeight(col) {
    if (!col) return 1.0;
    const lum = 0.2126 * col.r + 0.7152 * col.g + 0.0722 * col.b;
    const mx = Math.max(col.r, col.g, col.b);
    return 0.5 * lum + 0.5 * mx;
  }

  function getEffectiveAvatarIrradiance() {
    const lights = rendererCtx.lights;
    const key = roomKeyLight.intensity * lightPeakWeight(roomKeyLight.color);
    const hemi = (lights && lights.hemiLight) ? lights.hemiLight.intensity * lightPeakWeight(lights.hemiLight.color) : 0;
    const fill = (lights && lights.fillLight) ? lights.fillLight.intensity * lightPeakWeight(lights.fillLight.color) : 0;
    const rim = (lights && lights.rimLight) ? lights.rimLight.intensity * lightPeakWeight(lights.rimLight.color) * 0.45 : 0;
    // 估算角色所在位置感受到的房间总受光（主光+半球+补光+背光+近身点光源衰减贡献）
    const pA = sharedLampA.intensity * lightPeakWeight(sharedLampA.color);
    const pB = sharedLampB.intensity * lightPeakWeight(sharedLampB.color);
    const pC = sharedLampC.intensity * lightPeakWeight(sharedLampC.color);
    const pointContrib = currentBedroomActive
      ? (pA * 0.45 + pB * 0.35)
      : (pA * 0.30 + pB * 0.40 + pC * 0.45);
    return key + hemi + fill + rim + pointContrib;
  }

  return {
    root: roomRoot,
    setEnabled,
    isEnabled: () => isEnabled,
    applySnapshot,
    adjustOrbit,
    adjustZoom,
    setCloseUp,
    triggerInteractionFocus,
    setTypingReach,
    update,
    pickTapTarget,
    getEffectiveAvatarIrradiance,
    onVrmDisposed,
    getState: () => ({
      enabled: isEnabled,
      roomScene: currentBedroomActive ? 'bedroom' : 'living_room',
      bedroomBuilt: Boolean(bedroomPack),
      seq: lastSnapshot.seq,
      anchor: lastSnapshot.anchor,
      activity: lastSnapshot.activity,
      weather: lastSnapshot.resolvedWeather,
      cameraPreset: lastSnapshot.cameraPreset,
      lampOn: lastSnapshot.lampOn,
      isWalking: roomPoseOutput.isWalking,
      userZoomFactor: Number(userZoomFactor.toFixed(3)),
      focusBlend: Number(focusBlend.toFixed(3)),
      navPos: [Number(navX.toFixed(2)), Number(navZ.toFixed(2))]
    })
  };
}

/**
 * 3D 治愈宽敞大客厅懒构建代理壳：透明桌面模式下零房间几何体/纹理/光源开销，首次切入 cozy_room 时按需构建。
 */
export function createCozyRoomController(scene, rendererCtx, deps) {
  const roomRoot = new THREE.Group();
  roomRoot.name = 'CozyStarLivingRoomRoot';
  roomRoot.visible = false;
  scene.add(roomRoot);

  let impl = null;
  let savedArmLen = 0.47;
  let savedSnap = null;
  const inactivePose = { active: false };

  function ensureImpl() {
    if (impl) return impl;
    impl = createCozyRoomControllerImpl(roomRoot, rendererCtx, deps);
    impl.setTypingReach(savedArmLen);
    if (savedSnap) impl.applySnapshot(savedSnap, true);
    return impl;
  }

  return {
    root: roomRoot,
    setEnabled(flag) {
      if (flag) {
        ensureImpl().setEnabled(true);
      } else if (impl) {
        impl.setEnabled(false);
      }
    },
    isEnabled: () => (impl ? impl.isEnabled() : false),
    applySnapshot(snap, forceSnapPosition = false) {
      if (impl) {
        impl.applySnapshot(snap, forceSnapPosition);
      } else if (snap && typeof snap === 'object') {
        const incomingSeq = Number(snap.seq) || 0;
        const prevSeq = savedSnap ? (Number(savedSnap.seq) || 0) : 0;
        if (forceSnapPosition || incomingSeq === 0 || incomingSeq >= prevSeq) {
          savedSnap = savedSnap ? { ...savedSnap, ...snap } : { ...snap };
        }
      }
    },
    adjustOrbit(dx, dy) { if (impl) impl.adjustOrbit(dx, dy); },
    adjustZoom(delta) { if (impl) impl.adjustZoom(delta); },
    setCloseUp(on) { if (impl) impl.setCloseUp(on); },
    triggerInteractionFocus(vrm, simTime, dur) { if (impl) impl.triggerInteractionFocus(vrm, simTime, dur); },
    onVrmDisposed() { if (impl) impl.onVrmDisposed(); },
    setTypingReach(armLen) {
      savedArmLen = armLen;
      if (impl) impl.setTypingReach(armLen);
    },
    update(dtSec, simTime, vrm = null) {
      return impl ? impl.update(dtSec, simTime, vrm) : inactivePose;
    },
    pickTapTarget(vrm, nx, nyTopDown) {
      return impl ? impl.pickTapTarget(vrm, nx, nyTopDown) : { kind: 'none' };
    },
    getEffectiveAvatarIrradiance: () => (impl ? impl.getEffectiveAvatarIrradiance() : 0),
    getState: () => (impl ? impl.getState() : {
      enabled: false,
      roomScene: savedSnap && savedSnap.roomScene === 'bedroom' ? 'bedroom' : 'living_room',
      bedroomBuilt: false,
      seq: savedSnap ? (Number(savedSnap.seq) || 0) : 0,
      anchor: (savedSnap && savedSnap.anchor) || 'sofa',
      activity: (savedSnap && savedSnap.activity) || 'sofa_sit',
      weather: (savedSnap && savedSnap.resolvedWeather) || 'night',
      cameraPreset: (savedSnap && savedSnap.cameraPreset) || 'smart_follow',
      lampOn: savedSnap ? Boolean(savedSnap.lampOn) : true,
      isWalking: false,
      userZoomFactor: 1.0,
      focusBlend: 0.0,
      navPos: [0, 0]
    })
  };
}
