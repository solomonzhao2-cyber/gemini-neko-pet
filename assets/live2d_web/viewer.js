(() => {
  'use strict';

  const MASK_SIZE = 64;

  const stageCanvas = document.getElementById('stage');
  const maskCanvas = document.createElement('canvas');
  maskCanvas.width = MASK_SIZE;
  maskCanvas.height = MASK_SIZE;
  const maskCtx = maskCanvas.getContext('2d', { willReadFrequently: true });

  function postNative(payload) {
    try {
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.nekoLive2D) {
        window.webkit.messageHandlers.nekoLive2D.postMessage(payload);
      }
    } catch (_) {
      // 忽略未绑定宿主环境时的调试调用
    }
  }

  if (!window.PIXI) {
    postNative({ type: 'error', reason: 'pixi_unavailable' });
    return;
  }

  const app = new PIXI.Application({
    view: stageCanvas,
    transparent: true,
    backgroundAlpha: 0,
    antialias: true,
    autoDensity: true,
    resolution: window.devicePixelRatio || 2,
    resizeTo: window,
    preserveDrawingBuffer: true,
    powerPreference: 'low-power'
  });

  const ACTIVE_FPS = 30;
  const IDLE_FPS = 12;
  const ACTIVE_HOLD_MS = 3500;
  const DEEP_SLEEP_IDLE_MS = 22000;

  app.ticker.maxFPS = ACTIVE_FPS;

  stageCanvas.addEventListener('webglcontextlost', (e) => {
    e.preventDefault();
    postNative({ type: 'contextLost' });
  }, false);

  stageCanvas.addEventListener('webglcontextrestored', () => {
    postNative({ type: 'contextRestored' });
  }, false);

  // =========================================================================
  // 外部 Live2D 播放器状态（纯 Live2D 兼容引擎 + 三档节能 + 防连切叠模）
  // =========================================================================
  let currentModel = null;
  let loadGeneration = 0;
  let live2DBaseScale = 1.0;
  let facingLeft = false;
  let currentMood = 'idle';
  let currentActivity = 'none';
  let isSleepy = false;
  let simTime = 0.0;
  let pokeBounce = 0.0;
  let pettingGlow = 0.0;
  let typingPulse = 0.0;
  let typingSide = 1;
  let targetMouthOpen = 0.0;
  let smoothMouthOpen = 0.0;
  let grabAngleRad = 0.0;
  let targetGrabAngleRad = 0.0;
  let isGrabbed = false;
  let lastInteractionAt = performance.now();
  let lastFrameAt = performance.now();
  let lastMaskAt = 0;
  let isSleepingStopped = false;
  let isPowerSuspended = false;
  let wakeTimer = null;

  const smoothParams = { smile: 0, cheek: 0, sleepy: 0, headTiltZ: 0, headPitchY: 0, browY: 0 };

  // 底层柔光脚底投影盘（防角色悬空发飘）
  function createShadowSprite() {
    const c = document.createElement('canvas');
    c.width = 160;
    c.height = 48;
    const g = c.getContext('2d');
    const grad = g.createRadialGradient(80, 24, 4, 80, 24, 70);
    grad.addColorStop(0, 'rgba(62, 42, 118, 0.24)');
    grad.addColorStop(0.50, 'rgba(98, 72, 168, 0.10)');
    grad.addColorStop(1, 'rgba(98, 72, 168, 0.0)');
    g.fillStyle = grad;
    g.fillRect(0, 0, 160, 48);
    const sp = new PIXI.Sprite(PIXI.Texture.from(c));
    sp.anchor.set(0.5, 0.5);
    return sp;
  }

  function createHeartTexture() {
    const c = document.createElement('canvas');
    c.width = 48;
    c.height = 48;
    const g = c.getContext('2d');
    g.fillStyle = '#ff9be2';
    g.beginPath();
    g.moveTo(24, 40);
    g.bezierCurveTo(6, 28, 6, 12, 16, 10);
    g.bezierCurveTo(21, 9, 24, 14, 24, 16);
    g.bezierCurveTo(24, 14, 27, 9, 32, 10);
    g.bezierCurveTo(42, 12, 42, 28, 24, 40);
    g.closePath();
    g.fill();
    return PIXI.Texture.from(c);
  }

  const shadowSprite = createShadowSprite();
  const heartParticleTex = createHeartTexture();
  app.stage.addChild(shadowSprite);

  const fxLayer = new PIXI.Container();
  const particles = [];
  app.stage.addChild(fxLayer);

  function clamp(v, lo, hi) {
    return Math.max(lo, Math.min(hi, v));
  }

  function createStarTexture() {
    const c = document.createElement('canvas');
    c.width = 48;
    c.height = 48;
    const g = c.getContext('2d');
    const cx = 24, cy = 24;
    const grad = g.createRadialGradient(cx, cy, 2, cx, cy, 22);
    grad.addColorStop(0, 'rgba(255,255,255,1)');
    grad.addColorStop(0.35, 'rgba(186,162,255,0.95)');
    grad.addColorStop(0.7, 'rgba(120,185,255,0.55)');
    grad.addColorStop(1, 'rgba(120,185,255,0)');
    g.fillStyle = grad;
    g.beginPath();
    g.moveTo(cx, 2);
    g.quadraticCurveTo(cx + 3, cy - 3, 46, cy);
    g.quadraticCurveTo(cx + 3, cy + 3, cx, 46);
    g.quadraticCurveTo(cx - 3, cy + 3, 2, cy);
    g.quadraticCurveTo(cx - 3, cy - 3, cx, 2);
    g.closePath();
    g.fill();
    return PIXI.Texture.from(c);
  }

  const starParticleTex = createStarTexture();

  function spawnStarBurst(cx, cy, count, spread, useHeart = false) {
    const palette = useHeart
      ? [0xff9be2, 0xffb8ec, 0xffe07d, 0xd8b4fe]
      : [0xffffff, 0xc7a6ff, 0x7fd4ff, 0xff9be2, 0xffe07d];
    const tex = useHeart ? heartParticleTex : starParticleTex;
    for (let i = 0; i < count; i++) {
      const sp = new PIXI.Sprite(tex);
      sp.anchor.set(0.5);
      const angle = (Math.PI * 2 * i) / count + (Math.random() - 0.5) * 0.5;
      const speed = spread * (0.45 + Math.random() * 0.75);
      sp.x = cx + (Math.random() - 0.5) * 16;
      sp.y = cy + (Math.random() - 0.5) * 16;
      sp.tint = palette[i % palette.length];
      const baseScale = 0.25 + Math.random() * 0.42;
      sp.scale.set(baseScale);
      fxLayer.addChild(sp);
      particles.push({
        sprite: sp,
        vx: Math.cos(angle) * speed,
        vy: Math.sin(angle) * speed - 0.9,
        life: 0,
        maxLife: 0.65 + Math.random() * 0.45,
        baseScale,
        spin: (Math.random() - 0.5) * 4.5
      });
    }
  }

  function updateParticles(dtSec) {
    for (let i = particles.length - 1; i >= 0; i--) {
      const p = particles[i];
      p.life += dtSec;
      const t = p.life / p.maxLife;
      if (t >= 1.0) {
        fxLayer.removeChild(p.sprite);
        p.sprite.destroy();
        particles.splice(i, 1);
        continue;
      }
      p.sprite.x += p.vx * dtSec * 60;
      p.sprite.y += p.vy * dtSec * 60;
      p.vx *= 0.95;
      p.vy = p.vy * 0.95 - 0.02;
      p.sprite.rotation += p.spin * dtSec;
      const alpha = t < 0.2 ? (t / 0.2) : (1.0 - (t - 0.2) / 0.8);
      p.sprite.alpha = clamp(alpha, 0, 1);
      const sc = p.baseScale * (1.0 + Math.sin(t * Math.PI) * 0.35);
      p.sprite.scale.set(sc);
    }
  }

  // =========================================================================
  // Alpha 像素穿透掩码采样
  // =========================================================================
  function sendAlphaMask() {
    if (!currentModel || !maskCtx) return;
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
      postNative({
        type: 'alphaMask',
        size: MASK_SIZE,
        bitset: btoa(bin)
      });
    } catch (_) {}
  }

  function markActive() {
    lastInteractionAt = performance.now();
    if (isPowerSuspended) return;
    if (isSleepingStopped) {
      isSleepingStopped = false;
      if (wakeTimer) {
        clearTimeout(wakeTimer);
        wakeTimer = null;
      }
      // WHY-NOT: PixiJS 停帧唤醒首帧必须重置 lastFrameAt，否则 delta 过大导致 Cubism Physics 炸毛。
      lastFrameAt = performance.now();
      app.ticker.maxFPS = ACTIVE_FPS;
      if (!app.ticker.started) app.ticker.start();
    }
  }

  function purgeStageModels() {
    for (let i = app.stage.children.length - 1; i >= 0; i--) {
      const child = app.stage.children[i];
      if (child !== fxLayer && child !== shadowSprite) {
        app.stage.removeChild(child);
        try { child.destroy({ children: true, texture: true, baseTexture: true }); } catch (_) {}
      }
    }
  }

  function clearLive2DModel() {
    if (wakeTimer) {
      clearTimeout(wakeTimer);
      wakeTimer = null;
    }
    if (window.__nekoUpdateHook) {
      app.ticker.remove(window.__nekoUpdateHook);
      window.__nekoUpdateHook = null;
    }
    if (currentModel) {
      app.stage.removeChild(currentModel);
      currentModel.destroy({ children: true, texture: true, baseTexture: true });
      currentModel = null;
    }
    purgeStageModels();
  }

  function fitLive2DToStage() {
    if (!currentModel) return;
    const w = app.renderer.screen.width;
    const h = app.renderer.screen.height;
    const rawW = currentModel.internalModel ? currentModel.internalModel.width : currentModel.width || 1000;
    const rawH = currentModel.internalModel ? currentModel.internalModel.height : currentModel.height || 1000;

    const scaleX = (w * 0.86) / Math.max(1, rawW);
    const scaleY = (h * 0.86) / Math.max(1, rawH);
    live2DBaseScale = Math.min(scaleX, scaleY);

    currentModel.anchor.set(0.5, 0.5);
    currentModel.x = w * 0.5;
    live2DBaseY = h * 0.51;
    currentModel.y = live2DBaseY;
    shadowSprite.x = w * 0.5;
    shadowSprite.y = h * 0.93;
    shadowSprite.width = w * 0.62;
    shadowSprite.height = Math.max(18, h * 0.08);
    applyLive2DTransform();
  }

  let isWalking = false;
  let live2DBaseY = 0;

  function applyLive2DTransform() {
    if (!currentModel) return;
    const signX = facingLeft ? -1 : 1;
    const bounceScaleY = 1.0 + Math.sin(pokeBounce * Math.PI * 2.5) * pokeBounce * 0.035;
    const bounceScaleX = 1.0 - Math.sin(pokeBounce * Math.PI * 2.5) * pokeBounce * 0.02;
    const walkBounce = (isWalking && !isGrabbed && !isSleepy && currentActivity !== 'sitting')
      ? Math.abs(Math.sin(simTime * 7.6))
      : 0.0;
    const walkSway = (isWalking && !isGrabbed && !isSleepy && currentActivity !== 'sitting')
      ? Math.sin(simTime * 7.6) * 0.035
      : 0.0;
    currentModel.scale.set(
      live2DBaseScale * signX * bounceScaleX * (1.0 - walkBounce * 0.015),
      live2DBaseScale * bounceScaleY * (1.0 + walkBounce * 0.02)
    );
    if (live2DBaseY > 0) {
      currentModel.y = live2DBaseY - walkBounce * 5.0;
    }
    const sitSway = currentActivity === 'sitting' ? Math.sin(simTime * 2.1) * 0.025 : 0.0;
    currentModel.rotation = grabAngleRad + sitSway + walkSway;
    shadowSprite.alpha = isGrabbed ? 0.18 : 0.88;
  }

  function safeAddParam(core, id, delta) {
    if (!core || Math.abs(delta) < 0.001) return;
    try {
      if (typeof core.addParameterValueById === 'function') {
        core.addParameterValueById(id, delta);
      } else if (typeof core.getParameterValueById === 'function' && typeof core.setParameterValueById === 'function') {
        core.setParameterValueById(id, core.getParameterValueById(id) + delta);
      }
    } catch (_) {}
  }

  function safeSetParam(core, id, val) {
    if (!core) return;
    try {
      if (typeof core.setParameterValueById === 'function') {
        core.setParameterValueById(id, val);
      } else if (typeof core.setParamFloat === 'function') {
        core.setParamFloat(id, val);
      }
    } catch (_) {}
  }

  function triggerBestMotion(keywords) {
    if (!currentModel || !currentModel.internalModel || !currentModel.internalModel.motionManager) return;
    const defs = currentModel.internalModel.motionManager.definitions || {};
    const groupNames = Object.keys(defs);
    if (groupNames.length === 0) return;

    for (const kw of keywords) {
      const hit = groupNames.find((name) => name.toLowerCase().includes(kw));
      if (hit) {
        currentModel.motion(hit).catch(() => {});
        return;
      }
    }
    const nonIdle = groupNames.find((name) => !name.toLowerCase().includes('idle')) || groupNames[0];
    currentModel.motion(nonIdle).catch(() => {});
  }

  function triggerBestExpression(keywords) {
    if (!currentModel || !currentModel.internalModel || !currentModel.internalModel.motionManager) return;
    const exprMgr = currentModel.internalModel.motionManager.expressionManager;
    if (!exprMgr || !exprMgr.definitions) return;
    const defs = exprMgr.definitions;
    for (const kw of keywords) {
      const idx = defs.findIndex((d) => {
        const name = (d.Name || d.name || d.File || '').toLowerCase();
        return name.includes(kw);
      });
      if (idx >= 0) {
        currentModel.expression(idx).catch(() => {});
        return;
      }
    }
  }

  async function loadModel(modelURL, initialFacingLeft) {
    // WHY-NOT: 并发切换 Live2D 模型时用单调 loadGeneration 令牌丢弃过期加载，防止双模型叠在 app.stage。
    const myGen = ++loadGeneration;
    clearLive2DModel();
    facingLeft = !!initialFacingLeft;

    if (!window.PIXI.live2d || !window.PIXI.live2d.Live2DModel) {
      postNative({
        type: 'modelLoadFailed',
        url: modelURL,
        error: 'pixi_live2d_display_unavailable'
      });
      return;
    }

    try {
      const Live2DModel = PIXI.live2d.Live2DModel;
      const model = await Live2DModel.from(modelURL, {
        autoInteract: false,
        autoUpdate: false
      });
      if (myGen !== loadGeneration) {
        try { model.destroy({ children: true, texture: true, baseTexture: true }); } catch (_) {}
        return;
      }

      purgeStageModels();
      currentModel = model;
      app.stage.addChildAt(model, 1);
      fitLive2DToStage();
      lastInteractionAt = performance.now();
      lastFrameAt = performance.now();
      isSleepingStopped = false;
      if (!isPowerSuspended) {
        app.ticker.maxFPS = ACTIVE_FPS;
        if (!app.ticker.started) app.ticker.start();
      }
      sendAlphaMask();

      const hitAreas = model.internalModel && model.internalModel.hitAreas
        ? Object.keys(model.internalModel.hitAreas)
        : [];
      postNative({
        type: 'modelLoaded',
        url: modelURL,
        hitAreas
      });
    } catch (err) {
      if (myGen !== loadGeneration) return;
      postNative({
        type: 'modelLoadFailed',
        url: modelURL,
        error: String(err && err.message ? err.message : err)
      });
    }
  }

  app.ticker.add(() => {
    if (isPowerSuspended) {
      app.ticker.stop();
      return;
    }
    const nowMs = performance.now();
    const rawElapsedMs = Math.max(1.0, nowMs - lastFrameAt);
    lastFrameAt = nowMs;
    const clampedMS = Math.min(rawElapsedMs, 50.0);
    const dtSec = clampedMS / 1000.0;

    const isBusy = (
      currentMood !== 'idle' ||
      currentActivity !== 'none' ||
      isGrabbed ||
      isSleepy ||
      pokeBounce > 0.01 ||
      pettingGlow > 0.01 ||
      targetMouthOpen > 0.04 ||
      Math.abs(targetGrabAngleRad) > 0.01 ||
      particles.length > 0
    );
    if (isBusy) {
      lastInteractionAt = nowMs;
    }

    const idleElapsed = nowMs - lastInteractionAt;
    if (!isBusy && idleElapsed >= DEEP_SLEEP_IDLE_MS && currentModel) {
      // WHY-NOT: PixiJS Ticker.maxFPS = 0 语义是「不限帧」而非暂停；静止节能必须调用 ticker.stop()，
      // 再由定时轻唤醒渲染单次呼吸帧，彻底压低待机 WebContent/GPU CPU。
      isSleepingStopped = true;
      app.ticker.stop();
      if (wakeTimer) clearTimeout(wakeTimer);
      wakeTimer = setTimeout(() => {
        if (!currentModel || isPowerSuspended) return;
        lastInteractionAt = performance.now() - (DEEP_SLEEP_IDLE_MS - 600);
        isSleepingStopped = false;
        lastFrameAt = performance.now();
        app.ticker.maxFPS = IDLE_FPS;
        app.ticker.start();
      }, 4800);
      return;
    }

    const desiredFPS = (isBusy || idleElapsed < ACTIVE_HOLD_MS) ? ACTIVE_FPS : IDLE_FPS;
    if (app.ticker.maxFPS !== desiredFPS) {
      app.ticker.maxFPS = desiredFPS;
    }

    simTime += dtSec;
    pokeBounce *= Math.pow(0.025, dtSec);
    if (pokeBounce < 0.002) pokeBounce = 0;
    pettingGlow *= Math.pow(0.18, dtSec);
    if (pettingGlow < 0.002) pettingGlow = 0;
    typingPulse *= Math.pow(0.02, dtSec);
    if (typingPulse < 0.005) typingPulse = 0;
    smoothMouthOpen += (targetMouthOpen - smoothMouthOpen) * Math.min(1.0, dtSec * 18.0);
    grabAngleRad += (targetGrabAngleRad - grabAngleRad) * Math.min(1.0, dtSec * 12.0);

    // 计算平滑程序化表情与微动目标（即使模型无预设 Expressions 也能生动表达全状态）
    const targetSmile = (currentMood === 'celebrating' || currentActivity === 'eating' || pettingGlow > 0.15) ? 0.92 : (currentMood === 'idle' ? 0.15 : 0.0);
    const targetCheek = (pettingGlow > 0.1 || currentActivity === 'eating' || currentMood === 'celebrating' || pokeBounce > 0.25) ? 0.85 : 0.12;
    const targetSleepy = isSleepy ? 1.0 : 0.0;
    let targetTiltZ = 0.0;
    let targetPitchY = 0.0;
    let targetBrowY = 0.0;
    if (isSleepy) {
      targetPitchY = -12.0 + Math.sin(simTime * 1.1) * 3.0;
      targetTiltZ = Math.sin(simTime * 0.7) * 5.0;
    } else if (pettingGlow > 0.1) {
      targetTiltZ = Math.sin(simTime * 5.5) * 9.0 * pettingGlow;
      targetPitchY = 5.0 * pettingGlow;
    } else if (currentMood === 'thinking') {
      targetTiltZ = 10.0 + Math.sin(simTime * 1.6) * 2.5;
      targetPitchY = 3.0;
    } else if (currentMood === 'coding') {
      targetTiltZ = Math.sin(simTime * 8.0) * 2.2;
      targetPitchY = -4.0;
    } else if (currentMood === 'apologizing') {
      targetPitchY = -11.0;
      targetBrowY = -0.65;
    }
    if (typingPulse > 0.05) {
      targetTiltZ += typingSide * typingPulse * 5.5;
      targetPitchY -= typingPulse * 3.5;
    }
    const pLerp = Math.min(1.0, dtSec * 8.5);
    smoothParams.smile += (targetSmile - smoothParams.smile) * pLerp;
    smoothParams.cheek += (targetCheek - smoothParams.cheek) * pLerp;
    smoothParams.sleepy += (targetSleepy - smoothParams.sleepy) * pLerp;
    smoothParams.headTiltZ += (targetTiltZ - smoothParams.headTiltZ) * pLerp;
    smoothParams.headPitchY += (targetPitchY - smoothParams.headPitchY) * pLerp;
    smoothParams.browY += (targetBrowY - smoothParams.browY) * pLerp;

    if (currentModel) {
      currentModel.update(clampedMS);
      applyLive2DTransform();
      const core = currentModel.internalModel && currentModel.internalModel.coreModel;
      if (core) {
        safeSetParam(core, 'ParamMouthOpenY', smoothMouthOpen);
        safeSetParam(core, 'ParamCheek', smoothParams.cheek);
        if (smoothParams.smile > 0.05) {
          safeSetParam(core, 'ParamEyeLSmile', smoothParams.smile);
          safeSetParam(core, 'ParamEyeRSmile', smoothParams.smile);
          safeSetParam(core, 'ParamMouthForm', Math.min(1.0, 0.3 + smoothParams.smile * 0.7));
        }
        if (smoothParams.sleepy > 0.05) {
          const eyeOpen = clamp(1.0 - smoothParams.sleepy * 0.88, 0.12, 1.0);
          safeSetParam(core, 'ParamEyeLOpen', eyeOpen);
          safeSetParam(core, 'ParamEyeROpen', eyeOpen);
        }
        safeAddParam(core, 'ParamAngleZ', smoothParams.headTiltZ);
        safeAddParam(core, 'ParamAngleY', smoothParams.headPitchY);
        if (Math.abs(smoothParams.browY) > 0.05) {
          safeAddParam(core, 'ParamBrowLY', smoothParams.browY);
          safeAddParam(core, 'ParamBrowRY', smoothParams.browY);
        }
      }

      const maskInterval = desiredFPS >= ACTIVE_FPS ? 320 : 1200;
      if (nowMs - lastMaskAt >= maskInterval) {
        lastMaskAt = nowMs;
        sendAlphaMask();
      }
    }

    updateParticles(dtSec);
  });

  window.addEventListener('resize', () => {
    app.renderer.resolution = window.devicePixelRatio || 2;
    fitLive2DToStage();
    setTimeout(sendAlphaMask, 80);
  });

  window.nekoBridge = {
    loadModel,
    setPowerSuspended(flag) {
      const next = !!flag;
      if (next === isPowerSuspended) return;
      isPowerSuspended = next;
      if (isPowerSuspended) {
        if (wakeTimer) { clearTimeout(wakeTimer); wakeTimer = null; }
        app.ticker.stop();
      } else if (currentModel) {
        isSleepingStopped = false;
        lastInteractionAt = performance.now();
        lastFrameAt = performance.now();
        app.ticker.maxFPS = ACTIVE_FPS;
        if (!app.ticker.started) app.ticker.start();
      }
    },
    setFacingLeft(flag) {
      facingLeft = !!flag;
      applyLive2DTransform();
      markActive();
    },
    setWalking(flag) {
      isWalking = !!flag;
      if (isWalking) {
        isSleepy = false;
        markActive();
      }
    },
    setSleepy(flag) {
      isSleepy = !!flag;
      markActive();
    },
    setActivity(activity) {
      currentActivity = activity || 'none';
      if (currentActivity === 'petting') {
        pettingGlow = 1.0;
        spawnStarBurst(app.renderer.screen.width * 0.5, app.renderer.screen.height * 0.28, 6, 1.8, true);
      }
      markActive();
    },
    triggerPetting(intensity) {
      isSleepy = false;
      pettingGlow = clamp(Number(intensity) || 0.9, 0.3, 1.0);
      spawnStarBurst(app.renderer.screen.width * 0.5, app.renderer.screen.height * 0.26, 4, 1.6, true);
      markActive();
    },
    triggerTypingPulse() {
      isSleepy = false;
      typingPulse = 1.0;
      typingSide = -typingSide;
      markActive();
    },
    lookAt(nx, ny) {
      if (currentModel) {
        const x = nx * app.renderer.screen.width;
        const y = ny * app.renderer.screen.height;
        currentModel.focus(x, y);
        markActive();
      }
    },
    setMouthOpen(level) {
      targetMouthOpen = clamp(Number(level) || 0.0, 0.0, 1.0);
      if (targetMouthOpen > 0.04) markActive();
    },
    setGrabState(isGrabbedNow, tiltRad) {
      isGrabbed = !!isGrabbedNow;
      targetGrabAngleRad = isGrabbed ? clamp(Number(tiltRad) || 0, -0.32, 0.32) : 0;
      markActive();
    },
    triggerEvolutionEffect() {
      const w = app.renderer.screen.width;
      const h = app.renderer.screen.height;
      spawnStarBurst(w * 0.5, h * 0.50, 24, 3.4);
      markActive();
    },
    playSpecialAction(actionId) {
      const id = String(actionId || '');
      if (!id) return;
      isSleepy = false;
      const w = app.renderer.screen.width;
      const h = app.renderer.screen.height;
      if (id === 'spin_cheer') {
        pokeBounce = 1.0;
        pettingGlow = 0.9;
        spawnStarBurst(w * 0.5, h * 0.42, 18, 2.9, true);
        if (currentModel) {
          triggerBestExpression(['happy', 'smile', 'joy', 'star']);
          triggerBestMotion(['mission_complete', 'complete', 'happy', 'celebrate', 'tap']);
        }
      } else if (id === 'star_dance') {
        pokeBounce = 0.85;
        pettingGlow = 1.0;
        spawnStarBurst(w * 0.36, h * 0.40, 12, 2.5, true);
        setTimeout(() => spawnStarBurst(w * 0.64, h * 0.36, 12, 2.5, true), 260);
        if (currentModel) {
          triggerBestExpression(['smile', 'love', 'happy', 'star']);
          triggerBestMotion(['wedding', 'happy', 'main_1', 'tap']);
        }
      } else if (id === 'aurora_halo') {
        pokeBounce = 0.7;
        pettingGlow = 1.0;
        spawnStarBurst(w * 0.5, h * 0.46, 24, 3.6, false);
        setTimeout(() => spawnStarBurst(w * 0.5, h * 0.32, 16, 2.8, true), 360);
        if (currentModel) {
          triggerBestExpression(['love', 'happy', 'smile', 'normal']);
          triggerBestMotion(['wedding', 'mission_complete', 'idle', 'home']);
        }
      }
      markActive();
    },
    setMood(mood) {
      currentMood = mood || 'idle';
      markActive();
      if (!currentModel) return;
      switch (currentMood) {
        case 'thinking':
          triggerBestExpression(['think', 'wonder', 'curious', 'normal']);
          triggerBestMotion(['mail', 'main_2', 'think', 'idle']);
          break;
        case 'coding':
          triggerBestExpression(['focus', 'serious', 'normal', 'smile']);
          triggerBestMotion(['mission', 'main_1', 'work', 'tap', 'flick']);
          break;
        case 'celebrating':
          triggerBestExpression(['happy', 'smile', 'joy', 'star', 'love']);
          triggerBestMotion(['mission_complete', 'complete', 'happy', 'celebrate', 'wedding', 'tap']);
          break;
        case 'apologizing':
          triggerBestExpression(['sad', 'cry', 'shock', 'shy', 'angry', 'trouble']);
          triggerBestMotion(['touch_special', 'main_3', 'shake', 'pinch', 'flick']);
          break;
        default:
          triggerBestExpression(['normal', 'default', 'idle']);
          triggerBestMotion(['idle', 'home']);
          break;
      }
      setTimeout(sendAlphaMask, 120);
    },
    poke(nx, ny) {
      if (!currentModel) return;
      const px = nx * app.renderer.screen.width;
      const py = ny * app.renderer.screen.height;
      let hitAreas = [];
      try {
        hitAreas = currentModel.hitTest(px, py) || [];
      } catch (_) {}

      const joined = hitAreas.join(',').toLowerCase();
      let region = 'body';
      if (joined.includes('head') || joined.includes('ear') || joined.includes('hair')) {
        region = 'head';
      } else if (joined.includes('face') || joined.includes('cheek') || joined.includes('eye')) {
        region = 'face';
      } else if (joined.includes('tail')) {
        region = 'tail';
      } else if (hitAreas.length === 0) {
        if (ny < 0.34) region = 'head';
        else if (ny < 0.50) region = 'face';
        else region = 'body';
      }

      if (region === 'head') {
        pokeBounce = 1.0;
        pettingGlow = 0.85;
        spawnStarBurst(px, py, 8, 2.2, true);
        triggerBestExpression(['happy', 'smile', 'shy', 'love']);
        triggerBestMotion(['touch_head', 'head', 'pat', 'tap', 'flick']);
      } else if (region === 'face') {
        pokeBounce = 0.8;
        spawnStarBurst(px, py, 6, 1.8, true);
        triggerBestExpression(['shy', 'blush', 'surprise', 'smile']);
        triggerBestMotion(['touch_special', 'face', 'flick', 'tap']);
      } else {
        pokeBounce = 0.7;
        triggerBestExpression(['surprise', 'angry', 'shy', 'happy']);
        triggerBestMotion(['touch_body', 'body', 'tap', 'shake']);
      }

      postNative({ type: 'pokeResult', region, hitAreas });
      markActive();
      setTimeout(sendAlphaMask, 120);
    },
    getDebugState() {
      return {
        stageChildCount: app.stage.children.length,
        isStopped: !app.ticker.started,
        isPowerSuspended,
        mood: currentMood,
        activity: currentActivity
      };
    }
  };

  postNative({
    type: 'ready',
    hasCubism4Core: !window.__NEKO_CUBISM4_MISSING && typeof window.Live2DCubismCore !== 'undefined',
    hasCubism2Core: !window.__NEKO_CUBISM2_MISSING && typeof window.Live2D !== 'undefined'
  });
})();
