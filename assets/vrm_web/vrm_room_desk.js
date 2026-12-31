import * as THREE from 'three';
import { DESK_CENTER, DESK_HALF, DESK_TOP_Y, DESK_YAW } from './vrm_room_nav.js';
import {
  addSoftAnimeOutline,
  buildOrganicPottedPlant,
  createContactDecal,
  createDeskMatTexture,
  createLaptopScreenCanvas,
  createRoundedSlabGeometry,
  createSteamTexture,
  tagInteractive
} from './vrm_room_assets.js';

/**
 * 右翼靠窗书房工作区：精装日系二次元书桌（双抽屉 + 金拉手 + 星月大桌垫 + 手账钢笔 + 无线鼠标 + 笔记本 + 盆栽 + 复古台灯）
 */
export function buildStudyDeskGroup({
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
  deskProps
}) {
  const deskGroup = new THREE.Group();
  deskGroup.name = 'StudyDeskRoot';
  deskGroup.position.set(DESK_CENTER.x, 0.0, DESK_CENTER.z);
  deskGroup.rotation.y = DESK_YAW;

  // 书桌外壳分组（支持外置 GLB 热替换，同时严丝合缝保留桌面所有功能件与 DESK_TOP_Y 标定！）
  const deskShellGroup = new THREE.Group();
  deskShellGroup.name = 'StudyDeskShell';

  // 主桌面：1.70 × 0.66，顶面严格等于 DESK_TOP_Y
  const deskBox = (w, h, d, mat, x, y, z) => {
    const m = new THREE.Mesh(createRoundedSlabGeometry(w, d, h, 0.02), mat);
    m.position.set(x, y, z);
    deskShellGroup.add(m);
  };
  const dz = DESK_HALF.shiftZ;
  const deskTop = new THREE.Mesh(createRoundedSlabGeometry(DESK_HALF.w * 2, DESK_HALF.d * 2, 0.036, 0.05), woodMat);
  deskTop.position.set(0, DESK_TOP_Y - 0.038, dz);
  deskShellGroup.add(deskTop);
  // 两侧落地抽屉柜，中间留出放腿的位置；背板朝镜头，免得看到空桌底
  for (const s of [-1, 1]) {
    deskBox(0.40, 0.56, 0.56, creamSoftMat, s * 0.62, 0.075, dz);
    deskBox(0.36, 0.07, 0.50, darkWoodMat, s * 0.62, 0.0, dz);
    for (const y of [0.11, 0.29, 0.47]) {
      deskBox(0.34, 0.145, 0.014, trimWhiteMat, s * 0.62, y, dz - 0.285);
      deskBox(0.34, 0.145, 0.014, trimWhiteMat, s * 0.62, y, dz + 0.285);
      for (const f of [-1, 1]) {
        const pull = new THREE.Mesh(new THREE.SphereGeometry(0.014, 10, 8), goldTrimMat);
        pull.position.set(s * 0.62, y + 0.074, dz + f * 0.298);
        deskShellGroup.add(pull);
      }
    }
  }
  deskBox(0.86, 0.30, 0.022, creamSoftMat, 0, 0.335, dz + 0.24);
  deskGroup.add(deskShellGroup);

  const deskDecal = createContactDecal(0.92, 0.40, 0.28);
  deskDecal.position.z += dz;
  deskGroup.add(deskDecal);

  // 二次元星月软萌大桌垫（改受光 4 阶柔和 Toon，消灭夜晚刺眼灯箱并承接桌面轻柔投影）
  const deskMatTex = createDeskMatTexture();
  if (deskMatTex) {
    const deskMat = new THREE.Mesh(
      new THREE.PlaneGeometry(0.72, 0.34),
      new THREE.MeshToonMaterial({
        map: deskMatTex,
        gradientMap: softArchToonGrad,
        transparent: true,
        opacity: 0.96,
        depthWrite: false
      })
    );
    deskMat.rotation.x = -Math.PI * 0.5;
    // 保持 DESK_SEAT -> DESK_CENTER = 0.54m 零穿抽屉，仅将桌垫向近人侧近移 5.5cm (-0.03 -> -0.085)
    deskMat.position.set(-0.02, DESK_TOP_Y + 0.002, -0.085);
    deskMat.userData.shadowRole = 'receiverOnly';
    deskGroup.add(deskMat);
  }

  // 精致珍珠银白笔记本（统一挂载于 DESK_TOP_Y，向近人侧近移 5.5cm 至 z=-0.075 配合上身微倾精准落键位）
  const laptopGroup = new THREE.Group();
  laptopGroup.position.set(0.02, DESK_TOP_Y + 0.004, -0.075);
  laptopGroup.rotation.y = -0.14;
  // 珍珠银白笔记本（统一 MeshToonMaterial 减少独立 PBR Shader Program 编译）
  const laptopBodyMat = new THREE.MeshToonMaterial({ color: 0xf4f5fc, gradientMap: animeFurnitureToonGrad });
  const laptopBase = new THREE.Mesh(createRoundedSlabGeometry(0.33, 0.21, 0.013, 0.015), laptopBodyMat);
  laptopGroup.add(laptopBase);
  // 程序化精致键盘键帽 + 触控板贴图（告别纯色灰方块）
  const kbCanvas = document.createElement('canvas');
  kbCanvas.width = 256;
  kbCanvas.height = 128;
  const kbCtx = kbCanvas.getContext('2d');
  if (kbCtx) {
    kbCtx.fillStyle = '#e3e6f4';
    kbCtx.fillRect(0, 0, 256, 128);
    // 键盘凹槽区
    kbCtx.fillStyle = '#cfd4e8';
    kbCtx.fillRect(10, 8, 236, 76);
    // 5 排精致圆角键帽
    kbCtx.fillStyle = '#4a4f70';
    for (let r = 0; r < 5; r++) {
      const cols = r === 4 ? 7 : 13;
      const y = 12 + r * 14;
      for (let c = 0; c < cols; c++) {
        const w = (r === 4 && c === 3) ? 62 : (r === 4 ? 22 : 15);
        const x = r === 4
          ? (c < 3 ? 14 + c * 25 : (c === 3 ? 89 : 156 + (c - 4) * 26))
          : 14 + c * 17.5;
        kbCtx.fillRect(x, y, w, 10);
      }
    }
    // 柔和触控板
    kbCtx.fillStyle = '#d7dcf0';
    kbCtx.fillRect(86, 92, 84, 30);
    kbCtx.strokeStyle = '#b4bcd9';
    kbCtx.lineWidth = 2;
    kbCtx.strokeRect(86, 92, 84, 30);
  }
  const kbTex = new THREE.CanvasTexture(kbCanvas);
  kbTex.colorSpace = THREE.SRGBColorSpace;
  const kbPad = new THREE.Mesh(
    new THREE.PlaneGeometry(0.30, 0.165),
    new THREE.MeshToonMaterial({ map: kbTex, gradientMap: animeFurnitureToonGrad })
  );
  kbPad.rotation.x = -Math.PI * 0.5;
  kbPad.position.set(0, 0.0185, -0.008);
  laptopGroup.add(kbPad);

  const screenPack = createLaptopScreenCanvas();
  const screenMat = new THREE.MeshBasicMaterial({ map: screenPack.tex });
  const lidGroup = new THREE.Group();
  lidGroup.position.set(0, 0.013, 0.098);
  lidGroup.rotation.x = 0.24;
  const lidBack = new THREE.Mesh(new THREE.BoxGeometry(0.32, 0.20, 0.01), laptopBodyMat);
  lidBack.position.set(0, 0.10, 0.005);
  lidGroup.add(lidBack);
  // 笔记本 A 面外壳暖金星芒小 Logo（消除相机视角的纯灰素背感）
  const logoCanvas = document.createElement('canvas');
  logoCanvas.width = 128;
  logoCanvas.height = 128;
  const lgCtx = logoCanvas.getContext('2d');
  if (lgCtx) {
    lgCtx.clearRect(0, 0, 128, 128);
    lgCtx.fillStyle = '#d8b56c';
    lgCtx.beginPath();
    lgCtx.moveTo(64, 18);
    lgCtx.quadraticCurveTo(68, 58, 108, 64);
    lgCtx.quadraticCurveTo(68, 70, 64, 110);
    lgCtx.quadraticCurveTo(60, 70, 20, 64);
    lgCtx.quadraticCurveTo(60, 58, 64, 18);
    lgCtx.closePath();
    lgCtx.fill();
  }
  const logoTex = new THREE.CanvasTexture(logoCanvas);
  logoTex.colorSpace = THREE.SRGBColorSpace;
  const lidLogo = new THREE.Mesh(
    new THREE.PlaneGeometry(0.048, 0.048),
    new THREE.MeshBasicMaterial({ map: logoTex, transparent: true, depthWrite: false })
  );
  lidLogo.position.set(0, 0.102, 0.011);
  lidGroup.add(lidLogo);
  const lidDisplay = new THREE.Mesh(new THREE.PlaneGeometry(0.295, 0.178), screenMat);
  lidDisplay.position.set(0, 0.10, -0.002);
  lidDisplay.rotation.y = Math.PI;
  lidGroup.add(lidDisplay);
  laptopGroup.add(lidGroup);
  deskGroup.add(laptopGroup);

  // 樱粉圆润无线鼠标（置于笔记本右侧桌垫上）
  const mouseMesh = new THREE.Mesh(new THREE.SphereGeometry(0.026, 12, 10), pastelPinkMat);
  mouseMesh.scale.set(0.82, 0.56, 1.18);
  mouseMesh.position.set(0.23, DESK_TOP_Y + 0.014, -0.11);
  addSoftAnimeOutline(mouseMesh, 1.07, 0x765470, 0.55);
  deskGroup.add(mouseMesh);

  // 左侧摊开的手账本 + 彩签 + 金色小钢笔
  const notebookGroup = new THREE.Group();
  notebookGroup.position.set(-0.34, DESK_TOP_Y + 0.008, -0.07);
  notebookGroup.rotation.y = 0.24;
  const nbCover = new THREE.Mesh(new THREE.BoxGeometry(0.17, 0.012, 0.12), lavenderSoftMat);
  notebookGroup.add(nbCover);
  const nbPages = new THREE.Mesh(new THREE.BoxGeometry(0.156, 0.014, 0.108), trimWhiteMat);
  nbPages.position.y = 0.003;
  notebookGroup.add(nbPages);
  const pen = new THREE.Mesh(new THREE.CylinderGeometry(0.004, 0.003, 0.125, 8), goldTrimMat);
  pen.rotation.z = Math.PI * 0.5;
  pen.rotation.y = -0.35;
  pen.position.set(0.02, 0.014, 0.02);
  notebookGroup.add(pen);
  deskGroup.add(notebookGroup);

  // 猫爪杯、笔筒、月亮小夜灯（杯口热气粒子的位置与杯子对齐）
  deskGroup.add(deskProps);

  // 书桌左后角迷你弯曲叶柄真叶盆栽
  const deskPlant = buildOrganicPottedPlant(creamSoftMat, deepLeafMat, mintLeafMat, soilMat, 0.80);
  deskPlant.position.set(-0.72, DESK_TOP_Y + 0.002, 0.24);
  deskGroup.add(deskPlant);

  const steamTex = createSteamTexture();
  const steamSprites = [];
  for (let i = 0; i < 3; i++) {
    const sp = new THREE.Sprite(new THREE.SpriteMaterial({
      map: steamTex,
      transparent: true,
      opacity: 0.0,
      depthWrite: false
    }));
    sp.position.set(0.30, DESK_TOP_Y + 0.11, -0.07);
    deskGroup.add(sp);
    steamSprites.push({ sp, offset: i / 3.0 });
  }

  tagInteractive(deskGroup, 'desk');

  // 复古暖黄菇帽小台灯（放书桌远端右角 +0.41，统一挂载于 DESK_TOP_Y）
  const lampGroup = new THREE.Group();
  lampGroup.position.set(0.62, DESK_TOP_Y + 0.002, 0.17);
  const lampBase = new THREE.Mesh(new THREE.CylinderGeometry(0.056, 0.066, 0.024, 16), goldTrimMat);
  lampBase.position.y = 0.012;
  lampGroup.add(lampBase);
  const lampStem = new THREE.Mesh(new THREE.CylinderGeometry(0.012, 0.014, 0.25, 10), goldTrimMat);
  lampStem.position.y = 0.135;
  lampGroup.add(lampStem);
  const lampShadeMat = new THREE.MeshToonMaterial({
    color: 0xfff0cc,
    emissive: 0xffc668,
    emissiveIntensity: 0.85,
    gradientMap: animeFurnitureToonGrad
  });
  const lampShade = new THREE.Mesh(new THREE.SphereGeometry(0.098, 20, 14, 0, Math.PI * 2, 0, Math.PI * 0.56), lampShadeMat);
  lampShade.position.y = 0.245;
  lampShade.userData.shadowRole = 'none';
  lampGroup.add(lampShade);
  const livingDeskLampAnchor = new THREE.Object3D();
  livingDeskLampAnchor.position.set(-0.08, 0.22, -0.04);
  lampGroup.add(livingDeskLampAnchor);
  tagInteractive(lampGroup, 'lamp');
  deskGroup.add(lampGroup);

  return {
    deskGroup,
    livingDeskLampAnchor,
    laptopGroup,
    kbPad,
    screenPack,
    lampShadeMat,
    steamSprites
  };
}
