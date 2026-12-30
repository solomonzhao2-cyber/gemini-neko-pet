import * as THREE from 'three';
import { VRMUtils } from '@pixiv/three-vrm';
import {
  setupAnimeStudioLighting,
  applyAnimeStudioLighting,
  createContactShadowDisc,
  createHologramKeyboard
} from './vrm_fx.js';

const MASK_SIZE = 64;

export const QUALITY_PROFILES = {
  eco: {
    name: 'eco',
    maxDpr: 1.0,
    maxTexSize: 512,
    maxFaceTexSize: 1024,
    maxAniso: 2,
    activeFps: 15,
    idleFps: 8
  },
  balanced: {
    name: 'balanced',
    maxDpr: 1.5,
    maxTexSize: 768,
    maxFaceTexSize: 1024,
    maxAniso: 4,
    activeFps: 60,
    idleFps: 30,
    awayFps: 20,
    longAwayFps: 15
  },
  high: {
    name: 'high',
    maxDpr: 2.0,
    maxTexSize: 0,
    maxFaceTexSize: 0,
    maxAniso: 8,
    activeFps: 60,
    idleFps: 30
  }
};

export function clamp(v, lo, hi) {
  return Math.max(lo, Math.min(hi, v));
}

function normalizeQualityName(mode) {
  if (mode === 'eco' || mode === 'high' || mode === 'balanced') return mode;
  return 'balanced';
}

async function downsampleTextureImage(image, maxDim) {
  if (!image || maxDim <= 0) return null;
  const srcW = image.naturalWidth || image.videoWidth || image.width || 0;
  const srcH = image.naturalHeight || image.videoHeight || image.height || 0;
  if (srcW <= maxDim && srcH <= maxDim) return null;
  if (srcW <= 0 || srcH <= 0) return null;

  const scale = maxDim / Math.max(srcW, srcH);
  const dstW = Math.max(64, Math.round(srcW * scale));
  const dstH = Math.max(64, Math.round(srcH * scale));

  // WHY-NOT: 严禁把透明/镂空贴图经 2D canvas drawImage 缩放（2D canvas 预乘 alpha 会清空透明区颜色外扩，
  // 导致 MToon 发梢/睫毛 mipmap 采样黑边，且多份 canvas 会常驻 WebKit IOSurface）；
  // 直接使用原生 createImageBitmap + premultiplyAlpha:'none' + colorSpaceConversion:'none' 无黑边直出。
  if (typeof createImageBitmap !== 'function') return null;
  try {
    return await createImageBitmap(image, {
      resizeWidth: dstW,
      resizeHeight: dstH,
      resizeQuality: 'high',
      premultiplyAlpha: 'none',
      colorSpaceConversion: 'none'
    });
  } catch (_) {
    return null;
  }
}

