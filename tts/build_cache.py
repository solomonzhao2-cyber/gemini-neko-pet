#!/usr/bin/env python3
"""预生成高频猫娘语音缓存包（tts/cache/*.mp3），作为四级降级链的第 1 级零延迟离线语音"""

import asyncio
import pathlib
import sys

from speak_edge import synthesize

VOICE = "zh-CN-XiaoyiNeural"
RATE = "+6%"
PITCH = "+8Hz"

PHRASES = {
    "stop_ok": "主人，任务完成啦，快来看看喵！",
    "stop_error": "呜呜，任务出错啦，需要主人确认一下喵！",
    "approval_wait": "主人，工具一直在等你点审批哦，快来看看喵！",
    "headpat_1": "呜喵，再摸头耳朵要融化啦！",
    "headpat_2": "蹭蹭主人，今天的代码一定会一把过喵！",
    "sedentary": "主人已经坐很久啦，快站起来喝口水伸个懒腰喵！",
}


async def build_all() -> int:
    cache_dir = pathlib.Path(__file__).resolve().parent / "cache"
    cache_dir.mkdir(parents=True, exist_ok=True)
    ok_count = 0
    for key, text in PHRASES.items():
        out = cache_dir / f"{key}.mp3"
        try:
            await synthesize(text=text, output_path=out, voice=VOICE, rate=RATE, pitch=PITCH, timeout=10.0)
            size = out.stat().st_size
            print(f"[build_cache] OK {key}.mp3 ({size} bytes)")
            ok_count += 1
        except Exception as exc:
            print(f"[build_cache] FAIL {key}: {exc}", file=sys.stderr)
    return 0 if ok_count == len(PHRASES) else 1


if __name__ == "__main__":
    raise SystemExit(asyncio.run(build_all()))
