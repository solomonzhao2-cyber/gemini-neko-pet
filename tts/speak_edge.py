#!/usr/bin/env python3
"""轻量 edge-tts 异步合成入口（严格超时保护，原子落盘）"""

import argparse
import asyncio
import os
import pathlib
import sys
import tempfile

import edge_tts


async def synthesize(text: str, output_path: pathlib.Path, voice: str, rate: str, pitch: str, timeout: float) -> None:
    output_path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=".neko-tts-", suffix=".mp3", dir=str(output_path.parent))
    os.close(fd)
    tmp_path = pathlib.Path(tmp_name)
    try:
        communicate = edge_tts.Communicate(text=text, voice=voice, rate=rate, pitch=pitch)
        await asyncio.wait_for(communicate.save(str(tmp_path)), timeout=timeout)
        if tmp_path.stat().st_size == 0:
            raise RuntimeError("生成的语音文件为空")
        tmp_path.replace(output_path)
    except Exception:
        tmp_path.unlink(missing_ok=True)
        raise


def main() -> int:
    parser = argparse.ArgumentParser(description="双子猫娘 edge-tts 轻量合成脚本")
    parser.add_argument("--text", required=True, help="待合成中文文本")
    parser.add_argument("--out", required=True, help="输出 MP3 文件路径")
    parser.add_argument("--voice", default="zh-CN-XiaoyiNeural", help="edge-tts 声线")
    parser.add_argument("--rate", default="+6%", help="语速微调")
    parser.add_argument("--pitch", default="+8Hz", help="音调微调（偏可爱少女感）")
    parser.add_argument("--timeout", type=float, default=3.0, help="硬超时（秒）")
    args = parser.parse_args()

    text = args.text.strip()
    if not text:
        print("[tts] 文本为空", file=sys.stderr)
        return 2

    try:
        asyncio.run(synthesize(text, pathlib.Path(args.out), args.voice, args.rate, args.pitch, args.timeout))
        return 0
    except asyncio.TimeoutError:
        print(f"[tts] edge-tts 合成超时 ({args.timeout}s)", file=sys.stderr)
        return 124
    except Exception as exc:
        print(f"[tts] edge-tts 合成失败: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