export function createVRMRenderer(stageCanvas, postNative) {
  const maskCanvas = document.createElement('canvas');
  maskCanvas.width = MASK_SIZE;
  maskCanvas.height = MASK_SIZE;
  const maskCtx = maskCanvas.getContext('2d', { willReadFrequently: true });

  let qualityMode = 'balanced';
  let baseHeadHeightY = 1.35;
  let baseModelHeight = 1.55;
  let restModelHeight = 1.55;
  let restHipsY = 0.967;
  let cachedFramingHeight = 1.55;
  let cachedFramingWidth = 0.72;
  let furnitureFramingBlend = 0.0;
  let displayMode = 'desktop_float';
  let roomCameraOverride = null; // { pos: [x,y,z], target: [x,y,z], fov: number }

  function getQualityProfile() {
    return QUALITY_PROFILES[qualityMode] || QUALITY_PROFILES.balanced;
  }

  function getRenderPixelRatio() {
    return Math.min(window.devicePixelRatio || 2, getQualityProfile().maxDpr);
  }

  // Three.js 透明 WebGLRenderer（防黑白边配置 + 低功耗偏好）
  const renderer = new THREE.WebGLRenderer({
    canvas: stageCanvas,
    alpha: true,
    antialias: true,
    premultipliedAlpha: true,
    preserveDrawingBuffer: true,
    powerPreference: 'low-power'
  });
  renderer.setClearColor(0x000000, 0.0);
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  // WHY-NOT: 渲染器初始化常驻 shadowMap.enabled = true (PCFSoftShadowMap)，严禁在运行时切换 shadowMap.enabled，
  // 否则切模式后已编译材质丢失阴影宏导致切回小房间无影；运行时仅切光源 castShadow + shadowMap.autoUpdate。
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = THREE.PCFSoftShadowMap;
  renderer.shadowMap.autoUpdate = false;
  renderer.setPixelRatio(getRenderPixelRatio());
  renderer.setSize(window.innerWidth || 260, window.innerHeight || 320, false);

  let realtimeShadowActive = false;
  let shadowFrameSkip = 0;
  function syncShadowSystem() {
    const shouldShadow = (displayMode === 'cozy_room' && qualityMode !== 'eco');
    realtimeShadowActive = shouldShadow;
    shadowFrameSkip = 0;
    // 进出小房间或切画质档都先刷新一次，避免残留阴影缓存；之后由 scheduleShadowUpdate 按需刷新
    renderer.shadowMap.needsUpdate = true;
  }

  /** 每次绘制前调用：走动等大动作逐帧更新阴影，安静时每 3 帧一次（软阴影看不出差别，阴影占房间显卡开销约四分之一） */
  function scheduleShadowUpdate(everyFrame) {
    if (!realtimeShadowActive) return;
    shadowFrameSkip = (everyFrame || shadowFrameSkip >= 2) ? 0 : shadowFrameSkip + 1;
    if (shadowFrameSkip === 0) renderer.shadowMap.needsUpdate = true;
  }

  stageCanvas.addEventListener('webglcontextlost', (e) => {
    e.preventDefault();
    postNative({ type: 'contextLost' });
  }, false);
  stageCanvas.addEventListener('webglcontextrestored', () => {
    postNative({ type: 'contextRestored' });
  }, false);

  const scene = new THREE.Scene();
  const camera = new THREE.PerspectiveCamera(
    28,
    (window.innerWidth || 260) / Math.max(1, window.innerHeight || 320),
    0.1,
    30
  );
  camera.position.set(0, 0.85, 3.2);

  const studioState = {
    cameraYawDeg: 0.0,
    cameraPitchDeg: 0.0,
    cameraZoom: 1.0,
    lightingPreset: 'studio',
    keyLightAzimuthDeg: 26.0,
    keyLightElevationDeg: 28.0,
    keyLightIntensity: 1.02,
    keyLightHex: '#FFF6EE',
    fillLightIntensity: 0.28,
    fillLightHex: '#E4DCFF',
    rimLightIntensity: 0.52,
    rimLightHex: '#B8C8FF',
    hemiSkyHex: '#F2F5FF',
    hemiGroundHex: '#CFC2EB',
    hemiIntensity: 0.46,
    cameraRelativeLighting: true,
    autoFollowSystemAppearance: false
  };

  const lights = setupAnimeStudioLighting(scene);

  const lookAtTarget = new THREE.Object3D();
  lookAtTarget.position.set(0, 1.2, 2.2);
  scene.add(lookAtTarget);

  const avatarNavRoot = new THREE.Group();
  avatarNavRoot.name = 'AvatarNavRoot';
  scene.add(avatarNavRoot);

  const avatarRoot = new THREE.Group();
  avatarRoot.name = 'AvatarLocalRoot';
  avatarNavRoot.add(avatarRoot);

  const contactShadow = createContactShadowDisc();
  // 随行脚底接触阴影挂在 avatarNavRoot 下，小房间走动时始终紧跟脚底不漂浮
  avatarNavRoot.add(contactShadow);

  const hologramKeyboard = createHologramKeyboard();
  avatarRoot.add(hologramKeyboard.group);

  function setQualityMode(mode) {
    const next = normalizeQualityName(mode);
    const changed = next !== qualityMode;
    qualityMode = next;
    syncShadowSystem();
    renderer.setPixelRatio(getRenderPixelRatio());
    const w = window.innerWidth || 260;
    const h = window.innerHeight || 320;
    renderer.setSize(w, h, false);
    return changed;
  }

  /**
   * 角色阴影白名单 + 护脸红线 + 双颊 UV 腮红 Shader 注入（零穿模零侧视浮空）
   */
  function configureVrmFaceBlushAndShadows(vrm) {
    const blushUniform = { value: 0.28, flush: { value: 0.0 } }; // flush：整张脸涨红（打游戏输了红温）
    if (!vrm || !vrm.scene) return blushUniform;

    vrm.scene.traverse((obj) => {
      if (!obj.isMesh || !obj.material) return;
      // WHY-NOT: 角色全身（尤其 Face_00_SKIN / Hair）严格禁止 receiveShadow，彻底杜绝刘海投影切出脸上脏斑
      obj.receiveShadow = false;
      const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
      const hasOutlineOnly = mats.every((m) => Boolean(m && (m.isOutline || m.side === THREE.BackSide)));
      const hasTransparentOnly = mats.every((m) => Boolean(m && m.transparent && !(m.alphaTest > 0)));
      obj.castShadow = !hasOutlineOnly && !hasTransparentOnly;

      for (const mat of mats) {
        if (!mat || mat.isOutline || mat.side === THREE.BackSide) continue;
        const mName = String(mat.name || '');
        if (!/Face_00_SKIN/i.test(mName)) continue;
        if (mat.userData && mat.userData.uvBlushInjected) continue;

        // 保护 Face_00_SKIN.shadingShiftFactor 原值（~0.414），绝不盲降至 0.20 切出阴阳鼻影
        const origCompile = typeof mat.onBeforeCompile === 'function' ? mat.onBeforeCompile : null;
        const origCacheKey = typeof mat.customProgramCacheKey === 'function' ? mat.customProgramCacheKey.bind(mat) : () => '';
        mat.customProgramCacheKey = () => `${origCacheKey()}|neko_uv_blush_v2`;
        mat.onBeforeCompile = (shader, rendererRef) => {
          if (origCompile) {
            origCompile.call(mat, shader, rendererRef);
          }
          shader.uniforms.uBlush = blushUniform;
          shader.uniforms.uFlush = blushUniform.flush;
          if (!shader.fragmentShader.includes('uniform float uBlush;')) {
            shader.fragmentShader = `uniform float uBlush;\nuniform float uFlush;\n` + shader.fragmentShader;
          }
          const blushSnippet = `
            #ifdef MTOON_USE_UV
              if (uFlush > 0.005) {
                // 额头到下巴都红，越往上越深，像气血上头
                gl_FragColor.rgb = mix(gl_FragColor.rgb, gl_FragColor.rgb * vec3(1.0, 0.50, 0.56), uFlush * 0.85);
              }
              if (uBlush > 0.005) {
                // 已实测 Face_00_SKIN 对称双颊 UV: L u∈[0.249,0.403], R u∈[0.597,0.751], v∈[0.501,0.739]
                vec2 dL = (vUv - vec2(0.326, 0.620)) / vec2(0.068, 0.052);
                vec2 dR = (vUv - vec2(0.674, 0.620)) / vec2(0.068, 0.052);
                float softL = exp(-dot(dL, dL) * 1.45);
                float softR = exp(-dot(dR, dR) * 1.45);
                float cheekMask = clamp(softL + softR, 0.0, 1.0);
                // 二次元柔和斜线腮红纹理（仅在腮红核心轻叠，细腻不生硬）
                float hatchL = smoothstep(0.55, 0.95, sin((dL.x * 1.1 + dL.y * 0.45) * 14.0)) * exp(-dot(dL, dL) * 2.6);
                float hatchR = smoothstep(0.55, 0.95, sin((dR.x * 1.1 - dR.y * 0.45) * 14.0)) * exp(-dot(dR, dR) * 2.6);
                float hatch = clamp(hatchL + hatchR, 0.0, 1.0);
                vec3 blushColor = vec3(0.98, 0.24, 0.34);
                float strength = clamp(uBlush, 0.0, 1.0) * (cheekMask * 0.28 + hatch * 0.12);
                gl_FragColor.rgb = mix(gl_FragColor.rgb, blushColor, clamp(strength, 0.0, 0.46));
              }
            #endif
            #include <tonemapping_fragment>
          `;
          shader.fragmentShader = shader.fragmentShader.replace('#include <tonemapping_fragment>', blushSnippet);
        };
        mat.userData = mat.userData || {};
        mat.userData.uvBlushInjected = true;
        mat.needsUpdate = true;
      }
    });

    return blushUniform;
  }

  async function optimizeVrmTextures(vrm) {
    if (!vrm) return;
    const profile = getQualityProfile();
    const maxAniso = Math.min(profile.maxAniso, renderer.capabilities.getMaxAnisotropy());
    const texKeys = ['map', 'shadeMultiplyTexture', 'emissiveMap', 'normalMap', 'matcapTexture'];
    const processed = new Set();
    const jobs = [];

    // 统计独立纹理数：用于通用识别「少量高分辨率全身合图（如单张 4K 商业图集）」模型，避免在 balanced/eco 下把全身合图压糊
    const uniqueTextures = new Set();
    vrm.scene.traverse((obj) => {
      if (!obj.isMesh || !obj.material) return;
      const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
      for (const m of mats) {
        for (const k of texKeys) {
          const t = m[k];
          if (t && t.isTexture) uniqueTextures.add(t);
        }
      }
    });
    const isCompactAtlasModel = uniqueTextures.size <= 12;
    const longSide = (t) => (t.image ? Math.max(t.image.naturalWidth || t.image.width || 0, t.image.naturalHeight || t.image.height || 0) : 0);
    // WHY-NOT: 别只看贴图总数。Claude 娘、和服 Gemini 娘的五官各有小图，总数过 12，整身大图曾被压到 768，衣服全糊。
    // 只有两三张大图的也是合图模型；VRoid 那种十几张 2K 的仍照常压
    const hasFewLargeAtlases = [...uniqueTextures].filter((t) => longSide(t) >= 2048).length <= 3;

    vrm.scene.traverse((obj) => {
      if (!obj.isMesh || !obj.material) return;
      const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
      for (const m of mats) {
        const matName = String(m.name || obj.name || '').toLowerCase();
        const isFaceOrEye = /face|eye|iris|brow|lash|mouth|highlight/.test(matName);
        const hasCutoutOrAlpha = Boolean(m.transparent || (typeof m.alphaTest === 'number' && m.alphaTest > 0));
        const baseMaxDim = (isFaceOrEye || hasCutoutOrAlpha) ? profile.maxFaceTexSize : profile.maxTexSize;

        for (const k of texKeys) {
          const t = m[k];
          if (!t || !t.isTexture || processed.has(t)) continue;
          processed.add(t);
          let maxDim = baseMaxDim;
          if (maxDim > 0 && t.image) {
            const size = longSide(t);
            if ((isCompactAtlasModel && size >= 3072) || (hasFewLargeAtlases && size >= 2048)) {
              // 4K 全身共享合图在节能/均衡档保留清晰下限，防止多部位共用一张图被压成马赛克
              const atlasFloor = profile.name === 'eco' ? 1024 : 2048;
              maxDim = Math.max(maxDim, atlasFloor);
            }
          }
          jobs.push({ t, maxDim });
        }
      }
    });

    // 4 路有界并发降采样：显著缩短冷启动时间，同时避免 20+ 张纹理并发解码引发瞬时内存尖峰
    let cursor = 0;
    const workerCount = Math.min(4, Math.max(1, jobs.length));
    const workers = Array.from({ length: workerCount }, async () => {
      while (cursor < jobs.length) {
        const { t, maxDim } = jobs[cursor++];
        if (maxDim > 0 && t.image) {
          const resized = await downsampleTextureImage(t.image, maxDim);
          if (resized) {
            if (typeof t.image.close === 'function') {
              try { t.image.close(); } catch (_) {}
            }
            t.image = resized;
          }
        }
        t.anisotropy = maxAniso;
        t.generateMipmaps = profile.name !== 'eco';
        t.minFilter = profile.name !== 'eco' ? THREE.LinearMipmapLinearFilter : THREE.LinearFilter;
        t.magFilter = THREE.LinearFilter;
        t.needsUpdate = true;
      }
    });
    await Promise.all(workers);

    // 贴图立刻上传至 GPU 后主动释放 CPU/IOSurface 侧 ImageBitmap（省下 16~50MB WebContent 图形内存）；
    // 身体/服装大贴图保留 128×128 极小缩略画布（64KB）供卧室睡衣肤色采样，webglcontextrestored 时原生层会重载 VRM。
    const mapTextures = new Set();
    vrm.scene.traverse((obj) => {
      if (!obj.isMesh || !obj.material) return;
      for (const m of (Array.isArray(obj.material) ? obj.material : [obj.material])) {
        if (m && m.map && m.map.isTexture) mapTextures.add(m.map);
      }
    });
    for (const { t } of jobs) {
      if (!t || !t.image) continue;
      if (mapTextures.has(t) && longSide(t) >= 512) {
        try {
          const thumb = document.createElement('canvas');
          thumb.width = 128;
          thumb.height = 128;
          const g = thumb.getContext('2d');
          if (g) {
            g.drawImage(t.image, 0, 0, 128, 128);
            t.userData = t.userData || {};
            t.userData.pajamaThumb = thumb;
          }
        } catch (_) {}
      }
      renderer.initTexture(t);
      if (typeof t.image.close === 'function') {
        try { t.image.close(); } catch (_) {}
        t.source.data = null;
      }
    }
  }

  function updateCameraFraming() {
    const aspect = Math.max(0.35, (window.innerWidth || 260) / Math.max(1, window.innerHeight || 320));
    if (displayMode === 'cozy_room' && roomCameraOverride) {
      camera.fov = roomCameraOverride.fov || 34;
      camera.aspect = aspect;
      camera.updateProjectionMatrix();
      camera.position.set(roomCameraOverride.pos[0], roomCameraOverride.pos[1], roomCameraOverride.pos[2]);
      camera.lookAt(roomCameraOverride.target[0], roomCameraOverride.target[1], roomCameraOverride.target[2]);
      return;
    }

    camera.fov = 28;
    const h = cachedFramingHeight;
    const w = cachedFramingWidth;
    camera.aspect = aspect;
    camera.updateProjectionMatrix();

    const fovRad = THREE.MathUtils.degToRad(camera.fov);
    // 口袋沙发弹出时，等效水平包络平滑扩至 1.18m 并柔和拉远，确保整张沙发与四肢在 256×314 竖窗内零裁边
    const effW = w + (Math.max(w, h * 0.78) - w) * furnitureFramingBlend;
    const distH = (h * 0.59) / Math.tan(fovRad * 0.5);
    const distW = (effW * 0.62) / (Math.tan(fovRad * 0.5) * aspect);
    const baseDist = Math.max(distH, distW);
    const zoom = clamp(Number(studioState.cameraZoom) || 1.0, 0.65, 1.35);
    const dist = baseDist * zoom * (1.0 + 0.08 * furnitureFramingBlend);

    // 常规全身保留底部胶囊安全边距（h * 0.47）；沙发态视点平滑微降至 h * 0.42 让沙发底部稳稳落于画面下方
    const closeUpT = zoom < 1.0 ? clamp((1.0 - zoom) / 0.35, 0.0, 1.0) : 0.0;
    const baseLookFactor = 0.47 - 0.055 * furnitureFramingBlend;
    const lookY = h * (baseLookFactor + closeUpT * 0.33);
    const yawRad = THREE.MathUtils.degToRad(clamp(Number(studioState.cameraYawDeg) || 0.0, -180.0, 180.0));
    const pitchRad = THREE.MathUtils.degToRad(clamp((Number(studioState.cameraPitchDeg) || 0.0) + 4.0 * furnitureFramingBlend, -18.0, 32.0));

    const cosPitch = Math.cos(pitchRad);
    const camX = dist * cosPitch * Math.sin(yawRad);
    const camY = lookY + 0.04 * (1.0 - closeUpT) + dist * Math.sin(pitchRad);
    const camZ = dist * cosPitch * Math.cos(yawRad);

    camera.position.set(camX, camY, camZ);
    camera.lookAt(0, lookY, 0);
    applyAnimeStudioLighting(lights, studioState, yawRad);
  }

  function setStudioParams(params) {
    if (!params || typeof params !== 'object') return;
    if (Number.isFinite(params.cameraYawDeg)) studioState.cameraYawDeg = clamp(params.cameraYawDeg, -180.0, 180.0);
    if (Number.isFinite(params.cameraPitchDeg)) studioState.cameraPitchDeg = clamp(params.cameraPitchDeg, -18.0, 32.0);
    if (Number.isFinite(params.cameraZoom)) studioState.cameraZoom = clamp(params.cameraZoom, 0.65, 1.35);
    if (typeof params.lightingPreset === 'string') studioState.lightingPreset = params.lightingPreset;
    if (Number.isFinite(params.keyLightAzimuthDeg)) studioState.keyLightAzimuthDeg = ((params.keyLightAzimuthDeg % 360) + 360) % 360;
    if (Number.isFinite(params.keyLightElevationDeg)) studioState.keyLightElevationDeg = clamp(params.keyLightElevationDeg, -15.0, 75.0);
    if (Number.isFinite(params.keyLightIntensity)) studioState.keyLightIntensity = clamp(params.keyLightIntensity, 0.4, 2.2);
    if (typeof params.keyLightHex === 'string') studioState.keyLightHex = params.keyLightHex;
    if (Number.isFinite(params.fillLightIntensity)) studioState.fillLightIntensity = clamp(params.fillLightIntensity, 0.0, 1.2);
    if (typeof params.fillLightHex === 'string') studioState.fillLightHex = params.fillLightHex;
    if (Number.isFinite(params.rimLightIntensity)) studioState.rimLightIntensity = clamp(params.rimLightIntensity, 0.0, 1.8);
    if (typeof params.rimLightHex === 'string') studioState.rimLightHex = params.rimLightHex;
    if (typeof params.hemiSkyHex === 'string') studioState.hemiSkyHex = params.hemiSkyHex;
    if (typeof params.hemiGroundHex === 'string') studioState.hemiGroundHex = params.hemiGroundHex;
    if (Number.isFinite(params.hemiIntensity)) studioState.hemiIntensity = clamp(params.hemiIntensity, 0.1, 1.4);
    if (typeof params.cameraRelativeLighting === 'boolean') studioState.cameraRelativeLighting = params.cameraRelativeLighting;
    if (typeof params.autoFollowSystemAppearance === 'boolean') studioState.autoFollowSystemAppearance = params.autoFollowSystemAppearance;
    updateCameraFraming();
  }

  // WHY-NOT: 仅在模型加载完毕处于干净初始姿态（或切换头身缩放）时测量包围盒并脚底归零；
  // window.resize（如切换形态 0.28s 动画缩放窗口）严禁在动捕/转圈中途重算 Box3 改写 scene.position，
  // 否则会把模型位置挪偏或因 T-Pose 双臂宽度突变造成画面忽大忽小。
  function fitCameraToAvatar(vrm, recenterScene = true) {
    if (!vrm) return;
    if (recenterScene) {
      vrm.scene.position.set(0, 0, 0);
      // WHY-NOT: 不能直接用世界包围盒居中：小房间里人已走到别处，会把房间位移也当成模型偏心减掉，换模型后就站偏。
      // 测量时先把导航节点归零，量完立刻还原。
      const navPos = avatarNavRoot.position.clone();
      const navQuat = avatarNavRoot.quaternion.clone();
      avatarNavRoot.position.set(0, 0, 0);
      avatarNavRoot.quaternion.identity();
      avatarNavRoot.updateMatrixWorld(true);
      const box = new THREE.Box3().setFromObject(vrm.scene);
      avatarNavRoot.position.copy(navPos);
      avatarNavRoot.quaternion.copy(navQuat);
      avatarNavRoot.updateMatrixWorld(true);
      if (box.isEmpty()) return;

      const size = new THREE.Vector3();
      const center = new THREE.Vector3();
      box.getSize(size);
      box.getCenter(center);

      vrm.scene.position.y -= box.min.y;
      vrm.scene.position.x -= center.x;
      avatarRoot.updateMatrixWorld(true);

      const h = Math.max(0.5, size.y);
      // 实测脚底归零后模型真实 hips 站立高度（相对 avatarRoot，屏蔽小房间导航偏移），供所有坐具按物理坐面自适应计算下沉量
      const rawHips = vrm.humanoid ? vrm.humanoid.getRawBoneNode('hips') : null;
      if (rawHips) {
        const hipsLocal = new THREE.Vector3();
        rawHips.getWorldPosition(hipsLocal);
        avatarRoot.worldToLocal(hipsLocal);
        restHipsY = Number.isFinite(hipsLocal.y) ? clamp(hipsLocal.y, h * 0.25, h * 0.85) : (h * 0.607);
      } else {
        restHipsY = h * 0.607;
      }
      // T-Pose 水平伸直双臂宽度过大，用站姿有效宽度上限避免窄窗加载首帧被拉得过远
      const effectiveW = Math.min(Math.max(0.3, size.x), h * 0.54);
      baseModelHeight = h;
      restModelHeight = h;
      baseHeadHeightY = h * 0.84;
      cachedFramingHeight = h;
      cachedFramingWidth = effectiveW;
    }
    updateCameraFraming();
  }

  function sendAlphaMask(vrm) {
    if (!vrm || !maskCtx) return;
    try {
      maskCtx.clearRect(0, 0, MASK_SIZE, MASK_SIZE);
      maskCtx.drawImage(stageCanvas, 0, 0, MASK_SIZE, MASK_SIZE);
      const pixels = maskCtx.getImageData(0, 0, MASK_SIZE, MASK_SIZE).data;
      const bitBytes = new Uint8Array((MASK_SIZE * MASK_SIZE) / 8);
      for (let i = 0; i < MASK_SIZE * MASK_SIZE; i++) {
        if (pixels[i * 4 + 3] > 18) {
          bitBytes[i >> 3] |= (1 << (i & 7));
        }
      }
      let bin = '';
      for (let i = 0; i < bitBytes.length; i++) {
        bin += String.fromCharCode(bitBytes[i]);
      }
      postNative({ type: 'alphaMask', size: MASK_SIZE, bitset: btoa(bin) });
    } catch (_) {}
  }

  function purgeAvatarModels() {
    for (let i = avatarRoot.children.length - 1; i >= 0; i--) {
      const child = avatarRoot.children[i];
      if (child !== hologramKeyboard.group) {
        avatarRoot.remove(child);
        try { VRMUtils.deepDispose(child); } catch (_) {}
      }
    }
  }

  function countTriangles(root) {
    let tris = 0;
    root.traverse((obj) => {
      if (obj.isMesh && obj.geometry) {
        const idx = obj.geometry.index;
        const pos = obj.geometry.attributes.position;
        tris += idx ? Math.floor(idx.count / 3) : (pos ? Math.floor(pos.count / 3) : 0);
      }
    });
    return tris;
  }

  function handleResize(vrm) {
    const w = window.innerWidth || 260;
    const h = window.innerHeight || 320;
    renderer.setPixelRatio(getRenderPixelRatio());
    renderer.setSize(w, h, false);
    fitCameraToAvatar(vrm, false);
    if (vrm) {
      renderer.render(scene, camera);
      if (displayMode !== 'cozy_room') {
        setTimeout(() => sendAlphaMask(vrm), 60);
      }
    }
  }

  function setDisplayMode(mode) {
    displayMode = (mode === 'cozy_room') ? 'cozy_room' : 'desktop_float';
    syncShadowSystem();
    // 小房间内由 roomKeyLight 唯一担当主光，隐藏影棚 keyLight 使 NUM_DIR_LIGHTS 恒定为 3，减少片元开销并防双主光叠加
    if (lights && lights.keyLight) {
      lights.keyLight.visible = (displayMode !== 'cozy_room');
    }
    if (displayMode !== 'cozy_room') {
      roomCameraOverride = null;
      avatarNavRoot.position.set(0, 0, 0);
      avatarNavRoot.rotation.set(0, 0, 0);
      renderer.setClearColor(0x000000, 0.0);
      updateCameraFraming();
    }
  }

  function applyRoomCamera(pos, target, fov = 34) {
    roomCameraOverride = { pos, target, fov };
    if (displayMode === 'cozy_room') {
      updateCameraFraming();
    }
  }

  function setFurnitureFramingBlend(blend) {
    const next = clamp(Number(blend) || 0.0, 0.0, 1.0);
    if (Math.abs(next - furnitureFramingBlend) > 0.002) {
      furnitureFramingBlend = next;
      updateCameraFraming();
    }
  }

  function colorPeakWeight(col) {
    if (!col) return 1.0;
    const lum = 0.2126 * col.r + 0.7152 * col.g + 0.0722 * col.b;
    const mx = Math.max(col.r, col.g, col.b);
    return 0.5 * lum + 0.5 * mx;
  }

  function getStudioEffectiveIrradiance() {
    if (!lights) return 1.5;
    const k = lights.keyLight && lights.keyLight.visible ? lights.keyLight.intensity * colorPeakWeight(lights.keyLight.color) : 0;
    const h = lights.hemiLight ? lights.hemiLight.intensity * colorPeakWeight(lights.hemiLight.color) : 0;
    const f = lights.fillLight ? lights.fillLight.intensity * colorPeakWeight(lights.fillLight.color) : 0;
    const r = lights.rimLight ? lights.rimLight.intensity * colorPeakWeight(lights.rimLight.color) * 0.45 : 0;
    return k + h + f + r;
  }

  return {
    renderer,
    scene,
    camera,
    lights,
    avatarNavRoot,
    avatarRoot,
    lookAtTarget,
    contactShadow,
    hologramKeyboard,
    getQualityProfile,
    getQualityMode: () => qualityMode,
    setQualityMode,
    getDisplayMode: () => displayMode,
    setDisplayMode,
    isRealtimeShadowActive: () => realtimeShadowActive,
    scheduleShadowUpdate,
    configureVrmFaceBlushAndShadows,
    applyRoomCamera,
    getBaseModelHeight: () => baseModelHeight,
    getBaseHeadHeightY: () => baseHeadHeightY,
    getRestHipsY: () => restHipsY,
    optimizeVrmTextures,
    fitCameraToAvatar,
    updateCameraFraming,
    setFurnitureFramingBlend,
    setStudioParams,
    getCameraYawDeg: () => studioState.cameraYawDeg,
    getStudioState: () => ({ ...studioState }),
    getStudioEffectiveIrradiance,
    sendAlphaMask,
    purgeAvatarModels,
    countTriangles,
    handleResize
  };
}
