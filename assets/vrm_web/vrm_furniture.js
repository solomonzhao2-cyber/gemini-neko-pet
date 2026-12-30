import * as THREE from 'three';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';
import { VRMUtils } from '@pixiv/three-vrm';

function clamp(v, lo, hi) {
  return Math.max(lo, Math.min(hi, v));
}

function easeOutBack(t) {
  const c1 = 1.55;
  const c3 = c1 + 1.0;
  const x = clamp(t, 0.0, 1.0) - 1.0;
  return 1.0 + c3 * x * x * x + c1 * x * x;
}

function createStarSparkTexture() {
  const size = 64;
  const canvas = document.createElement('canvas');
  canvas.width = size;
  canvas.height = size;
  const ctx = canvas.getContext('2d');
  if (!ctx) return null;
  ctx.clearRect(0, 0, size, size);
  const cx = size * 0.5;
  const cy = size * 0.5;

  const glow = ctx.createRadialGradient(cx, cy, 1, cx, cy, size * 0.46);
  glow.addColorStop(0.0, 'rgba(255, 250, 232, 1.0)');
  glow.addColorStop(0.35, 'rgba(246, 219, 142, 0.78)');
  glow.addColorStop(0.75, 'rgba(170, 152, 255, 0.25)');
  glow.addColorStop(1.0, 'rgba(170, 152, 255, 0.0)');
  ctx.fillStyle = glow;
  ctx.fillRect(0, 0, size, size);

  ctx.fillStyle = '#FFFDF4';
  ctx.beginPath();
  ctx.moveTo(cx, cy - 22);
  ctx.quadraticCurveTo(cx + 3, cy - 3, cx + 22, cy);
  ctx.quadraticCurveTo(cx + 3, cy + 3, cx, cy + 22);
  ctx.quadraticCurveTo(cx - 3, cy + 3, cx - 22, cy);
  ctx.quadraticCurveTo(cx - 3, cy - 3, cx, cy - 22);
  ctx.closePath();
  ctx.fill();

  const tex = new THREE.CanvasTexture(canvas);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

export function createSleepZTexture(label) {
  const size = 96;
  const canvas = document.createElement('canvas');
  canvas.width = size;
  canvas.height = size;
  const ctx = canvas.getContext('2d');
  if (!ctx) return null;
  ctx.clearRect(0, 0, size, size);
  ctx.font = '800 54px "SF Pro Rounded", -apple-system, sans-serif';
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  ctx.lineJoin = 'round';
  ctx.lineWidth = 8;
  ctx.strokeStyle = 'rgba(72, 62, 138, 0.65)';
  ctx.strokeText(label, size * 0.5, size * 0.52);

  const grad = ctx.createLinearGradient(0, 18, 0, 78);
  grad.addColorStop(0.0, '#FFF8DF');
  grad.addColorStop(0.55, '#E4D8FF');
  grad.addColorStop(1.0, '#C7B8FF');
  ctx.fillStyle = grad;
  ctx.fillText(label, size * 0.5, size * 0.52);

  const tex = new THREE.CanvasTexture(canvas);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

function createRugTexture() {
  const size = 256;
  const canvas = document.createElement('canvas');
  canvas.width = size;
  canvas.height = size;
  const ctx = canvas.getContext('2d');
  if (!ctx) return null;
  const cx = size * 0.5;
  const cy = size * 0.5;
  const grad = ctx.createRadialGradient(cx, cy, 12, cx, cy, size * 0.49);
  grad.addColorStop(0.0, 'rgba(246, 241, 255, 0.94)');
  grad.addColorStop(0.62, 'rgba(222, 212, 248, 0.90)');
  grad.addColorStop(0.86, 'rgba(182, 166, 236, 0.78)');
  grad.addColorStop(1.0, 'rgba(182, 166, 236, 0.0)');
  ctx.fillStyle = grad;
  ctx.fillRect(0, 0, size, size);

  ctx.strokeStyle = 'rgba(246, 219, 142, 0.68)';
  ctx.lineWidth = 4;
  ctx.beginPath();
  ctx.arc(cx, cy, size * 0.39, 0, Math.PI * 2);
  ctx.stroke();

  const tex = new THREE.CanvasTexture(canvas);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

function createStarPillowMesh() {
  const group = new THREE.Group();
  group.name = 'PocketSofaStarPillow';

  const pillowMat = new THREE.MeshStandardMaterial({
    color: 0xf7e4a8,
    emissive: 0x6b5620,
    emissiveIntensity: 0.16,
    roughness: 0.78,
    metalness: 0.05
  });
  const trimMat = new THREE.MeshStandardMaterial({
    color: 0xfff8e2,
    roughness: 0.65,
    metalness: 0.08
  });

  // 圆润膨鼓星月抱枕本体
  const core = new THREE.Mesh(new THREE.SphereGeometry(0.145, 22, 18), pillowMat);
  core.scale.set(1.12, 0.96, 0.56);
  group.add(core);

  // 抱枕四角小流苏/星角
  for (let i = 0; i < 4; i++) {
    const a = (i / 4) * Math.PI * 2 + Math.PI * 0.25;
    const tip = new THREE.Mesh(new THREE.SphereGeometry(0.036, 12, 10), trimMat);
    tip.position.set(Math.cos(a) * 0.135, Math.sin(a) * 0.118, 0.0);
    tip.scale.set(1.0, 1.0, 0.7);
    group.add(tip);
  }

  // 中心精致四芒星扣饰
  const starShape = new THREE.Shape();
  starShape.moveTo(0, 0.044);
  starShape.quadraticCurveTo(0.008, 0.008, 0.044, 0);
  starShape.quadraticCurveTo(0.008, -0.008, 0, -0.044);
  starShape.quadraticCurveTo(-0.008, -0.008, -0.044, 0);
  starShape.quadraticCurveTo(-0.008, 0.008, 0, 0.044);
  const starGeo = new THREE.ExtrudeGeometry(starShape, { depth: 0.01, bevelEnabled: false });
  const star = new THREE.Mesh(starGeo, trimMat);
  star.position.set(0, 0, 0.076);
  group.add(star);

  return group;
}

/**
 * 构建专为 gemini_maiden.vrm（身高 ~1.55m、膝高 ~0.53m）标定的 Q 萌星月单人懒人沙发。
 * 坐面顶高度严格标定在 Y = 0.485m，靠背前表面在 Z = -0.175m，
 * 保证猫娘坐姿臀部自然落垫、小腿垂于前缘轻晃、躺靠打盹贴合靠背与星枕且绝不穿模。
 */
export function buildProceduralStarSofa() {
  const sofa = new THREE.Group();
  sofa.name = 'ProceduralStarMoonSofa';

  // 柔和奶白 + 淡薰衣草紫 + 暖香槟金高质感材质
  const creamFabric = new THREE.MeshStandardMaterial({
    color: 0xf7f3ff,
    emissive: 0x3b315d,
    emissiveIntensity: 0.08,
    roughness: 0.86,
    metalness: 0.02
  });
  const lavenderFabric = new THREE.MeshStandardMaterial({
    color: 0xc9b9f5,
    emissive: 0x3f2e78,
    emissiveIntensity: 0.12,
    roughness: 0.84,
    metalness: 0.04
  });
  const deepTrimFabric = new THREE.MeshStandardMaterial({
    color: 0x9b88dc,
    emissive: 0x342466,
    emissiveIntensity: 0.14,
    roughness: 0.76,
    metalness: 0.06
  });
  const earInnerMat = new THREE.MeshStandardMaterial({
    color: 0xf6c9dc,
    emissive: 0x612d47,
    emissiveIntensity: 0.10,
    roughness: 0.82,
    metalness: 0.02
  });
  const woodGoldMat = new THREE.MeshStandardMaterial({
    color: 0xe6c896,
    emissive: 0x4b3818,
    emissiveIntensity: 0.10,
    roughness: 0.42,
    metalness: 0.22
  });

  // 1. 脚下柔光星云小圆毯
  const rugTex = createRugTexture();
  if (rugTex) {
    const rugMat = new THREE.MeshBasicMaterial({
      map: rugTex,
      transparent: true,
      opacity: 0.90,
      depthWrite: false
    });
    const rug = new THREE.Mesh(new THREE.PlaneGeometry(1.18, 1.06), rugMat);
    rug.rotation.x = -Math.PI * 0.5;
    rug.position.set(0, 0.004, 0.06);
    sofa.add(rug);
  }

  // 2. 四只圆润小木脚
  const legGeo = new THREE.CylinderGeometry(0.030, 0.020, 0.11, 14);
  const legOffsets = [
    [-0.31, 0.055, 0.16],
    [0.31, 0.055, 0.16],
    [-0.31, 0.055, -0.24],
    [0.31, 0.055, -0.24]
  ];
  for (const [lx, ly, lz] of legOffsets) {
    const leg = new THREE.Mesh(legGeo, woodGoldMat);
    leg.position.set(lx, ly, lz);
    leg.rotation.z = lx < 0 ? 0.10 : -0.10;
    leg.rotation.x = lz > 0 ? 0.08 : -0.08;
    sofa.add(leg);
  }

  // 3. 底部薰衣草紫包边软座框架（前壁略收紧，给裙摆与后丝带留出充裕净空，彻底杜绝穿模）
  const baseBody = new THREE.Mesh(new THREE.CylinderGeometry(0.44, 0.41, 0.22, 28), lavenderFabric);
  baseBody.scale.set(1.04, 1.0, 0.72);
  baseBody.position.set(0, 0.215, -0.045);
  sofa.add(baseBody);

  // 底座香槟金滚边装饰环
  const trimRing = new THREE.Mesh(new THREE.TorusGeometry(0.425, 0.015, 10, 36), woodGoldMat);
  trimRing.rotation.x = Math.PI * 0.5;
  trimRing.scale.set(1.04, 0.72, 1.0);
  trimRing.position.set(0, 0.32, -0.045);
  sofa.add(trimRing);

  // 4. 一体化超厚奶白云朵主坐垫（圆润完整无接缝，顶面精准停在 Y = 0.475m，前缘 Z ≈ +0.26m）
  const cushion = new THREE.Mesh(new THREE.SphereGeometry(0.43, 32, 22), creamFabric);
  cushion.scale.set(1.05, 0.39, 0.76);
  cushion.position.set(0, 0.335, -0.025);
  sofa.add(cushion);

  // 5. 高包裹圆弧软靠背（前表面位于 Z ≈ -0.17m，顶高 Y ≈ 1.04m）
  const backMain = new THREE.Mesh(new THREE.SphereGeometry(0.43, 28, 22), lavenderFabric);
  backMain.scale.set(1.06, 0.94, 0.36);
  backMain.position.set(0, 0.68, -0.285);
  backMain.rotation.x = -0.14;
  sofa.add(backMain);

  // 靠背内侧软绵绵奶白靠垫层
  const backInner = new THREE.Mesh(new THREE.SphereGeometry(0.35, 24, 18), creamFabric);
  backInner.scale.set(1.02, 0.86, 0.25);
  backInner.position.set(0, 0.67, -0.225);
  backInner.rotation.x = -0.14;
  sofa.add(backInner);

  // 靠背顶角一对 Q 萌猫耳造型（标志性星月猫娘沙发轮廓）
  for (const side of [-1, 1]) {
    const earGroup = new THREE.Group();
    const outerEar = new THREE.Mesh(new THREE.ConeGeometry(0.115, 0.20, 16), deepTrimFabric);
    outerEar.scale.set(1.0, 1.0, 0.56);
    earGroup.add(outerEar);

    const innerEar = new THREE.Mesh(new THREE.ConeGeometry(0.070, 0.135, 14), earInnerMat);
    innerEar.scale.set(1.0, 1.0, 0.42);
    innerEar.position.set(0, -0.012, 0.036);
    earGroup.add(innerEar);

    earGroup.position.set(side * 0.285, 1.055, -0.31);
    earGroup.rotation.z = -side * 0.34;
    earGroup.rotation.x = -0.12;
    sofa.add(earGroup);
  }

  // 6. 左右圆润云朵扶手（高度 Y ≈ 0.62m，形成温柔包裹感）
  for (const side of [-1, 1]) {
    const arm = new THREE.Mesh(new THREE.CapsuleGeometry(0.108, 0.34, 12, 20), lavenderFabric);
    arm.rotation.x = Math.PI * 0.5;
    arm.rotation.y = side * 0.10;
    arm.position.set(side * 0.415, 0.545, -0.015);
    sofa.add(arm);

    // 扶手前端柔和球帽
    const cap = new THREE.Mesh(new THREE.SphereGeometry(0.095, 16, 12), creamFabric);
    cap.scale.set(0.86, 0.88, 0.62);
    cap.position.set(side * 0.43, 0.545, 0.175);
    sofa.add(cap);
  }

  // 7. 星月软萌小抱枕（斜靠在左侧扶手内侧，供坐姿装饰与打盹歪头依偎）
  const starPillow = createStarPillowMesh();
  starPillow.position.set(-0.24, 0.60, -0.04);
  starPillow.rotation.set(-0.18, 0.48, 0.24);
  sofa.add(starPillow);

  return { sofa, starPillow };
}

/**
 * 3D 口袋家具控制器：
 * - 管理内置程序化星月懒人沙发（及预留的外置 .glb 热替换槽位）；
 * - 驱动弹出/收起弹性动画、星尘爆发粒子与打盹时头顶柔和 3D `zZ` 飘字。
 */
export function createFurnitureController(scene) {
  let glbLoader = null;

  const root = new THREE.Group();
  root.name = 'PocketFurnitureRoot';
  root.visible = false;
  scene.add(root);

  const sofaHolder = new THREE.Group();
  sofaHolder.name = 'PocketSofaHolder';
  root.add(sofaHolder);

  // 按需懒构建：小房间模式与日常桌面待机期间不创建 14 个 MeshStandardMaterial 与 5 张程序化 CanvasTexture
  let proceduralBuilt = null;
  let activeSofaNode = null;
  let activeStarPillow = null;
  function ensureSofaBuilt() {
    if (proceduralBuilt) return;
    proceduralBuilt = buildProceduralStarSofa();
    activeSofaNode = proceduralBuilt.sofa;
    activeStarPillow = proceduralBuilt.starPillow;
    sofaHolder.add(activeSofaNode);
  }

  // 星尘进出场粒子池（首次进出场时按需创建）
  let sparkGroup = null;
  let sparks = null;
  function ensureSparksBuilt() {
    if (sparks) return sparks;
    sparks = [];
    const sparkTex = createStarSparkTexture();
    if (!sparkTex) return sparks;
    sparkGroup = new THREE.Group();
    sparkGroup.name = 'PocketSofaSparks';
    scene.add(sparkGroup);
    for (let i = 0; i < 14; i++) {
      const mat = new THREE.SpriteMaterial({
        map: sparkTex,
        transparent: true,
        opacity: 0.0,
        depthWrite: false
      });
      const sprite = new THREE.Sprite(mat);
      sprite.visible = false;
      sparkGroup.add(sprite);
      sparks.push({
        sprite,
        angle: (i / 14) * Math.PI * 2,
        radius: 0.30 + (i % 3) * 0.14,
        riseSpeed: 0.35 + (i % 4) * 0.11,
        baseSize: 0.11 + (i % 3) * 0.045,
        phase: i * 0.37
      });
    }
    return sparks;
  }

  // 打盹专属 3D 飘浮 zZ 气泡池（首次在口袋沙发打盹时按需创建）
  let sleepGroup = null;
  let sleepZItems = null;
  function ensureSleepZBuilt() {
    if (sleepZItems) return sleepZItems;
    sleepZItems = [];
    sleepGroup = new THREE.Group();
    sleepGroup.name = 'PocketSofaSleepZ';
    scene.add(sleepGroup);
    const zLabels = ['z', 'Z', 'z'];
    for (let i = 0; i < 3; i++) {
      const tex = createSleepZTexture(zLabels[i]);
      if (!tex) continue;
      const mat = new THREE.SpriteMaterial({
        map: tex,
        transparent: true,
        opacity: 0.0,
        depthWrite: false
      });
      const sprite = new THREE.Sprite(mat);
      sprite.visible = false;
      sleepGroup.add(sprite);
      sleepZItems.push({ sprite, offset: i / 3.0 });
    }
    return sleepZItems;
  }

  let popProgress = 0.0;
  let wantVisible = false;
  let isNapping = false;
  let burstTimer = 0.0;
  let lastModelHeight = 1.55;
  let framingBlend = 0.0;

  function triggerSparkBurst() {
    burstTimer = 0.85;
  }

  function resetImmediate() {
    popProgress = 0.0;
    wantVisible = false;
    isNapping = false;
    burstTimer = 0.0;
    framingBlend = 0.0;
    root.visible = false;
    if (sparks) {
      for (const sp of sparks) sp.sprite.visible = false;
    }
    if (sleepZItems) {
      for (const item of sleepZItems) item.sprite.visible = false;
    }
  }

  function update(dtSec, simTime, state, modelHeight) {
    lastModelHeight = Number.isFinite(modelHeight) && modelHeight > 0.5 ? modelHeight : 1.55;
    const inRoom = Boolean(state.roomPose && state.roomPose.active);
    if (inRoom) {
      resetImmediate();
      return;
    }
    const loco = state.locomotionState || 'idle';
    const nextVisible = (loco === 'loungeSit' || loco === 'loungeNap') && !state.isGrabbed;
    const nextNapping = (loco === 'loungeNap') && !state.isGrabbed;

    if (nextVisible !== wantVisible) {
      wantVisible = nextVisible;
      triggerSparkBurst();
    }
    isNapping = nextNapping;

    // 1. 沙发弹性进出场缩放（弹出 0.42s 带轻微回弹，收起 0.26s 利落缩回）
    const speed = wantVisible ? (1.0 / 0.42) : (1.0 / 0.26);
    if (wantVisible) {
      popProgress = Math.min(1.0, popProgress + dtSec * speed);
    } else {
      popProgress = Math.max(0.0, popProgress - dtSec * speed);
    }

    const targetFraming = wantVisible ? 1.0 : 0.0;
    framingBlend += (targetFraming - framingBlend) * Math.min(1.0, dtSec * 5.5);

    const scaleNorm = clamp(lastModelHeight / 1.55, 0.78, 1.15);
    if (popProgress > 0.002) {
      ensureSofaBuilt();
      root.visible = true;
      const eased = wantVisible ? easeOutBack(popProgress) : (popProgress * popProgress);
      const sx = Math.max(0.01, eased * scaleNorm);
      const sy = Math.max(0.01, (wantVisible ? (eased * (1.0 + Math.sin(popProgress * Math.PI) * 0.06)) : eased) * scaleNorm);
      const sz = Math.max(0.01, eased * scaleNorm);
      root.scale.set(sx, sy, sz);
      // 略微斜放 16° 呈现立体 3/4 软萌沙发视角，并随左右朝向温和镜像
      const targetYaw = state.facingLeft ? -0.26 : 0.26;
      root.rotation.y += (targetYaw - root.rotation.y) * Math.min(1.0, dtSec * 7.5);
      // 靠背与猫娘保持贴合；沙发轻轻随呼吸有极微妙软垫弹性感
      if (activeStarPillow) {
        const pillowPulse = isNapping ? Math.sin(simTime * 1.4) * 0.018 : Math.sin(simTime * 2.1) * 0.008;
        activeStarPillow.scale.setScalar(1.0 + pillowPulse);
      }
    } else {
      root.visible = false;
    }

    // 2. 星尘进出场粒子
    if (burstTimer > 0.0) {
      const spList = ensureSparksBuilt();
      burstTimer = Math.max(0.0, burstTimer - dtSec);
      const p = 1.0 - (burstTimer / 0.85);
      const fade = Math.sin(p * Math.PI);
      for (const sp of spList) {
        sp.sprite.visible = true;
        const a = sp.angle + p * 1.15;
        const r = sp.radius * scaleNorm * (0.65 + p * 0.72);
        const y = (0.14 + p * sp.riseSpeed * 1.2 + Math.sin(p * 6.0 + sp.phase) * 0.04) * scaleNorm;
        sp.sprite.position.set(Math.cos(a) * r, y, Math.sin(a) * r * 0.75 + 0.12);
        const s = sp.baseSize * scaleNorm * (0.65 + 0.55 * fade);
        sp.sprite.scale.set(s, s, 1.0);
        sp.sprite.material.opacity = clamp(fade * 0.92, 0.0, 1.0);
      }
    } else if (sparks) {
      for (const sp of sparks) {
        sp.sprite.visible = false;
      }
    }

    // 3. 沙发打盹头顶柔和 `zZ` 飘字
    if (isNapping && popProgress > 0.65) {
      const zList = ensureSleepZBuilt();
      const anchorX = (state.facingLeft ? -0.18 : 0.18) * scaleNorm;
      const anchorY = 1.12 * scaleNorm;
      const anchorZ = 0.24 * scaleNorm;
      for (const item of zList) {
        const cycle = (simTime * 0.36 + item.offset) % 1.0;
        const env = Math.sin(cycle * Math.PI);
        item.sprite.visible = true;
        item.sprite.position.set(
          anchorX + Math.sin(cycle * Math.PI * 2.0 + item.offset * 4.0) * 0.08 + cycle * 0.14 * (state.facingLeft ? -1 : 1),
          anchorY + cycle * 0.36 * scaleNorm,
          anchorZ
        );
        const s = (0.10 + cycle * 0.09) * scaleNorm;
        item.sprite.scale.set(s, s, 1.0);
        item.sprite.material.opacity = clamp(env * 0.88, 0.0, 1.0);
      }
    } else if (sleepZItems) {
      for (const item of sleepZItems) {
        item.sprite.visible = false;
      }
    }
  }

  /**
   * 预留外置 GLB 家具热替换槽（后续支持 tripo-3d 定制沙发一键替换）
   */
  async function loadCustomSofaGLB(url) {
    ensureSofaBuilt();
    if (!url) {
      if (activeSofaNode !== proceduralBuilt.sofa) {
        sofaHolder.remove(activeSofaNode);
        try { VRMUtils.deepDispose(activeSofaNode); } catch (_) {}
        activeSofaNode = proceduralBuilt.sofa;
        activeStarPillow = proceduralBuilt.starPillow;
        sofaHolder.add(activeSofaNode);
      }
      return true;
    }
    if (!glbLoader) {
      glbLoader = new GLTFLoader();
      glbLoader.crossOrigin = 'anonymous';
    }
    const gltf = await glbLoader.loadAsync(url);
    const box = new THREE.Box3().setFromObject(gltf.scene);
    const size = new THREE.Vector3();
    const center = new THREE.Vector3();
    box.getSize(size);
    box.getCenter(center);
    const maxDim = Math.max(0.01, size.x, size.y, size.z);
    const normalizeScale = 1.05 / maxDim;
    gltf.scene.scale.setScalar(normalizeScale);
    gltf.scene.position.set(-center.x * normalizeScale, -box.min.y * normalizeScale, -center.z * normalizeScale);

    if (activeSofaNode && activeSofaNode !== proceduralBuilt.sofa) {
      sofaHolder.remove(activeSofaNode);
      try { VRMUtils.deepDispose(activeSofaNode); } catch (_) {}
    } else {
      sofaHolder.remove(proceduralBuilt.sofa);
    }
    activeSofaNode = gltf.scene;
    activeStarPillow = null;
    sofaHolder.add(activeSofaNode);
    return true;
  }

  return {
    root,
    update,
    resetImmediate,
    loadCustomSofaGLB,
    isActive: () => popProgress > 0.005 || burstTimer > 0.0,
    isSofaVisible: () => popProgress > 0.01,
    getPopProgress: () => popProgress,
    getFramingBlend: () => framingBlend
  };
}
